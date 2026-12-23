import XCTest

/// Plays through the example gadgets past their first screen, as a person would,
/// and keeps screenshots of what it saw (attachments; also PNGs in
/// `TEST_RUNNER_SHOTS`, a folder on this Mac, when it's set).
@MainActor final class ExamplesUITests: XCTestCase {
    var app = XCUIApplication()

    override func setUp() {
        continueAfterFailure = true
        app = XCUIApplication()
        app.launchArguments = ["-gadgat.welcomed", "YES"]
        app.launch()
    }

    func testStarfallPlaysARound() throws {
        open("dev.swiftjsx.starfall")
        let play = app.buttons["Play"].firstMatch
        XCTAssertTrue(play.waitForExistence(timeout: 20), app.debugDescription)
        play.tap()
        sleep(1)
        // Drop comets across the top of the field.
        let window = app.windows.firstMatch
        for (i, x) in [0.2, 0.5, 0.8, 0.35, 0.65].enumerated() {
            window.coordinate(withNormalizedOffset: CGVector(dx: x, dy: 0.22)).tap()
            usleep(400_000)
            if i == 1 { shot("starfall-falling") }
        }
        sleep(2)
        shot("starfall-playing")
        // Keep dropping until the round ends.
        let again = app.buttons["Play again"].firstMatch
        for _ in 0..<30 where !again.exists {
            window.coordinate(withNormalizedOffset: CGVector(dx: .random(in: 0.15...0.85), dy: 0.22)).tap()
            usleep(600_000)
        }
        XCTAssertTrue(again.waitForExistence(timeout: 20), "the round never ended: \(app.debugDescription)")
        shot("starfall-over")
    }

    func testSketchbookDrawsAndSaves() throws {
        open("dev.swiftjsx.sketchbook")
        let draw = app.buttons["Draw it"].firstMatch
        XCTAssertTrue(draw.waitForExistence(timeout: 20), app.debugDescription)
        shot("sketchbook-home")
        draw.tap()
        let done = app.buttons["Done"].firstMatch
        XCTAssertTrue(done.waitForExistence(timeout: 10), app.debugDescription)
        sleep(1)
        // A few strokes: a wave and a circle-ish loop.
        let window = app.windows.firstMatch
        func stroke(_ points: [CGVector]) {
            for (a, b) in zip(points, points.dropFirst()) {
                window.coordinate(withNormalizedOffset: a).press(forDuration: 0.05, thenDragTo: window.coordinate(withNormalizedOffset: b))
            }
        }
        stroke([CGVector(dx: 0.15, dy: 0.35), CGVector(dx: 0.4, dy: 0.25), CGVector(dx: 0.6, dy: 0.45), CGVector(dx: 0.85, dy: 0.35)])
        stroke([CGVector(dx: 0.3, dy: 0.55), CGVector(dx: 0.5, dy: 0.5), CGVector(dx: 0.7, dy: 0.6), CGVector(dx: 0.5, dy: 0.7), CGVector(dx: 0.3, dy: 0.6)])
        shot("sketchbook-editor")
        done.tap()
        sleep(3)
        shot("sketchbook-saved")
        // Open the sketch, then its looks.
        // The thumbnail sits above its title and "… ago".
        let sketch = app.staticTexts.matching(NSPredicate(format: "label ENDSWITH 'ago'")).firstMatch
        if sketch.waitForExistence(timeout: 10) {
            sketch.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0)).withOffset(CGVector(dx: 0, dy: -200)).tap()
            sleep(1)
            shot("sketchbook-viewer")
            let looks = app.buttons["Looks"].firstMatch
            if looks.waitForExistence(timeout: 5) {
                looks.tap()
                sleep(3)
                shot("sketchbook-looks")
            } else {
                XCTFail("no Looks: \(app.debugDescription)")
            }
        } else {
            XCTFail("the saved sketch isn't on the shelf: \(app.debugDescription)")
        }
    }

    func testBeatPadPlaysAPattern() throws {
        open("dev.swiftjsx.beatpad")
        let idle = app.staticTexts.matching(NSPredicate(format: "label CONTAINS 'tap the grid'")).firstMatch
        XCTAssertTrue(idle.waitForExistence(timeout: 20), app.debugDescription)
        let window = app.windows.firstMatch
        // Clap row cells (the grid's fourth row).
        for x in [0.2, 0.42, 0.63, 0.84] {
            window.coordinate(withNormalizedOffset: CGVector(dx: x, dy: 0.598)).tap()
        }
        // The big play circle at the left of the transport.
        window.coordinate(withNormalizedOffset: CGVector(dx: 0.13, dy: 0.31)).tap()
        let playing = app.staticTexts.matching(NSPredicate(format: "label CONTAINS 'in the loop'")).firstMatch
        XCTAssertTrue(playing.waitForExistence(timeout: 5), "didn't start playing: \(app.debugDescription)")
        sleep(2)
        shot("beatpad-playing")
    }

    /// Rain with gadg.at in the background: what App Review is told to try for the audio
    /// background mode (AppStore.md). A simulator running a test never puts the app to sleep,
    /// so this only shows it survives; on a phone, listen.
    func testBeatPadsRainKeepsPlayingInTheBackground() throws {
        open("dev.swiftjsx.beatpad")
        let dry = app.buttons["Dry"].firstMatch, rain = app.buttons["Rain"].firstMatch
        XCTAssertTrue(rain.waitForExistence(timeout: 20), app.debugDescription)
        for _ in 0..<4 where !rain.isHittable { app.swipeUp() }
        rain.tap()
        sleep(1)
        shot("beatpad-rain")
        XCUIDevice.shared.press(.home)
        XCTAssertFalse(app.wait(for: .runningBackgroundSuspended, timeout: 8), "asleep: the rain stopped")
        app.activate()
        XCTAssertTrue(dry.waitForExistence(timeout: 5))
        if ProcessInfo.processInfo.environment["GADGAT_KEEP_RAIN"] == nil { dry.tap() }
    }

    // MARK: -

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
