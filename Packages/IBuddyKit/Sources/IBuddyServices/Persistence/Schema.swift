internal import Foundation
public import SwiftData

/// Version 2 of the SwiftData schema.
///
/// It adds what a stopped turn needs: a message can carry the reason its provider stopped, the provider that
/// was offered instead and whether the offer is still live, and a conversation can be marked as staying on
/// the device. Both are new properties with defaults, so the move from version 1 is a lightweight migration.
enum IBuddySchemaV2: VersionedSchema {
    static var versionIdentifier: Schema.Version { Schema.Version(2, 0, 0) }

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
        /// Set once restricted content was answered on the device, so the conversation never goes to the cloud again.
        var staysOnDevice: Bool = false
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
        /// Why the provider stopped the turn, as the agent wrote it. `nil` for a message that wasn't stopped.
        var stopReason: String?
        /// The provider the stop offered instead.
        var stopOfferedProviderID: String?
        /// Whether the stop's actions were retired by a later message or by answering it.
        var stopRetired: Bool = false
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

typealias ProjectRecord = IBuddySchemaV5.ProjectRecord
typealias ConversationRecord = IBuddySchemaV5.ConversationRecord
typealias MessageRecord = IBuddySchemaV5.MessageRecord
typealias AttachmentRecord = IBuddySchemaV5.AttachmentRecord

/// The schema versions, oldest first, and how to move between them.
enum IBuddyMigrationPlan: SchemaMigrationPlan {
    static var schemas: [any VersionedSchema.Type] {
        [IBuddySchemaV1.self, IBuddySchemaV2.self, IBuddySchemaV3.self, IBuddySchemaV4.self, IBuddySchemaV5.self]
    }
    static var stages: [MigrationStage] {
        [
            .lightweight(fromVersion: IBuddySchemaV1.self, toVersion: IBuddySchemaV2.self),
            .lightweight(fromVersion: IBuddySchemaV2.self, toVersion: IBuddySchemaV3.self),
            .lightweight(fromVersion: IBuddySchemaV3.self, toVersion: IBuddySchemaV4.self),
            .lightweight(fromVersion: IBuddySchemaV4.self, toVersion: IBuddySchemaV5.self),
        ]
    }
}
