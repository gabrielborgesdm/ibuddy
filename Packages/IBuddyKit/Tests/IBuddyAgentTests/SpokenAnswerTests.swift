import Testing

@testable import IBuddyAgent

@Suite("SpokenAnswer")
struct SpokenAnswerTests {
    @Test(
        "links and addresses are left out of what Siri reads",
        arguments: [
            (
                "The latest version is **iOS 27.3**. ([apple.com](https://www.apple.com/newsroom/?utm_source=openai))",
                "The latest version is **iOS 27.3**."
            ),
            (
                "It adds Siri features ([apple.com](https://apple.com/a)) and fixes Mail.",
                "It adds Siri features and fixes Mail."
            ),
            (
                "Two sources agree ([apple.com](https://apple.com/a)) ([support.apple.com](https://support.apple.com/b)).",
                "Two sources agree."
            ),
            ("Read [the release notes](https://apple.com/notes) first.", "Read the release notes first."),
            ("See https://apple.com/ios for more.", "See for more."),
            ("Details are at https://apple.com/ios.", "Details are at."),
            ("Visit www.apple.com, then come back.", "Visit, then come back."),
            ("No links here, just **bold** text.", "No links here, just **bold** text."),
            ("- First ([a.com](https://a.com))\n- Second", "- First\n- Second"),
        ])
    func plain(answer: String, spoken: String) {
        #expect(SpokenAnswer.plain(answer) == spoken)
    }
}
