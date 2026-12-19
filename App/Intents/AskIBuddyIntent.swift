import AppIntents
import IBuddyAgent
import IBuddyCore

/// "Ask IBuddy": runs a full agent turn from Siri, Shortcuts or Spotlight without opening the app.
///
/// It lives in the app target and goes through the same turn runner, tools and confirmations as the app.
struct AskIBuddyIntent: AppIntent {
    static let title: LocalizedStringResource = "Ask IBuddy"
    static let description = IntentDescription(
        "Ask IBuddy a question or give it a task, and get the answer without opening the app.")
    /// IBuddy reads the user's own data, so the device has to be unlocked first.
    static let authenticationPolicy: IntentAuthenticationPolicy = .requiresAuthentication
    /// Runs in the background, and can move to the foreground when a turn needs the app.
    static var supportedModes: IntentModes { [.background, .foreground(.dynamic)] }

    @Parameter(title: "Prompt", requestValueDialog: "What would you like to ask IBuddy?")
    var prompt: String

    @Dependency var environment: AppEnvironment

    init() {}

    init(prompt: String, environment: AppEnvironment) {
        self.prompt = prompt
        self.environment = environment
    }

    func perform() async throws -> some IntentResult & ReturnsValue<String> & ProvidesDialog {
        // Siri and Shortcuts have their own confirmation UI. Tools that change something ask through it.
        let confirmations = IntentConfirmationPresenter { request in
            try await requestConfirmation(
                actionName: .continue, dialog: IntentDialog(stringLiteral: request.spokenQuestion))
        }
        let result = await environment.quickAction.ask(prompt, confirmations: confirmations)
        if result.continuation != nil, let url = result.continueURL, let link = DeepLink(url: url) {
            do {
                try await continueInForeground(
                    IntentDialog(stringLiteral: result.spokenMessage), alwaysConfirm: true)
                await MainActor.run { environment.router.open(link) }
            } catch {
                // The user chose to stay where they are. The answer is still returned below.
            }
        }
        // Siri would read link addresses aloud. The value keeps them, for Shortcuts.
        return .result(value: result.message, dialog: IntentDialog(stringLiteral: result.spokenMessage))
    }
}
