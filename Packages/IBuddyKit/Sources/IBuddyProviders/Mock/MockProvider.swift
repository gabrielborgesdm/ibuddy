#if DEBUG
    public import Foundation
    public import IBuddyCore
    internal import Synchronization

    /// One scripted response of the mock provider: what it streams for one `stream` call.
    public struct MockResponse: Sendable {
        /// A step of the response.
        public enum Step: Sendable {
            /// A text fragment.
            case text(String)
            /// A tool call. A response may contain several.
            case toolCall(name: String, arguments: JSONValue)
            /// A pause before the next step, to simulate a slow model.
            case delay(Duration)
            /// The stream fails here, with no finished event.
            case fail(ProviderError)
            /// Holds the stream until the closure returns, so a test controls the timing without a real delay.
            case until(@Sendable () async -> Void)
            /// A web search starting or finishing, as a provider that searches reports it.
            case webSearch(WebSearchActivity)
            /// A web page the answer cites.
            case citation(WebCitation)
        }

        /// What the response does, in order.
        public var steps: [Step]
        /// The usage reported by the finished event.
        public var usage: Usage?

        /// Creates a response from steps.
        public init(steps: [Step], usage: Usage? = nil) {
            self.steps = steps
            self.usage = usage
        }

        /// A text answer, streamed as the given fragments.
        public static func text(_ fragments: String...) -> Self {
            Self(steps: fragments.map { .text($0) })
        }

        /// A request to call one tool.
        public static func toolCall(name: String, arguments: JSONValue) -> Self {
            Self(steps: [.toolCall(name: name, arguments: arguments)])
        }

        /// Several tool calls in one response.
        public static func toolCalls(_ calls: [(name: String, arguments: JSONValue)]) -> Self {
            Self(steps: calls.map { .toolCall(name: $0.name, arguments: $0.arguments) })
        }

        /// A long answer that arrives slowly, one fragment every `interval`.
        public static func slowText(fragments: Int, every interval: Duration) -> Self {
            Self(steps: (0..<fragments).flatMap { [.text("part \($0) "), .delay(interval)] })
        }

        /// A failure before any output.
        public static func failure(_ error: ProviderError) -> Self {
            Self(steps: [.fail(error)])
        }

        /// A web search for `query`, started and finished.
        public static func search(_ query: String?) -> Self {
            Self(steps: [.webSearch(.started), .webSearch(.finished(query: query))])
        }

        /// This response followed by the steps of `other`.
        public func followed(by other: Self) -> Self {
            Self(steps: steps + other.steps, usage: other.usage ?? usage)
        }
    }

    extension ProviderCapabilities {
        /// Capabilities for a mock provider.
        ///
        /// The defaults describe a roomy cloud-like model.
        public static func mock(
            isOnDevice: Bool = true, contextWindowTokens: Int = 8_192, maxTools: Int = 32,
            supportsToolCalling: Bool = true, supportsVision: Bool = false, tokensPerImage: Int = 1_000,
            supportsWebSearch: Bool = false, supportsForcedToolCalls: Bool = false, supportsToolGroups: Bool = false
        ) -> Self {
            Self(
                supportsToolCalling: supportsToolCalling, supportsVision: supportsVision,
                supportsWebSearch: supportsWebSearch, isOnDevice: isOnDevice,
                contextWindowTokens: contextWindowTokens, maxTools: maxTools, tokensPerImage: tokensPerImage,
                supportsForcedToolCalls: supportsForcedToolCalls, supportsToolGroups: supportsToolGroups)
        }
    }

    /// A provider that plays back scripted responses.
    ///
    /// For tests, previews, evals and the debug app.
    ///
    /// Each `stream` call plays the next queued ``MockResponse``, or a short default answer when the queue is
    /// empty. Like a real provider it refuses requests that don't fit its context window, reports when it is
    /// unavailable, and records what it was asked.
    public final class MockProvider: LLMProvider {
        public let id: ProviderID
        public let displayName: String
        public let capabilities: ProviderCapabilities

        private struct State {
            var availability: ProviderAvailability
            var responses: [MockResponse]
            var requests: [ChatRequest] = []
            var finishedTurns: [UUID] = []
            var callCounter = 0
        }

        private let state: Mutex<State>
        private let estimator = ConservativeTokenEstimator()

        /// Creates a mock provider.
        public init(
            id: ProviderID = "mock", displayName: String = "Mock", capabilities: ProviderCapabilities = .mock(),
            availability: ProviderAvailability = .available, responses: [MockResponse] = []
        ) {
            self.id = id
            self.displayName = displayName
            self.capabilities = capabilities
            self.state = Mutex(State(availability: availability, responses: responses))
        }

        /// Queues a response for a later `stream` call.
        public func enqueue(_ response: MockResponse) {
            state.withLock { $0.responses.append(response) }
        }

        /// Changes what ``availability()`` reports.
        public func setAvailability(_ availability: ProviderAvailability) {
            state.withLock { $0.availability = availability }
        }

        /// Every request received, in order.
        public var requests: [ChatRequest] { state.withLock { $0.requests } }

        /// The turns the agent has told the provider are over.
        public var finishedTurns: [UUID] { state.withLock { $0.finishedTurns } }

        public func availability() async -> ProviderAvailability { state.withLock { $0.availability } }

        public func finishTurn(_ turnID: UUID) async {
            state.withLock { $0.finishedTurns.append(turnID) }
        }

        public func stream(_ request: ChatRequest) -> AsyncThrowingStream<ChatEvent, any Error> {
            let prepared = prepare(request)
            return AsyncThrowingStream { continuation in
                let producer = Task {
                    do {
                        try await play(prepared, into: continuation)
                        continuation.finish()
                    } catch {
                        continuation.finish(throwing: error)
                    }
                }
                continuation.onTermination = { _ in producer.cancel() }
            }
        }

        // MARK: - Playback

        private enum Prepared {
            case play(MockResponse, estimatedTokens: Int)
            case refuse(ProviderError)
        }

        private func prepare(_ request: ChatRequest) -> Prepared {
            let tokens = estimatedTokens(of: request)
            return state.withLock { state in
                state.requests.append(request)
                if case .unavailable(let reason) = state.availability { return .refuse(.unavailable(reason)) }
                if capabilities.contextWindowTokens > 0, tokens > capabilities.contextWindowTokens {
                    return .refuse(.contextTooLong)
                }
                let response =
                    state.responses.isEmpty
                    ? MockResponse.text("This is a mock answer.") : state.responses.removeFirst()
                return .play(response, estimatedTokens: tokens)
            }
        }

        private func estimatedTokens(of request: ChatRequest) -> Int {
            let messages = request.messages.reduce(0) { total, message in
                total + estimator.estimateTokens(in: message.content)
                    + message.toolCalls.reduce(0) { $0 + estimator.estimateTokens(in: $1.name) }
            }
            let encoder = JSONEncoder()
            let tools = request.tools.reduce(0) { total, tool in
                let json = (try? encoder.encode(tool)).flatMap { String(bytes: $0, encoding: .utf8) } ?? ""
                return total + estimator.estimateTokens(in: json)
            }
            return messages + tools
        }

        private func play(
            _ prepared: Prepared, into continuation: AsyncThrowingStream<ChatEvent, any Error>.Continuation
        ) async throws {
            switch prepared {
            case .refuse(let error):
                throw error
            case .play(let response, let estimatedTokens):
                for step in response.steps {
                    try Task.checkCancellation()
                    switch step {
                    case .text(let text): continuation.yield(.text(text))
                    case .toolCall(let name, let arguments):
                        continuation.yield(.toolCall(ToolCall(id: nextCallID(), name: name, arguments: arguments)))
                    case .delay(let duration): try await Task.sleep(for: duration)
                    case .fail(let error): throw error
                    case .until(let released): await released()
                    case .webSearch(let activity): continuation.yield(.webSearch(activity))
                    case .citation(let citation): continuation.yield(.citation(citation))
                    }
                }
                continuation.yield(.finished(response.usage ?? Usage(inputTokens: estimatedTokens)))
            }
        }

        private func nextCallID() -> String {
            state.withLock { state in
                state.callCounter += 1
                return "call-\(state.callCounter)"
            }
        }
    }
#endif
