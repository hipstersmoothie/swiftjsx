import XCTest

/// The App Store screenshots (run on an iPhone 17 Pro Max simulator, then scaled to 1206×2622
/// for the 6.3" slot): Beat Pad, Starfall and Sketchbook in use, then the library, last so
/// Jump Back In shows them. PNGs in `TEST_RUNNER_SHOTS`:
///
///     xcrun simctl status_bar <udid> override --time 9:41 --batteryState charged --batteryLevel 100
///     TEST_RUNNER_SHOTS=/tmp/gadgat-shots xcodebuild test -project Host.xcodeproj -scheme Host \
///       -destination 'platform=iOS Simulator,name=iPhone 17 Pro Max' -only-testing:HostUITests/AppStoreShotsUITests
///
/// The making-one screens come from `--agent-demo` (its `gadgat-*.png` in Documents).
@MainActor final class AppStoreShotsUITests: XCTestCase {
    var app = XCUIApplication()

    override func setUp() {
        continueAfterFailure = true
        app = XCUIApplication()
        app.launch()
        let skip = app.buttons["Skip"].firstMatch
        if skip.waitForExistence(timeout: 3) { skip.tap() }
        let notNow = app.buttons["Not Now"].firstMatch
        if notNow.waitForExistence(timeout: 5) { notNow.tap() }
        sleep(2)
    }

    func test5Library() throws {
        shot("01-library")
    }

    func test2BeatPad() throws {
        open("dev.swiftjsx.beatpad")
        let idle = app.staticTexts.matching(NSPredicate(format: "label CONTAINS 'tap the grid'")).firstMatch
        XCTAssertTrue(idle.waitForExistence(timeout: 20), app.debugDescription)
        let window = app.windows.firstMatch
        // Clap row cells (the grid's fourth row), as ExamplesUITests does.
        for x in [0.2, 0.42, 0.63, 0.84] {
            window.coordinate(withNormalizedOffset: CGVector(dx: x, dy: 0.598)).tap()
        }
        window.coordinate(withNormalizedOffset: CGVector(dx: 0.13, dy: 0.31)).tap()
        sleep(2)
        shot("02-beatpad")
    }

    func test3Starfall() throws {
        open("dev.swiftjsx.starfall")
        let play = app.buttons["Play"].firstMatch
        XCTAssertTrue(play.waitForExistence(timeout: 20), app.debugDescription)
        play.tap()
        sleep(1)
        let window = app.windows.firstMatch
        for x in [0.2, 0.5, 0.8, 0.35, 0.65] {
            window.coordinate(withNormalizedOffset: CGVector(dx: x, dy: 0.22)).tap()
            usleep(400_000)
        }
        sleep(1)
        shot("03-starfall")
    }

    func test4Sketchbook() throws {
        open("dev.swiftjsx.sketchbook")
        let draw = app.buttons["Draw it"].firstMatch
        XCTAssertTrue(draw.waitForExistence(timeout: 20), app.debugDescription)
        draw.tap()
        XCTAssertTrue(app.buttons["Done"].firstMatch.waitForExistence(timeout: 10), app.debugDescription)
        sleep(1)
        let window = app.windows.firstMatch
        func stroke(_ points: [CGVector]) {
            for (a, b) in zip(points, points.dropFirst()) {
                window.coordinate(withNormalizedOffset: a).press(forDuration: 0.05, thenDragTo: window.coordinate(withNormalizedOffset: b))
            }
        }
        stroke([CGVector(dx: 0.15, dy: 0.35), CGVector(dx: 0.4, dy: 0.25), CGVector(dx: 0.6, dy: 0.45), CGVector(dx: 0.85, dy: 0.35)])
        stroke([CGVector(dx: 0.3, dy: 0.55), CGVector(dx: 0.5, dy: 0.5), CGVector(dx: 0.7, dy: 0.6), CGVector(dx: 0.5, dy: 0.7), CGVector(dx: 0.3, dy: 0.6)])
        shot("04-sketchbook")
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
