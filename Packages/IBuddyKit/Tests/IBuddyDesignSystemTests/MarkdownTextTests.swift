import Foundation
import IBuddyTestSupport
import SwiftUI
import Testing

@testable import IBuddyDesignSystem

@Suite("MarkdownText: preparation")
struct MarkdownPreparationTests {
    @Test("a remote image becomes a link that shows its alt text")
    func remoteImageBecomesAPlaceholder() {
        let prepared = MarkdownPreparation.prepare(
            "Look: ![a red fox](https://attacker.example/f.png?q=secret)", isStreaming: false)

        #expect(!prepared.contains("!["), "No image syntax is left to load")
        #expect(prepared.contains("a red fox"))
    }

    @Test("an image without alt text still gets a label")
    func imageWithoutAltText() {
        let prepared = MarkdownPreparation.prepare("![](https://attacker.example/f.png)", isStreaming: false)

        #expect(!prepared.contains("!["))
        #expect(prepared.contains("[\u{1F5BC}\u{FE0F} Image](https://attacker.example/f.png)"))
    }

    @Test("image syntax inside a code block is left alone")
    func codeIsLeftAlone() {
        let code = "```\n![x](https://example.com/a.png)\n```"
        #expect(MarkdownPreparation.prepare(code, isStreaming: false) == code)
    }

    @Test("a code block that is still open is closed while streaming")
    func openFenceIsClosed() {
        let prepared = MarkdownPreparation.prepare("Here:\n```swift\nlet x = 1", isStreaming: true)
        #expect(prepared.hasSuffix("let x = 1\n```"))
    }

    @Test("a finished answer is not changed")
    func finishedAnswersAreNotChanged() {
        let text = "Here:\n```swift\nlet x = 1"
        #expect(MarkdownPreparation.prepare(text, isStreaming: false) == text)
    }

    @Test("a closed code block isn't closed twice")
    func closedFenceStaysClosed() {
        let text = "```\ncode\n```\nafter"
        #expect(MarkdownPreparation.prepare(text, isStreaming: true) == text)
    }

    @Test("a bulleted list is passed through as it is")
    func listsPassThrough() {
        let text = "- one\n- two"
        #expect(MarkdownPreparation.prepare(text, isStreaming: false) == text)
    }
}
