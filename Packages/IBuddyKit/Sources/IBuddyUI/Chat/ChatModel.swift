public import Foundation
public import IBuddyAgent
internal import IBuddyCore
internal import IBuddyDesignSystem
public import IBuddyPluginSDK
internal import IBuddyServices
public import Observation
internal import SwiftUI

/// The state of one conversation on screen.
///
/// It sends messages through a `TurnRunner` and turns the events that come back into items. The runner saves
/// everything, so the model never writes to a store.
@Observable @MainActor
public final class ChatModel {
    /// What the user is typing.
    public var draft = ""
    /// What is in the conversation, oldest first.
    public internal(set) var items: [ChatItem] {
        didSet { rebuildAnswers() }
    }
    /// Whether an answer is coming in.
    ///
    /// The composer shows a stop control.
    public private(set) var isStreaming = false {
        didSet { if isStreaming != oldValue { rebuildAnswers() } }
    }
    /// Whether the last turn failed and can be tried again.
    public private(set) var canRetry = false
    /// Whether the conversation has data that can't leave the device, so it stays on-device.
    public internal(set) var staysOnDevice: Bool
    /// What a tool is doing right now, or `nil`.
    public private(set) var toolActivity: ToolActivity?
    /// The attachments of the draft, or `nil` for a conversation without them.
    public let attachments: ComposerAttachmentsModel?
    /// What each assistant answer's action row needs, by the answer's id.
    public private(set) var answers: [UUID: AnswerContext] = [:]
    /// The sources the Sources sheet lists, or `nil` while it is closed.
    var shownSources: [SourceItem]?

    let conversationID: UUID
    let runner: any TurnRunner
    let surface: Surface
    let chatGPT: ChatGPTSettingsModel?
    private let clipboard: any ClipboardWriting
    private let announce: @MainActor (String) -> Void
    private var currentModel: ModelChoice?
    private var turn: Task<Void, Never>?
    /// Where the streaming turn starts, when the turns before it are already worked out in `answers`.
    private var rebuiltTurnStart: Int?
    /// The card whose turn is being answered now.
    var answeringStop: UUID?
    /// The card that signed in and is waiting for the welcome sheet's Continue.
    var awaitingWelcomeFor: UUID?
    /// Pages cited before the turn's first answer text, kept until there is an answer to hold them.
    private var pendingCitations: [WebCitation] = []
    /// Notes and files cited before the turn's first answer text.
    var pendingNoteCitations: [NoteCitation] = []
    /// The answer whose Sources the sheet shows, so a note opened from the sheet is looked up in that answer's turn.
    ///
    /// It stays set while the sheet slides away.
    var shownSourcesAnswer: UUID?
    /// The note or file the user opened from an answer, or `nil`.
    public internal(set) var openedSource: NoteCitation?
    /// Why a search of the user's notes matched words only, until the answer that follows it exists and takes it.
    ///
    /// It is kept in memory with the answer's item and isn't saved with the conversation.
    private var pendingWordsOnly: WordsOnlyReason?

    /// Creates a model for a conversation.
    ///
    /// - Parameters:
    ///   - conversationID: The conversation to send messages to.
    ///   - runner: What answers the messages.
    ///   - surface: Where the messages come from.
    ///   - history: What the conversation already holds.
    ///   - staysOnDevice: Whether the conversation was marked to stay on the device.
    ///   - chatGPT: Signing in to ChatGPT, for the Sign in button of a warning.
    ///   - attachments: The attachments of the draft.
    ///   - clipboard: Where Copy writes.
    ///   - announce: Says something to VoiceOver. By default it posts an accessibility announcement.
    public init(
        conversationID: UUID, runner: any TurnRunner, surface: Surface = .app, history: [ChatItem] = [],
        staysOnDevice: Bool = false, chatGPT: ChatGPTSettingsModel? = nil,
        attachments: ComposerAttachmentsModel? = nil, clipboard: any ClipboardWriting = SystemClipboard(),
        announce: (@MainActor (String) -> Void)? = nil
    ) {
        self.conversationID = conversationID
        self.runner = runner
        self.surface = surface
        self.chatGPT = chatGPT
        self.staysOnDevice = staysOnDevice
        self.attachments = attachments
        self.clipboard = clipboard
        self.announce = announce ?? { AccessibilityNotification.Announcement($0).post() }
        self.items = history
        rebuildAnswers()
        // A conversation that stopped before its answer was finished, for example because a quick action
        // handed it off and the system ended it, can be carried on.
        canRetry = history.last.map { !$0.isFinishedAnswer && !$0.isStop } ?? false
    }

    /// Sends the draft.
    public func send() {
        let text = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        let hasAttachments = !(attachments?.drafts.isEmpty ?? true)
        guard !text.isEmpty || hasAttachments, !isStreaming else { return }
        // A draft with an attachment still being prepared, or one that couldn't be read, isn't sent.
        if let attachments, attachments.drafts.contains(where: { $0.attachment == nil }) { return }
        if attachments?.sendBlockedHint != nil { return }
        let sent = attachments?.takeForSending() ?? []
        draft = ""
        removeError()
        retireStops()
        items.append(ChatItem(content: .user(text, attachments: sent)))
        begin(runner.run(TurnInput(conversationID: conversationID, text: text, attachments: sent, surface: surface)))
    }

    /// Stops the answer that is streaming.
    ///
    /// What has arrived stays.
    public func stop() {
        guard isStreaming else { return }
        turnID = nil
        turn?.cancel()
        turn = nil
        // Whatever the turn was doing, such as searching the web, has ended with it.
        toolActivity = nil
        closeOpenAnswer(as: .stopped)
        isStreaming = false
    }

    /// Tries the failed turn again.
    ///
    /// The user's message was already saved, so the runner answers it again instead of taking it a second time.
    public func retry() {
        guard canRetry, !isStreaming else { return }
        removeError()
        begin(runner.resume(conversationID, surface: surface, deadline: nil))
    }

    // MARK: Running a turn

    private var turnID: UUID?

    /// Starts handling a turn's events.
    ///
    /// - Parameters:
    ///   - stream: The turn's events.
    ///   - resuming: Whether the turn continues a stopped one. The notes the stopped turn cited are kept, so the
    ///     links to them in the answer still open.
    func begin(_ stream: AsyncThrowingStream<TurnEvent, any Error>, resuming: Bool = false) {
        let id = UUID()
        turnID = id
        isStreaming = true
        canRetry = false
        toolActivity = nil
        currentModel = nil
        if !resuming {
            pendingCitations = []
            pendingNoteCitations = []
            pendingWordsOnly = nil
        }
        announce(String(localized: "chat.announce.thinking", bundle: .module))
        turn = Task { [weak self] in
            do {
                for try await event in stream {
                    guard let self, self.turnID == id else { return }
                    self.handle(event)
                }
                self?.end(id)
            } catch {
                self?.fail(error, turn: id)
            }
        }
    }

    private func handle(_ event: TurnEvent) {
        switch event {
        case .text(let fragment):
            toolActivity = nil
            append(fragment)
        case .toolStarted: closeOpenAnswer(as: .complete)
        case .toolStatus, .toolStatusEnded, .confirmationNeeded: showActivity(for: event)
        case .citation, .noteCitation, .searchedByWordsOnly: collect(event)
        case .toolFinished(let run): showOutput(of: run)
        case .finished(let outcome):
            toolActivity = nil
            finish(outcome)
        case .conversationStaysOnDevice, .answeringModel, .attachmentsTruncated: note(event)
        case .providerChanged, .policyChanged: break
        }
    }

    /// Keeps what a search cited, until there is an answer to hold it.
    private func collect(_ event: TurnEvent) {
        switch event {
        case .citation(let citation): Self.cite(citation, in: &items, pending: &pendingCitations)
        case .noteCitation(let citation): Self.cite(citation, in: &items, pending: &pendingNoteCitations)
        case .searchedByWordsOnly(let reason): if pendingWordsOnly == nil { pendingWordsOnly = reason }
        default: break
        }
    }

    /// Takes in what an event says about the conversation.
    private func note(_ event: TurnEvent) {
        switch event {
        case .conversationStaysOnDevice: staysOnDevice = true
        case .answeringModel(let choice): currentModel = choice
        case .attachmentsTruncated(let notice): items.append(ChatItem(content: .truncation(notice)))
        default: break
        }
    }

    /// What the turn is doing between its words: a tool's status, or waiting for a confirmation.
    private func showActivity(for event: TurnEvent) {
        switch event {
        case .toolStatus(let text):
            // Searches in a row repeat the same status: it is said once.
            if toolActivity != .running(text) { announce(text) }
            toolActivity = .running(text)
        case .confirmationNeeded:
            toolActivity = .confirming
            announce(String(localized: "chat.announce.confirming", bundle: .module))
        case .toolStatusEnded:
            toolActivity = nil
        default:
            break
        }
    }

    private func showOutput(of run: ToolRun) {
        toolActivity = nil
        guard !run.attachments.isEmpty || !run.actions.isEmpty else { return }
        var item = ChatItem(content: .attachments(run.attachments, actions: run.actions), model: currentModel)
        item.pluginID = run.toolID?.pluginID
        items.append(item)
    }

    private func finish(_ outcome: TurnOutcome) {
        switch outcome {
        case .cancelled: closeOpenAnswer(as: .stopped)
        case .providerStopped(let stop, _):
            closeOpenAnswer(as: .complete)
            // A turn that stops again replaces its card, so there is one for the turn.
            if let answering = answeringStop { items.removeAll { $0.id == answering } }
            let card = ChatItem(content: .stop(ChatItem.StopCard(stop: stop)))
            items.append(card)
            answeringStop = nil
            announce(stop.message)
        case .completed, .stepLimitReached, .needsHandoff:
            closeOpenAnswer(as: .complete)
            // The turn was answered: its card stays as a note.
            if let answering = answeringStop { update(answering) { $0.isLive = false } }
            answeringStop = nil
            let count = items.last.flatMap { answers[$0.id] }?.sources.count ?? 0
            announce(
                count > 0
                    ? String(localized: "chat.announce.answeredWithSources \(count)", bundle: .module)
                    : String(localized: "chat.announce.answered", bundle: .module))
        }
    }

    private func append(_ fragment: String) {
        if let index = openAnswerIndex, case .assistant(let text) = items[index].content {
            items[index].content = .assistant(text + fragment)
        } else {
            var answer = ChatItem(content: .assistant(fragment), state: .streaming, model: currentModel)
            answer.sources = pendingCitations
            answer.noteSources = pendingNoteCitations
            answer.wordsOnlyReason = pendingWordsOnly
            pendingCitations = []
            pendingNoteCitations = []
            pendingWordsOnly = nil
            items.append(answer)
        }
    }

    private func end(_ id: UUID) {
        guard turnID == id else { return }
        closeOpenAnswer(as: .complete)
        settleNoteSources()
        turnID = nil
        isStreaming = false
    }

    /// Keeps the notes and files the saved conversation will have.
    ///
    /// Those are the ones the answer links to and those its cards open. What the turn's searches returned and the answer didn't use is dropped, so what the
    /// chat holds when the turn ends is what it holds after it is loaded again.
    ///
    /// Notes cited before an answer exists stay pending, for a turn that continues this one.
    private func settleNoteSources() {
        guard let user = items.lastIndex(where: { $0.isUser }) else { return }
        let range = user..<items.count
        let all = items[range].flatMap(\.noteSources)
        guard !all.isEmpty else { return }
        let text = items[range].compactMap(\.assistantText).joined(separator: "\n\n")
        var cards: Set<String> = []
        for item in items[range] {
            if case .attachments(let attachments, _) = item.content {
                for attachment in attachments { cards.formUnion(NoteCitation.ids(in: attachment.payload)) }
            }
        }
        let kept = Set(NoteCitation.kept(all, answer: text, cardIDs: cards).map(\.id))
        for index in range { items[index].noteSources.removeAll { !kept.contains($0.id) } }
    }

    private func fail(_ error: any Error, turn id: UUID) {
        guard turnID == id, !(error is CancellationError) else { return }
        closeOpenAnswer(as: .stopped)
        answeringStop = nil
        let message = userMessage(for: error)
        items.append(ChatItem(content: .error(message)))
        announce(message)
        turnID = nil
        isStreaming = false
        canRetry = true
    }

    private var openAnswerIndex: Int? {
        guard let index = items.indices.last, items[index].state == .streaming,
            case .assistant = items[index].content
        else { return nil }
        return index
    }

    private func closeOpenAnswer(as state: ChatItem.State) {
        if let index = openAnswerIndex { items[index].state = state }
    }

    // MARK: Answers

    /// Works out again, for each answer, whether its turn's action row goes under it, and what the row copies.
    private func rebuildAnswers() {
        let (result, start) = Self.answerContexts(
            of: items, isStreaming: isStreaming, previous: answers, previousTurnStart: rebuiltTurnStart)
        rebuiltTurnStart = start
        if result != answers { answers = result }
    }

    /// Whether the turn that ends the conversation is still running.
    public var isThinking: Bool {
        guard isStreaming else { return false }
        if let last = items.last, last.state == .streaming, last.assistantText != nil { return false }
        return toolActivity == nil
    }

    /// Puts a turn's answer on the clipboard as markdown and as plain text.
    public func copy(_ markdown: String) {
        clipboard.write(markdown: markdown, plain: Self.plainText(of: markdown))
    }

    /// Puts plain text on the clipboard, for code and a user's own message.
    public func copyPlain(_ text: String) {
        clipboard.write(markdown: text, plain: text)
    }
}
