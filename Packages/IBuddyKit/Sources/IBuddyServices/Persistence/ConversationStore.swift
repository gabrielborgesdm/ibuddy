public import Foundation
internal import IBuddyCore
internal import IBuddyPluginSDK
public import SwiftData

/// Reads and writes conversations and their messages.
@ModelActor
public actor ConversationStore {
    /// Where the files of a conversation's attachments live, so deleting a conversation deletes them too.
    private var attachmentStore: (any AttachmentStore)?

    /// Creates a store on `modelContainer` that deletes a conversation's attachment files with the conversation.
    public init(modelContainer: ModelContainer, attachmentStore: (any AttachmentStore)?) {
        let context = ModelContext(modelContainer)
        self.modelExecutor = DefaultSerialModelExecutor(modelContext: context)
        self.modelContainer = modelContainer
        self.attachmentStore = attachmentStore
    }

    /// Starts a conversation in `projectID`.
    public func createConversation(in projectID: UUID = Project.generalID, title: String? = nil) throws -> Conversation
    {
        guard let project = try modelContext.fetch(projectDescriptor(projectID)).first else {
            throw StoreError.projectNotFound(projectID)
        }
        let record = ConversationRecord(id: UUID(), project: project, title: title, createdAt: Date())
        modelContext.insert(record)
        try modelContext.save()
        return Self.value(of: record)
    }

    /// The conversations of a project, most recently updated first.
    public func conversations(in projectID: UUID = Project.generalID) throws -> [Conversation] {
        let descriptor = FetchDescriptor<ConversationRecord>(
            predicate: #Predicate { $0.project?.id == projectID },
            sortBy: [SortDescriptor(\.updatedAt, order: .reverse), SortDescriptor(\.createdAt, order: .reverse)])
        return try modelContext.fetch(descriptor).map(Self.value(of:))
    }

    /// One conversation, or `nil` if it doesn't exist.
    public func conversation(_ id: UUID) throws -> Conversation? {
        try modelContext.fetch(conversationDescriptor(id)).first.map(Self.value(of:))
    }

    /// The messages of a conversation, in order.
    public func messages(in conversationID: UUID) throws -> [StoredMessage] {
        let descriptor = FetchDescriptor<MessageRecord>(
            predicate: #Predicate { $0.conversation?.id == conversationID },
            sortBy: [SortDescriptor(\.sequence)])
        return try modelContext.fetch(descriptor).map(Self.value(of:))
    }

    /// Adds a message at the end of a conversation.
    public func append(_ message: NewMessage, to conversationID: UUID) throws -> StoredMessage {
        guard let conversation = try modelContext.fetch(conversationDescriptor(conversationID)).first else {
            throw StoreError.conversationNotFound(conversationID)
        }
        var lastDescriptor = FetchDescriptor<MessageRecord>(
            predicate: #Predicate { $0.conversation?.id == conversationID },
            sortBy: [SortDescriptor(\.sequence, order: .reverse)])
        lastDescriptor.fetchLimit = 1
        let sequence = (try modelContext.fetch(lastDescriptor).first?.sequence ?? 0) + 1
        let now = Date()
        let record = MessageRecord(
            id: UUID(), conversation: conversation, sequence: sequence, role: message.role.rawValue,
            content: message.content, status: message.status.rawValue, providerID: message.providerID,
            createdAt: now, toolCallID: message.toolCallID, toolID: message.toolID, toolName: message.toolName,
            toolArguments: message.toolArguments, toolIsError: message.toolIsError,
            cloudAllowed: message.cloudAllowed, restrictedBy: message.restrictedBy,
            containsUntrusted: message.containsUntrusted)
        record.modelID = message.modelID
        record.modelDisplayName = message.modelDisplayName
        record.inputAttachments = try Self.encode(message.inputAttachments)
        record.allowedTools = message.allowedTools.flatMap { try? JSONEncoder().encode($0) }
        Self.write(message.stop, to: record)
        modelContext.insert(record)
        try replaceAttachments(of: record, with: message.attachments)
        conversation.updatedAt = now
        try modelContext.save()
        return Self.value(of: record)
    }

    /// Changes a saved message.
    ///
    /// Fields left `nil` in `update` stay as they are.
    public func update(_ messageID: UUID, with update: MessageUpdate) throws {
        let descriptor = FetchDescriptor<MessageRecord>(predicate: #Predicate { $0.id == messageID })
        guard let record = try modelContext.fetch(descriptor).first else {
            throw StoreError.messageNotFound(messageID)
        }
        Self.applyFields(of: update, to: record)
        if let attachments = update.attachments { try replaceAttachments(of: record, with: attachments) }
        if let stop = update.stop {
            Self.write(stop, to: record)
        } else if update.clearStop {
            Self.write(nil, to: record)
        }
        record.conversation?.updatedAt = Date()
        try modelContext.save()
    }

    /// Writes the plain fields `update` sets.
    ///
    /// Attachments and the stop are written by ``update(_:with:)``.
    private static func applyFields(of update: MessageUpdate, to record: MessageRecord) {
        if let content = update.content { record.content = content }
        if let status = update.status { record.status = status.rawValue }
        if let providerID = update.providerID { record.providerID = providerID }
        if let cloudAllowed = update.cloudAllowed { record.cloudAllowed = cloudAllowed }
        if let restrictedBy = update.restrictedBy { record.restrictedBy = restrictedBy }
        if let containsUntrusted = update.containsUntrusted { record.containsUntrusted = containsUntrusted }
        if let modelID = update.modelID { record.modelID = modelID }
        if let modelDisplayName = update.modelDisplayName { record.modelDisplayName = modelDisplayName }
        if update.sources != nil || update.noteSources != nil {
            record.sources = SavedSources.encode(
                update.sources ?? SavedSources.decode(record.sources),
                notes: update.noteSources ?? SavedSources.decodeNotes(record.sources))
        }
    }

    /// Ends the live stops in a conversation, because the user sent another message.
    ///
    /// The stops stay saved, so the conversation still says what happened, but their actions are over.
    public func retireStops(in conversationID: UUID) throws {
        let descriptor = FetchDescriptor<MessageRecord>(
            predicate: #Predicate { $0.conversation?.id == conversationID && $0.stopReason != nil && !$0.stopRetired })
        for record in try modelContext.fetch(descriptor) { record.stopRetired = true }
        try modelContext.save()
    }

    /// Ends one stop's actions, because its turn was answered.
    ///
    /// The stop stays saved as a note.
    public func retireStop(on messageID: UUID) throws {
        let descriptor = FetchDescriptor<MessageRecord>(predicate: #Predicate { $0.id == messageID })
        guard let record = try modelContext.fetch(descriptor).first, record.stopReason != nil else { return }
        record.stopRetired = true
        try modelContext.save()
    }

    /// Marks a conversation as staying on the device, so none of it is sent to the cloud again.
    public func markStaysOnDevice(_ conversationID: UUID) throws {
        guard let record = try modelContext.fetch(conversationDescriptor(conversationID)).first else {
            throw StoreError.conversationNotFound(conversationID)
        }
        guard !record.staysOnDevice else { return }
        record.staysOnDevice = true
        try modelContext.save()
    }

    /// Renames a conversation.
    public func rename(_ conversationID: UUID, to title: String) throws {
        guard let record = try modelContext.fetch(conversationDescriptor(conversationID)).first else {
            throw StoreError.conversationNotFound(conversationID)
        }
        record.title = title
        try modelContext.save()
    }

    /// Gives a conversation a title only if it has none yet.
    ///
    /// Returns whether it was set.
    @discardableResult
    public func setTitleIfMissing(_ conversationID: UUID, to title: String) throws -> Bool {
        guard let record = try modelContext.fetch(conversationDescriptor(conversationID)).first else {
            throw StoreError.conversationNotFound(conversationID)
        }
        guard record.title == nil else { return false }
        record.title = title
        try modelContext.save()
        return true
    }

    /// Saves the model a conversation uses, replacing any it had.
    public func setModel(_ choice: ModelChoice, for conversationID: UUID) throws {
        guard let record = try modelContext.fetch(conversationDescriptor(conversationID)).first else {
            throw StoreError.conversationNotFound(conversationID)
        }
        Self.write(choice, to: record)
        try modelContext.save()
    }

    /// Saves `choice` as the conversation's model only if it has none yet.
    ///
    /// Returns whether it was saved.
    @discardableResult
    public func saveModelIfMissing(_ choice: ModelChoice, for conversationID: UUID) throws -> Bool {
        guard let record = try modelContext.fetch(conversationDescriptor(conversationID)).first else {
            throw StoreError.conversationNotFound(conversationID)
        }
        guard record.chosenProviderID == nil else { return false }
        Self.write(choice, to: record)
        try modelContext.save()
        return true
    }

    /// Saves `choice` in every conversation that has messages and no model yet.
    ///
    /// This is the one-time step for conversations from before they saved a model. Returns how many changed.
    @discardableResult
    public func saveModelInConversationsWithoutOne(_ choice: ModelChoice) throws -> Int {
        let descriptor = FetchDescriptor<ConversationRecord>(
            predicate: #Predicate { $0.chosenProviderID == nil && !$0.messages.isEmpty })
        let records = try modelContext.fetch(descriptor)
        for record in records { Self.write(choice, to: record) }
        if !records.isEmpty { try modelContext.save() }
        return records.count
    }

    /// For each conversation, the ids of the attachments its messages carry.
    ///
    /// The launch sweep keeps these and deletes every other attachment file.
    ///
    /// - Throws: When a message's attachments can't be read, so the sweep deletes nothing rather than files a
    ///   message still needs.
    public func attachmentReferences() throws -> [UUID: Set<UUID>] {
        var references: [UUID: Set<UUID>] = [:]
        for conversation in try modelContext.fetch(FetchDescriptor<ConversationRecord>()) {
            references[conversation.id] = []
        }
        let withAttachments = FetchDescriptor<MessageRecord>(predicate: #Predicate { $0.inputAttachments != nil })
        for message in try modelContext.fetch(withAttachments) {
            guard let conversationID = message.conversation?.id else { continue }
            let attachments = try message.inputAttachments.map {
                try JSONDecoder().decode([InputAttachment].self, from: $0)
            }
            references[conversationID, default: []].formUnion((attachments ?? []).map(\.id))
        }
        return references
    }

    /// Deletes a conversation, all its messages and the files of their attachments.
    public func delete(_ conversationID: UUID) async throws {
        if let record = try modelContext.fetch(conversationDescriptor(conversationID)).first {
            modelContext.delete(record)
            try modelContext.save()
        }
        try await removeFiles(of: conversationID)
    }

    /// Deletes a conversation that holds no messages, so a new conversation that was never used leaves no trace.
    ///
    /// A conversation with messages is kept.
    public func deleteIfEmpty(_ conversationID: UUID) async throws {
        let count = try modelContext.fetchCount(
            FetchDescriptor<MessageRecord>(predicate: #Predicate { $0.conversation?.id == conversationID }))
        if count == 0 { try await delete(conversationID) }
    }

    private func removeFiles(of conversationID: UUID) async throws {
        // The conversation is already gone, so a failure here leaves files the next launch's sweep removes.
        try? await attachmentStore?.removeAll(conversationID: conversationID)
    }

    /// How many messages exist in the whole store.
    func totalMessageCount() throws -> Int {
        try modelContext.fetchCount(FetchDescriptor<MessageRecord>())
    }

    // MARK: - Helpers

    private func projectDescriptor(_ id: UUID) -> FetchDescriptor<ProjectRecord> {
        FetchDescriptor<ProjectRecord>(predicate: #Predicate { $0.id == id })
    }

    private func conversationDescriptor(_ id: UUID) -> FetchDescriptor<ConversationRecord> {
        FetchDescriptor<ConversationRecord>(predicate: #Predicate { $0.id == id })
    }

    private func replaceAttachments(of record: MessageRecord, with attachments: [IBuddyPluginSDK.Attachment]) throws {
        for old in record.attachments { modelContext.delete(old) }
        record.attachments = []
        let encoder = JSONEncoder()
        for (order, attachment) in attachments.enumerated() {
            let child = AttachmentRecord(
                id: UUID(), message: record, order: order, kind: attachment.kind,
                payload: try encoder.encode(attachment))
            modelContext.insert(child)
            record.attachments.append(child)
        }
    }

    private static func write(_ choice: ModelChoice, to record: ConversationRecord) {
        record.chosenProviderID = choice.providerID
        record.chosenModelID = choice.modelID
        record.chosenModelDisplayName = choice.displayName
    }

    private static func encode(_ attachments: [InputAttachment]) throws -> Data? {
        attachments.isEmpty ? nil : try JSONEncoder().encode(attachments)
    }

    private static func decode(_ data: Data?) -> [InputAttachment] {
        data.flatMap { try? JSONDecoder().decode([InputAttachment].self, from: $0) } ?? []
    }

    private static func write(_ stop: StoredStop?, to record: MessageRecord) {
        record.stopReason = stop?.reason
        record.stopOfferedProviderID = stop?.offeredProviderID
        record.stopRetired = stop?.retired ?? false
    }

    private static func value(of record: ConversationRecord) -> Conversation {
        Conversation(
            id: record.id, projectID: record.project?.id ?? Project.generalID, title: record.title,
            createdAt: record.createdAt, updatedAt: record.updatedAt, staysOnDevice: record.staysOnDevice,
            model: record.chosenProviderID.map {
                ModelChoice(
                    providerID: $0, modelID: record.chosenModelID, displayName: record.chosenModelDisplayName)
            })
    }

    private static func value(of record: MessageRecord) -> StoredMessage {
        let decoder = JSONDecoder()
        let attachments = record.attachments.sorted { $0.order < $1.order }
            .compactMap { try? decoder.decode(IBuddyPluginSDK.Attachment.self, from: $0.payload) }
        return StoredMessage(
            id: record.id, conversationID: record.conversation?.id ?? UUID(), sequence: record.sequence,
            role: ChatRole(rawValue: record.role) ?? .assistant, content: record.content,
            status: MessageStatus(rawValue: record.status) ?? .complete, providerID: record.providerID,
            createdAt: record.createdAt, toolCallID: record.toolCallID, toolID: record.toolID,
            toolName: record.toolName, toolArguments: record.toolArguments, toolIsError: record.toolIsError,
            cloudAllowed: record.cloudAllowed, restrictedBy: record.restrictedBy,
            containsUntrusted: record.containsUntrusted, attachments: attachments,
            stop: record.stopReason.map {
                StoredStop(
                    reason: $0, offeredProviderID: record.stopOfferedProviderID, retired: record.stopRetired)
            },
            inputAttachments: decode(record.inputAttachments), modelID: record.modelID,
            modelDisplayName: record.modelDisplayName, sources: SavedSources.decode(record.sources),
            allowedTools: record.allowedTools.flatMap { try? JSONDecoder().decode([String].self, from: $0) },
            noteSources: SavedSources.decodeNotes(record.sources))
    }
}
