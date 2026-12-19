internal import Dispatch
public import Foundation
internal import Synchronization

/// Fake networking: a `URLSession` whose requests are recorded and answered by a closure, never sent.
public enum StubNetwork {
    /// What answers a request.
    public typealias Handler = @Sendable (URLRequest) throws -> (HTTPURLResponse, Data)

    /// What answers a request with a body that arrives in pieces, as a streamed response does.
    public typealias ChunkedHandler = @Sendable (URLRequest) throws -> (HTTPURLResponse, [Data])

    /// Keeps the requests a stub session received.
    public final class Recorder: Sendable {
        private struct State {
            var requests: [URLRequest] = []
            var cancelled = 0
        }

        private let storage = Mutex(State())

        /// Creates an empty recorder.
        public init() {}

        /// Every request received, in order.
        public var requests: [URLRequest] { storage.withLock { $0.requests } }

        /// How many requests were cancelled by the client before their body finished.
        public var cancelledCount: Int { storage.withLock { $0.cancelled } }

        fileprivate func record(_ request: URLRequest) { storage.withLock { $0.requests.append(request) } }

        fileprivate func recordCancellation() { storage.withLock { $0.cancelled += 1 } }
    }

    /// Holds a response until a test lets it go, to test what happens while a request is in flight.
    ///
    /// A handler calls ``wait()`` and blocks its loading thread. The test calls ``open()`` when it is ready.
    public final class Gate: Sendable {
        private let semaphore = DispatchSemaphore(value: 0)
        private let reached = Mutex(0)

        /// Creates a closed gate.
        public init() {}

        /// Blocks until the gate is opened.
        ///
        /// Call it from a handler only.
        public func wait() {
            reached.withLock { $0 += 1 }
            semaphore.wait()
        }

        /// Lets every waiting handler go on, and any that come later.
        public func open() {
            for _ in 0..<64 { semaphore.signal() }
        }

        /// How many handlers have reached the gate.
        public var waiting: Int { reached.withLock { $0 } }
    }

    /// What answers a request with a body in pieces, optionally held back by a ``Gate``.
    public typealias GatedHandler = @Sendable (URLRequest) throws -> GatedReply

    /// An answer in pieces, and the gate that holds it back, if any.
    public struct GatedReply: Sendable {
        /// The response.
        public let response: HTTPURLResponse
        /// The body, in the pieces it arrives in.
        public let chunks: [Data]
        /// What holds the answer back until it opens.
        public let gate: Gate?

        /// Creates a reply.
        public init(_ response: HTTPURLResponse, chunks: [Data], gate: Gate? = nil) {
            self.response = response
            self.chunks = chunks
            self.gate = gate
        }
    }

    fileprivate struct Entry: Sendable {
        let recorder: Recorder
        let handler: GatedHandler
    }

    private static let registry = Mutex<[String: Entry]>([:])
    fileprivate static let tokenHeader = "X-Stub-Network-Token"

    /// A session that answers every request with `handler` and records it in `recorder`.
    public static func session(
        recorder: Recorder = Recorder(),
        handler: @escaping Handler = { request in
            (
                HTTPURLResponse(
                    url: request.url ?? URL(fileURLWithPath: "/"), statusCode: 200, httpVersion: nil,
                    headerFields: nil) ?? HTTPURLResponse(),
                Data()
            )
        }
    ) -> URLSession {
        session(recorder: recorder) { request in
            let (response, data) = try handler(request)
            return (response, [data])
        }
    }

    /// A session that answers every request with `handler`, delivering the body in the chunks it returns.
    public static func session(
        recorder: Recorder = Recorder(), chunked handler: @escaping ChunkedHandler
    )
        -> URLSession
    {
        session(
            recorder: recorder,
            gated: { request in
                let (response, chunks) = try handler(request)
                return GatedReply(response, chunks: chunks)
            })
    }

    /// A session like ``session(recorder:chunked:)``, where a handler can hold its answer back behind a gate.
    ///
    /// The wait happens off the loading thread, which every stub session in the process shares.
    public static func session(recorder: Recorder = Recorder(), gated handler: @escaping GatedHandler) -> URLSession {
        let token = UUID().uuidString
        registry.withLock { $0[token] = Entry(recorder: recorder, handler: handler) }
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [StubURLProtocol.self]
        configuration.httpAdditionalHeaders = [tokenHeader: token]
        return URLSession(configuration: configuration)
    }

    /// Runs `body` while every request made through the process's shared URL loading is recorded and failed, and
    /// returns what was asked for.
    ///
    /// It sees the shared session and anything else that uses the registered protocol classes. It is for checking
    /// that code with no session of its own makes no request at all: a session made with its own configuration
    /// isn't seen. Requests to this machine's loopback address are left alone, since other suites running at the
    /// same time use servers of their own there. One recording runs at a time.
    public static func recordingSharedRequests<T>(
        during body: () async throws -> T
    ) async rethrows -> (result: T, requests: [URLRequest]) {
        await SharedRecordingProtocol.recording.lock()
        defer { SharedRecordingProtocol.recording.unlock() }
        SharedRecordingProtocol.requests.withLock { $0 = [] }
        URLProtocol.registerClass(SharedRecordingProtocol.self)
        defer { URLProtocol.unregisterClass(SharedRecordingProtocol.self) }
        let result = try await body()
        return (result, SharedRecordingProtocol.requests.withLock { $0 })
    }

    fileprivate static func entry(for request: URLRequest) -> Entry? {
        guard let token = request.value(forHTTPHeaderField: tokenHeader) else { return nil }
        return registry.withLock { $0[token] }
    }
}

private final class StubURLProtocol: URLProtocol, @unchecked Sendable {  // SAFETY: state is guarded by `finished`.
    private let finished = Mutex(false)
    private var recorder: StubNetwork.Recorder?

    override static func canInit(with _: URLRequest) -> Bool { true }

    override static func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        guard let entry = StubNetwork.entry(for: request) else {
            client?.urlProtocol(self, didFailWithError: URLError(.unsupportedURL))
            return
        }
        recorder = entry.recorder
        let recorded: URLRequest = {
            var copy = request
            copy.setValue(nil, forHTTPHeaderField: StubNetwork.tokenHeader)
            // URLSession hands a protocol the body as a stream. A test wants it as data.
            if copy.httpBody == nil, let stream = copy.httpBodyStream {
                let body = Self.read(stream)
                copy.httpBodyStream = nil
                copy.httpBody = body
            }
            return copy
        }()
        entry.recorder.record(recorded)
        let outcome: Result<StubNetwork.GatedReply, any Error>
        do { outcome = .success(try entry.handler(recorded)) } catch { outcome = .failure(error) }
        DispatchQueue.global().async { [self] in deliver(outcome, for: recorded) }
    }

    private func deliver(
        _ outcome: Result<StubNetwork.GatedReply, any Error>, for recorded: URLRequest
    ) {
        switch outcome {
        case .failure(let error):
            client?.urlProtocol(self, didFailWithError: error)
        case .success(let reply):
            let (response, chunks, gate) = (reply.response, reply.chunks, reply.gate)
            gate?.wait()
            if (300..<400).contains(response.statusCode),
                let location = response.value(forHTTPHeaderField: "Location"),
                let target = URL(string: location, relativeTo: response.url)
            {
                var redirected = recorded
                redirected.url = target
                finished.withLock { $0 = true }
                client?.urlProtocol(self, wasRedirectedTo: redirected, redirectResponse: response)
                // If the client refuses the redirect, the redirect response is the result.
            }
            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            for chunk in chunks {
                if finished.withLock({ $0 }) && !isRedirect(response) { return }
                client?.urlProtocol(self, didLoad: chunk)
                Thread.sleep(forTimeInterval: 0.001)
            }
            if finished.withLock({ $0 }) && !isRedirect(response) { return }
            client?.urlProtocolDidFinishLoading(self)
            finished.withLock { $0 = true }
        }
    }

    private static func read(_ stream: InputStream) -> Data {
        stream.open()
        defer { stream.close() }
        var data = Data()
        var buffer = [UInt8](repeating: 0, count: 4096)
        while stream.hasBytesAvailable {
            let count = stream.read(&buffer, maxLength: buffer.count)
            if count <= 0 { break }
            data.append(buffer, count: count)
        }
        return data
    }

    private func isRedirect(_ response: HTTPURLResponse) -> Bool {
        (300..<400).contains(response.statusCode) && response.value(forHTTPHeaderField: "Location") != nil
    }

    override func stopLoading() {
        let wasFinished = finished.withLock { done -> Bool in
            defer { done = true }
            return done
        }
        if !wasFinished { recorder?.recordCancellation() }
    }
}

/// Records and fails every request that reaches the process's registered protocol classes.
private final class SharedRecordingProtocol: URLProtocol, @unchecked Sendable {  // SAFETY: no instance state.
    static let requests = Mutex<[URLRequest]>([])
    /// Makes one recording run at a time, since the protocol is registered for the whole process.
    static let recording = AsyncMutex()

    /// Every request but one to this machine.
    ///
    /// Tests in other suites run at the same time and talk to servers of their own on the loopback address. Those
    /// requests never leave the device, so they are left alone: neither recorded nor failed.
    override static func canInit(with request: URLRequest) -> Bool {
        guard let host = request.url?.host() else { return true }
        return !["127.0.0.1", "localhost", "::1", "[::1]"].contains(host)
    }

    override static func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        Self.requests.withLock { $0.append(request) }
        client?.urlProtocol(self, didFailWithError: URLError(.notConnectedToInternet))
    }

    override func stopLoading() {}
}

/// A lock that waits without blocking a thread.
final class AsyncMutex: Sendable {
    private struct State {
        var locked = false
        var waiters: [CheckedContinuation<Void, Never>] = []
    }

    private let state = Mutex(State())

    func lock() async {
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            let acquired = state.withLock { (current: inout State) -> Bool in
                if current.locked {
                    current.waiters.append(continuation)
                    return false
                }
                current.locked = true
                return true
            }
            if acquired { continuation.resume() }
        }
    }

    func unlock() {
        let next = state.withLock { (current: inout State) -> CheckedContinuation<Void, Never>? in
            if current.waiters.isEmpty {
                current.locked = false
                return nil
            }
            return current.waiters.removeFirst()
        }
        next?.resume()
    }
}
