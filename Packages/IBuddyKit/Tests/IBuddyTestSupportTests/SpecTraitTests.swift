import IBuddyTestSupport
import Testing

@Suite("SpecTrait")
struct SpecTraitTests {
    @Test(
        "accepts <capability>/<scenario-slug>",
        arguments: ["confirmations/untrusted-content-forces-confirmation", "chat/quick-ask-saved-to-history", "a/b"]
    )
    func acceptsValidIDs(_ id: String) {
        #expect(SpecTrait.isValid(id))
    }

    @Test(
        "rejects malformed identifiers",
        arguments: [
            "", "chat", "chat/", "/slug", "Chat/slug", "chat/Slug", "chat/-slug", "chat/slug-", "chat/a--b", "a/b/c",
            "chat/sl ug",
        ]
    )
    func rejectsInvalidIDs(_ id: String) {
        #expect(!SpecTrait.isValid(id))
    }

    @Test("slug matches the rule used by check-spec-coverage.swift")
    func slugRule() {
        #expect(
            SpecTrait.slug(fromTitle: "Untrusted content forces confirmation")
                == "untrusted-content-forces-confirmation")
        #expect(SpecTrait.slug(fromTitle: "  Quick Ask: saved to history!  ") == "quick-ask-saved-to-history")
        #expect(SpecTrait.slug(fromTitle: "Step limit (8) reached") == "step-limit-8-reached")
        #expect(SpecTrait.slug(fromTitle: "Café opens") == "caf-opens")
    }

    @Test("the .spec(_:) trait carries its identifier")
    func traitCarriesID() {
        // A variable rather than a literal, so check-spec-coverage.swift doesn't count it as a real tag.
        let id = "chat/quick-ask-saved-to-history"
        let trait: SpecTrait = .spec(id)
        #expect(trait.scenarioID == id)
        #expect(!trait.isRecursive)
    }
}
