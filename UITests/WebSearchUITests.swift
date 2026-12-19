import XCTest

/// Answers that searched the web: citation chips, the Sources button and the sources sheet, as VoiceOver and the
/// user reach them.
///
/// `--seed-chat` adds "iOS 27.3", a ChatGPT answer that cites three pages: apple.com, support.apple.com and
/// macrumors.com, each with a chip after its sentence.
final class WebSearchUITests: XCTestCase {
    private static let largestTextSize = [
        "-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL",
    ]

    /// Scenario: .spec("chat/chip-with-voiceover").
    ///
    /// VoiceOver reads an element's label and traits, so the check is that the chip is one link element labelled
    /// "Source: apple.com", and that activating it opens the page.
    @MainActor
    func testChipWithVoiceOver() {
        let app = openCitedAnswer()

        let chip = app.links["Source: apple.com"]
        XCTAssertTrue(chip.waitForExistence(timeout: 10), "The chip is a link labelled with its site")
        XCTAssertEqual(chip.identifier, "citation.chip")
        XCTAssertEqual(app.links.matching(identifier: "citation.chip").count, 3, "One element per citation")

        chip.tap()

        XCTAssertTrue(Self.safari.wait(for: .runningForeground, timeout: 15), "Activating it opens the page")
    }

    /// A smoke test: tapping a chip leaves IBuddy for the default browser, Safari on the Simulator, on that site.
    ///
    /// That the exact cited address is handed over is `CitationScenarioTests.tappingAChipOpensThePage`.
    @MainActor
    func testTappingAChipOpensThePage() {
        let app = openCitedAnswer()
        let chip = app.links["Source: support.apple.com"]
        XCTAssertTrue(chip.waitForExistence(timeout: 10))

        chip.tap()

        let safari = Self.safari
        XCTAssertTrue(safari.wait(for: .runningForeground, timeout: 15), "The default browser opens")
        let address = safari.descendants(matching: .any)
            .matching(NSPredicate(format: "value CONTAINS %@", "support.apple.com")).firstMatch
        XCTAssertTrue(address.waitForExistence(timeout: 15), "…on the cited page's address")
        XCTAssertEqual(app.state, .runningBackground, "IBuddy didn't open it in a browser of its own")
    }

    /// Scenario: .spec("chat/sources-with-voiceover-and-large-text").
    ///
    /// At the largest accessibility size the Sources button reads "Sources, 3", and each source in the sheet is a
    /// link element that reads its full title and its site. That nothing is truncated is checked by the snapshots
    /// at `.accessibility5` and by the audit, which reports clipped text.
    @MainActor
    func testSourcesWithVoiceOverAndLargeText() throws {
        let app = openCitedAnswer(arguments: Self.largestTextSize)

        let sources = app.buttons["answer.sources"]
        XCTAssertTrue(sources.waitForExistence(timeout: 10))
        if !sources.isHittable { app.scrollViews["chat.messages"].swipeUp() }
        XCTAssertEqual(sources.label, "Sources")
        XCTAssertEqual(sources.value as? String, "3", "VoiceOver reads \"Sources, 3\"")
        sources.tap()

        let rows = app.descendants(matching: .any).matching(identifier: "source.row")
        XCTAssertTrue(rows.firstMatch.waitForExistence(timeout: 10), "The sheet lists the sources")
        let expected = [
            ("Apple expands Siri AI to be even more helpful with 27.3 software updates", "apple.com"),
            ("About iOS 27 Updates", "support.apple.com"),
            ("iOS 27.3: Everything We Know", "macrumors.com"),
        ]
        let sheet = app.descendants(matching: .any)["chat.sources"]
        for (title, site) in expected {
            let row = rows.matching(NSPredicate(format: "label CONTAINS %@ AND label CONTAINS %@", title, site))
                .firstMatch
            if !row.exists { sheet.swipeUp() }
            XCTAssertTrue(row.waitForExistence(timeout: 5), "\(site) reads its full title and its site")
            XCTAssertEqual(row.elementType, .link, "\(site) reads as a link")
        }
        try app.performAccessibilityAudit(for: [.textClipped, .dynamicType])
    }

    // MARK: Helpers

    private static var safari: XCUIApplication { XCUIApplication(bundleIdentifier: "com.apple.mobilesafari") }

    @MainActor
    private func openCitedAnswer(arguments: [String] = []) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = ["--mock-provider", "--in-memory", "--seed-chat"] + arguments
        app.launch()
        let row = app.staticTexts["iOS 27.3"].firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 10), "The cited conversation is in history")
        row.tap()
        XCTAssertTrue(composerField(in: app).waitForExistence(timeout: 10), "It is open")
        return app
    }

    override func tearDown() {
        Self.safari.terminate()
        super.tearDown()
    }
}
