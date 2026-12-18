import AppIntents
import SwiftUI
import WidgetKit

/// A control that opens IBuddy on the Quick Ask panel.
///
/// The user can put it in Control Center or assign it to the Action Button.
struct QuickAskControl: ControlWidget {
    static let kind = "dev.ibuddy.quick-ask"

    var body: some ControlWidgetConfiguration {
        StaticControlConfiguration(kind: Self.kind) {
            ControlWidgetButton(action: OpenQuickAskIntent()) {
                Label("Quick Ask", systemImage: "sparkles")
            }
        }
        .displayName("Quick Ask")
        .description("Open IBuddy ready for a question.")
    }
}
