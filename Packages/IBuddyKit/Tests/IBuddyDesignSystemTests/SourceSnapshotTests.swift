#if os(iOS)
    import IBuddyTestSupport
    import SwiftUI
    import Testing

    @testable import IBuddyDesignSystem

    // Dynamic Type sizes only apply on iOS, and the scenarios here are about text size, so these are iOS-only.

    /// Web sources: the rows, the action row with Sources, citation chips, the searching status, and the
    /// confirmation card's reason line.
    @Suite("Source snapshots")
    @MainActor
    struct SourceSnapshotTests {
        private static func url(_ address: String) -> URL {
            guard let url = URL(string: address) else { preconditionFailure("A test address is valid") }
            return url
        }

        private static let rows = [
            SourceItem(
                url: url("https://www.apple.com/newsroom/2026/12/ios-27-3/"),
                title: "Apple expands Siri AI to be even more helpful with 27.3 software updates - Apple"),
            SourceItem(url: url("https://www.apple.com/ios/ios-27/"), title: "iOS 27 - Apple"),
            SourceItem(url: url("https://support.apple.com/en-us/122868"), title: ""),
            SourceItem(
                url: url("https://averyveryveryveryverylonghostnamewithoutanybreaksatall.example/p"),
                title: "Supercalifragilisticexpialidociousandthensomemorelettersthatneverbreak"),
        ]

        private static let threeChips = """
            The latest version is **iOS 27.3**. ([apple.com](https://www.apple.com/newsroom/2026/12/ios-27-3/))

            It adds new Siri features ([support.apple.com](https://support.apple.com/en-us/122868)) and fixes \
            for Mail ([macrumors.com](https://www.macrumors.com/guide/ios-27-3/)).
            """

        private static let chipsInAList = """
            The next eclipses visible in Europe:

            - **2 August 2027**, total, southern Spain ([timeanddate.com](https://www.timeanddate.com/eclipse/solar/2027-august-2))
            - **26 January 2028**, annular, Portugal ([nasa.gov](https://science.nasa.gov/eclipses/future-eclipses/))

            Four sites agree ([apple.com](https://apple.com/a)) ([macrumors.com](https://macrumors.com/b)) \
            ([theverge.com](https://theverge.com/c)) ([9to5mac.com](https://9to5mac.com/d)).

            A long address ([averyveryveryveryverylonghostnamewithoutanybreaksatall.example](https://averyveryveryveryverylonghostnamewithoutanybreaksatall.example/p)).
            """

        private static func actions(sources: Int) -> AnswerActionsContent {
            AnswerActionsContent(
                modelLabel: "GPT-6 Luna", shareText: "x", onCopy: {}, sourceCount: sources,
                onShowSources: sources > 0 ? {} : nil)
        }

        /// The largest accessibility size, where nothing may be cut off.
        private static let largest = [
            Appearance(name: "light-ax5", colorScheme: .light, textSize: .accessibility5),
            Appearance(name: "dark-ax5", colorScheme: .dark, textSize: .accessibility5),
        ]

        // MARK: Scenarios

        /// The row with Sources above the row without, so Copy and Share can be compared: they stay in the same
        /// place, and nothing is truncated.
        @Test(.spec("chat/action-row-with-sources-at-a-large-text-size-on-a-small-iphone"))
        func actionRowAtXXXLargeOn375Points() {
            let rows = VStack(alignment: .leading, spacing: Spacing.xl) {
                AnswerActions(Self.actions(sources: 12))
                AnswerActions(Self.actions(sources: 0))
            }
            assertSnapshots(
                of: rows, named: "action-row-xxxlarge-375",
                in: [
                    Appearance(name: "light", colorScheme: .light, textSize: .xxxLarge),
                    Appearance(name: "dark", colorScheme: .dark, textSize: .xxxLarge),
                ],
                width: 375)
        }

        @Test(.spec("chat/chips-at-the-largest-text-size"))
        func chipsAtTheLargestTextSize() {
            assertSnapshots(of: MarkdownText(Self.threeChips), named: "chips-largest", in: Self.largest)
        }

        /// A long host that starts like another site wraps whole, so its real domain is never cut off.
        @Test("a deceptive long host at the largest text size")
        func deceptiveHostAtTheLargestTextSize() {
            assertSnapshots(
                of: MarkdownText(
                    "Sign in here. ([apple.com](https://apple.com.account-security-update-center.example/login))"),
                named: "chip-deceptive-host", in: Self.largest)
        }

        // MARK: States

        @Test("source rows: a long title, an empty title, a host that doesn't break")
        func sourceRows() {
            let list = VStack(alignment: .leading, spacing: Spacing.m) {
                ForEach(Self.rows) { SourceRow($0) {} }
            }
            assertSnapshots(of: list, named: "source-rows")
            assertSnapshots(of: list, named: "source-rows", in: Self.largest)
        }

        @Test("the searching status, alone and after the first words")
        func searchingStatus() {
            assertSnapshots(
                of: VStack(alignment: .leading, spacing: Spacing.l) {
                    ToolStatusLine("Searching the web…")
                    AnswerLayout(isStreaming: true, showsStreamingMarker: false) {
                        MarkdownText("Let me check the latest version.", isStreaming: true)
                    }
                    ToolStatusLine("Searching the web…")
                }
                .environment(\._accessibilityReduceMotion, true),
                named: "searching")
        }

        @Test("a cited answer with Sources")
        func citedAnswerWithSources() {
            assertSnapshots(
                of: AnswerLayout(isStreaming: false, actions: Self.actions(sources: 3), showsActionRow: true) {
                    MarkdownText(Self.threeChips)
                },
                named: "cited-answer")
        }

        @Test("chips in a list, four chips in a paragraph, a long host")
        func chipsInAList() {
            assertSnapshots(of: MarkdownText(Self.chipsInAList), named: "chips-list")
        }

        @Test("streaming mid-citation, and a stopped answer with sources")
        func streamingAndStopped() {
            assertSnapshots(
                of: VStack(alignment: .leading, spacing: Spacing.l) {
                    AnswerLayout(isStreaming: true, showsStreamingMarker: false) {
                        MarkdownText(
                            "The latest version is **iOS 27.3**. ([apple.com](https://www.app", isStreaming: true)
                    }
                    AnswerLayout(isStreaming: false, actions: Self.actions(sources: 1), showsActionRow: true) {
                        MarkdownText("The latest version is **iOS 27.3**. ([apple.com](https://www.apple.com/ios/))")
                    }
                },
                named: "streaming-and-stopped")
        }

        @Test("a confirmation asked because the turn searched the web")
        func confirmationWithReason() {
            assertSnapshots(
                of: ConfirmationCard(
                    summary: "Add the reminder \u{201C}Watch the eclipse\u{201D}, due 2 August 2027, to Reminders?",
                    asksBecauseOfUntrustedContent: true, allowsAlwaysAllow: false, onApprove: { _ in }, onDeny: {}),
                named: "confirmation-untrusted")
        }
    }
#endif
