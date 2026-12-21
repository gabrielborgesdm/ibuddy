import Foundation
import IBuddyCore
import IBuddyDesignSystem
import IBuddyServices
import IBuddyUI

// Getting the store ready at launch.

extension AppEnvironment {
    /// Seeds the debug conversations when asked, then prepares the store.
    static func makeStorageReady(
        _ configuration: Configuration, stack: PersistenceStack, preferences: UserPreferences,
        models: PreferencesModelDirectory
    ) -> Task<Void, Never> {
        Task {
            #if DEBUG
                if configuration.inMemory, configuration.seedsConversations { try? await ChatSeed.seed(stack) }
            #endif
            await prepareStorage(stack: stack, preferences: preferences, models: models)
        }
    }

    /// Deletes attachment files that no saved message references and copies left by unfinished drops, and saves
    /// the default model into conversations that have messages and no model, once.
    ///
    /// It runs before any draft exists, so it can't delete an attachment the user is about to send.
    private static func prepareStorage(
        stack: PersistenceStack, preferences: UserPreferences, models: PreferencesModelDirectory
    ) async {
        DroppedFiles.sweep()
        try? await stack.sweepAttachments()
        guard !preferences.conversationModelsSaved else { return }
        let choice = await models.defaultChoice()
        if (try? await stack.conversations.saveModelInConversationsWithoutOne(choice)) != nil {
            preferences.conversationModelsSaved = true
        }
    }
}
