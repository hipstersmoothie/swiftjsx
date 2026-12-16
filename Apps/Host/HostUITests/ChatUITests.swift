import XCTest

/// The create screen's conversation, without an agent (the scripted turns): a quick reply
/// sends a bubble, the reply comes back, and the gadget's name opens its details.
@MainActor final class ChatUITests: XCTestCase {
    func testAScriptedTurnAndTheDetails() throws {
        let app = XCUIApplication()
        app.launch()
        let new = app.buttons["New Gadget"].firstMatch
        XCTAssertTrue(new.waitForExistence(timeout: 15), app.debugDescription)
        new.tap()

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
        app.buttons["Close"].firstMatch.tap()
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
