import XCTest

/// The create screen's message field, with an agent (the scripted demo): what's sent
/// leaves the field, from the Send button (with a word the keyboard hadn't finished with)
/// and from the keyboard's Send key (which, in a field of more than one line, types a
/// newline unless the app takes it as Send).
@MainActor final class ComposerUITests: XCTestCase {
    override func setUp() {
        continueAfterFailure = false
    }

    func testSendingEmptiesTheField() throws {
        let app = XCUIApplication()
        app.launchArguments = ["--demo-agent"]
        app.launch()
        let new = app.buttons["New Gadget"].firstMatch
        XCTAssertTrue(new.waitForExistence(timeout: 15), app.debugDescription)
        new.tap()

        let field = app.textViews.firstMatch.exists ? app.textViews.firstMatch : app.textFields.firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 20), app.debugDescription)
        field.tap()
        // The last word misspelled and unfinished: autocorrect has it when Send is tapped.
        field.typeText("Make me a tip calcuator")
        app.buttons["Send"].firstMatch.tap()

        let bubble = app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH 'Make me a tip'")).firstMatch
        XCTAssertTrue(bubble.waitForExistence(timeout: 10), app.debugDescription)
        sleep(2)
        expectEmpty(field, "after the Send button")

        // The keyboard's Send key, once the agent is done with the first.
        XCTAssertTrue(app.buttons["Send"].firstMatch.waitForExistence(timeout: 30), app.debugDescription)
        field.tap()
        field.typeText("Split it between friends\n")
        let second = app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH 'Split it between'")).firstMatch
        XCTAssertTrue(second.waitForExistence(timeout: 10), "not sent; the field has \(String(describing: field.value).debugDescription)")
        sleep(2)
        expectEmpty(field, "after the keyboard's Send")

        // Closed without saving: no draft left for the next test's New Gadget.
        XCTAssertTrue(app.buttons["Send"].firstMatch.waitForExistence(timeout: 30), app.debugDescription)
        discard(app)
        XCTAssertTrue(new.waitForExistence(timeout: 10), app.debugDescription)
    }

    /// Stopped, a request offers to keep going; Close asks before it loses the work, and
    /// doesn't when there's none.
    func testStopKeepGoingAndClose() throws {
        let app = XCUIApplication()
        app.launchArguments = ["--demo-agent-slow"]
        app.launch()
        let new = app.buttons["New Gadget"].firstMatch
        XCTAssertTrue(new.waitForExistence(timeout: 15), app.debugDescription)
        new.tap()

        // Nothing done yet: Close just closes.
        let close = app.buttons["Close"].firstMatch
        XCTAssertTrue(close.waitForExistence(timeout: 20), app.debugDescription)
        close.tap()
        XCTAssertTrue(new.waitForExistence(timeout: 10), app.debugDescription)
        new.tap()

        let field = app.textViews.firstMatch.exists ? app.textViews.firstMatch : app.textFields.firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 20), app.debugDescription)
        field.tap()
        field.typeText("Make me a tip calculator")
        app.buttons["Send"].firstMatch.tap()
        let stop = app.buttons["Stop"].firstMatch
        XCTAssertTrue(stop.waitForExistence(timeout: 5), app.debugDescription)
        stop.tap()

        let keepGoing = app.buttons["Send: Keep going"].firstMatch
        XCTAssertTrue(keepGoing.waitForExistence(timeout: 15), app.debugDescription)
        keepGoing.tap()
        let bubble = app.staticTexts["Keep going"].firstMatch
        XCTAssertTrue(bubble.waitForExistence(timeout: 10), app.debugDescription)

        // Still working: Close says so, and stops it.
        XCTAssertTrue(app.buttons["Stop"].firstMatch.waitForExistence(timeout: 5), app.debugDescription)
        app.buttons["Close"].firstMatch.tap()
        XCTAssertTrue(app.buttons["Stop and Discard"].waitForExistence(timeout: 5), app.debugDescription)
        app.buttons["Stop and Discard"].firstMatch.tap()
        XCTAssertTrue(new.waitForExistence(timeout: 10), app.debugDescription)
    }

    /// Close, then Discard Changes in the dialog that asks.
    private func discard(_ app: XCUIApplication) {
        app.buttons["Close"].firstMatch.tap()
        XCTAssertTrue(app.staticTexts["Close without saving?"].waitForExistence(timeout: 5), app.debugDescription)
        app.buttons["Discard Changes"].firstMatch.tap()
    }

    private func expectEmpty(_ field: XCUIElement, _ when: String) {
        let value = (field.value as? String) ?? ""
        XCTAssertTrue(value.isEmpty || value == field.placeholderValue, "\(when), the field still has \(value.debugDescription)")
    }
}

/// "Make it shine" in the create chat: offered once there's an app, opens the looks, and the
/// one picked is sent as the person's message.
@MainActor final class ShineUITests: XCTestCase {
    func testPickingALookSendsIt() throws {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["--demo-agent"]
        app.launch()
        let new = app.buttons["New Gadget"].firstMatch
        XCTAssertTrue(new.waitForExistence(timeout: 15), app.debugDescription)
        new.tap()
        let field = app.textViews.firstMatch.exists ? app.textViews.firstMatch : app.textFields.firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 20), app.debugDescription)
        // Nothing to restyle yet.
        XCTAssertFalse(app.buttons["Make it shine"].exists)
        field.tap()
        field.typeText("Make me a tip calculator")
        app.buttons["Send"].firstMatch.tap()

        let shine = app.buttons["Make it shine"].firstMatch
        XCTAssertTrue(shine.waitForExistence(timeout: 40), app.debugDescription)
        keep("shine-chip")
        shine.tap()
        let ocean = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Ocean'")).firstMatch
        XCTAssertTrue(ocean.waitForExistence(timeout: 5), app.debugDescription)
        sleep(1)
        keep("shine-looks")
        ocean.tap()
        XCTAssertTrue(app.staticTexts["Make it shine with the Ocean look."].waitForExistence(timeout: 10), app.debugDescription)
    }

    private func keep(_ name: String) {
        let shot = XCUIScreen.main.screenshot()
        if let folder = ProcessInfo.processInfo.environment["SHOTS"] {
            try? FileManager.default.createDirectory(atPath: folder, withIntermediateDirectories: true)
            try? shot.pngRepresentation.write(to: URL(fileURLWithPath: folder).appendingPathComponent("\(name).png"))
        }
        let attachment = XCTAttachment(screenshot: shot)
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }
}
