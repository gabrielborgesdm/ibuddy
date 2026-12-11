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

    private let conversationID: UUID
    private let runner: any TurnRunner
    private let surface: Surface
    private var turn: Task<Void, Never>?

    /// Creates a model for a conversation.
    ///
    /// - Parameters:
    ///   - conversationID: The conversation to send messages to.
    ///   - runner: What answers the messages.
    ///   - surface: Where the messages come from.
    ///   - history: What the conversation already holds.
    public init(
        conversationID: UUID, runner: any TurnRunner, surface: Surface = .app, history: [ChatItem] = []
    ) {
        self.conversationID = conversationID
        self.runner = runner
        self.surface = surface
        self.items = history
        // A conversation that stopped before its answer was finished, for example because a quick action
        // handed it off and the system ended it, can be carried on.
        canRetry = history.last.map { !$0.isFinishedAnswer } ?? false
    }

    /// Sends the draft.
    public func send() {
        let text = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, !isStreaming else { return }
        draft = ""
        removeError()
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
        case .finished(let outcome):
            if case .cancelled = outcome { closeOpenAnswer(as: .stopped) } else { closeOpenAnswer(as: .complete) }
        case .confirmationNeeded, .providerChanged, .policyChanged: break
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

    private func removeError() {
        if let last = items.last, case .error = last.content { items.removeLast() }
    }
}
