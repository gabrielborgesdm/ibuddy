internal import Foundation
public import SwiftData

/// Version 1 of the SwiftData schema.
///
/// The schema is final from day one for what later milestones need: projects, the policy and trust of every
/// message, tool calls and result cards. Changing it later means adding a schema version and a migration stage.
enum IBuddySchemaV1: VersionedSchema {
    static var versionIdentifier: Schema.Version { Schema.Version(1, 0, 0) }

    static var models: [any PersistentModel.Type] {
        [ProjectRecord.self, ConversationRecord.self, MessageRecord.self, AttachmentRecord.self]
    }

    @Model
    final class ProjectRecord {
        @Attribute(.unique) var id: UUID
        var name: String
        var createdAt: Date
        @Relationship(deleteRule: .cascade, inverse: \ConversationRecord.project)
        var conversations: [ConversationRecord] = []

        init(id: UUID, name: String, createdAt: Date) {
            self.id = id
            self.name = name
            self.createdAt = createdAt
        }
    }

    @Model
    final class ConversationRecord {
        @Attribute(.unique) var id: UUID
        var project: ProjectRecord?
        var title: String?
        var createdAt: Date
        var updatedAt: Date
        @Relationship(deleteRule: .cascade, inverse: \MessageRecord.conversation)
        var messages: [MessageRecord] = []

        init(id: UUID, project: ProjectRecord?, title: String?, createdAt: Date) {
            self.id = id
            self.project = project
            self.title = title
            self.createdAt = createdAt
            self.updatedAt = createdAt
        }
    }

    @Model
    final class MessageRecord {
        @Attribute(.unique) var id: UUID
        var conversation: ConversationRecord?
        var sequence: Int
        var role: String
        var content: String
        var status: String
        var providerID: String?
        var createdAt: Date
        var toolCallID: String?
        var toolID: String?
        var toolName: String?
        var toolArguments: String?
        var toolIsError: Bool
        var cloudAllowed: Bool
        var restrictedBy: String?
        var containsUntrusted: Bool
        @Relationship(deleteRule: .cascade, inverse: \AttachmentRecord.message)
        var attachments: [AttachmentRecord] = []

        init(
            id: UUID, conversation: ConversationRecord?, sequence: Int, role: String, content: String, status: String,
            providerID: String?, createdAt: Date, toolCallID: String?, toolID: String?, toolName: String?,
            toolArguments: String?, toolIsError: Bool, cloudAllowed: Bool, restrictedBy: String?,
            containsUntrusted: Bool
        ) {
            self.id = id
            self.conversation = conversation
            self.sequence = sequence
            self.role = role
            self.content = content
            self.status = status
            self.providerID = providerID
            self.createdAt = createdAt
            self.toolCallID = toolCallID
            self.toolID = toolID
            self.toolName = toolName
            self.toolArguments = toolArguments
            self.toolIsError = toolIsError
            self.cloudAllowed = cloudAllowed
            self.restrictedBy = restrictedBy
            self.containsUntrusted = containsUntrusted
        }
    }

    @Model
    final class AttachmentRecord {
        @Attribute(.unique) var id: UUID
        var message: MessageRecord?
        var order: Int
        var kind: String
        var payload: Data

        init(id: UUID, message: MessageRecord?, order: Int, kind: String, payload: Data) {
            self.id = id
            self.message = message
            self.order = order
            self.kind = kind
            self.payload = payload
        }
    }
}

typealias ProjectRecord = IBuddySchemaV1.ProjectRecord
typealias ConversationRecord = IBuddySchemaV1.ConversationRecord
typealias MessageRecord = IBuddySchemaV1.MessageRecord
typealias AttachmentRecord = IBuddySchemaV1.AttachmentRecord

/// Later schema versions are added here, each with a migration stage.
enum IBuddyMigrationPlan: SchemaMigrationPlan {
    static var schemas: [any VersionedSchema.Type] { [IBuddySchemaV1.self] }
    static var stages: [MigrationStage] { [] }
}
