import Foundation
import IBuddyAgent
import IBuddyCore
import IBuddyServices

/// Names the models from the user's settings and the ChatGPT account.
///
/// A new conversation starts with the default provider and, for ChatGPT, the model chosen in Settings. The turn
/// runner saves that with the conversation's first message.
struct PreferencesModelDirectory: ModelDirectory {
    let preferences: UserPreferences
    let chatGPT: any ChatGPTAccountControlling

    func defaultChoice() async -> ModelChoice {
        await settingsChoice(for: preferences.defaultProviderID ?? .appleOnDevice)
    }

    func settingsChoice(for provider: ProviderID) async -> ModelChoice {
        guard provider == .chatGPT else { return ModelChoice(providerID: provider.rawValue) }
        let slug = await chatGPT.chosenModelID()
        let name = await chatGPT.availableModels().first { $0.id == slug }?.displayName
        return ModelChoice(providerID: provider.rawValue, modelID: slug, displayName: name)
    }
}
