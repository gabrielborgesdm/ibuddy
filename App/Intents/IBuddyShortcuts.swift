import AppIntents

/// The phrases Siri, Spotlight and Shortcuts know IBuddy by.
struct IBuddyShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(
            intent: AskIBuddyIntent(),
            phrases: ["Ask \(.applicationName)", "Ask \(.applicationName) a question", "Tell \(.applicationName)"],
            shortTitle: "Ask IBuddy", systemImageName: "bubble.left.and.text.bubble.right")
        AppShortcut(
            intent: OpenQuickAskIntent(),
            phrases: ["Open \(.applicationName) Quick Ask"], shortTitle: "Quick Ask", systemImageName: "sparkles")
    }
}
