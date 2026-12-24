import XCTest

/// The app with room (run on an iPad simulator; skipped on a phone): the create screen's chat
/// beside the live gadget, the details as a column, a hardware keyboard, and gadgets as pages.
/// PNGs in `TEST_RUNNER_SHOTS` when it's set.
@MainActor final class PadUITests: XCTestCase {
    var app = XCUIApplication()

    override func setUp() async throws {
        continueAfterFailure = false
        try XCTSkipUnless(UIDevice.current.userInterfaceIdiom == .pad, "for an iPad")
        XCUIDevice.shared.orientation = .landscapeLeft
        app = XCUIApplication()
    }

    override func tearDown() async throws {
        XCUIDevice.shared.orientation = .portrait
    }

    func testTheChatIsBesideTheGadget() throws {
        app.launchArguments = ["-gadgat.welcomed", "YES", "--demo-agent", "--new"]
        app.launch()
        // A run that ended halfway left its draft, which comes back.
        if app.buttons["Undo"].firstMatch.waitForExistence(timeout: 6) {
            discard()
            app.buttons["New Gadget"].firstMatch.tap()
        }
        let field = app.descendants(matching: .any).matching(NSPredicate(format: "placeholderValue == 'Describe your gadget'")).firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 20), app.debugDescription)
        let handle = app.descendants(matching: .any)["Resize the chat"].firstMatch
        XCTAssertTrue(handle.waitForExistence(timeout: 5), app.debugDescription)
        XCTAssertLessThan(field.frame.maxX, handle.frame.midX)
        app.buttons["iPhone"].firstMatch.tap()

        // Return sends. (Shift-Return, a new line, can't be pressed here: try it on a Mac.)
        field.tap()
        field.typeText("A tip calculator")
        shot("pad-typing")
        app.typeText("\n")
        XCTAssertTrue(app.staticTexts["A tip calculator"].waitForExistence(timeout: 5), app.debugDescription)

        // The gadget is on the other side of the handle, live.
        let tip = app.buttons["20%"].firstMatch
        XCTAssertTrue(tip.waitForExistence(timeout: 30), app.debugDescription)
        XCTAssertGreaterThan(tip.frame.minX, handle.frame.midX)
        tip.tap()
        XCTAssertTrue(app.buttons["Save"].firstMatch.wait(for: \.isEnabled, toEqual: true, timeout: 20))
        shot("pad-create-phone")

        // The handle follows the finger.
        for distance in [90.0, -90.0] {
            let before = handle.frame.midX
            let start = handle.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
            start.press(forDuration: 0.1, thenDragTo: start.withOffset(CGVector(dx: distance, dy: 0)), withVelocity: 120, thenHoldForDuration: 0.3)
            XCTAssertEqual(handle.frame.midX - before, distance, accuracy: 4)
        }

        // The same gadget on an iPad's screen, and its code in a column beside it.
        app.buttons["iPad"].firstMatch.tap()
        XCTAssertTrue(tip.waitForExistence(timeout: 10), app.debugDescription)
        app.buttons["Code and problems"].firstMatch.tap()
        let file = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'App.tsx'")).firstMatch
        XCTAssertTrue(file.waitForExistence(timeout: 5), app.debugDescription)
        XCTAssertTrue(tip.isHittable, "the details are beside the gadget, not over it")
        sleep(1)
        shot("pad-create-ipad")
        file.tap()
        sleep(1)
        shot("pad-create-code")
        // The code can be searched, once it's been tapped.
        let code = app.textViews["code"].firstMatch
        if code.exists {
            code.coordinate(withNormalizedOffset: CGVector(dx: 0.6, dy: 0.3)).tap()
            app.typeKey("f", modifierFlags: .command)
            XCTAssertTrue(app.searchFields.firstMatch.waitForExistence(timeout: 5), app.debugDescription)
            shot("pad-create-find")
            app.buttons["Done"].firstMatch.tap()
        }
        app.buttons["Code and problems"].firstMatch.tap()
        XCTAssertTrue(file.waitForNonExistence(timeout: 5))

        XCUIDevice.shared.orientation = .portrait
        sleep(2)
        XCTAssertTrue(handle.exists, "still side by side upright")
        shot("pad-create-upright")
        discard()
    }

    /// Dragged slim (iPadOS 26's windows), the chat goes under the gadget, which carries on.
    func testASlimWindowStacksThem() throws {
        app.launchArguments = ["-gadgat.welcomed", "YES", "--demo"]
        app.launch()
        let send = app.buttons["Send: Make me a tip calculator."].firstMatch
        XCTAssertTrue(send.waitForExistence(timeout: 20), app.debugDescription)
        send.tap()
        let tip = app.buttons["25%"].firstMatch
        XCTAssertTrue(tip.waitForExistence(timeout: 20), app.debugDescription)
        tip.tap()
        let window = app.windows.firstMatch
        let full = window.frame
        let corner = window.coordinate(withNormalizedOffset: CGVector(dx: 0.997, dy: 0.997))
        corner.press(forDuration: 0.2, thenDragTo: window.coordinate(withNormalizedOffset: CGVector(dx: 0.42, dy: 0.95)),
                     withVelocity: 400, thenHoldForDuration: 0.3)
        sleep(2)
        shot("pad-slim")
        try XCTSkipIf(window.frame.width > full.width - 50, "this iPad isn't showing apps in windows")
        XCTAssertTrue(app.descendants(matching: .any)["Resize the preview"].firstMatch.waitForExistence(timeout: 5), app.debugDescription)
        XCTAssertTrue(tip.isSelected, "the gadget carried on")
        // Not under the window's own buttons.
        XCTAssertTrue(app.buttons["Close"].firstMatch.isHittable)
        discard()
        // Back to the whole screen: the next launch would open as slim.
        let slim = window.frame
        let edge = window.coordinate(withNormalizedOffset: CGVector(dx: 0.997, dy: 0.997))
        edge.press(forDuration: 0.2, thenDragTo: edge.withOffset(CGVector(dx: full.maxX - slim.maxX, dy: full.maxY - slim.maxY)),
                   withVelocity: 400, thenHoldForDuration: 0.3)
        sleep(2)
        XCTAssertGreaterThan(window.frame.width, full.width - 50)
    }

    /// Nothing made yet: the pane asks, with ideas; picking one fills it in, to send or change.
    func testANewGadgetStartsWithIdeas() throws {
        app.launchArguments = ["-gadgat.welcomed", "YES", "--demo-agent", "--new"]
        app.launch()
        if app.buttons["Undo"].firstMatch.waitForExistence(timeout: 6) {
            discard()
            app.buttons["New Gadget"].firstMatch.tap()
        }
        let idea = app.buttons["Idea: Split the bill with friends"].firstMatch
        XCTAssertTrue(idea.waitForExistence(timeout: 20), app.debugDescription)
        shot("pad-start")
        XCTAssertFalse(app.buttons["Save"].firstMatch.isEnabled)
        idea.tap()
        let filled = app.descendants(matching: .any).matching(NSPredicate(format: "value == 'Split the bill with friends'")).firstMatch
        XCTAssertTrue(filled.waitForExistence(timeout: 5), app.debugDescription)
        app.buttons["Send"].firstMatch.tap()
        XCTAssertTrue(idea.waitForNonExistence(timeout: 5))
        XCTAssertTrue(app.buttons["Save"].firstMatch.wait(for: \.isEnabled, toEqual: true, timeout: 40))
        app.buttons["Restart the gadget"].firstMatch.tap()
        XCTAssertTrue(app.buttons["20%"].firstMatch.waitForExistence(timeout: 20), app.debugDescription)

        // The code's pane is resized by its own line; its tabs show the rest.
        app.buttons["Code and problems"].firstMatch.tap()
        let line = app.descendants(matching: .any)["Resize the code"].firstMatch
        XCTAssertTrue(line.waitForExistence(timeout: 5), app.debugDescription)
        // Out and back: the width is kept for the next run.
        for distance in [-60.0, 60.0] {
            let before = line.frame.midX
            let start = line.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
            start.press(forDuration: 0.1, thenDragTo: start.withOffset(CGVector(dx: distance, dy: 0)), withVelocity: 120, thenHoldForDuration: 0.3)
            XCTAssertEqual(line.frame.midX - before, distance, accuracy: 4)
        }
        app.buttons["View Tree"].firstMatch.tap()
        XCTAssertTrue(app.buttons["Screenshot"].firstMatch.waitForExistence(timeout: 5))
        app.buttons["Problems"].firstMatch.tap()
        XCTAssertTrue(app.staticTexts["No problems"].firstMatch.waitForExistence(timeout: 5), app.debugDescription)
        discard()
    }

    private func discard() {
        app.buttons["Close"].firstMatch.tap()
        XCTAssertTrue(app.buttons["Discard Changes"].firstMatch.waitForExistence(timeout: 5), app.debugDescription)
        app.buttons["Discard Changes"].firstMatch.tap()
        XCTAssertTrue(app.buttons["New Gadget"].firstMatch.waitForExistence(timeout: 10), app.debugDescription)
    }

    func testGadgetsOpenAsPagesAndTheKeyboardWorks() throws {
        app.launchArguments = ["-gadgat.welcomed", "YES", "-gadgat.opensGadgetsFullScreen", "NO"]
        app.launch()
        XCTAssertTrue(app.buttons["dev.swiftjsx.habits"].waitForExistence(timeout: 20), app.debugDescription)
        sleep(1)
        shot("pad-library")
        for id in ["habits", "notes"] {
            let card = app.buttons["dev.swiftjsx.\(id)"]
            for _ in 0..<12 where !(card.exists && card.isHittable) { app.swipeUp(velocity: .slow) }
            card.tap()
            let close = app.buttons["closeGadget"].firstMatch
            XCTAssertTrue(close.waitForExistence(timeout: 10), app.debugDescription)
            sleep(4)
            shot("pad-\(id)")
            // Escape's other key: the simulator doesn't pass Escape itself on.
            app.typeKey(".", modifierFlags: .command)
            XCTAssertTrue(close.waitForNonExistence(timeout: 5), "Escape closes it")
        }
        // ⌘N: the create screen, or connecting an AI first.
        app.typeKey("n", modifierFlags: .command)
        XCTAssertTrue(app.buttons["Watch a Demo First"].firstMatch.waitForExistence(timeout: 10), app.debugDescription)
        shot("pad-setup")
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
