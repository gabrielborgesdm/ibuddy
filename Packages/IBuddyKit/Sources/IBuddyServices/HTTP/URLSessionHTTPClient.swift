public import Foundation
public import IBuddyCore
public import IBuddyPluginSDK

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
        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse else { throw URLError(.badServerResponse) }
        logSink.log(.debug, "HTTP response \(http.statusCode) (\(data.count) bytes)")
        return (data, http)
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
