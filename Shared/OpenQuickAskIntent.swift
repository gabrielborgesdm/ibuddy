import AppIntents
import Foundation

/// Opens the app on the Quick Ask panel, with the keyboard ready.
///
/// This file is compiled into both the app and the widget extension, so the control can run it. It knows the
/// link by its text because the extension doesn't link the agent. `AppTests` checks that the text is the
/// link the app understands.
struct OpenQuickAskIntent: AppIntent {
    static let title: LocalizedStringResource = "Open Quick Ask"
    static let description = IntentDescription("Opens IBuddy ready for you to type a question.")
    static var supportedModes: IntentModes { .background }

    /// The link the app answers by showing Quick Ask.
    static let link = URL(string: "ibuddy://quick-ask") ?? URL(fileURLWithPath: "/")

    func perform() async throws -> some IntentResult & OpensIntent {
        .result(opensIntent: OpenURLIntent(Self.link))
    }
}
