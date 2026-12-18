import Testing

@testable import IBuddyDesignSystem

@Suite("DesignSystem localization")
struct LocalizationTests {
    @Test("a DesignSystem catalog string resolves instead of returning its key")
    func catalogStringResolves() {
        #expect(DSString.resolve("composer.send") == "Send")
    }
}
