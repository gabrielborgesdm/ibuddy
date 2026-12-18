public import Foundation
internal import Network

/// Receives OpenAI's redirect on `127.0.0.1`, on a port the system picks.
///
/// It listens only on the loopback interface and only while a sign-in is in progress. Any request that
/// isn't `GET /auth/callback` carrying the attempt's `state` gets a 404 and is otherwise ignored, so another
/// app on the device can't end the sign-in by knocking. The first matching request is answered with a small
/// page, then the listener stops. A code it receives is useless without the PKCE verifier. It logs nothing.
public final class LoopbackCallbackReceiver: CallbackReceiver, @unchecked Sendable {
    // SAFETY: every mutable member is read and written only on `queue`.
    private let queue = DispatchQueue(label: "dev.ibuddy.chatgpt.callback")
    private let timeout: TimeInterval
    private var listener: NWListener?
    private var expectedState = ""
    private var port: UInt16 = 0
    private var finished = false
    private var callback: URL?
    private var waiters: [CheckedContinuation<URL?, Never>] = []
    private var connections: [ObjectIdentifier: NWConnection] = [:]

    /// The longest a request may be before it is refused, in bytes.
    private static let requestLimit = 16 * 1024
    /// How long a connection may take to send its request before it is closed, in seconds.
    private let readTimeout: TimeInterval

    /// Creates a receiver.
    ///
    /// - Parameters:
    ///   - timeout: How long to wait for the callback before giving up, in seconds.
    ///   - readTimeout: How long one connection may take to send its request, in seconds.
    public init(timeout: TimeInterval = 600, readTimeout: TimeInterval = 10) {
        self.timeout = timeout
        self.readTimeout = readTimeout
    }

    public func start(state: String) async throws -> URL {
        let parameters = NWParameters.tcp
        parameters.requiredLocalEndpoint = .hostPort(host: "127.0.0.1", port: .any)
        parameters.acceptLocalOnly = true
        let listener = try NWListener(using: parameters)
        await onQueue {
            self.listener = listener
            self.expectedState = state
            self.finished = false
            self.callback = nil
        }
        listener.newConnectionHandler = { [weak self] connection in self?.accept(connection) }
        let port: UInt16 = try await withCheckedThrowingContinuation { continuation in
            let resumed = OneShot<UInt16>(continuation)
            listener.stateUpdateHandler = { state in
                switch state {
                case .ready:
                    if let value = listener.port?.rawValue {
                        resumed.resume(.success(value))
                    } else {
                        resumed.resume(.failure(URLError(.cannotConnectToHost)))
                    }
                case .failed(let error):
                    resumed.resume(.failure(error))
                case .cancelled:
                    resumed.resume(.failure(URLError(.cancelled)))
                default:
                    break
                }
            }
            listener.start(queue: queue)
        }
        queue.async { self.port = port }
        queue.asyncAfter(deadline: .now() + timeout) { [weak self] in self?.finish(with: nil) }
        guard let url = URL(string: "http://127.0.0.1:\(port)/auth/callback") else { throw URLError(.badURL) }
        return url
    }

    public func waitForCallback() async -> URL? {
        await withCheckedContinuation { continuation in
            queue.async {
                if self.finished {
                    continuation.resume(returning: self.callback)
                } else {
                    self.waiters.append(continuation)
                }
            }
        }
    }

    public func stop() async {
        await onQueue { self.finish(with: nil) }
    }

    /// Runs `work` on `queue` without blocking the caller's thread.
    private func onQueue(_ work: @escaping @Sendable () -> Void) async {
        await withCheckedContinuation { continuation in
            queue.async {
                work()
                continuation.resume()
            }
        }
    }

    // MARK: Connections (all on `queue`)

    private func accept(_ connection: NWConnection) {
        guard !finished else {
            connection.cancel()
            return
        }
        let id = ObjectIdentifier(connection)
        connections[id] = connection
        connection.start(queue: queue)
        // A client that connects and never finishes its request doesn't get to hold the socket.
        queue.asyncAfter(deadline: .now() + readTimeout) { [weak self] in self?.close(connection) }
        read(connection, buffer: Data())
    }

    private func close(_ connection: NWConnection) {
        guard connections.removeValue(forKey: ObjectIdentifier(connection)) != nil else { return }
        connection.cancel()
    }

    private func read(_ connection: NWConnection, buffer: Data) {
        let limit = Self.requestLimit
        connection.receive(minimumIncompleteLength: 1, maximumLength: limit) { [weak self] data, _, isComplete, error in
            guard let self else { return connection.cancel() }
            var buffer = buffer
            if let data { buffer.append(data) }
            let hasLine = buffer.range(of: Data("\r\n".utf8)) != nil
            if hasLine || buffer.count >= Self.requestLimit || isComplete || error != nil {
                self.handle(buffer, on: connection)
            } else {
                self.read(connection, buffer: buffer)
            }
        }
    }

    private func handle(_ request: Data, on connection: NWConnection) {
        let match = matchingCallback(in: request)
        guard let match, !finished else {
            reply("404 Not Found", body: "Not found", on: connection) {}
            return
        }
        reply("200 OK", body: Self.page, on: connection) { [weak self] in
            self?.finish(with: match)
        }
    }

    /// The callback address, if `request` is `GET /auth/callback` with the expected `state`.
    private func matchingCallback(in request: Data) -> URL? {
        let text = (String(bytes: request, encoding: .utf8) ?? "")
        guard let line = text.components(separatedBy: "\r\n").first else { return nil }
        let parts = line.split(separator: " ")
        guard parts.count >= 2, parts[0] == "GET" else { return nil }
        guard let components = URLComponents(string: "http://127.0.0.1\(parts[1])"),
            components.path == "/auth/callback",
            let state = components.queryItems?.first(where: { $0.name == "state" })?.value,
            JWTVerifier.constantTimeEqual(state, expectedState)
        else { return nil }
        var result = URLComponents()
        result.scheme = "http"
        result.host = "127.0.0.1"
        result.port = Int(port)
        result.path = "/auth/callback"
        result.percentEncodedQuery = components.percentEncodedQuery
        return result.url
    }

    private func reply(
        _ status: String, body: String, on connection: NWConnection, then: @escaping @Sendable () -> Void
    ) {
        let head =
            "HTTP/1.1 \(status)\r\nContent-Type: text/html; charset=utf-8\r\n"
            + "Content-Length: \(body.utf8.count)\r\nConnection: close\r\n\r\n"
        connection.send(
            content: Data((head + body).utf8),
            completion: .contentProcessed { [weak self] _ in
                if let self { self.close(connection) } else { connection.cancel() }
                then()
            })
    }

    /// Ends the attempt: stops listening and wakes everyone waiting.
    private func finish(with url: URL?) {
        guard !finished else { return }
        finished = true
        callback = url
        listener?.cancel()
        listener = nil
        for connection in connections.values { connection.cancel() }
        connections = [:]
        let waiting = waiters
        waiters = []
        for waiter in waiting { waiter.resume(returning: url) }
    }

    private static let page = """
        <html><head><meta name="viewport" content="width=device-width, initial-scale=1"></head>\
        <body style="font-family:-apple-system,sans-serif;text-align:center;padding:3em">\
        <h2>You can return to IBuddy</h2></body></html>
        """
}

/// Resumes a continuation once, however many callbacks race to do it.
private final class OneShot<Value: Sendable>: @unchecked Sendable {
    // SAFETY: `lock` guards `continuation`.
    private let lock = NSLock()
    private var continuation: CheckedContinuation<Value, any Error>?

    init(_ continuation: CheckedContinuation<Value, any Error>) { self.continuation = continuation }

    func resume(_ result: Result<Value, any Error>) {
        lock.lock()
        let pending = continuation
        continuation = nil
        lock.unlock()
        pending?.resume(with: result)
    }
}
