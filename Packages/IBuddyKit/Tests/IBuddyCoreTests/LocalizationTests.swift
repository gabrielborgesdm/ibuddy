import IBuddyTestSupport
import Testing

@testable import IBuddyCore

@Suite("Core localization")
struct LocalizationTests {
    @Test("a Core catalog string resolves instead of returning its key")
    func catalogStringResolves() {
        let text = localized("provider.error.cancelled")
        #expect(text == "Stopped.")
    }
}

@Suite("Unavailable reasons")
struct UnavailableReasonMessageTests {
    @Test(.spec("providers/every-unavailable-reason-has-a-message"))
    func everyReasonHasAMessage() {
        for reason in UnavailableReason.allCases {
            #expect(
                reason.userMessage.isEmpty == false && reason.userMessage != reason.userMessageKey,
                "\(reason) resolves to a localized message")
        }
        #expect(UnavailableReason.allCases.count >= 8)
    }
}
