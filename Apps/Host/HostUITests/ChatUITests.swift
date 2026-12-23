import XCTest

/// The create screen's conversation, without an agent (the scripted turns): a quick reply
/// sends a bubble, the reply comes back, and the gadget's name opens its details.
@MainActor final class ChatUITests: XCTestCase {
    func testAScriptedTurnAndTheDetails() throws {
        let app = XCUIApplication()
        app.launchArguments = ["-gadgat.welcomed", "YES"]
        app.launch()
        let new = app.buttons["New Gadget"].firstMatch
        XCTAssertTrue(new.waitForExistence(timeout: 15), app.debugDescription)
        new.tap()
        // No AI connected yet: the way to connect one, or a demo first.
        let demo = app.buttons["Watch a Demo First"].firstMatch
        XCTAssertTrue(demo.waitForExistence(timeout: 10), app.debugDescription)
        demo.tap()

        let send = app.buttons["Send: Make me a tip calculator."].firstMatch
        XCTAssertTrue(send.waitForExistence(timeout: 20), app.debugDescription)
        send.tap()
        let reply = app.staticTexts["Here's a tip calculator: type the bill and pick a tip."]
        XCTAssertTrue(reply.waitForExistence(timeout: 20), app.debugDescription)
        XCTAssertTrue(app.staticTexts["Make me a tip calculator."].exists)
        shot("chat-scripted")

        // The name at the top opens problems, the view tree and the files.
        let header = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Tip Splitter'")).firstMatch
        XCTAssertTrue(header.waitForExistence(timeout: 10), app.debugDescription)
        header.tap()
        XCTAssertTrue(app.buttons["Files"].waitForExistence(timeout: 10), app.debugDescription)
        app.buttons["Files"].tap()
        let file = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'App.tsx'")).firstMatch
        XCTAssertTrue(file.waitForExistence(timeout: 5), app.debugDescription)
        shot("chat-details")
        app.buttons["Done"].firstMatch.tap()

        // The shrunk preview is live: a tap on it reaches the gadget.
        let tip = app.buttons["20%"].firstMatch
        XCTAssertTrue(tip.waitForExistence(timeout: 10), app.debugDescription)
        tip.tap()
        XCTAssertTrue(NSPredicate(format: "isSelected == true").evaluate(with: tip), app.debugDescription)

        // And it opens full size, with a way back to the chat.
        app.buttons["Open full screen"].firstMatch.tap()
        let back = app.buttons["Back to chat"].firstMatch
        XCTAssertTrue(back.waitForExistence(timeout: 10), app.debugDescription)
        shot("chat-full-screen")
        back.tap()
        XCTAssertTrue(app.buttons["Open full screen"].waitForExistence(timeout: 10), app.debugDescription)

        // Close asks first: it builds, so Save is offered beside Discard.
        app.buttons["Close"].firstMatch.tap()
        XCTAssertTrue(app.staticTexts["Close without saving?"].waitForExistence(timeout: 5), app.debugDescription)
        XCTAssertTrue(app.buttons["Save"].exists, app.debugDescription)
        shot("chat-close")
        app.buttons["Discard Changes"].firstMatch.tap()
        XCTAssertTrue(new.waitForExistence(timeout: 10), app.debugDescription)
    }

    private func shot(_ name: String) {
        let png = XCUIScreen.main.screenshot().pngRepresentation
        let attachment = XCTAttachment(data: png, uniformTypeIdentifier: "public.png")
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
        if let dir = ProcessInfo.processInfo.environment["SHOTS"] {
            try? png.write(to: URL(fileURLWithPath: dir).appendingPathComponent("\(name).png"))
        }
    }
}
