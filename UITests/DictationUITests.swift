import XCTest

/// Dictation in the chat composer, with scripted words in place of the microphone (`--mock-dictation`).
final class DictationUITests: XCTestCase {
    @MainActor
    private func launch() -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = [
            "--mock-provider", "--in-memory", "--mock-dictation", "--open-url", "ibuddy://quick-ask",
        ]
        app.launch()
        return app
    }

    /// Dictates, taps the words to edit them, types, dictates again at the cursor and sends it all as one message.
    @MainActor
    func testDictateEditDictateAgainAndSend() throws {
        let app = launch()
        let mic = app.buttons["composer.mic"]
        XCTAssertTrue(mic.waitForExistence(timeout: 10), "The mic is next to send")
        XCTAssertEqual(mic.label, "Dictate")
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 5), "Quick Ask starts with the keyboard up")

        mic.tap()
        let transcript = app.descendants(matching: .any)["composer.transcript"]
        XCTAssertTrue(transcript.waitForExistence(timeout: 5), "The words show while listening")
        XCTAssertTrue(wait(for: transcript, toHaveValue: "Call Ana."), "The settled words are read out")
        XCTAssertFalse(app.keyboards.firstMatch.exists, "The keyboard is hidden while listening")
        XCTAssertEqual(app.buttons["composer.done"].label, "Stop Dictation")
        XCTAssertTrue(app.buttons["composer.language"].label.hasPrefix("Dictation language, "))

        let listening = XCTAttachment(screenshot: app.screenshot())
        listening.name = "listening"
        listening.lifetime = .keepAlways
        add(listening)
        try app.performAccessibilityAudit { AuditExemption.isTitleMenuButton($0) }

        transcript.tap()
        let field = composerField(in: app)
        XCTAssertTrue(field.waitForExistence(timeout: 5), "Tapping the words ends listening")
        XCTAssertTrue(wait(for: field, toHaveValue: "Call Ana."), "What was heard is in the draft")
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 5), "The field is focused for editing")

        field.typeText(" Thanks")
        XCTAssertTrue(wait(for: field, toHaveValue: "Call Ana. Thanks"))

        mic.tap()
        XCTAssertTrue(wait(for: transcript, toHaveValue: "Call Ana. Thanks And tell her I'm late."))
        let send = app.buttons["composer.send"]
        XCTAssertTrue(send.isEnabled)
        send.tap()

        XCTAssertTrue(
            app.staticTexts["Call Ana. Thanks And tell her I'm late."].waitForExistence(timeout: 10),
            "Everything said and typed is sent as one message")
        XCTAssertTrue(app.staticTexts["This is a mock answer."].waitForExistence(timeout: 10))
    }

    /// Opens the language list while listening, audits it, and picks another language.
    @MainActor
    func testLanguageListIsAccessible() throws {
        let app = launch()
        let mic = app.buttons["composer.mic"]
        XCTAssertTrue(mic.waitForExistence(timeout: 10))
        let keyboardBefore = app.keyboards.firstMatch.waitForExistence(timeout: 5)
        XCTAssertTrue(keyboardBefore, "Quick Ask starts with the keyboard up")
        mic.tap()

        let chip = app.buttons["composer.language"]
        XCTAssertTrue(chip.waitForExistence(timeout: 5))
        chip.tap()
        let french = app.buttons["dictation.language.fr-FR"]
        XCTAssertTrue(french.waitForExistence(timeout: 5), "The full list opens")

        let picker = XCTAttachment(screenshot: app.screenshot())
        picker.name = "language list"
        picker.lifetime = .keepAlways
        add(picker)
        try app.performAccessibilityAudit { Self.isSystemStyle($0) }

        french.tap()
        XCTAssertTrue(wait(for: chip, toHaveLabelContaining: "French"), "Listening goes on in French")
    }

    /// Whether an audit finding is about what the system draws as is.
    ///
    /// These are the sheet's stock Done button, and text just under the contrast threshold in the system's
    /// secondary gray: the section headers and each language's own name. System lists use that gray, and Increase
    /// Contrast darkens it. A "Contrast failed" finding, or anything else of ours, still fails the audit.
    @MainActor
    private static func isSystemStyle(_ issue: XCUIAccessibilityAuditIssue) -> Bool {
        if let element = issue.element, element.elementType == .button, element.label == "Done" { return true }
        return issue.auditType == .contrast && issue.compactDescription == "Contrast nearly passed"
    }

    @MainActor
    private func wait(for element: XCUIElement, toHaveLabelContaining text: String, timeout: TimeInterval = 5) -> Bool {
        let predicate = NSPredicate(format: "label CONTAINS %@", text)
        let expectation = XCTNSPredicateExpectation(predicate: predicate, object: element)
        return XCTWaiter().wait(for: [expectation], timeout: timeout) == .completed
    }

    @MainActor
    private func wait(for element: XCUIElement, toHaveValue value: String, timeout: TimeInterval = 5) -> Bool {
        let predicate = NSPredicate(format: "value == %@", value)
        let expectation = XCTNSPredicateExpectation(predicate: predicate, object: element)
        return XCTWaiter().wait(for: [expectation], timeout: timeout) == .completed
    }
}
