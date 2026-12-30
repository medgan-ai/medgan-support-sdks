import XCTest

/// Talks to a real workspace through the live chat page. Runs only when the sample was built
/// with SUPPORT_WIDGET_BASE and SUPPORT_APP_KEY; otherwise it is skipped.
final class SupportSampleUITests: XCTestCase {
    private let question = "How long do refunds take?"

    override func setUp() {
        continueAfterFailure = false
    }

    private func screenshot(_ app: XCUIApplication, _ name: String) {
        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    /// The chat's text box: a textarea, which XCUITest shows as a text view (or a text field).
    private func input(_ app: XCUIApplication, timeout: TimeInterval) -> XCUIElement? {
        let web = app.webViews.firstMatch
        let deadline = Date().addingTimeInterval(timeout)
        repeat {
            for candidate in [web.textViews.firstMatch, web.textFields.firstMatch] where candidate.exists {
                return candidate
            }
            _ = web.textViews.firstMatch.waitForExistence(timeout: 1)
        } while Date() < deadline
        return nil
    }

    private func waitForAny(_ elements: [XCUIElement], timeout: TimeInterval) -> XCUIElement? {
        let deadline = Date().addingTimeInterval(timeout)
        repeat {
            if let found = elements.first(where: { $0.exists }) { return found }
            _ = elements[0].waitForExistence(timeout: 1)
        } while Date() < deadline
        return nil
    }

    private func failureText(_ app: XCUIApplication) -> XCUIElement {
        let messages = ["Something went wrong. Please try again.", "Many messages right now. Please try again in a minute."]
        return app.webViews.staticTexts.matching(NSPredicate(format: "label IN %@", messages)).firstMatch
    }

    func testAskGetReplyTalkToAPersonAndSwitchToArabic() throws {
        let app = XCUIApplication()
        app.launch()

        if app.staticTexts["sample.unconfigured"].waitForExistence(timeout: 5) {
            throw XCTSkip("SUPPORT_WIDGET_BASE and SUPPORT_APP_KEY are not set for this build")
        }
        app.buttons["sample.open"].tap()

        let web = app.webViews.firstMatch
        XCTAssertTrue(web.waitForExistence(timeout: 30), "no WebView")
        guard let box = input(app, timeout: 60) else {
            screenshot(app, "00-no-input")
            return XCTFail("the chat page did not load (native message: \(app.staticTexts["support.unavailable"].exists))")
        }
        screenshot(app, "01-en-open")

        box.tap()
        box.typeText(question)
        web.buttons["Send"].tap()

        // "Talk to a person" shows once a turn has finished; an error bubble means it failed.
        let person = web.buttons["Talk to a person"]
        let sendToTeam = web.buttons["Send to the team"]
        let done = waitForAny([person, sendToTeam, failureText(app)], timeout: 120)
        XCTAssertFalse(failureText(app).exists, "the turn failed")
        XCTAssertNotNil(done, "no reply within two minutes")
        sleep(1)
        screenshot(app, "02-en-reply")

        if person.exists { person.tap() }
        XCTAssertTrue(sendToTeam.waitForExistence(timeout: 15), "the hand-over card did not open")
        screenshot(app, "03-en-person")
        let notNow = web.buttons["Not now"]
        if notNow.exists { notNow.tap() }

        // The page's close button dismisses the native screen.
        web.buttons["Close chat"].tap()
        XCTAssertTrue(app.buttons["sample.open"].waitForExistence(timeout: 10), "close did not dismiss")
        XCTAssertNotEqual(app.staticTexts["sample.replies"].label, "Replies: 0", "the message event did not reach the app")

        app.buttons["sample.language"].tap()
        app.buttons["sample.open"].tap()
        XCTAssertTrue(app.webViews.firstMatch.buttons["إرسال"].waitForExistence(timeout: 60), "no Arabic chat")
        sleep(2)
        screenshot(app, "04-ar")
    }
}
