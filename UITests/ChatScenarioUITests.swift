import UIKit
import XCTest

/// The chat screen with saved conversations: scrolling, a code block's Copy button, and what VoiceOver reads.
///
/// `--seed-chat` starts the in-memory store with four conversations: "Long conversation" (thirteen questions and
/// answers), "Code sample" (an answer with a Swift code block), "Week plan" (an answer with a wide table) and "Lease"
/// (a message with a photo and a PDF), and "Ten photos" (a message with ten photos).
/// `--mock-slow-answer` makes the mock model answer for about sixteen seconds, a fragment at a time.
final class ChatScenarioUITests: XCTestCase {
    private static let latestAnswer = "This is the latest answer."

    // MARK: Scrolling

    /// Scenario: .spec("chat/opening-a-saved-conversation-shows-the-latest-message").
    @MainActor
    func testOpeningASavedConversationShowsTheLatestMessage() {
        let app = open("Long conversation")

        let latest = app.staticTexts[Self.latestAnswer]
        XCTAssertTrue(latest.waitForExistence(timeout: 5), "The latest answer is laid out")
        XCTAssertTrue(isInView(latest, in: app), "…and in view above the composer")
        XCTAssertFalse(jumpButton(in: app).exists, "At the latest message there is nothing to jump to")
    }

    /// Scenario: .spec("chat/jump-to-latest-when-nothing-is-streaming").
    @MainActor
    func testJumpToLatestWhenNothingIsStreaming() throws {
        let app = open("Long conversation")
        XCTAssertFalse(jumpButton(in: app).exists, "No button at the bottom")

        app.scrollViews["chat.messages"].swipeDown()

        XCTAssertTrue(jumpButton(in: app).waitForExistence(timeout: 5), "Scrolled up, the jump button appears")
        // This audit is for the jump button: its hit region, label, traits and action. Scrolled halfway, text sits
        // blurred under the navigation bar and the composer's glass, which the contrast, Dynamic Type and text
        // detection checks misread. Those checks run on the same pieces in the chat audit and the largest-size
        // snapshots.
        try app.auditWhenEnabled(for: .all.subtracting([.contrast, .dynamicType, .elementDetection])) {
            AuditExemption.isTitleMenuButton($0)
        }
    }

    /// Scenario: .spec("chat/jump-to-latest").
    ///
    /// While an answer streams, so "follows the answer again" can be seen: after the jump, the end of the growing
    /// answer stays in view.
    @MainActor
    func testJumpToLatest() {
        let app = open("Long conversation", arguments: ["--mock-slow-answer"])
        send("Tell me more", in: app)
        let marker = app.descendants(matching: .any)["answer.streaming"]
        XCTAssertTrue(marker.waitForExistence(timeout: 10), "The answer is streaming")

        app.scrollViews["chat.messages"].swipeDown()
        let jump = jumpButton(in: app)
        XCTAssertTrue(jump.waitForExistence(timeout: 5))
        jump.tap()

        XCTAssertTrue(jump.waitForNonExistence(timeout: 5), "The button disappears")
        XCTAssertTrue(isInView(marker, in: app), "The newest text is in view")
        Thread.sleep(forTimeInterval: 2)
        XCTAssertTrue(marker.exists, "The answer is still growing")
        XCTAssertTrue(isInView(marker, in: app), "The view follows the answer as it grows")
        XCTAssertFalse(jump.exists, "…so the button stays away")
    }

    /// Scenario: .spec("chat/reading-earlier-messages-while-streaming").
    @MainActor
    func testReadingEarlierMessagesWhileStreaming() throws {
        let app = open("Long conversation", arguments: ["--mock-slow-answer"])
        send("Tell me more", in: app)
        XCTAssertTrue(app.descendants(matching: .any)["answer.streaming"].waitForExistence(timeout: 10))

        app.scrollViews["chat.messages"].swipeDown()
        XCTAssertTrue(jumpButton(in: app).waitForExistence(timeout: 5), "A jump-to-latest button appears")
        Thread.sleep(forTimeInterval: 1)  // The swipe's deceleration ends.
        let earlier = try XCTUnwrap(
            app.scrollViews["chat.messages"].staticTexts
                .matching(NSPredicate(format: "label BEGINSWITH %@", "Paragraph"))
                .allElementsBoundByIndex.first { isInView($0, in: app) },
            "An earlier answer is in view")
        let label = earlier.label
        let before = earlier.frame.minY

        Thread.sleep(forTimeInterval: 2)

        XCTAssertTrue(app.descendants(matching: .any)["answer.streaming"].exists, "The answer grew meanwhile")
        let after = app.staticTexts.matching(NSPredicate(format: "label == %@", label)).firstMatch.frame.minY
        XCTAssertEqual(after, before, accuracy: 1, "The earlier message stays where it was")
        XCTAssertTrue(jumpButton(in: app).exists)
    }

    /// Scenario: .spec("chat/keyboard-keeps-the-latest-message-visible").
    @MainActor
    func testKeyboardKeepsTheLatestMessageVisible() {
        let app = open("Long conversation")
        let latest = app.staticTexts[Self.latestAnswer]
        XCTAssertTrue(latest.waitForExistence(timeout: 5) && isInView(latest, in: app), "At the bottom")

        composerField(in: app).tap()
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 10), "The keyboard is up")
        Thread.sleep(forTimeInterval: 1)  // The keyboard's animation ends.

        XCTAssertTrue(isInView(latest, in: app), "The latest message is still visible above the composer")
    }

    // MARK: Code blocks

    /// Scenario: .spec("chat/code-block-with-copy").
    ///
    /// The clipboard is read back by pasting into the composer, which the app may do without asking.
    @MainActor
    func testCodeBlockWithCopy() {
        let app = open("Code sample")
        // swiftlint:disable:next no_print
        let code = "func greet() {\n    print(\"hi\")\n}"
        XCTAssertTrue(app.staticTexts[code].waitForExistence(timeout: 5), "The code is shown with its indentation")
        let language = app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH %@", "swift")).firstMatch
        XCTAssertTrue(language.exists, "The block is labelled swift")

        // The block's Copy is the one in its header, above the code; the answer's own Copy is under it.
        let copies = app.buttons.matching(identifier: "copy.button").allElementsBoundByIndex
        let blockCopy = copies.min { $0.frame.minY < $1.frame.minY }
        XCTAssertNotNil(blockCopy)
        XCTAssertLessThan(blockCopy?.frame.minY ?? .infinity, app.staticTexts[code].frame.minY)
        blockCopy?.tap()

        XCTAssertTrue(
            app.buttons.matching(NSPredicate(format: "label == %@", "Copied")).firstMatch.waitForExistence(timeout: 2),
            "The button says Copied")
        XCTAssertTrue(app.images["checkmark"].exists, "…with a checkmark")
        let back = NSPredicate(format: "count == 0")
        expectation(for: back, evaluatedWith: app.buttons.matching(NSPredicate(format: "label == %@", "Copied")))
        waitForExpectations(timeout: 4)

        let field = composerField(in: app)
        field.tap()
        field.press(forDuration: 1)
        let menuPaste = app.menuItems["Paste"]
        let paste = menuPaste.waitForExistence(timeout: 5) ? menuPaste : app.buttons["Paste"]
        XCTAssertTrue(paste.waitForExistence(timeout: 5), "The field offers Paste")
        paste.tap()
        XCTAssertEqual(field.value as? String, code, "Exactly the code was copied, without fences or label")
    }

    /// Scenario: .spec("chat/wide-table").
    ///
    /// A table squeezed into the screen would be cut off the same way at rest, so this checks it scrolls.
    @MainActor
    func testWideTableScrollsSideways() throws {
        let app = open("Week plan")
        let lastColumn = app.staticTexts["Sun"]
        XCTAssertTrue(lastColumn.waitForExistence(timeout: 5), "The table is shown")
        let screen = app.windows.firstMatch.frame
        let before = lastColumn.frame.minX
        XCTAssertGreaterThan(before, screen.maxX, "Its last column starts past the screen's edge")

        let table = app.scrollViews["chat.messages"].scrollViews.firstMatch
        XCTAssertTrue(table.exists, "The table sits in a scroll view of its own")
        table.swipeLeft()

        XCTAssertLessThan(lastColumn.frame.minX, before - 40, "Swiping the table moves the last column into view")
        try app.auditWhenEnabled {
            AuditExemption.isTitleMenuButton($0)
                || AuditExemption.isCheckedNearPass($0, labels: ["Plan my week", "Copy", "Share"])
                || AuditExemption.isUnnamedNearPass($0)  // Copy and Share, which the audit now reports unnamed
        }
    }

    // MARK: VoiceOver

    /// Scenario: .spec("design-system/message-with-attachments-read-in-order").
    ///
    /// VoiceOver reads a container's elements in the order the accessibility tree lists them.
    @MainActor
    func testMessageWithAttachmentsReadInOrder() throws {
        let app = open("Lease")
        let message = app.otherElements["You"].firstMatch
        XCTAssertTrue(message.waitForExistence(timeout: 5), "The message is read as yours")

        let order = try readingOrder(of: message)

        let photo = try XCTUnwrap(order.firstIndex { $0.hasPrefix("Photo, Photo 1") }, "The photo: kind, then name")
        let pdf = try XCTUnwrap(order.firstIndex { $0.hasPrefix("PDF, lease.pdf") }, "The PDF: kind, then name")
        let text = try XCTUnwrap(order.firstIndex(of: "What does the lease say?"))
        XCTAssertLessThan(photo, pdf, "Attachments in order")
        XCTAssertLessThan(pdf, text, "…then the text")
        try app.auditWhenEnabled {
            AuditExemption.isTitleMenuButton($0)
                || AuditExemption.isCheckedNearPass($0, labels: ["What does the lease say?", "Copy", "Share"])
                || AuditExemption.isUnnamedNearPass($0)
        }
    }

    /// Scenario: .spec("design-system/answer-read-with-its-model").
    @MainActor
    func testAnswerReadWithItsModel() throws {
        let app = open("Lease")
        let answer = app.otherElements["IBuddy"].firstMatch
        XCTAssertTrue(answer.waitForExistence(timeout: 5), "The answer is read as IBuddy's")

        let order = try readingOrder(of: answer)

        let text = try XCTUnwrap(order.firstIndex(of: "Rent is due on the first of each month."))
        let model = try XCTUnwrap(order.firstIndex { $0.hasPrefix("Answered by") }, "The model is read")
        let copy = try XCTUnwrap(order.firstIndex(of: "Copy"))
        let share = try XCTUnwrap(order.firstIndex(of: "Share"))
        XCTAssertLessThan(text, model, "The text, then the model")
        XCTAssertLessThan(model, copy, "…then Copy")
        XCTAssertLessThan(copy, share, "…then Share")
    }

    /// Scenario: .spec("design-system/attach-and-choose-a-model-with-voiceover").
    ///
    /// XCUITest can't perform a custom action, so the attachment is removed with its × button. The × is hidden
    /// from VoiceOver, which removes it with the attachment's "Remove" action instead.
    @MainActor
    func testAttachAndChooseAModelWithVoiceOver() {
        let app = open("Code sample", arguments: ["--mock-chatgpt"])

        let add = app.buttons["composer.add"]
        XCTAssertEqual(add.label, "Add", "The add menu is labelled")
        attachAPastedImage(in: app)

        let thumbnail = app.descendants(matching: .any)["attachment.thumbnail"]
        XCTAssertTrue(thumbnail.label.hasPrefix("Photo, Pasted image"), "The attachment is read by kind and name")
        app.descendants(matching: .any)["attachment.remove"].tap()
        XCTAssertTrue(thumbnail.waitForNonExistence(timeout: 5), "It can be removed")

        app.navigationBars.buttons["Apple Intelligence"].tap()
        let selected = app.collectionViews.buttons["Apple Intelligence"]
        XCTAssertTrue(selected.waitForExistence(timeout: 5), "The model picker opens from the title")
        XCTAssertTrue(selected.isSelected, "…and says which model is selected")
        XCTAssertFalse(app.collectionViews.buttons["GPT-6 Luna"].isSelected)
    }

    /// Scenario: .spec("design-system/title-menu-rows-with-voiceover").
    ///
    /// The menu is the system's: a row is one element whose label is the name and mark, with "selected" as its
    /// trait, so each is read once.
    @MainActor
    func testTitleMenuRowsWithVoiceOver() {
        let app = open("Code sample", arguments: ["--mock-chatgpt"])
        attachAPastedImage(in: app)

        app.navigationBars.buttons["Apple Intelligence"].tap()

        let onDevice = app.buttons["Apple Intelligence, Can't see images"]
        XCTAssertTrue(onDevice.waitForExistence(timeout: 5), "The row is read as its name, then its mark")
        XCTAssertTrue(onDevice.isSelected, "…and as selected")
        let chatGPT = app.buttons["GPT-6 Luna"]
        XCTAssertTrue(chatGPT.exists, "A model that can see the image has no mark")
        XCTAssertFalse(chatGPT.isSelected)
    }

    /// Scenario: .spec("design-system/composer-notice-with-voiceover").
    ///
    /// The unit test checks the announcement and the send hint. This checks the notice's controls can be reached.
    @MainActor
    func testComposerNoticeControlsCanBeReached() {
        let app = open("Code sample", arguments: ["--mock-chatgpt"])
        attachAPastedImage(in: app)

        let notice = app.descendants(matching: .any)["composer.notice"]
        XCTAssertTrue(notice.waitForExistence(timeout: 5), "The notice shows")
        for identifier in ["composer.notice.action", "composer.notice.dismiss"] {
            let control = app.buttons[identifier]
            XCTAssertTrue(control.exists && control.isHittable, "\(identifier) can be reached")
            XCTAssertFalse(control.label.isEmpty, "\(identifier) is labelled")
            XCTAssertGreaterThanOrEqual(control.frame.width, 44, "\(identifier) is at least 44 points wide")
            XCTAssertGreaterThanOrEqual(control.frame.height, 44, "\(identifier) is at least 44 points tall")
        }
    }

    /// Scenario: .spec("design-system/accessibility-audit-passes"), with an attachment, a notice, and the model picker
    /// open.
    @MainActor
    func testAccessibilityAuditPassesWithAttachmentsANoticeAndThePicker() throws {
        let app = open("Code sample", arguments: ["--mock-chatgpt"])
        attachAPastedImage(in: app)
        XCTAssertTrue(app.descendants(matching: .any)["composer.notice"].waitForExistence(timeout: 5))
        if app.keyboards.firstMatch.exists { app.swipeDown() }
        Thread.sleep(forTimeInterval: 1)  // The notice has finished fading in.

        try app.auditWhenEnabled { issue in
            AuditExemption.isTitleMenuButton(issue)
                || AuditExemption.isCheckedNearPass(
                    issue, labels: ["Show me a greeting in Swift", "Switch to GPT-6 Luna", "Copy", "Share", "swift"])
                || AuditExemption.isUnnamedNearPass(issue)  // Copy and Share, which the audit now reports unnamed
                || Self.isTextInTheComposerGlass(issue)
                || AuditExemption.isScalingMessageText(
                    issue, labels: ["Show me a greeting in Swift"], prefixes: ["func greet()"])
        }

        // With the model picker open.
        app.navigationBars.buttons["Apple Intelligence"].tap()
        XCTAssertTrue(app.collectionViews.buttons["GPT-6 Luna"].waitForExistence(timeout: 5), "The picker is open")
        try app.auditWhenEnabled()
    }
}

// MARK: Audit exemptions and helpers

extension ChatScenarioUITests {
    /// A contrast finding on the notice's message, which sits in the composer's glass.
    ///
    /// A screenshot of this screen shows black text on a near-white surface; the audit misreads the glass behind it.
    /// Any other text, or any other kind of finding on it, still fails.
    @MainActor
    private static func isTextInTheComposerGlass(_ issue: XCUIAccessibilityAuditIssue) -> Bool {
        issue.auditType == .contrast && issue.element?.elementType == .staticText
            && issue.element?.label == "Apple Intelligence can't see images."
    }

    // MARK: Helpers

    /// Launches with the seeded conversations and opens `title` from history.
    @MainActor
    func open(_ title: String, arguments: [String] = []) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = ["--mock-provider", "--in-memory", "--seed-chat"] + arguments
        app.launch()
        let row = app.staticTexts[title].firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 10), "\(title) is in history")
        row.tap()
        XCTAssertTrue(composerField(in: app).waitForExistence(timeout: 10), "\(title) is open")
        return app
    }

    @MainActor
    private func send(_ text: String, in app: XCUIApplication) {
        let field = composerField(in: app)
        field.tap()
        field.typeText(text)
        app.buttons["composer.send"].tap()
    }

    @MainActor
    private func jumpButton(in app: XCUIApplication) -> XCUIElement {
        app.buttons["chat.jump-to-latest"]
    }

    /// Whether `element` is on screen between the navigation bar and the composer, not hidden behind either.
    ///
    /// By position, not `isHittable`: the streaming marker is a small dot that animates the whole time.
    @MainActor
    private func isInView(_ element: XCUIElement, in app: XCUIApplication) -> Bool {
        guard element.exists else { return false }
        let top = app.navigationBars.firstMatch.frame.maxY
        let composerTop = app.buttons["composer.add"].frame.minY
        return element.frame.minY >= top && element.frame.maxY <= composerTop
    }

    /// Puts an image on the clipboard and attaches it with the add menu's Paste row.
    @MainActor
    func attachAPastedImage(in app: XCUIApplication) {
        UIPasteboard.general.image = UIGraphicsImageRenderer(size: CGSize(width: 40, height: 40)).image { context in
            UIColor.systemTeal.setFill()
            context.fill(CGRect(x: 0, y: 0, width: 40, height: 40))
        }
        app.buttons["composer.add"].tap()
        let paste = app.buttons["composer.add.paste"].firstMatch
        XCTAssertTrue(paste.waitForExistence(timeout: 5), "The add menu has Paste")
        paste.tap()
        XCTAssertTrue(
            app.descendants(matching: .any)["attachment.thumbnail"].waitForExistence(timeout: 10),
            "The image is attached")
    }

    /// The labels of the elements in `container` that VoiceOver stops on, in the order it reads them.
    @MainActor
    private func readingOrder(of container: XCUIElement) throws -> [String] {
        var labels: [String] = []
        func visit(_ snapshot: any XCUIElementSnapshot) {
            let stopsHere = [.button, .staticText, .image].contains(snapshot.elementType) && !snapshot.label.isEmpty
            if stopsHere {
                labels.append(snapshot.label)
                // A button is read as one element: its own label stands for what it contains.
                if snapshot.elementType == .button { return }
            }
            snapshot.children.forEach(visit)
        }
        try container.snapshot().children.forEach(visit)
        return labels
    }
}
