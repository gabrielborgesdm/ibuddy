import Testing

@testable import IBuddyServices

@Suite("Text the search model reads")
struct EmbeddedTextTests {
    @Test("the headings and properties come before the passage, without the title the prompt already holds")
    func contextBeforePassage() {
        let pending = PendingEmbedding(
            id: 1, title: "Trip plan", header: "Trip plan \u{203A} Day 2 \u{203A} Lunch \u{00B7} tags: travel",
            text: "Fish near the harbour.")
        #expect(pending.textToEmbed == "Day 2 > Lunch\ntags: travel\nFish near the harbour.")
    }

    @Test("a passage with no headings is its own text")
    func noContext() {
        let pending = PendingEmbedding(id: 1, title: "Trip plan", header: "Trip plan", text: "Fish near the harbour.")
        #expect(pending.textToEmbed == "Fish near the harbour.")
    }
}
