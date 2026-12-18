public import Foundation

/// Makes HTTP requests on behalf of plugins and providers.
public protocol HTTPClient: Sendable {
    /// Sends `request` and returns the body and response.
    func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse)

    /// Sends `request` and returns the response with the body as a stream of lines, as they arrive.
    ///
    /// The response is returned once its headers are in. For a status outside 200 to 299, the stream holds
    /// the error body (at most 64 KB) and then ends. Cancelling the consumer cancels the request.
    func lines(for request: URLRequest) async throws -> (HTTPURLResponse, AsyncThrowingStream<String, any Error>)
}

extension HTTPClient {
    /// Waits for the whole body through ``HTTPClient/send(_:)``, then yields it line by line.
    ///
    /// Clients that can stream override it.
    public func lines(
        for request: URLRequest
    ) async throws -> (HTTPURLResponse, AsyncThrowingStream<String, any Error>) {
        let (data, response) = try await send(request)
        let text = (String(bytes: data, encoding: .utf8) ?? "")
        return (
            response,
            AsyncThrowingStream { continuation in
                text.enumerateLines { line, _ in continuation.yield(line) }
                continuation.finish()
            }
        )
    }
}
