import Foundation
import IBuddyCore

/// A small provider used to check the contract itself: correct by default, and breakable in one way at a time.
struct ReferenceProvider: LLMProvider {
    enum Flaw: Sendable {
        case none
        case noFinishedEvent
        case twoFinishedEvents
        case textAfterFinished
        case answersWithTextInsteadOfCallingTheTool
        case toolArgumentsViolateSchema
        case noAnswerAfterToolResult
        case zeroContextWindow
        case acceptsOversizedRequests
        case failsOversizedRequestsWithAnUntypedError
        case failsOversizedRequestsWithTheWrongCase
        case citesWithoutDeclaringWebSearch
    }

    let flaw: Flaw
    let id: ProviderID = "test.reference"
    let displayName = "Reference"
    var capabilities: ProviderCapabilities {
        ProviderCapabilities(
            isOnDevice: true, contextWindowTokens: flaw == .zeroContextWindow ? 0 : 1_000, maxTools: 4)
    }

    init(_ flaw: Flaw = .none) { self.flaw = flaw }

    func availability() async -> ProviderAvailability { .available }

    func stream(_ request: ChatRequest) -> AsyncThrowingStream<ChatEvent, any Error> {
        AsyncThrowingStream { continuation in
            let producer = Task {
                do {
                    try await produce(request, into: continuation)
                    continuation.finish()
                } catch {
                    continuation.finish(throwing: error)
                }
            }
            continuation.onTermination = { _ in producer.cancel() }
        }
    }

    private typealias Continuation = AsyncThrowingStream<ChatEvent, any Error>.Continuation

    private func produce(_ request: ChatRequest, into continuation: Continuation) async throws {
        try rejectIfOversized(request)
        try await respond(to: request, into: continuation)
        if flaw == .citesWithoutDeclaringWebSearch, let page = URL(string: "https://example.com/page"),
            let citation = WebCitation(url: page, title: "A page")
        {
            continuation.yield(.citation(citation))
        }
        switch flaw {
        case .noFinishedEvent: break
        case .twoFinishedEvents:
            continuation.yield(.finished(nil))
            continuation.yield(.finished(nil))
        case .textAfterFinished:
            continuation.yield(.finished(nil))
            continuation.yield(.text("late"))
        default: continuation.yield(.finished(Usage(inputTokens: 1, outputTokens: 1)))
        }
    }

    private func rejectIfOversized(_ request: ChatRequest) throws {
        let characters = request.messages.reduce(0) { $0 + $1.content.count }
        guard characters > 1_000 * 3, flaw != .acceptsOversizedRequests else { return }
        switch flaw {
        case .failsOversizedRequestsWithAnUntypedError: throw URLError(.badServerResponse)
        case .failsOversizedRequestsWithTheWrongCase: throw ProviderError.unknown
        default: throw ProviderError.contextTooLong
        }
    }

    private func respond(to request: ChatRequest, into continuation: Continuation) async throws {
        let last = request.messages.last
        if last?.role == .tool {
            if flaw != .noAnswerAfterToolResult { continuation.yield(.text("It is 21 degrees.")) }
        } else if last?.content.contains("weather") == true, !request.tools.isEmpty,
            flaw != .answersWithTextInsteadOfCallingTheTool
        {
            let city = flaw == .toolArgumentsViolateSchema ? "town" : "city"
            let arguments = JSONValue.object([city: .string("Lisbon")])
            continuation.yield(.toolCall(ToolCall(id: "call-1", name: "get_weather", arguments: arguments)))
        } else if last?.content.contains("story") == true {
            for index in 0..<200 {
                try Task.checkCancellation()
                continuation.yield(.text("line \(index) "))
                try await Task.sleep(for: .milliseconds(20))
            }
        } else {
            continuation.yield(.text("Hello"))
            continuation.yield(.text(" there."))
        }
    }
}
