import AppIntents
import IBuddyCore
import IBuddyPluginSDK
import Testing

@testable import IBuddy

/// The action Siri offers for a confirmation.
@Suite("Intent support: Siri's confirmation action")
struct IntentSupportTests {
    private func request(destructive: Bool) -> ConfirmationRequest {
        ConfirmationRequest(
            toolID: ToolID(pluginID: "ibuddy.calendar", toolName: destructive ? "delete_event" : "add_event"),
            summary: "Do it?", allowsAlwaysAllow: !destructive, isDestructive: destructive)
    }

    @Test(.spec("confirmations/a-delete-confirmation-in-siri-is-marked"))
    func aDeleteConfirmationInSiriIsMarked() {
        let deleting = IntentSupport.action(for: request(destructive: true), otherwise: .continue)
        let adding = IntentSupport.action(for: request(destructive: false), otherwise: .add)
        let asking = IntentSupport.action(for: request(destructive: false), otherwise: .continue)

        // The action is an opaque system object. Its description says whether it is destructive.
        #expect(String(describing: deleting).contains("destructive: YES"), "Siri offers Delete: \(deleting)")
        #expect(String(describing: adding).contains("destructive: NO"), "Adding keeps its own action: \(adding)")
        #expect(String(describing: asking).contains("destructive: NO"), "Ask IBuddy keeps Continue: \(asking)")
        #expect(
            String(describing: asking).contains("Continue") && !String(describing: deleting).contains("Continue"),
            "Delete replaces Continue")
    }
}
