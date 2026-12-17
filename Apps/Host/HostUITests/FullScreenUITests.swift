import XCTest

/// Full screen, as a person uses it: from a gadget's ⋯ menu, out again with the corner
/// button, remembered the next time it opens; and the setting that opens gadgets full
/// screen instead of in a sheet.
@MainActor final class FullScreenUITests: XCTestCase {
    var app = XCUIApplication()

    override func setUp() {
        continueAfterFailure = false
    }

    private func launch(opensFullScreen: Bool) {
        app = XCUIApplication()
        app.launchArguments = ["--forget-full-screen", "--opens-full-screen", opensFullScreen ? "on" : "off"]
        app.launch()
    }

    func testFullScreenFromTheMenuAndBack() throws {
        launch(opensFullScreen: false)
        open("dev.swiftjsx.starfall")
        let close = app.buttons["closeGadget"].firstMatch
        XCTAssertTrue(close.waitForExistence(timeout: 20), app.debugDescription)
        XCTAssertTrue(app.buttons["Play"].firstMatch.waitForExistence(timeout: 20), app.debugDescription)

        // ⋯ → Full Screen: the bar goes, the corner button comes.
        app.buttons["More"].firstMatch.tap()
        app.buttons["Full Screen"].firstMatch.tap()
        let exit = app.buttons["exitFullScreen"].firstMatch
        XCTAssertTrue(exit.waitForExistence(timeout: 5), app.debugDescription)
        XCTAssertFalse(close.exists, "the bar should be gone in full screen")
        // The game is still the same game, and still takes taps.
        let play = app.buttons["Play"].firstMatch
        XCTAssertTrue(play.waitForExistence(timeout: 5), app.debugDescription)
        shot("full-screen")

        // The corner button leaves full screen, back to the sheet and its bar.
        exit.tap()
        XCTAssertTrue(close.waitForExistence(timeout: 5), app.debugDescription)
        XCTAssertFalse(exit.exists)

        // Full screen again, then close it from the corner button's menu.
        app.buttons["More"].firstMatch.tap()
        app.buttons["Full Screen"].firstMatch.tap()
        XCTAssertTrue(exit.waitForExistence(timeout: 5), app.debugDescription)
        exit.press(forDuration: 1.0)
        let closeItem = app.buttons["Close Starfall"].firstMatch
        XCTAssertTrue(closeItem.waitForExistence(timeout: 5), app.debugDescription)
        closeItem.tap()
        XCTAssertTrue(exit.waitForNonExistence(timeout: 5), app.debugDescription)

        // It opens full screen next time: the person chose that for it.
        open("dev.swiftjsx.starfall")
        XCTAssertTrue(exit.waitForExistence(timeout: 20), app.debugDescription)
        XCTAssertFalse(close.exists)
        exit.tap()
        XCTAssertTrue(close.waitForExistence(timeout: 5), app.debugDescription)
        close.tap()
    }

    func testTheSettingOpensGadgetsFullScreen() throws {
        launch(opensFullScreen: true)
        open("dev.swiftjsx.starfall")
        // A full-screen page with its bar: no sheet to swipe down.
        let close = app.buttons["closeGadget"].firstMatch
        XCTAssertTrue(close.waitForExistence(timeout: 20), app.debugDescription)
        XCTAssertTrue(app.buttons["Play"].firstMatch.waitForExistence(timeout: 20), app.debugDescription)
        shot("opens-full-screen")
        // All the way full screen, in place, and back.
        app.buttons["More"].firstMatch.tap()
        app.buttons["Full Screen"].firstMatch.tap()
        let exit = app.buttons["exitFullScreen"].firstMatch
        XCTAssertTrue(exit.waitForExistence(timeout: 5), app.debugDescription)
        XCTAssertFalse(close.exists)
        exit.tap()
        XCTAssertTrue(close.waitForExistence(timeout: 5), app.debugDescription)
        close.tap()
        XCTAssertTrue(close.waitForNonExistence(timeout: 5), app.debugDescription)
    }

    private func open(_ id: String) {
        let icon = app.buttons[id]
        // The gallery's cards are tall, and only the ones near the screen exist.
        for _ in 0..<24 where !(icon.exists && icon.isHittable) {
            app.swipeUp(velocity: .slow)
        }
        XCTAssertTrue(icon.waitForExistence(timeout: 15), app.debugDescription)
        icon.tap()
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
