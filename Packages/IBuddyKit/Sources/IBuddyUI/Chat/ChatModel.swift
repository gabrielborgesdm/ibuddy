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
    public private(set) var items: [ChatItem] {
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
    public private(set) var staysOnDevice: Bool
    /// What a tool is doing right now, or `nil`.
    public private(set) var toolActivity: ToolActivity?
    /// The attachments of the draft, or `nil` for a conversation without them.
    public let attachments: ComposerAttachmentsModel?
    /// What each assistant answer's action row needs, by the answer's id.
    public private(set) var answers: [UUID: AnswerContext] = [:]
    /// The sources the Sources sheet lists, or `nil` while it is closed.
    private(set) var shownSources: [SourceItem]?

    private let conversationID: UUID
    private let runner: any TurnRunner
    private let surface: Surface
    private let chatGPT: ChatGPTSettingsModel?
    private let clipboard: any ClipboardWriting
    private let announce: @MainActor (String) -> Void
    private var currentModel: ModelChoice?
    private var turn: Task<Void, Never>?
    /// Where the streaming turn starts, when the turns before it are already worked out in `answers`.
    private var rebuiltTurnStart: Int?
    /// The card whose turn is being answered now.
    private var answeringStop: UUID?
    /// The card that signed in and is waiting for the welcome sheet's Continue.
    private var awaitingWelcomeFor: UUID?
    /// Pages cited before the turn's first answer text, kept until there is an answer to hold them.
    private var pendingCitations: [WebCitation] = []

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

    private func begin(_ stream: AsyncThrowingStream<TurnEvent, any Error>) {
        let id = UUID()
        turnID = id
        isStreaming = true
        canRetry = false
        toolActivity = nil
        currentModel = nil
        pendingCitations = []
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
        case .citation(let citation): Self.cite(citation, in: &items, pending: &pendingCitations)
        case .toolFinished(let run): showOutput(of: run)
        case .finished(let outcome):
            toolActivity = nil
            finish(outcome)
        case .conversationStaysOnDevice: staysOnDevice = true
        case .answeringModel(let choice): currentModel = choice
        case .attachmentsTruncated(let notice): items.append(ChatItem(content: .truncation(notice)))
        case .providerChanged, .policyChanged: break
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
        items.append(ChatItem(content: .attachments(run.attachments, actions: run.actions)))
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
            pendingCitations = []
            items.append(answer)
        }
    }

    /// Opens the Sources sheet for the turn of the answer `id`.
    public func showSources(for id: UUID) {
        guard let sources = answers[id]?.sources, !sources.isEmpty else { return }
        shownSources = sources
    }

    /// Closes the Sources sheet.
    public func dismissSources() {
        shownSources = nil
    }

    private func end(_ id: UUID) {
        guard turnID == id else { return }
        closeOpenAnswer(as: .complete)
        turnID = nil
        isStreaming = false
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

// MARK: Stopped turns

extension ChatModel {
    /// What the offered provider is called on its button, and whether it is on-device.
    private func stopCard(_ id: UUID) -> ChatItem.StopCard? {
        guard let item = items.first(where: { $0.id == id }), case .stop(let card) = item.content, card.isLive else {
            return nil
        }
        return card
    }

    private func update(_ id: UUID, _ change: (inout ChatItem.StopCard) -> Void) {
        guard let index = items.firstIndex(where: { $0.id == id }), case .stop(var card) = items[index].content else {
            return
        }
        change(&card)
        items[index].content = .stop(card)
    }

    private func retireStops() {
        for item in items { update(item.id) { $0.isLive = false } }
    }

    /// Answers the stopped turn with the provider the card offered.
    public func answerWithOffer(_ id: UUID) {
        guard let card = stopCard(id), let offer = card.stop.offer else { return }
        resume(id, with: offer.id, card: card)
    }

    /// Asks the provider that stopped the turn to answer it again.
    ///
    /// When no provider could serve, the message is routed again, so whichever provider was fixed answers it.
    public func retryStop(_ id: UUID) {
        guard let card = stopCard(id) else { return }
        resume(id, with: card.stop.noProviderCanServe ? nil : card.stop.providerID, card: card)
    }

    private func resume(_ id: UUID, with provider: ProviderID?, card: ChatItem.StopCard) {
        guard !isStreaming else { return }
        if card.stop.reason == .dataMustStayOnDevice, let provider, card.stop.offer?.id == provider,
            card.stop.offer?.isOnDevice == true
        {
            staysOnDevice = true
        }
        answeringStop = id
        begin(runner.resume(conversationID, surface: surface, deadline: nil, confirmations: nil, provider: provider))
    }

    /// Opens ChatGPT's usage settings from a card, and adds Retry to it.
    public func manageUsage(_ id: UUID) {
        guard stopCard(id) != nil else { return }
        update(id) { $0.openedManageUsage = true }
        Task { await chatGPT?.manageUsage() }
    }

    /// Signs in from a card.
    ///
    /// When it works, and the welcome sheet has been dealt with, ChatGPT answers the turn.
    public func signIn(_ id: UUID, using present: @escaping @MainActor @Sendable (URL) async -> Void) async {
        guard stopCard(id) != nil, let chatGPT, await chatGPT.signIn(using: present) else { return }
        if chatGPT.showsWelcome {
            awaitingWelcomeFor = id
        } else {
            answerWithChatGPT(id)
        }
    }

    /// Whether the welcome sheet should show over the conversation: the user signed in from a card and hasn't
    /// seen it yet.
    public var showsWelcome: Bool { awaitingWelcomeFor != nil && (chatGPT?.showsWelcome ?? false) }

    /// The user tapped Continue on the welcome sheet.
    public func continueFromWelcome() async {
        await chatGPT?.continueFromWelcome()
        guard let id = awaitingWelcomeFor else { return }
        awaitingWelcomeFor = nil
        answerWithChatGPT(id)
    }

    /// Opens the usage page from the welcome sheet.
    public func manageUsageFromWelcome() {
        Task { await chatGPT?.manageUsage() }
    }

    /// The welcome sheet was closed without Continue: the card stays as it was.
    public func dismissWelcome() {
        awaitingWelcomeFor = nil
        chatGPT?.showsWelcome = false
    }

    private func answerWithChatGPT(_ id: UUID) {
        guard let card = stopCard(id) else { return }
        resume(id, with: .chatGPT, card: card)
    }

    private func removeError() {
        if let last = items.last, case .error = last.content { items.removeLast() }
    }
}
