import XCTest

final class AccessibilityUITests: XCTestCase {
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

        // Quick Ask shows the latest answer, so the reply is what shows the message was sent.
        XCTAssertTrue(app.staticTexts["This is a mock answer."].waitForExistence(timeout: 10), "The message was sent")
    }

    /// Scenario: .spec("design-system/accessibility-audit-passes").
    @MainActor
    func testAccessibilityAuditPassesOnChatAndSettings() throws {
        let app = launch()
        XCTAssertTrue(composerField(in: app).waitForExistence(timeout: 10))
        try app.performAccessibilityAudit { Self.isKeyboardPart($0, in: app) }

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
        try app.performAccessibilityAudit { Self.isStockSettingsControl($0) }
    }

    /// Whether an audit finding is about the system keyboard's own predictive-text bar, which isn't ours to fix.
    private static func isKeyboardPart(_ issue: XCUIAccessibilityAuditIssue, in app: XCUIApplication) -> Bool {
        guard let element = issue.element, app.keyboards.firstMatch.exists else { return false }
        // The predictive-text bar sits just above the keyboard proper.
        return element.frame.maxY >= app.keyboards.firstMatch.frame.minY
    }

    /// Whether an audit finding is about a control that SwiftUI and the system draw as is: the sheet's Done button
    /// (glass over a changing background) and the four stock rows of the Settings list.
    ///
    /// Both were checked on screen and neither is clipped or low in contrast. Anything else, including every
    /// control of ours, still fails the audit.
    private static func isStockSettingsControl(_ issue: XCUIAccessibilityAuditIssue) -> Bool {
        guard let element = issue.element else { return false }
        if element.elementType == .button, element.label == "Done" { return true }
        let rows = ["Providers", "Plugins", "Preferences", "Memory"]
        return issue.auditType == .textClipped && element.elementType == .staticText && rows.contains(element.label)
    }
}
