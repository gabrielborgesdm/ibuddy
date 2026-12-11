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
        XCTAssertTrue(field.waitForExistence(timeout: 10), "Quick Ask shows the composer")
        expectation(for: NSPredicate(format: "hasKeyboardFocus == true"), evaluatedWith: field)
        waitForExpectations(timeout: 10)
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 10), "The keyboard is ready")
    }
}

/// The composer's text field, whether SwiftUI exposes it as a text field or a text view.
@MainActor
func composerField(in app: XCUIApplication) -> XCUIElement {
    let textView = app.textViews["composer.field"].firstMatch
    return textView.exists ? textView : app.textFields["composer.field"].firstMatch
}
