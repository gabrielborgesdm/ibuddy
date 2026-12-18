public import Foundation
public import IBuddyServices
public import Observation

/// The list of past conversations.
@Observable @MainActor
public final class HistoryModel {
    /// The conversations, most recently updated first.
    public private(set) var conversations: [Conversation] = []
    /// What went wrong the last time something failed, ready to show.
    public private(set) var failure: String?

    private let store: ConversationStore
    private let projectID: UUID

    /// Creates the model.
    public init(store: ConversationStore, projectID: UUID = Project.generalID) {
        self.store = store
        self.projectID = projectID
    }

    /// Reads the conversations again.
    public func load() async {
        await perform { self.conversations = try await self.store.conversations(in: self.projectID) }
    }

    /// Renames a conversation.
    public func rename(_ id: UUID, to title: String) async {
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        await perform {
            try await self.store.rename(id, to: trimmed)
            self.conversations = try await self.store.conversations(in: self.projectID)
        }
    }

    /// Deletes a conversation and its messages.
    public func delete(_ id: UUID) async {
        await perform {
            try await self.store.delete(id)
            self.conversations = try await self.store.conversations(in: self.projectID)
        }
    }

    /// A new, empty conversation.
    public func create() async -> Conversation? {
        var created: Conversation?
        await perform {
            created = try await self.store.createConversation(in: self.projectID)
            self.conversations = try await self.store.conversations(in: self.projectID)
        }
        return created
    }

    private func perform(_ work: () async throws -> Void) async {
        do {
            try await work()
            failure = nil
        } catch {
            failure = error.localizedDescription
        }
    }
}
