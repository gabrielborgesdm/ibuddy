public import Foundation
public import IBuddyCore

/// What Settings and the chat need from the ChatGPT account.
///
/// ``ChatGPTAccount`` is the real one. Screen models take this instead, so tests can use a fake.
public protocol ChatGPTAccountControlling: Sendable {
    /// Whether the user is signed in.
    func currentState() async -> ChatGPTSessionState
    /// The state now, and again each time it changes.
    func stateUpdates() async -> AsyncStream<ChatGPTSessionState>
    /// Starts a sign-in. Open the attempt's address in the secure browser sheet.
    func beginSignIn() async throws -> SignInAttempt
    /// Finishes the sign-in with the address OpenAI redirected to.
    func completeSignIn(callback: URL) async throws
    /// Ends a sign-in in progress.
    func cancelSignIn() async
    /// Signs out and revokes the session.
    func signOut() async
    /// Reads the model list again. A model named in `rejected` is no longer offered.
    func refreshModels(rejecting rejected: String?) async
    /// The models the plan offers.
    func availableModels() async -> [RemoteModel]
    /// The model the user chose.
    func chosenModelID() async -> String?
    /// Whether the account offers the model `slug`: the list holds it and OpenAI hasn't refused it.
    func isModelOffered(_ slug: String) async -> Bool
    /// The name of a chosen model that is gone from the list.
    func removedModelName() async -> String?
    /// Chooses the model for the next turns.
    func chooseModel(_ id: String) async
    /// Whether the user has seen the welcome sheet and tapped Continue.
    func welcomeAccepted() async -> Bool
    /// Records that the user tapped Continue.
    func acceptWelcome() async
    /// The page where the user controls how much of their plan IBuddy may use.
    func usageSettingsURL() async -> URL?
}

extension ChatGPTAccount: ChatGPTAccountControlling {
    public func isModelOffered(_ slug: String) async -> Bool { isOffered(slug) }

    public func currentState() async -> ChatGPTSessionState {
        await state
    }
}
