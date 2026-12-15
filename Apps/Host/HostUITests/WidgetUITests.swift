import XCTest

/// Adds the gadg.at widget to the Home Screen (SpringBoard's own UI), so the
/// widget extension runs and reports its memory (widgets/extension.json in the
/// App Group). Run with TEST_RUNNER_GADGAT_WIDGET_TEST=1.
@MainActor final class WidgetUITests: XCTestCase {
    @MainActor var springboard: XCUIApplication { XCUIApplication(bundleIdentifier: "com.apple.springboard") }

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
        try addWidget(named: name)
    }

    /// Taps a todo's circle in the Todos widget: the app runs the action in the
    /// background and the widget shows one todo fewer. Adds the widget first if
    /// it isn't on the Home Screen.
    func testAWidgetButtonCompletesATodo() throws {
        guard ProcessInfo.processInfo.environment["GADGAT_WIDGET_TEST"] != nil else {
            throw XCTSkip("Set TEST_RUNNER_GADGAT_WIDGET_TEST=1 (it edits the simulator's Home Screen)")
        }
        let app = XCUIApplication()
        // Fresh Todos data, so the widget starts at the seed (3 due today).
        app.launchArguments = ["--reset-app", "dev.swiftjsx.todos"]
        app.launch()
        sleep(8)
        app.terminate()
        XCUIDevice.shared.press(.home)
        let widget = springboard.icons.matching(NSPredicate(format: "identifier BEGINSWITH 'gadg.at' AND value == 'Widget'")).firstMatch
        if !widget.waitForExistence(timeout: 5) { try addWidget(named: "gadg.at") }
        let count = widget.staticTexts["3"]
        XCTAssertTrue(count.waitForExistence(timeout: 10), springboard.debugDescription)
        let button = widget.buttons.firstMatch
        XCTAssertTrue(button.waitForExistence(timeout: 5), springboard.debugDescription)
        let start = Date()
        button.tap()
        XCTAssertTrue(widget.staticTexts["2"].waitForExistence(timeout: 20), springboard.debugDescription)
        print("widget button: count updated after \(String(format: "%.1f", Date().timeIntervalSince(start))) s")
    }

    private func addWidget(named name: String) throws {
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
