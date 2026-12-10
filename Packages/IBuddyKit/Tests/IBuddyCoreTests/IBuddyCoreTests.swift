import IBuddyCore
import Testing

// Placeholder so the test target exists from day one. Real tests arrive with `add-project-foundation`,
// written test-first from its spec scenarios (see docs/TESTING.md).
@Suite("IBuddyCore")
struct IBuddyCoreTests {
    @Test("module links")
    func moduleLinks() {
        #expect(Bool(true))
    }
}
