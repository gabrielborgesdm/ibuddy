public import Foundation
public import IBuddyAgent
internal import IBuddyCore
public import IBuddyPluginSDK
public import Observation

/// The state of one conversation on screen.
///
/// It sends messages through a ``TurnRunner`` and turns the events that come back into items. The runner saves
/// everything, so the model never writes to a store.
@Observable @MainActor
public final class ChatModel {
    /// What the user is typing.
    public var draft = ""
    /// What is in the conversation, oldest first.
    public private(set) var items: [ChatItem]
    /// Whether an answer is coming in.
    ///
    /// The composer shows a stop control.
    public private(set) var isStreaming = false
    /// Whether the last turn failed and can be tried again.
    public private(set) var canRetry = false
    /// Whether the conversation has data that can't leave the device, so it stays on-device.
    public private(set) var staysOnDevice: Bool

    private let conversationID: UUID
    private let runner: any TurnRunner
    private let surface: Surface
    private let chatGPT: ChatGPTSettingsModel?
    private var turn: Task<Void, Never>?
    /// The card whose turn is being answered now.
    private var answeringStop: UUID?
    /// The card that signed in and is waiting for the welcome sheet's Continue.
    private var awaitingWelcomeFor: UUID?

    /// Creates a model for a conversation.
    ///
    /// - Parameters:
    ///   - conversationID: The conversation to send messages to.
    ///   - runner: What answers the messages.
    ///   - surface: Where the messages come from.
    ///   - history: What the conversation already holds.
    ///   - staysOnDevice: Whether the conversation was marked to stay on the device.
    ///   - chatGPT: Signing in to ChatGPT, for the Sign in button of a warning.
    public init(
        conversationID: UUID, runner: any TurnRunner, surface: Surface = .app, history: [ChatItem] = [],
        staysOnDevice: Bool = false, chatGPT: ChatGPTSettingsModel? = nil
    ) {
        self.conversationID = conversationID
        self.runner = runner
        self.surface = surface
        self.chatGPT = chatGPT
        self.staysOnDevice = staysOnDevice
        self.items = history
        // A conversation that stopped before its answer was finished, for example because a quick action
        // handed it off and the system ended it, can be carried on.
        canRetry = history.last.map { !$0.isFinishedAnswer && !$0.isStop } ?? false
    }

    /// Sends the draft.
    public func send() {
        let text = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, !isStreaming else { return }
        draft = ""
        removeError()
        retireStops()
        items.append(ChatItem(content: .user(text)))
        begin(runner.run(TurnInput(conversationID: conversationID, text: text, surface: surface)))
    }

    /// Stops the answer that is streaming.
    ///
    /// What has arrived stays.
    public func stop() {
        guard isStreaming else { return }
        turnID = nil
        turn?.cancel()
        turn = nil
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
        case .text(let fragment): append(fragment)
        case .toolStarted: closeOpenAnswer(as: .complete)
        case .toolFinished(let run):
            if !run.attachments.isEmpty || !run.actions.isEmpty {
                items.append(ChatItem(content: .attachments(run.attachments, actions: run.actions)))
            }
        case .finished(let outcome): finish(outcome)
        case .conversationStaysOnDevice: staysOnDevice = true
        case .confirmationNeeded, .providerChanged, .policyChanged: break
        }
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
        case .completed, .stepLimitReached, .needsHandoff:
            closeOpenAnswer(as: .complete)
            // The turn was answered: its card stays as a note.
            if let answering = answeringStop { update(answering) { $0.isLive = false } }
            answeringStop = nil
        }
    }

    private func append(_ fragment: String) {
        if let index = openAnswerIndex, case .assistant(let text) = items[index].content {
            items[index].content = .assistant(text + fragment)
        } else {
            items.append(ChatItem(content: .assistant(fragment), state: .streaming))
        }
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
        items.append(ChatItem(content: .error(userMessage(for: error))))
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

    // MARK: Stopped turns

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
