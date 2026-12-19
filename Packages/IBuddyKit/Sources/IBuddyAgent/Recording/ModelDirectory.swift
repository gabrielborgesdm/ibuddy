public import IBuddyCore
public import IBuddyServices

/// Names the models a conversation can use, from the user's settings.
///
/// The turn runner saves the default into a new conversation with its first message, and says which model
/// answered. It knows nothing of Settings, so the app supplies this.
public protocol ModelDirectory: Sendable {
    /// What a new conversation uses: the user's default provider and, for ChatGPT, the model chosen in Settings.
    func defaultChoice() async -> ModelChoice
    /// What a turn that goes to `provider` uses when the conversation saved no model for it, such as a one-turn
    /// offer of ChatGPT in an on-device conversation: the provider's model chosen in Settings.
    func settingsChoice(for provider: ProviderID) async -> ModelChoice
}

/// What the user sent: their text and the files that came with it.
public struct NewUserMessage: Sendable, Hashable {
    /// The typed text.
    ///
    /// It may be empty when there are attachments.
    public var text: String
    /// The attachments, already prepared and kept.
    public var attachments: [InputAttachment]

    /// Creates a message.
    public init(text: String, attachments: [InputAttachment] = []) {
        self.text = text
        self.attachments = attachments
    }
}
