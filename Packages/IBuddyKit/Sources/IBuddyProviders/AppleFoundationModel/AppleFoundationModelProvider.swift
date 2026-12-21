public import Foundation
public import IBuddyCore
internal import Synchronization

/// The provider backed by Apple's on-device system language model.
///
/// Tool calls follow design D3: the model's call is handed out as a `.toolCall` event and stays suspended
/// until the next request for the same turn brings the result.
public final class AppleFoundationModelProvider: LLMProvider {
    public let id: ProviderID = .appleOnDevice
    public let displayName = "Apple Intelligence (on-device)"
    private let baseCapabilities: ProviderCapabilities

    /// What the provider can do now.
    ///
    /// It reads images only when the system model reports that it can, which depends on the OS and the device.
    /// Its context is the larger of the size given at creation and the size the system model reports, so it is
    /// never less than 4,096 tokens.
    public var capabilities: ProviderCapabilities {
        var result = baseCapabilities
        result.supportsVision = factory.supportsVision
        result.contextWindowTokens = max(baseCapabilities.contextWindowTokens, factory.contextSize)
        return result
    }

    private let factory: any OnDeviceSessionFactory
    private let availabilitySource: any OnDeviceAvailabilitySource
    private let bridges = Mutex<[UUID: TurnBridge]>([:])

    /// Creates the provider.
    public init(
        factory: any OnDeviceSessionFactory, availabilitySource: any OnDeviceAvailabilitySource,
        contextWindowTokens: Int = OnDeviceContext.floorTokens, maxTools: Int = 6
    ) {
        self.factory = factory
        self.availabilitySource = availabilitySource
        self.baseCapabilities = ProviderCapabilities(
            isOnDevice: true, contextWindowTokens: contextWindowTokens, maxTools: maxTools, tokensPerImage: 600,
            supportsForcedToolCalls: true, supportsToolGroups: true,
            toolGroupOverheadCharacters: OnDeviceToolRules.groupOverheadCharacters,
            openerOverheadCharacters: OnDeviceToolRules.openerOverheadCharacters)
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
            // Only the results after the model's last message answer the calls it is waiting for. Older ones
            // belong to earlier tool calls, possibly in earlier turns.
            let fresh = request.messages.reversed().prefix { $0.toolResult != nil }.reversed()
            for message in fresh {
                guard let result = message.toolResult, await existing.isAwaiting(result.callID) else { continue }
                let images = factory.supportsVision ? result.images.map(\.image) : []
                await existing.deliver(result.content, for: result.callID, images: images)
            }
            return existing
        }
        let bridge = TurnBridge()
        bridges.withLock { $0[request.turnID] = bridge }
        let rendered = Self.transcript(for: request.messages, readsImages: factory.supportsVision)
        let handler: OnDeviceToolHandler = { name, arguments in
            try await bridge.handle(name: name, arguments: arguments)
        }
        var setup = OnDeviceToolSetup.normalizing(
            tools: request.tools, groups: request.toolGroups, toolUse: request.toolUse,
            maxOpenTools: baseCapabilities.maxTools)
        setup.openGroupIDs = Self.groupsStartingOpen(setup.groups, in: request.messages)
        let session = factory.makeSession(transcript: rendered.transcript, setup: setup, toolHandler: handler)
        await bridge.start(session: session, prompt: rendered.prompt, images: rendered.images)
        return bridge
    }

    /// The groups with a tool call after the user's latest message: a resumed turn, a turn that moved here after
    /// a tool call, and the retry after a context error.
    ///
    /// It reads the request's messages, not the session's history, because a session rebuilt from saved messages
    /// that end in a tool result gets a made-up prompt, and the calls before it would look like an earlier
    /// turn's. Groups used in earlier turns start closed.
    static func groupsStartingOpen(_ groups: [ToolGroup], in messages: [ChatMessage]) -> Set<String> {
        guard !groups.isEmpty else { return [] }
        let afterUser = messages.reversed().prefix { $0.role != .user }
        let called = Set(afterUser.flatMap(\.toolCalls).map(\.name))
        return Set(groups.filter { group in group.toolNames.contains(where: called.contains) }.map(\.id))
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

    /// Splits a conversation into what the session starts from and what it is asked now.
    ///
    /// System messages become the instructions. Every other message stays a separate entry with its own role,
    /// so the model can tell its own earlier answers from what the user said, and tool output is never part of
    /// the instructions. When the conversation ends with a user message, that message is the prompt.
    ///
    /// A user message with `parts` is its text parts joined, and its images when `readsImages` is `true`.
    static func transcript(
        for messages: [ChatMessage], readsImages: Bool = false
    ) -> RenderedConversation {
        var history = messages
        var prompt = "Continue, using the conversation above."
        var promptImages: [ImageInput] = []
        if let last = history.last, last.role == .user {
            let content = userContent(last, readsImages: readsImages)
            prompt = content.text
            promptImages = content.images
            history.removeLast()
        }
        var instructions: [String] = []
        var entries: [OnDeviceTranscript.Entry] = []
        for message in history {
            switch message.role {
            case .system:
                if !message.content.isEmpty { instructions.append(message.content) }
            case .user:
                let content = userContent(message, readsImages: readsImages)
                entries.append(
                    content.images.isEmpty ? .prompt(content.text) : .imagePrompt(content.text, content.images))
            case .assistant:
                // A message that only made tool calls has no text, and still counts.
                if !message.content.isEmpty { entries.append(.response(message.content)) }
                if !message.toolCalls.isEmpty { entries.append(.toolCalls(message.toolCalls)) }
            case .tool:
                if let result = message.toolResult {
                    // A rebuilt session can't show the model the images, so it gets their notes.
                    entries.append(
                        .toolOutput(callID: result.callID, name: result.name, content: result.withoutImages().content))
                }
            }
        }
        return RenderedConversation(
            transcript: OnDeviceTranscript(instructions: instructions.joined(separator: "\n\n"), entries: entries),
            prompt: prompt, images: promptImages)
    }

    /// A conversation as the on-device session takes it: the history, the message to answer and its images.
    struct RenderedConversation {
        let transcript: OnDeviceTranscript
        let prompt: String
        let images: [ImageInput]
    }

    /// The text and images of a user message: its parts when it has them, else its content.
    private static func userContent(_ message: ChatMessage, readsImages: Bool) -> (text: String, images: [ImageInput]) {
        guard !message.parts.isEmpty else { return (message.content, []) }
        var texts: [String] = []
        var images: [ImageInput] = []
        for part in message.parts {
            switch part {
            case .text(let text): texts.append(text)
            case .image(let image): if readsImages { images.append(image) }
            }
        }
        return (texts.joined(separator: "\n\n"), images)
    }
}
