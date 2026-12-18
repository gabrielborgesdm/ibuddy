public import Foundation
public import IBuddyPluginSDK
public import IBuddyServices

/// Finishes a quick action in the app when it needed a permission that only the app can ask for.
public struct ForegroundContinuation: Sendable {
    private let store: ConversationStore
    private let permissions: any PermissionsBroker

    /// Creates a continuation.
    public init(store: ConversationStore, permissions: any PermissionsBroker) {
        self.store = store
        self.permissions = permissions
    }

    /// Asks for `permission` and returns the request to run again.
    ///
    /// Returns `nil` when the user doesn't allow access, because then there is nothing to run again.
    ///
    /// - Throws: Whatever the conversation store throws.
    public func prepare(_ conversationID: UUID, permission: SystemPermission) async throws -> String? {
        guard await permissions.request(permission) == .granted else { return nil }
        return try await store.messages(in: conversationID).last { $0.role == .user }?.content
    }
}
