#if DEBUG
    internal import Foundation
    public import IBuddyCore

    /// Scripted answers that search the web, so the agent and the chat screen can be tried without OpenAI.
    ///
    /// Give them to a ``MockProvider`` whose capabilities support web search.
    extension MockResponse {
        /// One search, then an answer that cites one page, the way ChatGPT answers a question about today.
        public static var searchThenCitedAnswer: Self {
            search("latest iOS version").followed(
                by: Self(steps: [
                    .text("The latest released version is **iOS 27.3**. "),
                    .text("([apple.com](\(WebCitation.previewApple.url.absoluteString)))"),
                    .citation(.previewApple),
                ]))
        }

        /// Three searches in a row, which the chat shows as one step, then a cited answer.
        public static var threeSearches: Self {
            search("iOS 27.3 release notes").followed(by: .search("iOS 27.3 Siri changes")).followed(by: .search(nil))
                .followed(
                    by: Self(steps: [
                        .text("iOS 27.3 adds new Siri features "),
                        .text("([apple.com](\(WebCitation.previewApple.url.absoluteString))) "),
                        .citation(.previewApple),
                        .text("and fixes for Mail "),
                        .text("([support.apple.com](\(WebCitation.previewSupport.url.absoluteString)))."),
                        .citation(.previewSupport),
                    ]))
        }

        /// A sentence, then a search, then the rest of the answer.
        public static var sentenceThenSearch: Self {
            Self(steps: [.text("Let me check the latest version. ")]).followed(by: .search("latest iOS version"))
                .followed(
                    by: Self(steps: [
                        .text("It's **iOS 27.3**. "),
                        .text("([apple.com](\(WebCitation.previewApple.url.absoluteString)))"),
                        .citation(.previewApple),
                    ]))
        }

        /// A search and a citation, a reminder tool call, then another citation in the answer after the tool.
        ///
        /// Two responses: the first ends with the tool call, the second answers after its result.
        public static var searchCitationToolCitation: [Self] {
            [
                search("next total solar eclipse in Europe").followed(
                    by: Self(steps: [
                        .text("The next one is on 2 August 2027 "),
                        .text("([nasa.gov](\(WebCitation.previewEclipse.url.absoluteString))). "),
                        .citation(.previewEclipse),
                        .toolCall(
                            name: "reminders.createReminder",
                            arguments: .object(["title": .string("Watch the eclipse"), "due": .string("2027-08-02")])),
                    ])),
                Self(steps: [
                    .text("I added a reminder. Totality crosses southern Spain "),
                    .text("([timeanddate.com](\(WebCitation.previewTimeAndDate.url.absoluteString))))."),
                    .citation(.previewTimeAndDate),
                ]),
            ]
        }
    }

    extension WebCitation {
        /// A citation made from a known-good address, for scripts and previews.
        public static func preview(_ address: String, _ title: String) -> Self {
            guard let url = URL(string: address), let citation = Self(url: url, title: title) else {
                preconditionFailure("A preview citation is a valid web address")
            }
            return citation
        }

        static let previewApple = preview(
            "https://www.apple.com/newsroom/2026/12/ios-27-3/?utm_source=openai",
            "Apple expands Siri AI to be even more helpful with 27.3 software updates - Apple")
        static let previewSupport = preview(
            "https://support.apple.com/en-us/122868?utm_source=openai", "About iOS 27 Updates - Apple Support")
        static let previewEclipse = preview(
            "https://science.nasa.gov/eclipses/future-eclipses/?utm_source=openai", "Future Eclipses - NASA Science")
        static let previewTimeAndDate = preview(
            "https://www.timeanddate.com/eclipse/solar/2027-august-2?utm_source=openai",
            "Total Solar Eclipse on 2 August 2027")
    }
#endif
