internal import Foundation
public import SwiftData

/// Version 5 of the SwiftData schema.
///
/// A user message saves the tools its turn was limited to (as JSON), so a turn that stopped and continues later
/// is limited the same way. The new property is optional, so the move from version 4 is a lightweight
/// migration.
enum IBuddySchemaV5: VersionedSchema {
    static var versionIdentifier: Schema.Version { Schema.Version(5, 0, 0) }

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
        /// The provider the user picked for this conversation, or the default saved with its first message.
        var chosenProviderID: String?
        /// The model the user picked, for a provider that has several.
        var chosenModelID: String?
        /// The model's name as it was last listed, so the title can still name a model the account dropped.
        var chosenModelDisplayName: String?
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
        /// The files the user attached, as JSON (`[InputAttachment]`). `nil` for a message with none.
        var inputAttachments: Data?
        /// The model that wrote an answer.
        var modelID: String?
        /// The name of that model as it was shown.
        var modelDisplayName: String?
        /// The web pages the answer cited, as JSON (`[WebCitation]`). `nil` for a message that cited none.
        var sources: Data?
        /// The tools the turn that this user message started was limited to, as JSON (`[String]` of tool ids).
        /// `nil` for a message whose turn could use every tool.
        var allowedTools: Data?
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
