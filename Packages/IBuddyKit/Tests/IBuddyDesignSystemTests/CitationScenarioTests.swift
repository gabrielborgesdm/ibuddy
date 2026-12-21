import Foundation
import IBuddyTestSupport
import SwiftUI
import Testing

@testable import IBuddyDesignSystem

/// How citations in an answer look while it streams and once it's done, and what showing sources loads.
@Suite("Citations in answers", .serialized)
@MainActor
struct CitationScenarioTests {
    /// The spike's recorded answer, as the text deltas OpenAI streamed.
    private func spikeDeltas() throws -> [String] {
        try ChatGPTFixtures.lines("web-search-cited").compactMap { line -> String? in
            guard line.hasPrefix("data: "),
                let object = try JSONSerialization.jsonObject(with: Data(line.dropFirst(6).utf8)) as? [String: Any],
                object["type"] as? String == "response.output_text.delta"
            else { return nil }
            return object["delta"] as? String
        }
    }

    /// What a reader sees of `markdown`: prepared for rendering, then with each complete citation made a chip.
    private func visible(_ markdown: String, isStreaming: Bool) -> (text: String, chips: [String]) {
        let prepared = MarkdownPreparation.prepare(markdown, isStreaming: isStreaming)
        let paragraphs = prepared.components(separatedBy: "\n").map(Citations.extract)
        return (
            paragraphs.map(\.text).joined(separator: "\n"),
            paragraphs.flatMap(\.urls).map(SourceSite.name(of:))
        )
    }

    @Test(.spec("chat/citations-never-look-like-raw-markdown-while-streaming"))
    func citationsNeverLookLikeRawMarkdown() throws {
        // The spike's answer, then a crafted one that cites two pages and splits a citation in awkward places.
        let crafted = [
            "Siri is smarter ", "(", "[apple", ".com](https://www.apple.com/", "ios/?utm_source=openai", ")", ")",
            " and Mail is faster ([support.apple.com](https", "://support.apple.com/122868))", ".",
        ]
        for deltas in [try spikeDeltas(), crafted] {
            #expect(deltas.count > 1)
            var answer = ""
            for delta in deltas {
                answer += delta
                let shown = visible(answer, isStreaming: true)
                for marker in ["](", "([", "http", "utm_source"] {
                    #expect(!shown.text.contains(marker), "After “\(answer)”, the reader sees “\(shown.text)”")
                }
            }
            let done = visible(answer, isStreaming: false)
            #expect(!done.text.contains("]("), "The finished answer has no raw citation")
            #expect(!done.text.contains("http"))
            #expect(!done.chips.isEmpty, "Each citation became a chip once it had fully arrived")
        }
    }

    @Test(.spec("chat/citation-shows-as-a-chip"))
    func citationShowsAsAChip() throws {
        let answer = try spikeDeltas().joined()

        let shown = visible(answer, isStreaming: false)

        #expect(shown.text == "The latest released version is **iOS 27.3**.", "No brackets or address")
        #expect(shown.chips == ["apple.com"], "The sentence ends with a chip that reads apple.com")
    }

    @Test(.spec("chat/tapping-a-chip-opens-the-page"))
    func tappingAChipOpensThePage() throws {
        let answer = try spikeDeltas().joined()
        let cited = try #require(Citations.extract(answer).urls.first)
        var opened: [URL] = []
        let openURL = OpenURLAction { url in
            opened.append(url)
            return .handled
        }

        CitationChip.open(cited, with: openURL)

        #expect(
            opened.map(\.absoluteString) == [
                "https://www.apple.com/newsroom/2026/12/apple-expands-siri-ai-to-be-even-more-helpful-with-27-3-software-updates/?utm_source=openai"
            ],
            "The exact cited address, tracking parameter included, is handed to the system")
    }

    @Test(.spec("chat/chip-names-the-address-s-site"))
    func chipNamesTheAddressesSite() {
        let answer = "Totally official. ([apple.com](https://www.evil.example/apple-newsroom))"

        #expect(visible(answer, isStreaming: false).chips == ["evil.example"], "Not the link text")
    }

    @Test(.spec("chat/ordinary-link-stays-a-link"))
    func ordinaryLinkStaysALink() {
        let answer = "Read [the release notes](https://www.apple.com/ios/notes/) before you update."

        let shown = visible(answer, isStreaming: false)

        #expect(shown.text == answer, "It stays a link with its text")
        #expect(shown.chips.isEmpty, "…not a chip")
    }

    @Test(.spec("security/showing-sources-loads-nothing"))
    func showingSourcesLoadsNothing() async throws {
        let server = try await ConnectionCounter.start()
        defer { server.stop() }
        let pages = try ["article", "", "news?id=1"].map { path in
            try #require(URL(string: server.url(path)))
        }
        let answer = "Cited twice ([site](\(pages[0]))) and once more ([site](\(pages[2])))."

        // What the Sources sheet holds, and the answer with its chips.
        let rendered = RenderedView(
            VStack {
                ForEach(pages, id: \.self) { page in SourceRow(SourceItem(url: page, title: "Page")) {} }
                MarkdownText(answer)
                CitationChip(url: pages[1])
            })
        try await Task.sleep(for: .seconds(1))

        #expect(server.connectionCount == 0, "Nothing was requested until a source is tapped")
        withExtendedLifetime(rendered) {}
    }

    @Test(
        "a note's row has the button trait and no outward arrow, and says what it opens",
        .spec("design-system/note-row-in-sources"))
    func noteRowSemantics() throws {
        let note = SourceItem(sourceID: "n1", kind: .note, title: "Lisbon trip", location: "Return flight")
        let page = SourceItem(url: try #require(URL(string: "https://www.apple.com/newsroom")), title: "News")

        let row = SourceRow.semantics(of: note)

        #expect(row.label == "Lisbon trip, Return flight")
        #expect(!row.isLink, "A note is a button, not a link: it keeps the button trait")
        #expect(row.symbol == "chevron.right", "No outward arrow")
        #expect(SourceRow.semantics(of: page).symbol == "arrow.up.right" && SourceRow.semantics(of: page).isLink)
        #expect(row.hint != SourceRow.semantics(of: page).hint)
    }
}
