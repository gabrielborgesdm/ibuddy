public import Foundation
public import IBuddyCore
internal import Synchronization

/// The provider backed by Apple's on-device system language model.
///
/// Tool calls follow design D3: the model's call is handed out as a `.toolCall` event and stays suspended
/// until the next request for the same turn brings the result.
public final class AppleFoundationModelProvider: LLMProvider {
    public let id: ProviderID = "apple.foundation-model"
    public let displayName = "Apple Intelligence (on-device)"
    public let capabilities: ProviderCapabilities

    private let factory: any OnDeviceSessionFactory
    private let availabilitySource: any OnDeviceAvailabilitySource
    private let bridges = Mutex<[UUID: TurnBridge]>([:])

    /// Creates the provider.
    public init(
        factory: any OnDeviceSessionFactory, availabilitySource: any OnDeviceAvailabilitySource,
        contextWindowTokens: Int = 4_096, maxTools: Int = 6
    ) {
        self.factory = factory
        self.availabilitySource = availabilitySource
        self.capabilities = ProviderCapabilities(
            isOnDevice: true, contextWindowTokens: contextWindowTokens, maxTools: maxTools)
    }

    public func availability() async -> ProviderAvailability {
        switch await availabilitySource.current() {
        case .available: .available
        case .deviceNotEligible: .unavailable(.deviceNotEligible)
        case .appleIntelligenceNotEnabled: .unavailable(.turnedOffByUser)
        case .modelNotReady: .unavailable(.modelNotReady)
        }
    }

    public func stream(_ request: ChatRequest) -> AsyncThrowingStream<ChatEvent, any Error> {
        let turnID = request.turnID
        return AsyncThrowingStream { continuation in
            let task = Task {
                do {
                    if case .unavailable(let reason) = await self.availability() {
                        throw ProviderError.unavailable(reason)
                    }
                    let bridge = await self.bridge(for: request)
                    try await self.drain(bridge, turnID: turnID, into: continuation)
                    continuation.finish()
                } catch {
                    await self.drop(turnID)
                    continuation.finish(throwing: error)
                }
            }
            continuation.onTermination = { @Sendable termination in
                guard case .cancelled = termination else { return }
                task.cancel()
                Task { await self.drop(turnID) }
            }
        }
    }

    public func finishTurn(_ turnID: UUID) async {
        await drop(turnID)
    }

    /// How many turns still hold a session.
    ///
    /// For tests.
    func activeTurnCount() async -> Int { bridges.withLock { $0.count } }

    // MARK: Turn handling

    /// The bridge for this request: the turn's suspended one, with results delivered, or a new one.
    private func bridge(for request: ChatRequest) async -> TurnBridge {
        if let existing = bridges.withLock({ $0[request.turnID] }) {
            for message in request.messages {
                guard let result = message.toolResult, await existing.isAwaiting(result.callID) else { continue }
                await existing.deliver(result.content, for: result.callID)
            }
            return existing
        }
        let bridge = TurnBridge()
        bridges.withLock { $0[request.turnID] = bridge }
        let rendered = Self.render(request.messages)
        let handler: OnDeviceToolHandler = { name, arguments in
            try await bridge.handle(name: name, arguments: arguments)
        }
        let session = factory.makeSession(
            instructions: rendered.instructions, tools: request.tools, toolHandler: handler)
        await bridge.start(session: session, prompt: rendered.prompt)
        return bridge
    }

    /// Forwards the bridge's output until the model answers or asks for a tool.
    private func drain(
        _ bridge: TurnBridge, turnID: UUID, into continuation: AsyncThrowingStream<ChatEvent, any Error>.Continuation
    ) async throws {
        while true {
            try Task.checkCancellation()
            switch await bridge.next() {
            case .text(let fragment):
                continuation.yield(.text(fragment))
            case .toolCall(let call):
                continuation.yield(.toolCall(call))
                continuation.yield(.finished(nil))
                return
            case .done:
                await drop(turnID)
                continuation.yield(.finished(nil))
                return
            case .failed(let error):
                throw error
            }
        }
    }

    private func drop(_ turnID: UUID) async {
        guard let bridge = bridges.withLock({ $0.removeValue(forKey: turnID) }) else { return }
        await bridge.cancel()
    }

    // MARK: Rendering

    /// Splits a conversation into what the session is told up front and what it is asked now.
    ///
    /// The session is built from text, so earlier turns and tool results go into the instructions. When the
    /// conversation ends with a user message, that message is the prompt.
    static func render(_ messages: [ChatMessage]) -> (instructions: String, prompt: String) {
        var history = messages
        var prompt = "Continue, using the conversation above."
        if let last = history.last, last.role == .user {
            prompt = last.content
            history.removeLast()
        }
        let lines = history.map { message -> String in
            switch message.role {
            case .system: message.content
            case .user: "User: \(message.content)"
            case .assistant:
                (message.content.isEmpty
                    ? []
                    : ["Assistant: \(message.content)"]
                        + message.toolCalls.map { "Assistant called \($0.name)." }).joined(separator: "\n")
            case .tool:
                message.toolResult.map { "Result of \($0.name): \($0.content)" } ?? ""
            }
        }
        return (lines.filter { !$0.isEmpty }.joined(separator: "\n"), prompt)
    }
}
