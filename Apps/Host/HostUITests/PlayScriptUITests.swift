import ObjectiveC
import XCTest

/// Plays a gadget from a script, for checking games by eye and recording them
/// (`xcrun simctl io <device> recordVideo` alongside). The script is a JSON file
/// on this Mac named by `TEST_RUNNER_PLAY_SCRIPT` (xcodebuild passes it on):
///
///     { "show": "starfall",                       // the example to open (`--show`)
///       "steps": [
///         { "wait": 2 },                          // seconds
///         { "button": "Play" },                   // tap a button by its label (waits for it)
///         { "tap": [0.5, 0.3] },                  // a point, as fractions of the screen
///         { "hold": [0.2, 0.85], "duration": 0.8 },
///         { "drag": [[0.5, 0.6], [0.8, 0.6]], "duration": 0.2 },
///         { "repeat": 5, "steps": [ … ] },
///         { "shot": "name" }                      // a screenshot (PNG in TEST_RUNNER_SHOTS)
///       ] }
///
/// Taps and holds are one finger at a time (XCUITest has no multi-touch).
@MainActor final class PlayScriptUITests: XCTestCase {
    var app = XCUIApplication()

    func testPlayScript() throws {
        guard let path = ProcessInfo.processInfo.environment["PLAY_SCRIPT"],
              let data = FileManager.default.contents(atPath: path),
              let script = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw XCTSkip("No PLAY_SCRIPT")
        }
        continueAfterFailure = true
        Self.skipWaitingForIdle()
        app = XCUIApplication()
        if let name = script["show"] as? String { app.launchArguments = ["--show", name] }
        app.launch()
        run(script["steps"] as? [[String: Any]] ?? [])
    }

    /// A game animates every frame, so it never goes idle, and XCUITest waits for
    /// idle before every tap (seconds each). Games don't need it: skip the wait.
    private static var skipped = false
    private static func skipWaitingForIdle() {
        guard !skipped, let process = NSClassFromString("XCUIApplicationProcess") else { return }
        skipped = true
        let noop: @convention(block) (AnyObject, Bool) -> Void = { _, _ in }
        let noop2: @convention(block) (AnyObject, Bool, Bool) -> Void = { _, _, _ in }
        for (name, block) in [("waitForQuiescenceIncludingAnimationsIdle:", imp_implementationWithBlock(noop)),
                              ("waitForQuiescenceIncludingAnimationsIdle:isPreEvent:", imp_implementationWithBlock(noop2))] {
            if let method = class_getInstanceMethod(process, NSSelectorFromString(name)) { method_setImplementation(method, block) }
        }
    }

    private func run(_ steps: [[String: Any]]) {
        let window = app.windows.firstMatch
        func point(_ value: Any?) -> XCUICoordinate? {
            guard let xy = value as? [Double], xy.count == 2 else { return nil }
            return window.coordinate(withNormalizedOffset: CGVector(dx: xy[0], dy: xy[1]))
        }
        for step in steps {
            let duration = (step["duration"] as? Double) ?? 0.1
            if let seconds = step["wait"] as? Double {
                usleep(UInt32(seconds * 1_000_000))
            } else if let label = step["button"] as? String {
                let button = app.buttons[label].firstMatch
                if button.waitForExistence(timeout: (step["timeout"] as? Double) ?? 15) { button.tap() }
                else { XCTFail("No button \"\(label)\"") }
            } else if let at = point(step["tap"]) {
                at.tap()
            } else if let at = point(step["hold"]) {
                at.press(forDuration: duration)
            } else if let path = step["drag"] as? [Any], path.count == 2, let from = point(path[0]), let to = point(path[1]) {
                from.press(forDuration: 0.05, thenDragTo: to, withVelocity: .default, thenHoldForDuration: duration)
            } else if let times = step["repeat"] as? Int {
                for _ in 0..<times { run(step["steps"] as? [[String: Any]] ?? []) }
            } else if let name = step["shot"] as? String {
                shot(name)
            }
        }
    }

    private func shot(_ name: String) {
        let screenshot = XCUIScreen.main.screenshot()
        let attachment = XCTAttachment(screenshot: screenshot)
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
        if let folder = ProcessInfo.processInfo.environment["SHOTS"] {
            try? screenshot.pngRepresentation.write(to: URL(fileURLWithPath: folder).appendingPathComponent("\(name).png"))
        }
    }
}
