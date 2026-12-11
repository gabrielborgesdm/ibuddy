internal import Foundation
internal import IBuddyCore
internal import IBuddyPluginSDK
internal import IBuddyServices

/// Saves what happens during a turn in its conversation, as it happens.
///
/// Text is saved in segments: an answer that is interrupted by a tool call is closed when the tool starts,
/// and a new message is opened for whatever the model says next. That keeps the saved order the same as
/// the order the model saw.
struct TurnRecorder {
    private let store: ConversationStore
    private let conversationID: UUID
    private var openMessage: UUID?
    private var text = ""
    private var unsavedEvents = 0
    private var providerID: String?
    private var policy = EffectivePolicy.initial

    /// How many text events pass between saves of the streaming message.
    private static let saveEvery = 8

    init(store: ConversationStore, conversationID: UUID) {
        self.store = store
        self.conversationID = conversationID
    }

    mutating func record(_ event: TurnEvent) async throws {
        switch event {
        case .text(let fragment): try await append(fragment)
        case .toolStarted: try await close(as: .complete)
        case .toolFinished(let run): try await save(run)
        case .providerChanged(let id): providerID = id.rawValue
        case .policyChanged(let policy): self.policy = policy
        case .confirmationNeeded: break
        case .finished(let outcome): try await close(as: Self.status(for: outcome))
        }
    }

    /// The turn ended early because the caller went away.
    mutating func stop() async throws {
        try await close(as: .stopped)
    }

    /// The turn failed.
    ///
    /// The partial answer, if any, is kept and marked failed.
    mutating func fail(_ error: any Error) async throws {
        if openMessage != nil {
            try await close(as: .failed)
        } else {
            _ = try await store.append(
                NewMessage(
                    role: .assistant, content: userMessage(for: error), status: .failed, providerID: providerID,
                    cloudAllowed: policy.cloudAllowed, restrictedBy: policy.restrictedBy,
                    containsUntrusted: policy.trust == .untrusted),
                to: conversationID)
        }
    }

    // MARK: Saving

    private mutating func append(_ fragment: String) async throws {
        text += fragment
        if let openMessage {
            unsavedEvents += 1
            if unsavedEvents >= Self.saveEvery {
                try await store.update(openMessage, with: MessageUpdate(content: text))
                unsavedEvents = 0
            }
        } else {
            let saved = try await store.append(
                NewMessage(
                    role: .assistant, content: text, status: .streaming, providerID: providerID,
                    cloudAllowed: policy.cloudAllowed, restrictedBy: policy.restrictedBy,
                    containsUntrusted: policy.trust == .untrusted),
                to: conversationID)
            openMessage = saved.id
            unsavedEvents = 0
        }
    }

    private mutating func close(as status: MessageStatus) async throws {
        guard let openMessage else { return }
        try await store.update(openMessage, with: MessageUpdate(content: text, status: status))
        self.openMessage = nil
        text = ""
        unsavedEvents = 0
    }

    private func save(_ run: ToolRun) async throws {
        _ = try await store.append(
            NewMessage(
                role: .tool, content: run.result.content, providerID: providerID, toolCallID: run.call.id,
                toolID: run.toolID?.rawValue, toolName: run.call.name, toolArguments: Self.json(run.call.arguments),
                toolIsError: run.result.isError, cloudAllowed: policy.cloudAllowed, restrictedBy: policy.restrictedBy,
                containsUntrusted: policy.trust == .untrusted, attachments: run.attachments),
            to: conversationID)
    }

    private static func status(for outcome: TurnOutcome) -> MessageStatus {
        switch outcome {
        case .completed, .stepLimitReached: .complete
        case .cancelled: .stopped
        case .needsHandoff: .needsHandoff
        }
    }

    private static func json(_ value: JSONValue) -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        return (try? encoder.encode(value)).flatMap { String(bytes: $0, encoding: .utf8) } ?? "{}"
    }
}
