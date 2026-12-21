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
    /// The web pages the turn cited, in the order first cited.
    private var citations: [WebCitation] = []
    /// The notes and files the turn cited, in the order first cited.
    private var noteCitations: [NoteCitation] = []
    /// The ids the turn's result cards open, so their Open buttons work when the conversation is loaded again.
    private var cardIDs: Set<String> = []
    /// All the answer text of the turn, across its messages: what decides which notes it cited.
    private var turnText = ""
    /// The last answer of the turn that has text: the one that shows the action row, and keeps the sources.
    private var lastTextMessage: UUID?
    /// The message holding the stop this turn continues, if it is a stopped turn being answered.
    private let resumedStop: UUID?

    /// How many text events pass between saves of the streaming message.
    private static let saveEvery = 8

    init(store: ConversationStore, conversationID: UUID, resumedStop: UUID? = nil, restoredNotes: [NoteCitation] = []) {
        self.store = store
        self.conversationID = conversationID
        self.resumedStop = resumedStop
        // The notes the stopped turn issued: its tool results are history now, and the model may link to their ids.
        self.noteCitations = restoredNotes
    }

    mutating func record(_ event: TurnEvent) async throws {
        switch event {
        case .text(let fragment): try await append(fragment)
        case .toolStarted: try await close(as: .complete)
        case .toolFinished(let run):
            for attachment in run.attachments { cardIDs.formUnion(NoteCitation.ids(in: attachment.payload)) }
            try await save(run)
        case .conversationStaysOnDevice: try await store.markStaysOnDevice(conversationID)
        case .policyChanged(let policy): try await change(to: policy)
        case .finished(let outcome): try await finish(outcome)
        case .providerChanged, .answeringModel, .citation, .noteCitation: remember(event)
        case .toolStatus, .toolStatusEnded, .attachmentsTruncated, .confirmationNeeded, .searchedByWordsOnly: break
        }
    }

    /// Takes in what an event says about the turn, which is saved with the message that closes it.
    private mutating func remember(_ event: TurnEvent) {
        switch event {
        case .providerChanged(let id): providerID = id.rawValue
        case .answeringModel(let choice): model = choice
        case .citation(let citation): cite(citation)
        case .noteCitation(let citation): if !noteCitations.contains(citation) { noteCitations.append(citation) }
        default: break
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
        try await closeLast(as: Self.status(for: outcome))
        // A stopped turn that has been answered keeps its warning as a note.
        if let resumedStop, outcome.isAnswered { try await store.retireStop(on: resumedStop) }
    }

    /// Takes the turn's new policy.
    ///
    /// An answer being written when untrusted content arrived, such as a web
    /// search after its first words, is marked untrusted too.
    private mutating func change(to newPolicy: EffectivePolicy) async throws {
        let becameUntrusted = policy.trust != .untrusted && newPolicy.trust == .untrusted
        policy = newPolicy
        if becameUntrusted, let openMessage {
            try await store.update(openMessage, with: MessageUpdate(containsUntrusted: true))
        }
    }

    /// Keeps a cited page, once.
    private mutating func cite(_ citation: WebCitation) {
        guard !citations.contains(where: { $0.pageKey == citation.pageKey }) else { return }
        citations.append(citation)
    }

    /// The sources to save with the open message as the turn's last write, or `nil` when it has no text or
    /// the turn cited nothing.
    private var sourcesForOpenMessage: SavedTurnSources? {
        openMessage != nil && !text.isEmpty && hasSources ? SavedTurnSources(web: citations, notes: citedNotes) : nil
    }

    /// The notes and files the answer links to and the ones its cards open; the rest of what the tools returned isn't
    /// a source of it.
    private var citedNotes: [NoteCitation] {
        NoteCitation.kept(noteCitations, answer: turnText, cardIDs: cardIDs)
    }

    private var hasSources: Bool { !citations.isEmpty || !citedNotes.isEmpty }

    /// What a turn cited, as it is written with a message.
    struct SavedTurnSources {
        let web: [WebCitation]
        let notes: [NoteCitation]
    }

    /// Closes the turn's last message, with the turn's sources in the same write.
    ///
    /// Nothing reads a finished answer without its sources. When the open message has no text, they go on the
    /// last one that had.
    private mutating func closeLast(as status: MessageStatus) async throws {
        let sources = sourcesForOpenMessage
        try await close(as: status, sources: sources)
        if sources == nil { try await saveSources() }
    }

    /// Saves the turn's sources on its last answer that has text.
    ///
    /// Without one, they are dropped.
    private func saveSources() async throws {
        guard hasSources, let lastTextMessage else { return }
        try await store.update(lastTextMessage, with: MessageUpdate(sources: citations, noteSources: citedNotes))
    }

    /// A turn that stops again replaces its warning, so there is one for the turn.
    ///
    /// It goes on the last message the turn wrote, or stays where it was when the turn wrote nothing new.
    private mutating func save(_ stop: ProviderStop) async throws {
        let saved = stop.carrying(noteCitations).stored()
        if let openMessage {
            if let resumedStop { try await store.update(resumedStop, with: MessageUpdate(clearStop: true)) }
            let sources = sourcesForOpenMessage
            try await store.update(
                openMessage,
                with: MessageUpdate(
                    content: text, status: .stopped, stop: saved, sources: sources?.web, noteSources: sources?.notes))
            if !text.isEmpty { lastTextMessage = openMessage }
            self.openMessage = nil
            text = ""
            unsavedEvents = 0
            if sources == nil { try await saveSources() }
        } else if let resumedStop {
            try await saveSources()
            try await store.update(resumedStop, with: MessageUpdate(stop: saved))
        } else {
            _ = try await store.append(
                NewMessage(
                    role: .assistant, content: "", status: .stopped, providerID: stop.providerID?.rawValue,
                    cloudAllowed: policy.cloudAllowed, restrictedBy: policy.restrictedBy,
                    containsUntrusted: policy.trust == .untrusted, stop: saved, modelID: model?.modelID,
                    modelDisplayName: model?.displayName),
                to: conversationID)
            try await saveSources()
        }
    }

    /// The turn ended early because the caller went away.
    mutating func stop() async throws {
        try await closeLast(as: .stopped)
    }

    /// The turn failed.
    ///
    /// The partial answer, if any, is kept and marked failed.
    mutating func fail(_ error: any Error) async throws {
        if openMessage != nil {
            try await closeLast(as: .failed)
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
        turnText += fragment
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

    private mutating func close(as status: MessageStatus, sources: SavedTurnSources? = nil) async throws {
        guard let openMessage else { return }
        try await store.update(
            openMessage,
            with: MessageUpdate(content: text, status: status, sources: sources?.web, noteSources: sources?.notes))
        if !text.isEmpty { lastTextMessage = openMessage }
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
