public import Foundation
internal import IBuddyCore
internal import IBuddyPluginSDK
public import SwiftData

/// Reads and writes conversations and their messages.
@ModelActor
public actor ConversationStore {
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
        if let content = update.content { record.content = content }
        if let status = update.status { record.status = status.rawValue }
        if let providerID = update.providerID { record.providerID = providerID }
        if let cloudAllowed = update.cloudAllowed { record.cloudAllowed = cloudAllowed }
        if let restrictedBy = update.restrictedBy { record.restrictedBy = restrictedBy }
        if let containsUntrusted = update.containsUntrusted { record.containsUntrusted = containsUntrusted }
        if let attachments = update.attachments { try replaceAttachments(of: record, with: attachments) }
        record.conversation?.updatedAt = Date()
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

    /// Deletes a conversation and all its messages.
    public func delete(_ conversationID: UUID) throws {
        guard let record = try modelContext.fetch(conversationDescriptor(conversationID)).first else { return }
        modelContext.delete(record)
        try modelContext.save()
    }

    /// Deletes a conversation that holds no messages, so a new conversation that was never used leaves no trace.
    ///
    /// A conversation with messages is kept.
    public func deleteIfEmpty(_ conversationID: UUID) throws {
        let count = try modelContext.fetchCount(
            FetchDescriptor<MessageRecord>(predicate: #Predicate { $0.conversation?.id == conversationID }))
        if count == 0 { try delete(conversationID) }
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

    private static func value(of record: ConversationRecord) -> Conversation {
        Conversation(
            id: record.id, projectID: record.project?.id ?? Project.generalID, title: record.title,
            createdAt: record.createdAt, updatedAt: record.updatedAt)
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
            containsUntrusted: record.containsUntrusted, attachments: attachments)
    }
}
