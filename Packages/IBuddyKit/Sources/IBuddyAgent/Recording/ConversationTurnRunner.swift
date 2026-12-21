public import Foundation
internal import IBuddyCore
public import IBuddyPluginSDK
public import IBuddyServices
internal import Synchronization

/// Runs turns and saves them in their conversation as they happen.
///
/// A conversation has at most one running turn. Turns in different conversations run at the same time.
public final class ConversationTurnRunner: TurnRunner {
    private let store: ConversationStore
    private let orchestrator: Orchestrator
    private let models: (any ModelDirectory)?
    private let attachments: (any AttachmentStore)?
    private let running = Mutex<Set<UUID>>([])

    /// Creates a runner.
    ///
    /// `models` names the models. Without it, a conversation saves no model and the user's default is used for
    /// every turn.
    ///
    /// `attachments` is where the platform reads a stored original's first bytes, to tell tools what a sent file
    /// really is (`ConversationFile.originalTypeIdentifier`). Without it, that is left empty.
    public init(
        store: ConversationStore, orchestrator: Orchestrator, models: (any ModelDirectory)? = nil,
        attachments: (any AttachmentStore)? = nil
    ) {
        self.store = store
        self.orchestrator = orchestrator
        self.models = models
        self.attachments = attachments
    }

    public func run(_ input: TurnInput) -> AsyncThrowingStream<TurnEvent, any Error> {
        start(
            Job(
                conversationID: input.conversationID,
                newMessage: NewUserMessage(text: input.text, attachments: input.attachments), surface: input.surface,
                deadline: input.deadline, stepLimit: input.stepLimit,
                confirmations: input.confirmations, provider: nil, allowedTools: input.allowedTools))
    }

    public func resume(
        _ conversationID: UUID, surface: Surface, deadline: Duration?, confirmations: (any ConfirmationPresenter)?,
        provider: ProviderID?
    ) -> AsyncThrowingStream<TurnEvent, any Error> {
        start(
            Job(
                conversationID: conversationID, newMessage: nil, surface: surface, deadline: deadline, stepLimit: 8,
                confirmations: confirmations, provider: provider, allowedTools: nil))
    }

    /// Everything one turn needs to run.
    private struct Job: Sendable {
        let conversationID: UUID
        /// The user's message, or `nil` when resuming.
        let newMessage: NewUserMessage?
        let surface: Surface
        let deadline: Duration?
        let stepLimit: Int
        let confirmations: (any ConfirmationPresenter)?
        /// The provider a stopped turn is answered with, when resuming one.
        let provider: ProviderID?
        /// The only tools the turn may use, or `nil` for every tool.
        let allowedTools: Set<ToolID>?
    }

    // MARK: Starting

    private func start(_ job: Job) -> AsyncThrowingStream<TurnEvent, any Error> {
        AsyncThrowingStream { continuation in
            guard running.withLock({ $0.insert(job.conversationID).inserted }) else {
                continuation.finish(throwing: TurnError.conversationBusy)
                return
            }
            let task = Task {
                do {
                    try await self.perform(job, continuation: continuation)
                    self.release(job.conversationID)
                    continuation.finish()
                } catch {
                    self.release(job.conversationID)
                    continuation.finish(throwing: error)
                }
            }
            continuation.onTermination = { termination in
                if case .cancelled = termination { task.cancel() }
            }
        }
    }

    private func release(_ conversationID: UUID) {
        running.withLock { _ = $0.remove(conversationID) }
    }

    // MARK: Running

    private func perform(
        _ job: Job, continuation: AsyncThrowingStream<TurnEvent, any Error>.Continuation
    ) async throws {
        let conversationID = job.conversationID
        let conversation = try await store.conversation(conversationID)
        let model = try await model(of: conversation, id: conversationID)
        let resume = try await resume(job, model: model)
        let staysOnDevice = (conversation?.staysOnDevice ?? false) || resume.staysOnDevice
        if job.newMessage != nil { try await store.retireStops(in: conversationID) }
        let saved = try await store.messages(in: conversationID).replacingHandoffPartials(using: store)
        var messages = ConversationHistory.messages(from: saved)
        // A turn that continues keeps the limit its user message started with.
        var allowedTools = job.allowedTools
        if let newMessage = job.newMessage {
            messages.append(try await append(newMessage, allowedTools: job.allowedTools, to: conversationID))
        } else if allowedTools == nil {
            allowedTools = saved.last { $0.role == .user }?.allowedTools.map {
                Set($0.compactMap(ToolID.init(rawValue:)))
            }
        }

        var recorder = TurnRecorder(
            store: store, conversationID: conversationID, resumedStop: resume.stopMessage,
            restoredNotes: resume.issuedNotes)
        let request = TurnRequest(
            messages: messages,
            context: ToolContext(
                surface: job.surface, conversationID: conversationID,
                conversationFiles: await Self.files(in: messages, reading: attachments)),
            stepLimit: job.stepLimit, deadline: job.deadline, confirmations: job.confirmations,
            provider: resume.provider, staysOnDevice: staysOnDevice,
            conversationProviderID: model.map { ProviderID($0.providerID) },
            modelIDs: model.flatMap { choice in choice.modelID.map { [ProviderID(choice.providerID): $0] } } ?? [:],
            allowedTools: allowedTools)
        do {
            // A resumed turn starts with the notes the stopped one issued, so the chat can open the links to them.
            for citation in resume.issuedNotes { continuation.yield(.noteCitation(citation)) }
            try await stream(request, model: model, recorder: &recorder, continuation: continuation)
        } catch {
            try await recorder.fail(error)
            throw error
        }
    }

    /// The files the user sent in `messages`, newest first, described without their path or bytes.
    ///
    /// When `store` is given, each file's original is sniffed from its first bytes, so a tool can name the file as
    /// its bytes will be named. The platform reads its own store here; plugins get no bytes before approval.
    static func files(
        in messages: [ChatMessage], reading store: (any AttachmentStore)? = nil
    ) async -> [ConversationFile] {
        var files: [ConversationFile] = []
        for message in messages.reversed() where message.role == .user {
            for attachment in message.attachments.reversed() {
                var sniffed: String?
                if let store,
                    let head = try? await store.originalHead(for: attachment, length: FileTypeSniffer.headLength)
                {
                    sniffed = FileTypeSniffer.typeIdentifier(of: head)
                }
                files.append(
                    ConversationFile(
                        id: attachment.id, name: attachment.filename, typeIdentifier: attachment.typeIdentifier,
                        size: attachment.original?.byteCount ?? attachment.byteCount,
                        includesLocation: attachment.original?.hasLocation ?? false,
                        isOriginal: attachment.kind == .document || attachment.original != nil,
                        originalTypeIdentifier: sniffed))
            }
        }
        return files
    }

    /// The conversation's model.
    ///
    /// A conversation keeps the model it started with: the default is saved with its first message.
    private func model(of conversation: Conversation?, id: UUID) async throws -> ModelChoice? {
        if let model = conversation?.model { return model }
        guard let choice = await models?.defaultChoice() else { return nil }
        _ = try await store.saveModelIfMissing(choice, for: id)
        return choice
    }

    /// What resuming a stopped turn changes: the stop it answers, the provider to ask, and whether the
    /// conversation now stays on-device.
    private struct Resume {
        var stopMessage: UUID?
        var provider: ProviderID?
        var staysOnDevice = false
        /// The notes and files the stopped turn's tools pointed to.
        var issuedNotes: [NoteCitation] = []
    }

    private func resume(_ job: Job, model: ModelChoice?) async throws -> Resume {
        let stored = try await store.messages(in: job.conversationID)
        guard let asked = job.provider else {
            var routed = Resume(provider: nil)
            // A retry that is routed again continues the same stopped turn.
            if job.newMessage == nil, let waiting = stored.last(where: { $0.stop != nil }),
                waiting.stop?.retired == false
            {
                routed.issuedNotes = waiting.providerStop?.stop.issuedNotes ?? []
            }
            return routed
        }
        guard let waiting = stored.last(where: { $0.stop != nil }), waiting.stop?.retired == false else {
            throw TurnError.nothingToResume
        }
        var resume = Resume(stopMessage: waiting.id, provider: asked)
        resume.issuedNotes = waiting.providerStop?.stop.issuedNotes ?? []
        // Retry asks the provider that stopped. The user may have chosen another model in the title since,
        // and the retry answers with the conversation's model as it is now.
        if waiting.providerStop?.stop.providerID == asked, let own = model {
            resume.provider = ProviderID(own.providerID)
        }
        let provider = resume.provider ?? asked
        // Answering restricted data on-device is the user's choice to keep the conversation there.
        if waiting.providerStop?.stop.reason == .dataMustStayOnDevice,
            await orchestrator.providerStatuses().first(where: { $0.id == provider })?.isOnDevice == true
        {
            try await store.markStaysOnDevice(job.conversationID)
            resume.staysOnDevice = true
        }
        return resume
    }

    /// Saves the user's new message, titles the conversation from it, and returns it as the model sees it.
    ///
    /// A turn limited to some tools saves them with the message, so the turn is limited the same way when it
    /// continues.
    private func append(
        _ newMessage: NewUserMessage, allowedTools: Set<ToolID>?, to conversationID: UUID
    ) async throws -> ChatMessage {
        let hasAttachments = !newMessage.attachments.isEmpty
        _ = try await store.append(
            NewMessage(
                role: .user, content: newMessage.text, containsUntrusted: hasAttachments,
                inputAttachments: newMessage.attachments, allowedTools: allowedTools?.map(\.description).sorted()),
            to: conversationID)
        if let title = ConversationTitle.make(from: newMessage.text)
            ?? ConversationTitle.make(fromAttachments: newMessage.attachments)
        {
            _ = try await store.setTitleIfMissing(conversationID, to: title)
        }
        let user = ChatMessage.user(newMessage.text, attachments: newMessage.attachments)
        return user.labelled(by: user.policy)
    }

    private func stream(
        _ request: TurnRequest, model: ModelChoice?, recorder: inout TurnRecorder,
        continuation: AsyncThrowingStream<TurnEvent, any Error>.Continuation
    ) async throws {
        var finished = false
        for try await event in await orchestrator.run(request) {
            try await recorder.record(event)
            if case .finished = event { finished = true }
            continuation.yield(event)
            if case .providerChanged(let id) = event {
                let answering = await answeringModel(for: id, conversation: model)
                recorder.setAnsweringModel(answering)
                continuation.yield(.answeringModel(answering))
            }
        }
        if !finished { try await recorder.stop() }
    }
}

extension ConversationTurnRunner {
    /// The model behind `provider` for this turn: the conversation's own when it is the conversation's provider,
    /// else the one chosen in Settings.
    fileprivate func answeringModel(for provider: ProviderID, conversation: ModelChoice?) async -> ModelChoice {
        if let conversation, conversation.providerID == provider.rawValue { return conversation }
        return await models?.settingsChoice(for: provider) ?? ModelChoice(providerID: provider.rawValue)
    }
}

extension [StoredMessage] {
    /// A partial answer left by a hand-off is now history: mark it stopped so it is no longer "pending".
    fileprivate func replacingHandoffPartials(using store: ConversationStore) async throws -> [StoredMessage] {
        var result = self
        for index in result.indices where result[index].status == .needsHandoff {
            try await store.update(result[index].id, with: MessageUpdate(status: .stopped))
            result[index].status = .stopped
        }
        return result
    }
}
