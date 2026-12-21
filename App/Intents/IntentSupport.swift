import AppIntents
import IBuddyAgent
import IBuddyCore

/// What every intent that runs a turn shares: how Siri is asked, and how a turn continues in the app.
enum IntentSupport {
    /// The action Siri offers for `request`.
    ///
    /// A request that names its action gets it: "Send" and "Don't send", "Save Draft" and "Don't save", "Add" and
    /// "Don't add", and a deletion gets a destructive "Delete" and "Don't delete". Everything else gets `action`, which
    /// is `.continue` for "Ask IBuddy" and `.add` for adding an event.
    static func action(
        for request: ConfirmationRequest, otherwise action: ConfirmationActionName
    ) -> ConfirmationActionName {
        switch request.action {
        case .send:
            return .custom(
                acceptLabel: "Send", acceptAlternatives: [], denyLabel: "Don't send", denyAlternatives: [],
                destructive: false)
        case .saveDraft:
            return .custom(
                acceptLabel: "Save Draft", acceptAlternatives: [], denyLabel: "Don't save", denyAlternatives: [],
                destructive: false)
        case .add:
            return .custom(
                acceptLabel: "Add", acceptAlternatives: [], denyLabel: "Don't add", denyAlternatives: [],
                destructive: false)
        case .change:
            return .custom(
                acceptLabel: "Change", acceptAlternatives: [], denyLabel: "Don't change", denyAlternatives: [],
                destructive: false)
        case .create:
            return .custom(
                acceptLabel: "Create", acceptAlternatives: [], denyLabel: "Don't create", denyAlternatives: [],
                destructive: false)
        case .save:
            return .custom(
                acceptLabel: "Save", acceptAlternatives: [], denyLabel: "Don't save", denyAlternatives: [],
                destructive: false)
        case .remove:
            return .custom(
                acceptLabel: "Remove", acceptAlternatives: [], denyLabel: "Don't remove", denyAlternatives: [],
                destructive: true)
        case .delete:
            return deleteAction
        case .allow:
            return request.isDestructive ? deleteAction : action
        }
    }

    private static let deleteAction = ConfirmationActionName.custom(
        acceptLabel: "Delete", acceptAlternatives: [], denyLabel: "Don't delete", denyAlternatives: [],
        destructive: true)

    /// Whether `action(for:otherwise:)` gives the destructive action for `request`.
    static func isDestructiveAction(for request: ConfirmationRequest) -> Bool {
        request.isDestructive || request.action == .delete || request.action == .remove
    }

    /// Moves a turn that needs the app into the app: Siri offers to continue, and the conversation opens there.
    ///
    /// - Parameters:
    ///   - result: What the turn produced.
    ///   - environment: The running app's services.
    ///   - spoken: What Siri says when it offers to continue, or `nil` for the answer and IBuddy's own line.
    ///   - continueInForeground: Asks Siri to continue in the app, and throws when the user stays.
    /// - Returns: Whether the turn continues in the app.
    @discardableResult
    static func continueInApp(
        _ result: QuickActionResult, environment: AppEnvironment, spoken: String? = nil,
        continueInForeground: (IntentDialog) async throws -> Void
    ) async -> Bool {
        guard result.continuation != nil, let url = result.continueURL, let link = DeepLink(url: url) else {
            return false
        }
        do {
            try await continueInForeground(IntentDialog(stringLiteral: spoken ?? result.spokenMessage))
            await MainActor.run { environment.router.open(link) }
            return true
        } catch {
            // The user chose to stay where they are. The answer is still returned.
            return false
        }
    }
}
