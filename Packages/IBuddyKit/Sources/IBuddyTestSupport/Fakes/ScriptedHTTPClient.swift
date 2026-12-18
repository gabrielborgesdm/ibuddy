public import Foundation
public import IBuddyCore
internal import Synchronization

/// An ``HTTPClient`` that answers from a script and streams its lines, for provider tests.
///
/// It never touches the network. It records every request, and counts the streams the consumer cancelled
/// before they ended.
public final class ScriptedHTTPClient: HTTPClient, Sendable {
    /// One scripted answer.
    public struct Reply: Sendable {
        /// The HTTP status.
        public var status: Int
        /// The body, one line at a time.
        public var lines: [String]
        /// A pause before each line, so a test can cancel mid-stream.
        public var delay: Duration?
        /// Thrown instead of answering, as a network failure would be.
        public var failure: (any Error)?
        /// Thrown after the lines, as a connection that drops mid-stream would be.
        public var failureAfterLines: (any Error)?

        /// Creates a reply.
        public init(
            status: Int = 200, lines: [String] = [], delay: Duration? = nil, failure: (any Error)? = nil,
            failureAfterLines: (any Error)? = nil
        ) {
            self.status = status
            self.lines = lines
            self.delay = delay
            self.failure = failure
            self.failureAfterLines = failureAfterLines
        }
    }

    /// Chooses the reply for a request.
    ///
    /// The second argument is the request's position, from 0.
    public typealias Responder = @Sendable (URLRequest, Int) -> Reply

    private struct State {
        var requests: [URLRequest] = []
        var cancelled = 0
    }

    private let state = Mutex(State())
    private let responder: Responder

    /// Creates a client that answers every request with `responder`.
    public init(_ responder: @escaping Responder) {
        self.responder = responder
    }

    /// Creates a client that answers each request with the next reply, and the last one after that.
    public convenience init(replies: [Reply]) {
        self.init { _, index in replies.isEmpty ? Reply() : replies[min(index, replies.count - 1)] }
    }

    /// Every request received, in order.
    public var requests: [URLRequest] { state.withLock { $0.requests } }

    /// How many streams were cancelled by the consumer before they ended.
    public var cancelledStreams: Int { state.withLock { $0.cancelled } }

    /// A runaway retry loop in the code under test ends as a failed request, not as a hung test.
    private static let requestLimit = 25

    private func reply(for request: URLRequest) -> Reply {
        let index = state.withLock { state -> Int in
            state.requests.append(request)
            return state.requests.count - 1
        }
        if index >= Self.requestLimit { return Reply(failure: URLError(.cannotConnectToHost)) }
        return responder(request, index)
    }

    private func response(_ request: URLRequest, status: Int) -> HTTPURLResponse {
        HTTPURLResponse(
            url: request.url ?? URL(fileURLWithPath: "/"), statusCode: status, httpVersion: nil, headerFields: nil)
            ?? HTTPURLResponse()
    }

    public func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        let reply = reply(for: request)
        if let failure = reply.failure { throw failure }
        return (Data(reply.lines.joined(separator: "\n").utf8), response(request, status: reply.status))
    }

    public func lines(
        for request: URLRequest
    ) async throws -> (HTTPURLResponse, AsyncThrowingStream<String, any Error>) {
        let reply = reply(for: request)
        if let failure = reply.failure { throw failure }
        let head = response(request, status: reply.status)
        let stream = AsyncThrowingStream<String, any Error> { continuation in
            let finished = Mutex(false)
            let task = Task {
                do {
                    for line in reply.lines {
                        if let delay = reply.delay { try await Task.sleep(for: delay) }
                        try Task.checkCancellation()
                        continuation.yield(line)
                    }
                    if let failure = reply.failureAfterLines { throw failure }
                    finished.withLock { $0 = true }
                    continuation.finish()
                } catch {
                    finished.withLock { $0 = true }
                    continuation.finish(throwing: error)
                }
            }
            continuation.onTermination = { _ in
                if !finished.withLock({ $0 }) { self.state.withLock { $0.cancelled += 1 } }
                task.cancel()
            }
        }
        return (head, stream)
    }
}
