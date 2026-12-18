import XCTest

final class QuickAskUITests: XCTestCase {
    /// Scenario: .spec("quick-actions/action-button-opens-quick-ask").
    ///
    /// The Action Button and the Control Center control open `ibuddy://quick-ask`.
    @MainActor
    func testQuickAskLinkOpensThePanelWithTheFieldFocused() {
        let app = XCUIApplication()
        app.launchArguments = ["--mock-provider", "--in-memory", "--open-url", "ibuddy://quick-ask"]
        app.launch()

        let field = composerField(in: app)
        XCTAssertTrue(field.waitForExistence(timeout: 10), "The new conversation shows the composer")
        expectation(for: NSPredicate(format: "hasKeyboardFocus == true"), evaluatedWith: field)
        waitForExpectations(timeout: 10)
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 10), "The keyboard is ready")
    }

    /// Scenario: .spec("chat/new-conversation-shows-the-whole-thread").
    ///
    /// A new conversation is the same screen as a saved one, so the earlier messages stay in view.
    @MainActor
    func testNewConversationShowsTheWholeThread() {
        let app = XCUIApplication()
        app.launchArguments = ["--mock-provider", "--in-memory"]
        app.launch()

        let new = app.buttons["New conversation"]
        XCTAssertTrue(new.waitForExistence(timeout: 10), "History has a New button")
        new.tap()

        for question in ["first question", "second question"] {
            let field = composerField(in: app)
            XCTAssertTrue(field.waitForExistence(timeout: 10))
            field.tap()
            field.typeText(question)
            app.buttons["composer.send"].tap()
            XCTAssertTrue(app.staticTexts[question].waitForExistence(timeout: 10), "\(question) is shown")
            XCTAssertTrue(app.buttons["composer.send"].waitForExistence(timeout: 10), "The answer finished")
        }

        XCTAssertTrue(app.staticTexts["first question"].exists, "The first question is still shown")
        XCTAssertEqual(
            app.staticTexts.matching(identifier: "This is a mock answer.").count, 2, "Both answers are shown")
    }
}

extension QuickAskUITests {
    /// Scenario: .spec("chat/empty-new-conversation-is-not-kept").
    ///
    /// Leaving a new conversation without sending anything leaves history as it was.
    @MainActor
    func testEmptyNewConversationIsNotKept() {
        let app = XCUIApplication()
        app.launchArguments = ["--mock-provider", "--in-memory"]
        app.launch()

        let empty = app.staticTexts["No conversations yet"]
        XCTAssertTrue(empty.waitForExistence(timeout: 10), "History starts empty")
        app.buttons["New conversation"].tap()
        XCTAssertTrue(composerField(in: app).waitForExistence(timeout: 10), "The new conversation is open")

        app.navigationBars.buttons.firstMatch.tap()

        XCTAssertTrue(empty.waitForExistence(timeout: 10), "No empty conversation is kept in history")
    }
}

/// The composer's text field, whether SwiftUI exposes it as a text field or a text view.
@MainActor
func composerField(in app: XCUIApplication) -> XCUIElement {
    let textView = app.textViews["composer.field"].firstMatch
    return textView.exists ? textView : app.textFields["composer.field"].firstMatch
}
