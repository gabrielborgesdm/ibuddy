public import IBuddyPluginSDK

/// Lets the assistant read and add the user's reminders.
///
/// This is the reference plugin: new plugins are modelled on it.
public struct RemindersPlugin: IBuddyPlugin {
    public static let manifest = PluginManifest(
        id: "ibuddy.reminders", name: "Reminders", version: SemanticVersion(1, 0, 0),
        summary: "Read your reminders and add new ones.", category: .productivity,
        routingHints: RoutingHints(
            keywords: ["reminder", "reminders", "remind", "todo", "to-do", "shopping list", "groceries"],
            examplePhrases: [
                "what's on my reminders?", "remind me to buy milk tomorrow at 9", "add eggs to my Groceries list",
                "what's due today?",
            ]),
        permissions: [.reminders], dataPolicy: .unrestricted)

    private let store: any ReminderStore
    private let permissions: any PermissionsBroker

    /// Creates the plugin over the user's real reminders.
    public init(context: any PluginContext) {
        self.init(context: context, store: EventKitReminderStore())
    }

    /// Creates the plugin over `store`.
    public init(context: any PluginContext, store: any ReminderStore) {
        self.store = store
        self.permissions = context.permissions
    }

    /// A registration of the plugin over `store`, for tests and previews.
    public static func registration(store: any ReminderStore) -> PluginRegistration {
        PluginRegistration(manifest: manifest) { Self(context: $0, store: store) }
    }

    public func tools() async -> [any AssistantTool] {
        [
            ListRemindersTool(store: store, permissions: permissions),
            AddReminderTool(store: store, permissions: permissions),
        ]
    }

    public func renderers() -> [any ResultRenderer] { [RemindersRenderer()] }
}
