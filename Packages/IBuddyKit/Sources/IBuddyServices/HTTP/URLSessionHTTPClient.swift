public import Foundation
public import IBuddyCore

/// An HTTP client over an injected `URLSession`.
///
/// It never logs credentials.
///
/// Requests are logged without their query string, and the values of authorization, API-key, token and
/// cookie headers are replaced by `<redacted>`.
public struct URLSessionHTTPClient: HTTPClient {
    private let session: URLSession
    private let logSink: any LogSink

    /// Creates a client.
    public init(session: URLSession, logSink: any LogSink = DiscardingLogSink()) {
        self.session = session
        self.logSink = logSink
    }

    public func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        logSink.log(.debug, Self.describe(request))
        let (data, response) = try await session.data(for: request, delegate: RedirectGuard())
        guard let http = response as? HTTPURLResponse else { throw URLError(.badServerResponse) }
        logSink.log(.debug, "HTTP response \(http.statusCode) (\(data.count) bytes)")
        return (data, http)
    }

    /// The largest error body kept for a response that isn't a success, in bytes.
    static let errorBodyLimit = 64 * 1024

    public func lines(
        for request: URLRequest
    ) async throws -> (HTTPURLResponse, AsyncThrowingStream<String, any Error>) {
        logSink.log(.debug, Self.describe(request))
        let (bytes, response) = try await session.bytes(for: request, delegate: RedirectGuard())
        guard let http = response as? HTTPURLResponse else { throw URLError(.badServerResponse) }
        logSink.log(.debug, "HTTP response \(http.statusCode) (streaming)")
        let limit = (200..<300).contains(http.statusCode) ? Int.max : Self.errorBodyLimit
        let stream = AsyncThrowingStream<String, any Error> { continuation in
            let reader = Task {
                do {
                    var line = [UInt8]()
                    var received = 0
                    for try await byte in bytes {
                        received += 1
                        if received > limit { break }
                        if byte == UInt8(ascii: "\n") {
                            try Task.checkCancellation()
                            continuation.yield(Self.text(of: line))
                            line.removeAll(keepingCapacity: true)
                        } else {
                            line.append(byte)
                        }
                    }
                    if !line.isEmpty { continuation.yield(Self.text(of: line)) }
                    continuation.finish()
                } catch {
                    continuation.finish(throwing: error)
                }
            }
            // Cancelling the consumer cancels the reader, and with it the request.
            continuation.onTermination = { _ in reader.cancel() }
        }
        return (http, stream)
    }

    /// One line, without its carriage return.
    private static func text(of line: [UInt8]) -> String {
        let trimmed = line.last == UInt8(ascii: "\r") ? line.dropLast() : line[...]
        return (String(bytes: trimmed, encoding: .utf8) ?? "")
    }

    /// A log line for `request` that is safe to write: no query string, no credentials.
    static func describe(_ request: URLRequest) -> String {
        var location = "<no url>"
        if let url = request.url, var parts = URLComponents(url: url, resolvingAgainstBaseURL: false) {
            parts.query = nil
            parts.fragment = nil
            parts.user = nil
            parts.password = nil
            location = parts.string ?? "<unprintable url>"
        }
        let headers = (request.allHTTPHeaderFields ?? [:]).sorted { $0.key.lowercased() < $1.key.lowercased() }
            .map { "\($0.key): \(isSensitive(header: $0.key) ? "<redacted>" : $0.value)" }
            .joined(separator: ", ")
        return "HTTP request \(request.httpMethod ?? "GET") \(location) headers: [\(headers)]"
    }

    /// Whether the value of this header must never be logged.
    static func isSensitive(header name: String) -> Bool {
        let lowered = name.lowercased()
        return ["authorization", "api-key", "apikey", "token", "secret", "cookie", "password"]
            .contains { lowered.contains($0) }
    }
}

/// Doesn't follow a redirect that would carry credentials to another host, or off HTTPS.
///
/// The redirect response is then the result, so a caller sees a 3xx and fails with an error of its own.
private final class RedirectGuard: NSObject, URLSessionTaskDelegate, Sendable {
    func urlSession(
        _: URLSession, task: URLSessionTask, willPerformHTTPRedirection _: HTTPURLResponse,
        newRequest request: URLRequest, completionHandler: @escaping @Sendable (URLRequest?) -> Void
    ) {
        let original = task.originalRequest
        let carriesCredentials =
            (original?.allHTTPHeaderFields ?? [:]).keys
            .contains { URLSessionHTTPClient.isSensitive(header: $0) }
            // A form body can carry a code, a verifier or a refresh token, and a 307 or 308 would send it again.
            || original?.httpBody != nil || original?.httpBodyStream != nil
        let sameHost = original?.url?.host?.lowercased() == request.url?.host?.lowercased()
        let secure = request.url?.scheme?.lowercased() == "https"
        completionHandler(carriesCredentials && !(sameHost && secure) ? nil : request)
    }
}
