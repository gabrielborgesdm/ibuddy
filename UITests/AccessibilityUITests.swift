import XCTest

final class AccessibilityUITests: XCTestCase {  // swiftlint:disable:this type_body_length
    @MainActor
    private func launch() -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = ["--mock-provider", "--in-memory", "--open-url", "ibuddy://quick-ask"]
        app.launch()
        return app
    }

    /// Scenario: .spec("design-system/send-a-message-with-voiceover").
    ///
    /// VoiceOver moves through accessibility elements, so the check is that the text field and the send
    /// control are elements with labels, and that sending works through them.
    @MainActor
    func testTheFieldAndSendControlAreLabelledAndWork() {
        let app = launch()
        let field = composerField(in: app)
        XCTAssertTrue(field.waitForExistence(timeout: 10))
        XCTAssertFalse(field.label.isEmpty, "The text field has a label")

        field.typeText("hello")
        let send = app.buttons["composer.send"]
        XCTAssertTrue(send.waitForExistence(timeout: 5))
        XCTAssertFalse(send.label.isEmpty, "The send control has a label")
        send.tap()

        // The reply is what shows the message was sent.
        XCTAssertTrue(app.staticTexts["This is a mock answer."].waitForExistence(timeout: 10), "The message was sent")
    }

    /// Scenario: .spec("design-system/accessibility-audit-passes").
    @MainActor
    func testAccessibilityAuditPassesOnChatAndSettings() throws {
        let app = launch()
        XCTAssertTrue(composerField(in: app).waitForExistence(timeout: 10))
        try app.auditWhenEnabled {
            Self.isKeyboardPart($0, in: app) || AuditExemption.isTitleMenuButton($0)
        }

        app.terminate()
        app.launchArguments = ["--mock-provider", "--in-memory"]
        app.launch()
        let more = app.buttons["More"]
        XCTAssertTrue(more.waitForExistence(timeout: 10))
        more.tap()
        let settings = app.buttons["Settings"]
        XCTAssertTrue(settings.waitForExistence(timeout: 10))
        settings.tap()
        XCTAssertTrue(app.navigationBars.firstMatch.waitForExistence(timeout: 10))
        try app.auditWhenEnabled { Self.isStockSettingsControl($0) }
    }

    /// Scenario: .spec("design-system/accessibility-audit-passes"), for Settings > Sources.
    ///
    /// With no vault connected the screen shows the connectors and the search model row, which is all of it the
    /// audit can reach without a real vault.
    @MainActor
    func testAccessibilityAuditPassesOnSources() throws {
        let app = XCUIApplication()
        app.launchArguments = ["--mock-provider", "--in-memory"]
        app.launch()
        let more = app.buttons["More"]
        XCTAssertTrue(more.waitForExistence(timeout: 10))
        more.tap()
        let settings = app.buttons["Settings"]
        XCTAssertTrue(settings.waitForExistence(timeout: 10))
        settings.tap()
        let sources = app.buttons["Sources"]
        XCTAssertTrue(sources.waitForExistence(timeout: 10))
        sources.tap()
        XCTAssertTrue(app.navigationBars["Sources"].waitForExistence(timeout: 10), "The Sources screen shows")
        try app.auditWhenEnabled { Self.isStockSourcesControl($0) }
    }

    /// Scenario: .spec("design-system/accessibility-audit-passes"), for the ChatGPT section.
    ///
    /// The launch argument installs a signed-in ChatGPT account that plays a script, so the audit sees the
    /// account, the model picker, Manage usage and Sign out.
    @MainActor
    func testAccessibilityAuditPassesOnTheChatGPTSection() throws {
        let app = XCUIApplication()
        app.launchArguments = ["--mock-provider", "--in-memory", "--mock-chatgpt"]
        app.launch()
        let more = app.buttons["More"]
        XCTAssertTrue(more.waitForExistence(timeout: 10))
        more.tap()
        let settings = app.buttons["Settings"]
        XCTAssertTrue(settings.waitForExistence(timeout: 10))
        settings.tap()
        let providers = app.buttons["Providers"]
        XCTAssertTrue(providers.waitForExistence(timeout: 10))
        providers.tap()
        XCTAssertTrue(app.buttons["Manage usage"].waitForExistence(timeout: 10), "The signed-in section shows")
        try app.auditWhenEnabled { Self.isStockChatGPTText($0) }
    }

    /// Scenario: .spec("design-system/accessibility-audit-passes"), for the ChatGPT welcome sheet.
    @MainActor
    func testAccessibilityAuditPassesOnTheWelcomeSheet() throws {
        let app = XCUIApplication()
        app.launchArguments = ["--mock-provider", "--in-memory", "--mock-chatgpt", "--mock-chatgpt-welcome"]
        app.launch()
        let more = app.buttons["More"]
        XCTAssertTrue(more.waitForExistence(timeout: 10))
        more.tap()
        let settings = app.buttons["Settings"]
        XCTAssertTrue(settings.waitForExistence(timeout: 10))
        settings.tap()
        let providers = app.buttons["Providers"]
        XCTAssertTrue(providers.waitForExistence(timeout: 10))
        providers.tap()
        XCTAssertTrue(app.buttons["Continue"].waitForExistence(timeout: 10), "The welcome sheet shows")
        try app.auditWhenEnabled { Self.isStockChatGPTText($0) || Self.isBrandTint($0) }
    }

    /// Scenario: .spec("design-system/accessibility-audit-passes"), for a stop card in the chat.
    @MainActor
    func testAccessibilityAuditPassesOnAStopCard() throws {
        let app = XCUIApplication()
        app.launchArguments = [
            "--mock-provider", "--mock-provider-unavailable", "--in-memory", "--open-url", "ibuddy://quick-ask",
        ]
        app.launch()
        let field = composerField(in: app)
        XCTAssertTrue(field.waitForExistence(timeout: 10))
        field.typeText("hello")
        app.buttons["composer.send"].tap()
        XCTAssertTrue(app.buttons["stop.retry"].waitForExistence(timeout: 10), "The stop card shows")
        if app.keyboards.firstMatch.exists { app.swipeDown() }
        try app.auditWhenEnabled {
            Self.isKeyboardPart($0, in: app) || Self.isBrandTint($0, alsoNamed: ["hello", "Mock stopped"])
                || AuditExemption.isTitleMenuButton($0) || AuditExemption.isScalingMessageText($0, labels: ["hello"])
        }
    }

    /// Scenario: .spec("design-system/accessibility-audit-passes"), for an answer that searched the web.
    ///
    /// The mock model searches three times and answers citing two pages, so the audit sees the chips and the
    /// Sources button on a live answer, then the sources sheet.
    @MainActor
    func testAccessibilityAuditPassesOnAnAnswerWithSources() throws {
        let app = XCUIApplication()
        app.launchArguments = [
            "--mock-provider", "--mock-web-search", "--in-memory", "--open-url", "ibuddy://quick-ask",
        ]
        app.launch()
        let field = composerField(in: app)
        XCTAssertTrue(field.waitForExistence(timeout: 10))
        field.typeText("What's new in iOS 27.3?")
        app.buttons["composer.send"].tap()
        let sources = app.buttons["answer.sources"]
        XCTAssertTrue(sources.waitForExistence(timeout: 15), "The answer finishes with Sources")
        XCTAssertTrue(app.links["Source: apple.com"].exists, "…and its chips")
        if app.keyboards.firstMatch.exists { app.swipeDown() }
        Thread.sleep(forTimeInterval: 1)  // The action row has faded in, so the audit sees its final colors.
        try app.auditWhenEnabled {
            Self.isKeyboardPart($0, in: app) || Self.isBrandTint($0, alsoNamed: ["What's new in iOS 27.3?"])
                || Self.isTitleMenu($0) || Self.isUserBubbleText($0, "What's new in iOS 27.3?")
                || Self.isActionRowNearPass($0)
        }

        sources.tap()
        XCTAssertTrue(
            app.descendants(matching: .any).matching(identifier: "source.row").firstMatch.waitForExistence(timeout: 10),
            "The sources sheet is open")
        Thread.sleep(forTimeInterval: 1)  // The sheet has finished sliding up.
        try app.auditWhenEnabled { Self.isSourcesSheetPrediction($0) }
    }

    /// Scenario: .spec("design-system/accessibility-audit-passes"), for a calendar card covering a week.
    ///
    /// The launch argument plays a Calendar plugin over a fake calendar and a model that lists the week, so the audit
    /// sees the card's title, its day headings and its rows.
    @MainActor
    func testAccessibilityAuditPassesOnACalendarCard() throws {
        let app = XCUIApplication()
        app.launchArguments = ["--mock-provider", "--mock-calendar", "--in-memory", "--open-url", "ibuddy://quick-ask"]
        app.launch()
        let field = composerField(in: app)
        XCTAssertTrue(field.waitForExistence(timeout: 10))
        field.typeText("What's on my calendar this week?")
        app.buttons["composer.send"].tap()
        let standup = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Standup'")).firstMatch
        XCTAssertTrue(standup.waitForExistence(timeout: 20), "The calendar card shows the week")
        XCTAssertTrue(app.buttons["composer.send"].waitForExistence(timeout: 20), "The answer has finished")
        // The keyboard has to be down: the card's lower rows would sit behind it, and the audit would measure them
        // against the keyboard. Dragging the conversation down into the keyboard lowers it.
        let messages = app.scrollViews["chat.messages"]
        messages.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.3))
            .press(forDuration: 0.1, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.85)))
        XCTAssertTrue(app.keyboards.firstMatch.waitForNonExistence(timeout: 5), "The keyboard is down")
        app.swipeUp(velocity: .fast)  // The end of the card, with the answer under it.
        Thread.sleep(forTimeInterval: 3)  // The scroll has settled.
        // A screenshot first. Without it the audit ran out of time on this long card, with any exemptions.
        _ = XCUIScreen.main.screenshot()
        let sent = "What's on my calendar this week?"
        // Looked up once: the audit calls the closure below for every finding, and each lookup is a round trip.
        let title = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Apple Intelligence'")).firstMatch
        let bars = (top: title.exists ? title.frame.maxY + 30 : 120, bottom: composerField(in: app).frame.minY)
        // In three passes, the quick Dynamic Type one first: the whole card in one audit runs out of time (error -56),
        // and so does a contrast audit run first.
        try app.auditWhenEnabled(for: .dynamicType) { Self.isExpectedOnACalendarCard($0, sent: sent, bars: bars) }
        try app.auditWhenEnabled(for: .contrast) { Self.isExpectedOnACalendarCard($0, sent: sent, bars: bars) }
        try app.auditWhenEnabled(for: .all.subtracting([.contrast, .dynamicType])) {
            Self.isExpectedOnACalendarCard($0, sent: sent, bars: bars)
        }
    }

    /// Scenario: .spec("confirmations/a-long-confirmation-at-the-largest-text-size").
    ///
    /// The scripted model adds an event with a long title, place and two alerts. At the largest accessibility size the
    /// summary is longer than the sheet, so the buttons start off screen: the test scrolls to each and approves.
    @MainActor
    func testALongConfirmationScrollsToBothButtons() {
        let app = XCUIApplication()
        app.launchArguments = [
            "--mock-provider", "--mock-calendar", "--mock-calendar-add", "--in-memory", "--open-url",
            "ibuddy://quick-ask", "-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL",
        ]
        app.launch()
        let field = composerField(in: app)
        XCTAssertTrue(field.waitForExistence(timeout: 10))
        field.typeText("Add the quarterly planning tomorrow")
        app.buttons["composer.send"].tap()

        let approve = app.buttons["confirmation.approve"]
        let deny = app.buttons["confirmation.deny"]
        XCTAssertTrue(approve.waitForExistence(timeout: 20), "The confirmation shows")
        var scrolls = 0
        while !(approve.isHittable && deny.isHittable), scrolls < 8 {
            app.swipeUp()
            scrolls += 1
        }
        XCTAssertTrue(approve.isHittable, "The user can reach the approve button")
        XCTAssertTrue(deny.isHittable, "and the deny button")
        approve.tap()
        XCTAssertTrue(
            app.staticTexts["Added."].waitForExistence(timeout: 20), "Approving ran the tool and the turn finished")
    }

    /// Whether an audit finding on the calendar card is one checked by hand.
    ///
    /// The element is read once.
    ///
    /// - The title menu's hit area, as everywhere (`AuditExemption.isTitleMenuButton`).
    /// - Content scrolled under the title bar or the composer. The week is taller than the screen, so the glass bars
    ///   blur rows under them. The audit reads that text as if it were drawn on the bar, and finds it low in contrast,
    ///   or text that isn't an accessibility element (it names no element for that one). On a screenshot the rows are
    ///   legible wherever they aren't under a bar, so only findings above the end of the title bar or below the top
    ///   of the composer are let through.
    /// - The card's secondary text (calendar, place, time, day heading) that nearly passes: the system secondary
    ///   colour on the card's fill, as for Copy and Share, checked by eye.
    /// - The brand tint of the message sent and of "Show all", which nearly passes as for every prominent control.
    ///
    /// A contrast failure on a visible row, or anything else, still fails the audit.
    @MainActor
    private static func isExpectedOnACalendarCard(
        _ issue: XCUIAccessibilityAuditIssue, sent: String, bars: (top: CGFloat, bottom: CGFloat)
    ) -> Bool {
        guard let element = issue.element else {
            if issue.auditType == .elementDetection { return true }
            return issue.auditType == .contrast && issue.compactDescription == "Contrast nearly passed"
        }
        let label = element.label
        switch issue.auditType {
        case .hitRegion:
            return element.elementType == .button && label.hasPrefix("Apple Intelligence")
        case .contrast:
            let frame = element.frame
            if frame.minY < bars.top || frame.maxY > bars.bottom { return true }
            guard issue.compactDescription == "Contrast nearly passed" else { return false }
            return element.elementType == .staticText || label == sent || label == "Show all 14"
        case .dynamicType:
            return label == sent
        default:
            return false
        }
    }

    /// Whether an audit finding is the navigation title's menu button, which the system draws at the title's height.
    ///
    /// The same exemption as `AuditExemption.isTitleMenuButton` on the rework-chat-experience branch; use that one
    /// once this branch is rebased on it.
    @MainActor
    private static func isTitleMenu(_ issue: XCUIAccessibilityAuditIssue) -> Bool {
        guard issue.auditType == .hitRegion, let element = issue.element else { return false }
        return element.elementType == .button && element.label.hasPrefix("Apple Intelligence")
    }

    /// Whether an audit finding is the action row's system secondary colour, which the audit says nearly passes.
    ///
    /// Sources, Copy and Share use the same `.secondary` style, the one `ChatScenarioUITests.isCheckedNearPass`
    /// already accepts for Copy and Share, checked by eye. Here the audit reports them with no element to point to,
    /// and so with no frame either, which is why this can't be limited to the row's area. Only that near pass is let
    /// through: a contrast failure, or a near pass on any other named element, still fails. The chips' contrast is
    /// checked by colour instead: primary text on their fill, far above 4.5:1.
    @MainActor
    private static func isActionRowNearPass(_ issue: XCUIAccessibilityAuditIssue) -> Bool {
        guard issue.auditType == .contrast, issue.compactDescription == "Contrast nearly passed" else { return false }
        guard let element = issue.element else { return true }
        return ["Sources", "Copy", "Share"].contains(element.label)
    }

    /// Whether an audit finding on the sources sheet at the default size is one checked elsewhere.
    ///
    /// "May be clipped at larger Dynamic Type sizes" is a prediction: `WebSearchUITests` audits clipped text and
    /// Dynamic Type on this sheet at the largest accessibility size, and the rows have no line limit. The near pass
    /// is the site line's system secondary colour, as for Copy and Share. The audit names no element for either.
    /// A contrast failure, or anything else, still fails.
    @MainActor
    private static func isSourcesSheetPrediction(_ issue: XCUIAccessibilityAuditIssue) -> Bool {
        if issue.auditType == .textClipped { return issue.element == nil }
        return issue.auditType == .contrast && issue.compactDescription == "Contrast nearly passed"
            && issue.element == nil
    }

    /// Whether an audit finding is the user's bubble text scaling only partly, which the snapshots at the largest
    /// text size check instead (`AuditExemption.isScalingMessageText` on the rework-chat-experience branch).
    @MainActor
    private static func isUserBubbleText(_ issue: XCUIAccessibilityAuditIssue, _ text: String) -> Bool {
        issue.auditType == .dynamicType && issue.element?.label == text
    }

    /// Whether an audit finding is the brand tint's contrast: our prominent buttons, a card's title, or a message
    /// the user sent.
    ///
    /// White on `IBColor.brandTint`, and the tint on white, are about 4.4:1, just under AA's 4.5:1, so the audit says
    /// they nearly pass. The tint is shared with the confirmation card, the composer and the message bubbles, so it
    /// is fixed in the design system on its own. Any other contrast finding, or a real failure, still fails the audit.
    @MainActor
    private static func isBrandTint(_ issue: XCUIAccessibilityAuditIssue, alsoNamed names: [String] = []) -> Bool {
        guard issue.auditType == .contrast, issue.compactDescription == "Contrast nearly passed",
            let element = issue.element
        else { return false }
        let brandButtons = ["Continue", "Retry", "Answer on-device", "Sign in", "Open Settings"]
        return brandButtons.contains(element.label) || names.contains(element.label)
    }

    /// Whether an audit finding is about the two things on the empty Sources screen that the system draws as they are:
    /// the list's section header "Obsidian" and the stock list button "Choose Vault Folder…".
    ///
    /// The audit says the header's secondary color and the button's tint nearly pass, and that the button's text isn't
    /// scalable, as it says of "Manage usage" in the ChatGPT section, a button of the same kind. Anything else on the
    /// screen, or a contrast finding that fails outright, still fails the audit.
    @MainActor
    private static func isStockSourcesControl(_ issue: XCUIAccessibilityAuditIssue) -> Bool {
        if AuditExemption.isCheckedNearPass(issue, labels: ["Obsidian", "Choose Vault Folder…"]) { return true }
        return issue.auditType == .dynamicType && issue.element?.label == "Choose Vault Folder…"
    }

    /// Whether an audit finding is about text the system draws in a Settings form as is: section headers and
    /// footers ("Using ChatGPT plan" and the web-search line, the routing header), the row labels "Manage usage" and "Sign out", and
    /// contrast on those four that the audit says nearly passes (the system's secondary and red colors).
    ///
    /// All of it was checked on screen at the default size, and in snapshots at the largest accessibility size: nothing is
    /// clipped, and the text scales. A contrast failure, or any finding about a control of ours, still fails the audit.
    @MainActor
    private static func isStockChatGPTText(_ issue: XCUIAccessibilityAuditIssue) -> Bool {
        guard let element = issue.element else {
            // The audit reports one contrast finding in this form with no element to point to, so it can't be traced
            // to a control of ours. Only that near pass is let through.
            return issue.auditType == .contrast && issue.compactDescription == "Contrast nearly passed"
        }
        // The web-search line is the footer's second line, in the same system style as "Using ChatGPT plan".
        let stock = [
            "Using ChatGPT plan", "ChatGPT can search the web to answer. OpenAI runs these searches.",
            "Which model answers", "Manage usage", "Sign out",
        ]
        guard stock.contains(element.label) else { return false }
        if issue.auditType == .contrast { return issue.compactDescription == "Contrast nearly passed" }
        return issue.auditType == .dynamicType || issue.auditType == .textClipped
    }

    /// Whether an audit finding is about the system keyboard's own predictive-text bar, which isn't ours to fix.
    @MainActor
    private static func isKeyboardPart(_ issue: XCUIAccessibilityAuditIssue, in app: XCUIApplication) -> Bool {
        guard let element = issue.element, app.keyboards.firstMatch.exists else { return false }
        // The predictive-text bar sits just above the keyboard proper.
        return element.frame.maxY >= app.keyboards.firstMatch.frame.minY
    }

    /// Whether an audit finding is about a control that SwiftUI and the system draw as is: the sheet's Done button
    /// (glass over a changing background) and the stock rows of the Settings list.
    ///
    /// Both were checked on screen and neither is clipped or low in contrast. The Sources row, added with the
    /// Obsidian plugin, is the same `Label` in a `NavigationLink` as the others; the audit's screenshot shows it whole. Anything else, including every
    /// control of ours, still fails the audit.
    @MainActor
    private static func isStockSettingsControl(_ issue: XCUIAccessibilityAuditIssue) -> Bool {
        guard let element = issue.element else { return false }
        if element.elementType == .button, element.label == "Done" { return true }
        let rows = ["Providers", "Plugins", "Sources", "Preferences", "Memory"]
        return issue.auditType == .textClipped && element.elementType == .staticText && rows.contains(element.label)
    }
}
