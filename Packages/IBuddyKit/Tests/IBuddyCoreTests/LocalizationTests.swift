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
