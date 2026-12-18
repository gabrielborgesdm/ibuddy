import Foundation
import IBuddyTestSupport
import Testing

@testable import IBuddyCore

@Suite("DictationInsertion")
struct DictationInsertionTests {
    private let english = Locale(identifier: "en_US")

    /// Joins `insert` over the part of `text` selected by `select` (or at the end, when it is `nil`).
    private func join(
        _ text: String, select: String? = nil, at cursor: Int? = nil, insert: String, locale: Locale? = nil
    ) -> DictationInsertion.Result {
        let range: Range<String.Index>
        if let select, let found = text.range(of: select) {
            range = found
        } else if let cursor {
            let index = text.index(text.startIndex, offsetBy: cursor)
            range = index..<index
        } else {
            range = text.endIndex..<text.endIndex
        }
        return DictationInsertion.join(text: text, range: range, insert: insert, locale: locale ?? english)
    }

    @Test(.spec("dictation/dictation-inserts-at-the-cursor-with-a-joining-space"))
    func insertsWithJoiningSpace() {
        let result = join("Book a table", insert: "for two")
        #expect(result.text == "Book a table for two")
        #expect(result.text[result.cursor...].isEmpty)
    }

    @Test(.spec("dictation/dictation-replaces-a-selection"))
    func replacesSelection() {
        let result = join("Meet at noon", select: "noon", insert: "three")
        #expect(result.text == "Meet at three")
    }

    @Test(.spec("dictation/no-joining-space-for-japanese"))
    func noSpaceForJapanese() {
        let result = join("明日", insert: "会議", locale: Locale(identifier: "ja_JP"))
        #expect(result.text == "明日会議")
    }

    @Test("adds no space after whitespace, brackets or quotes")
    func noSpaceAfterOpeners() {
        #expect(join("Hello ", insert: "there").text == "Hello there")
        #expect(join("Hello\n", insert: "there").text == "Hello\nthere")
        #expect(join("(", insert: "note").text == "(note")
        #expect(join("[", insert: "x").text == "[x")
        #expect(join("“", insert: "Hi").text == "“Hi")
        #expect(join("He said \"", insert: "hi").text == "He said \"hi")
        #expect(join("¿", insert: "Qué").text == "¿Qué")
    }

    @Test("adds a space after the insert before a letter or digit, not before punctuation")
    func spaceAfter() {
        #expect(join("Call  today", at: 5, insert: "Ana").text == "Call Ana today")
        #expect(join("ab", at: 1, insert: "X").text == "a X b")
        #expect(join("Total 5", at: 6, insert: "x").text == "Total x 5")
        #expect(join("Hello.", at: 5, insert: "there").text == "Hello there.")
    }

    @Test("an empty draft takes the insert as it is, and an empty insert changes nothing")
    func emptyCases() {
        #expect(join("", insert: "Hello").text == "Hello")
        #expect(join("Hello", insert: "").text == "Hello")
        #expect(join("Hello", select: "ell", insert: "").text == "Ho")
    }

    @Test("keeps capitalization and punctuation, and doubles no space")
    func keepsRecognizedText() {
        #expect(join("Ok", insert: "Call Ana.").text == "Ok Call Ana.")
        #expect(join("Ok ", insert: " call").text == "Ok  call")
        #expect(join("Ok", insert: "call ").text == "Ok call ")
    }

    @Test("an emoji before the cursor still gets a space")
    func emoji() {
        #expect(join("Nice 👍", insert: "thanks").text == "Nice 👍 thanks")
        #expect(join("👍", insert: "thanks").text == "👍 thanks")
    }

    @Test(
        "puts the cursor after the insert, even in the middle of the draft",
        arguments: [
            ("Call  today", 5, "Ana", "Call Ana today", "Call Ana"),
            ("Hello", 5, "there", "Hello there", "Hello there"),
        ])
    func cursor(text: String, at: Int, insert: String, expected: String, upToCursor: String) {
        let result = join(text, at: at, insert: insert)
        #expect(result.text == expected)
        #expect(String(result.text[..<result.cursor]) == upToCursor)
    }

    @Test("adds no spaces for languages written without them", arguments: ["zh", "yue", "th", "lo", "km", "my", "ja"])
    func spacelessLanguages(code: String) {
        let locale = Locale(identifier: code)
        #expect(join("ab", at: 1, insert: "cd", locale: locale).text == "acdb")
        #expect(join("ab", insert: "cd", locale: locale).text == "abcd")
    }

    @Test("a language with a region still counts as its language", arguments: ["zh_TW", "zh-Hans_CN", "th_TH"])
    func spacelessWithRegion(identifier: String) {
        #expect(join("ab", insert: "cd", locale: Locale(identifier: identifier)).text == "abcd")
    }

    @Test("append adds at the end")
    func append() {
        #expect(DictationInsertion.append("two", to: "Table for", locale: english).text == "Table for two")
    }
}

@Suite("DictationLanguage")
struct DictationLanguageTests {
    @Test("the id is a BCP-47 identifier that round-trips")
    func identifier() {
        let language = DictationLanguage(Locale(identifier: "pt_BR"))
        #expect(language.id == "pt-BR")
        #expect(DictationLanguage(identifier: language.id) == language)
    }

    @Test("matches by either name and by code, ignoring case and accents")
    func matching() {
        let language = DictationLanguage(identifier: "pt-BR")
        #expect(language.matches("pt-br"))
        #expect(language.matches("PORTUGUÊS"))
        #expect(language.matches("portugues"))
        #expect(language.matches(""))
        #expect(!language.matches("french"))
    }

    @Test("shows the native name only when it differs")
    func nativeName() {
        #expect(DictationLanguage(identifier: "pt-BR").nativeName.localizedCaseInsensitiveContains("português"))
        #expect(DictationLanguage(identifier: "pt-BR").shortCode == "PT")
    }
}
