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
    private var model: ModelChoice?
    private var policy = EffectivePolicy.initial
    /// The message holding the stop this turn continues, if it is a stopped turn being answered.
    private let resumedStop: UUID?

    /// How many text events pass between saves of the streaming message.
    private static let saveEvery = 8

    init(store: ConversationStore, conversationID: UUID, resumedStop: UUID? = nil) {
        self.store = store
        self.conversationID = conversationID
        self.resumedStop = resumedStop
    }

    mutating func record(_ event: TurnEvent) async throws {
        switch event {
        case .text(let fragment): try await append(fragment)
        case .toolStarted: try await close(as: .complete)
        case .toolFinished(let run): try await save(run)
        case .providerChanged(let id): providerID = id.rawValue
        case .answeringModel(let choice): model = choice
        case .conversationStaysOnDevice: try await store.markStaysOnDevice(conversationID)
        case .policyChanged(let policy): self.policy = policy
        case .finished(let outcome): try await finish(outcome)
        case .toolStatus, .attachmentsTruncated, .confirmationNeeded: break
        }
    }

    /// Remembers which model is answering, so the answers it writes say so.
    mutating func setAnsweringModel(_ choice: ModelChoice) {
        model = choice
    }

    /// The turn is over: close the answer, and keep a stop with the message it ended on.
    private mutating func finish(_ outcome: TurnOutcome) async throws {
        if case .providerStopped(let stop, _) = outcome {
            try await save(stop)
            return
        }
        try await close(as: Self.status(for: outcome))
        // A stopped turn that has been answered keeps its warning as a note.
        if let resumedStop, outcome.isAnswered { try await store.retireStop(on: resumedStop) }
    }

    /// A turn that stops again replaces its warning, so there is one for the turn.
    ///
    /// It goes on the last message the turn wrote, or stays where it was when the turn wrote nothing new.
    private mutating func save(_ stop: ProviderStop) async throws {
        let saved = stop.stored()
        if let openMessage {
            if let resumedStop { try await store.update(resumedStop, with: MessageUpdate(clearStop: true)) }
            try await store.update(openMessage, with: MessageUpdate(content: text, status: .stopped, stop: saved))
            self.openMessage = nil
            text = ""
            unsavedEvents = 0
        } else if let resumedStop {
            try await store.update(resumedStop, with: MessageUpdate(stop: saved))
        } else {
            _ = try await store.append(
                NewMessage(
                    role: .assistant, content: "", status: .stopped, providerID: stop.providerID?.rawValue,
                    cloudAllowed: policy.cloudAllowed, restrictedBy: policy.restrictedBy,
                    containsUntrusted: policy.trust == .untrusted, stop: saved, modelID: model?.modelID,
                    modelDisplayName: model?.displayName),
                to: conversationID)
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
                    containsUntrusted: policy.trust == .untrusted, modelID: model?.modelID,
                    modelDisplayName: model?.displayName),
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
                    containsUntrusted: policy.trust == .untrusted, modelID: model?.modelID,
                    modelDisplayName: model?.displayName),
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
        case .providerStopped: .stopped
        }
    }

    private static func json(_ value: JSONValue) -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        return (try? encoder.encode(value)).flatMap { String(bytes: $0, encoding: .utf8) } ?? "{}"
    }
}

extension TurnOutcome {
    /// Whether the model answered, so a stop it was resuming is no longer waiting.
    fileprivate var isAnswered: Bool {
        switch self {
        case .completed, .stepLimitReached: true
        case .cancelled, .needsHandoff, .providerStopped: false
        }
    }
}
