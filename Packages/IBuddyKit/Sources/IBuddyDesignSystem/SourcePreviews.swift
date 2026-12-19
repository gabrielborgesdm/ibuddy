#if DEBUG
    import SwiftUI

    private func source(_ address: String, _ title: String) -> SourceItem {
        guard let url = URL(string: address) else { preconditionFailure("A preview address is valid") }
        return SourceItem(url: url, title: title)
    }

    private let previewSources = [
        source(
            "https://www.apple.com/newsroom/2026/12/ios-27-3/",
            "Apple expands Siri AI to be even more helpful with 27.3 software updates - Apple"),
        source("https://www.apple.com/ios/ios-27/", "iOS 27 - Apple"),
        source("https://support.apple.com/en-us/122868", ""),
        source(
            "https://averyveryveryveryverylonghostnamewithoutanybreaksatall.example/p",
            "Supercalifragilisticexpialidociousandthensomemorelettersthatneverbreak"),
    ]

    private let citedAnswer = """
        The latest released version is **iOS 27.3**. ([apple.com](https://www.apple.com/newsroom/2026/12/ios-27-3/?utm_source=openai))

        It adds new Siri features ([apple.com](https://www.apple.com/ios/ios-27/)) and fixes for Mail ([support.apple.com](https://support.apple.com/en-us/122868)).
        """

    private let citedList = """
        The next eclipses visible in Europe:

        - **2 August 2027**, total, southern Spain ([timeanddate.com](https://www.timeanddate.com/eclipse/solar/2027-august-2))
        - **26 January 2028**, annular, Portugal ([nasa.gov](https://science.nasa.gov/eclipses/future-eclipses/))
        - **22 July 2028**, partial ([eclipsewise.com](https://eclipsewise.com/solar/SEnext.html))
        """

    private let fourChips = """
        Four sites agree on the date ([apple.com](https://apple.com/a)) ([macrumors.com](https://macrumors.com/b)) ([theverge.com](https://theverge.com/c)) ([9to5mac.com](https://9to5mac.com/d)).
        """

    private let longHostChip = """
        A page with a long address ([averyveryveryveryverylonghostnamewithoutanybreaksatall.example](https://averyveryveryveryverylonghostnamewithoutanybreaksatall.example/p)).
        """

    #Preview("Sources: rows") {
        List(previewSources) { item in SourceRow(item) {} }
    }

    #Preview("Sources: rows, dark, largest text") {
        List(previewSources) { item in SourceRow(item) {} }
            .preferredColorScheme(.dark)
            .dynamicTypeSize(.accessibility3)
    }

    #Preview("Searching the web") {
        VStack(alignment: .leading, spacing: Spacing.l) {
            ToolStatusLine("Searching the web…")
            AnswerLayout(isStreaming: true, showsStreamingMarker: false) {
                MarkdownText("Let me check the latest version.", isStreaming: true)
            }
            ToolStatusLine("Searching the web…")
        }
        .padding(Spacing.l)
    }

    #Preview("Answer: cited, with Sources") {
        ScrollView {
            AnswerLayout(
                isStreaming: false,
                actions: AnswerActionsContent(
                    modelLabel: "GPT-6 Luna", shareText: citedAnswer, onCopy: {}, sourceCount: 3, onShowSources: {}),
                showsActionRow: true
            ) { MarkdownText(citedAnswer) }
            .padding(Spacing.l)
        }
    }

    #Preview("Answer: cited, dark, largest text") {
        ScrollView {
            AnswerLayout(
                isStreaming: false,
                actions: AnswerActionsContent(
                    modelLabel: "GPT-6 Luna", shareText: citedAnswer, onCopy: {}, sourceCount: 3, onShowSources: {}),
                showsActionRow: true
            ) { MarkdownText(citedAnswer) }
            .padding(Spacing.l)
        }
        .preferredColorScheme(.dark)
        .dynamicTypeSize(.accessibility3)
    }

    #Preview("Answer: action row, xxxLarge, 375 points") {
        AnswerActions(
            AnswerActionsContent(
                modelLabel: "GPT-6 Luna Thinking", shareText: "x", onCopy: {}, sourceCount: 12, onShowSources: {})
        )
        .padding(Spacing.l)
        .frame(width: 375)
        .dynamicTypeSize(.xxxLarge)
    }

    #Preview("Answer: chips in a list, four chips, a long host") {
        ScrollView {
            VStack(alignment: .leading, spacing: Spacing.xl) {
                MarkdownText(citedList)
                MarkdownText(fourChips)
                MarkdownText(longHostChip)
            }
            .padding(Spacing.l)
        }
    }

    #Preview("Answer: streaming mid-citation, stopped with sources") {
        VStack(alignment: .leading, spacing: Spacing.l) {
            AnswerLayout(isStreaming: true) {
                MarkdownText("The latest version is **iOS 27.3**. ([apple.com](https://www.app", isStreaming: true)
            }
            AnswerLayout(
                isStreaming: false,
                actions: AnswerActionsContent(
                    modelLabel: "GPT-6 Luna", shareText: "x", onCopy: {}, sourceCount: 1, onShowSources: {}),
                showsActionRow: true
            ) { MarkdownText("The latest version is **iOS 27.3**. ([apple.com](https://www.apple.com/ios/))") }
        }
        .padding(Spacing.l)
    }
#endif
