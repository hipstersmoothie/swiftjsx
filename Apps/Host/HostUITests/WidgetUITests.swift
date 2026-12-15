import XCTest

/// Adds the gadg.at widget to the Home Screen (SpringBoard's own UI), so the
/// widget extension runs and reports its memory (widgets/extension.json in the
/// App Group). Run with TEST_RUNNER_GADGAT_WIDGET_TEST=1.
final class WidgetUITests: XCTestCase {
    func testAddTheWidgetToTheHomeScreen() throws {
        guard ProcessInfo.processInfo.environment["GADGAT_WIDGET_TEST"] != nil else {
            throw XCTSkip("Set TEST_RUNNER_GADGAT_WIDGET_TEST=1 (it edits the simulator's Home Screen)")
        }
        // Another widget extension's display name, to measure it the same way (a baseline).
        let name = ProcessInfo.processInfo.environment["GADGAT_WIDGET_NAME"] ?? "gadg.at"
        let app = XCUIApplication()
        app.launch()
        // The app renders widget timelines after launch.
        sleep(8)
        XCUIDevice.shared.press(.home)
        let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        let icon = springboard.icons.firstMatch
        XCTAssertTrue(icon.waitForExistence(timeout: 10))
        // Long-press an empty spot to edit the Home Screen; then Edit → Add Widget → gadg.at.
        springboard.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.62)).press(forDuration: 1.5)
        sleep(2)
        springboard.buttons["Edit"].tap()
        sleep(1)
        let add = springboard.buttons.matching(NSPredicate(format: "label CONTAINS[c] 'Widget'")).firstMatch
        XCTAssertTrue(add.waitForExistence(timeout: 5))
        add.tap()
        sleep(2)
        let search = springboard.searchFields["Search Widgets"]
        XCTAssertTrue(search.waitForExistence(timeout: 5))
        search.tap()
        search.typeText(name)
        sleep(2)
        let cell = springboard.cells.matching(NSPredicate(format: "label BEGINSWITH %@", name)).firstMatch
        XCTAssertTrue(cell.waitForExistence(timeout: 5), springboard.debugDescription)
        cell.tap()
        sleep(2)
        let addWidget = springboard.buttons[" Add Widget"]
        XCTAssertTrue(addWidget.waitForExistence(timeout: 5), springboard.debugDescription)
        addWidget.tap()
        sleep(2)
        let done = springboard.buttons["Done"]
        if done.waitForExistence(timeout: 5) { done.tap() }
        // Time for the extension to draw (it writes widgets/extension.json).
        sleep(6)
        let widget = springboard.icons.matching(NSPredicate(format: "identifier BEGINSWITH %@ AND value == 'Widget'", name)).firstMatch
        XCTAssertTrue(widget.waitForExistence(timeout: 5), springboard.debugDescription)
        // What the extension reported (it can't be read from here): see the README.
    }
}
