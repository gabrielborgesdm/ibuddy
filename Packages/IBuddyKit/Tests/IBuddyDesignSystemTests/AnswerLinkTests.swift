import Foundation
import IBuddyTestSupport
import Testing

@testable import IBuddyDesignSystem

@Suite("Links in answers")
struct AnswerLinkTests {
    @Test(.spec("security/answer-link-with-an-app-scheme-doesn-t-open"))
    func appSchemeLinkDoesNotOpen() throws {
        let answer = """
            [Open settings](ibuddy://settings), [run this](javascript:alert), [Shortcuts](shortcuts://run-shortcut?name=x)
            [Apple](https://apple.com), [write](mailto:ana@example.test), [call](tel:+351210000000)
            """

        let prepared = MarkdownPreparation.prepare(answer, isStreaming: false)

        for scheme in ["ibuddy:", "javascript:", "shortcuts:"] {
            #expect(!prepared.contains(scheme), "The \(scheme) link is plain text")
        }
        #expect(prepared.contains("Open settings, run this, Shortcuts"), "Its text stays")
        #expect(prepared.contains("[Apple](https://apple.com)"))
        #expect(prepared.contains("[write](mailto:ana@example.test)"), "The system confirms before sending")
        #expect(prepared.contains("[call](tel:+351210000000)"), "The system confirms before calling")

        // A link markdown writes some other way, such as an autolink, doesn't open either.
        for address in ["ibuddy://settings", "javascript:alert(1)", "shortcuts://run-shortcut", "file:///etc"] {
            let url = try #require(URL(string: address))
            #expect(!MarkdownPreparation.opens(url), "\(address)")
        }
        for address in ["https://apple.com", "HTTP://apple.com", "mailto:a@b.test", "tel:112"] {
            let url = try #require(URL(string: address))
            #expect(MarkdownPreparation.opens(url), "\(address)")
        }
    }

    @Test(
        "the last line hides a link that is still arriving",
        arguments: [
            ("It's iOS 27.3. ([apple.com](https://www.app", "It's iOS 27.3."),
            ("It's iOS 27.3. ([apple", "It's iOS 27.3."),
            ("It's iOS 27.3. ([apple.com](https://apple.com))", "It's iOS 27.3. ([apple.com](https://apple.com))"),
            ("Read [the notes](https://apple.com/no", "Read the notes"),
            ("Read [the no", "Read the no"),
            ("Read [the notes](https://apple.com/notes) first", "Read [the notes](https://apple.com/notes) first"),
            ("Write to [Ana](mailto:ana@exa", "Write to Ana"),
        ])
    func unfinishedLink(line: String, shown: String) {
        #expect(MarkdownPreparation.prepare(line, isStreaming: true) == shown)
    }

    @Test("only the last line is still arriving, and a finished answer is left as written")
    func onlyTheLastLine() {
        let text = "First ([a.com](https://a.com))\nSecond ([b.com](https://b.c"
        #expect(MarkdownPreparation.prepare(text, isStreaming: true) == "First ([a.com](https://a.com))\nSecond")
        #expect(MarkdownPreparation.prepare(text, isStreaming: false) == text)
    }
}

@Suite("Citations")
struct CitationsTests {
    private func url(_ address: String) throws -> URL { try #require(URL(string: address)) }

    @Test("one citation becomes a chip, and the space before it goes with it")
    func oneCitation() throws {
        let (text, urls) = Citations.extract(
            "It's **iOS 27.3**. ([apple.com](https://www.apple.com/ios/?utm_source=openai))")
        #expect(text == "It's **iOS 27.3**.")
        #expect(urls == [try url("https://www.apple.com/ios/?utm_source=openai")])
    }

    @Test("two citations keep their order, and the text between them stays")
    func twoCitations() throws {
        let (text, urls) = Citations.extract(
            "Siri is smarter ([apple.com](https://apple.com/a)) and Mail is faster ([support.apple.com](https://support.apple.com/b))."
        )
        #expect(text == "Siri is smarter and Mail is faster.")
        #expect(urls == [try url("https://apple.com/a"), try url("https://support.apple.com/b")])
    }

    @Test("the same address cited twice makes one chip")
    func sameAddressTwice() throws {
        let (text, urls) = Citations.extract("A ([x.com](https://x.com/p)) B ([x.com](https://x.com/p))")
        #expect(text == "A B")
        #expect(urls == [try url("https://x.com/p")])
    }

    @Test("a link mid-sentence, and a citation that isn't on the web, are left alone")
    func linksLeftAlone() {
        let link = "Read [the notes](https://apple.com/notes) first."
        #expect(Citations.extract(link) == (link, []))
        let app = "Open it ([settings](ibuddy://settings))"
        #expect(Citations.extract(app).text == app, "A non-web citation stays text, which the rewrite then neutralizes")
        #expect(Citations.extract(app).urls.isEmpty)
    }

    @Test("a citation inside a list item is found in that item's text")
    func citationInAListItem() throws {
        let (text, urls) = Citations.extract(
            "Totality crosses Spain ([timeanddate.com](https://www.timeanddate.com/e))")
        #expect(text == "Totality crosses Spain")
        #expect(urls.map(\.host) == ["www.timeanddate.com"])
    }

    @Test("text without citations is unchanged")
    func noCitations() {
        #expect(Citations.extract("Just **text** (with a note).") == ("Just **text** (with a note).", []))
    }
}
