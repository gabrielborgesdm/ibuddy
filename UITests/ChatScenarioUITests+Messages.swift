import XCTest

/// Sent messages in the seeded conversations: an answer's Copy and Select Text, and a message with ten photos.
extension ChatScenarioUITests {
    /// Scenario: .spec("chat/copy-an-answer").
    ///
    /// The answer's Copy is the lower of the two: the code block's own sits in its header, above the code.
    @MainActor
    func testCopyAnAnswer() {
        let app = open("Code sample")
        let copies = app.buttons.matching(identifier: "copy.button")
        XCTAssertTrue(copies.firstMatch.waitForExistence(timeout: 5))
        let answerCopy = copies.allElementsBoundByIndex.max { $0.frame.minY < $1.frame.minY }
        answerCopy?.tap()

        let copied = app.buttons.matching(NSPredicate(format: "label == %@", "Copied")).firstMatch
        XCTAssertTrue(copied.waitForExistence(timeout: 2), "The answer's Copy says Copied")
        XCTAssertEqual(copied.identifier, "copy.button")
        XCTAssertGreaterThan(
            copied.frame.minY,
            app.staticTexts.matching(
                NSPredicate(format: "label BEGINSWITH %@", "func greet()")
            ).firstMatch.frame.maxY, "…under the answer")
    }

    /// Scenario: .spec("chat-attachments/message-with-ten-images").
    @MainActor
    func testMessageWithTenImages() throws {
        let app = open("Ten photos")
        let strip = app.descendants(matching: .any)["message.attachments"].firstMatch
        XCTAssertTrue(strip.waitForExistence(timeout: 5), "The photos sit above the message")
        for number in 1...10 {
            let photo = app.descendants(matching: .any)
                .matching(NSPredicate(format: "label BEGINSWITH %@", "Photo, Photo \(number)")).firstMatch
            XCTAssertTrue(photo.exists, "VoiceOver reads Photo \(number)")
        }
        let last = app.descendants(matching: .any)
            .matching(NSPredicate(format: "label BEGINSWITH %@", "Photo, Photo 10")).firstMatch
        let first = app.descendants(matching: .any)
            .matching(NSPredicate(format: "label BEGINSWITH %@", "Photo, Photo 1,")).firstMatch
        // The strip starts at its trailing end, so the last photo shows and the first is reached by swiping.
        for _ in 0..<4 where !first.isHittable { strip.swipeRight() }
        XCTAssertTrue(first.isHittable, "The first photo can be reached")
        for _ in 0..<4 where !last.isHittable { strip.swipeLeft() }
        XCTAssertTrue(last.isHittable, "…and so can the last")
        try app.auditWhenEnabled {
            AuditExemption.isTitleMenuButton($0)
                || AuditExemption.isCheckedNearPass($0, labels: ["Which of these is sharpest?", "Copy", "Share"])
                || AuditExemption.isUnnamedNearPass($0)  // Copy and Share, which the audit now reports unnamed
        }
    }

    /// Scenario: .spec("chat/select-part-of-an-answer").
    @MainActor
    func testSelectPartOfAnAnswer() {
        let app = open("Lease")
        let answer = app.staticTexts["Rent is due on the first of each month."]
        XCTAssertTrue(answer.waitForExistence(timeout: 5))

        answer.press(forDuration: 1.2)
        let select = app.buttons["message.selectText"]
        XCTAssertTrue(select.waitForExistence(timeout: 5), "The long-press menu offers Select Text")
        select.tap()

        let text = app.textViews["selectText.text"]
        XCTAssertTrue(text.waitForExistence(timeout: 5), "A sheet shows the answer's text")
        XCTAssertEqual(text.value as? String, "Rent is due on the first of each month.")
        text.press(forDuration: 1.2)
        XCTAssertTrue(
            app.menuItems["Copy"].waitForExistence(timeout: 5) || app.buttons["Copy"].exists,
            "Text in the sheet can be selected and copied")
        app.buttons["selectText.done"].tap()
        XCTAssertTrue(text.waitForNonExistence(timeout: 5), "Done closes the sheet")
    }
}
