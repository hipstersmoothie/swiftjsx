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
        // One of its own, last on the page: others there may show other gadgets.
        try addWidget(named: "gadg.at", choosing: "Todos")
        let widgets = springboard.icons.matching(NSPredicate(format: "identifier BEGINSWITH 'gadg.at' AND value == 'Widget'"))
        let widget = widgets.containing(NSPredicate(format: "elementType == %d AND label == 'Today'", XCUIElement.ElementType.staticText.rawValue)).firstMatch
        XCTAssertTrue(widget.waitForExistence(timeout: 10), springboard.debugDescription)
        // On the next page: what's in it only shows once it's on screen.
        if widget.frame.minX >= springboard.frame.width { springboard.swipeLeft(); sleep(1) }
        let count = widget.staticTexts["3"]
        XCTAssertTrue(count.waitForExistence(timeout: 10), springboard.debugDescription)
        let button = widget.buttons.firstMatch
        XCTAssertTrue(button.waitForExistence(timeout: 5), springboard.debugDescription)
        let start = Date()
        button.tap()
        XCTAssertTrue(widget.staticTexts["2"].waitForExistence(timeout: 20), springboard.debugDescription)
        attach("tapped")
        print("widget button: count updated after \(String(format: "%.1f", Date().timeIntervalSince(start))) s")
    }

    /// Two widgets, a different gadget in each: a new one asks which gadget it's for.
    /// GADGAT_WIDGET_GADGET names the first (one with no widget of its own shows its icon);
    /// the second is Todos.
    func testEachWidgetAsksForItsGadget() throws {
        guard let first = ProcessInfo.processInfo.environment["GADGAT_WIDGET_GADGET"] else {
            throw XCTSkip("Set TEST_RUNNER_GADGAT_WIDGET_GADGET to a gadget's name (it edits the simulator's Home Screen)")
        }
        let app = XCUIApplication()
        app.launch()
        sleep(8)
        XCUIDevice.shared.press(.home)
        for (index, name) in [first, "Todos"].enumerated() {
            try addWidget(named: "gadg.at", choosing: name)
            attach("home-\(index)")
        }
    }

    private func attach(_ name: String) {
        let shot = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        shot.name = name
        shot.lifetime = .keepAlways
        add(shot)
    }

    private func addWidget(named name: String, choosing gadget: String? = nil) throws {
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
        attach("gallery")
        addWidget.tap()
        sleep(3)
        attach("added")
        if let gadget {
            // It asks which gadget: the row's button opens the list.
            let row = springboard.buttons.matching(NSPredicate(format: "label == 'Choose' OR label == 'Gadget'")).firstMatch
            XCTAssertTrue(row.waitForExistence(timeout: 5), springboard.debugDescription)
            row.tap()
            sleep(2)
            attach("choices")
            let choice = springboard.staticTexts.matching(NSPredicate(format: "label == %@", gadget)).firstMatch
            XCTAssertTrue(choice.waitForExistence(timeout: 5), springboard.debugDescription)
            choice.tap()
            sleep(2)
            attach("chosen")
            // Tapping outside closes it.
            springboard.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.06)).tap()
            sleep(2)
        } else {
            // Leave it with what it has.
            springboard.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.06)).tap()
            sleep(1)
        }
        let done = springboard.buttons["Done"]
        if done.waitForExistence(timeout: 5) { done.tap() }
        // Time for the extension to draw (it writes widgets/extension.json).
        sleep(6)
        let widget = springboard.icons.matching(NSPredicate(format: "identifier BEGINSWITH %@ AND value == 'Widget'", name)).firstMatch
        XCTAssertTrue(widget.waitForExistence(timeout: 5), springboard.debugDescription)
        // What the extension reported (it can't be read from here): see the README.
    }
}

/// Control Center lists the gadg.at control, and its settings offer Todos'
/// "What's Due Today" (actions with no input). Leaving Control Center's edit
/// mode isn't reliable from a UI test, so tapping the control (which runs the
/// same app-side path as a widget button) is tried by hand.
/// Run with TEST_RUNNER_GADGAT_WIDGET_TEST=1 (it adds a control).
@MainActor final class ControlUITests: XCTestCase {
    func testTheControlOffersGadgetActions() throws {
        guard ProcessInfo.processInfo.environment["GADGAT_WIDGET_TEST"] != nil else {
            throw XCTSkip("Set TEST_RUNNER_GADGAT_WIDGET_TEST=1 (it edits Control Center)")
        }
        let app = XCUIApplication()
        app.launch()
        sleep(6)
        app.terminate()
        let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        XCUIDevice.shared.press(.home)
        sleep(1)
        // Control Center: swipe down from the top right.
        let start = springboard.coordinate(withNormalizedOffset: CGVector(dx: 0.9, dy: 0.01))
        start.press(forDuration: 0.1, thenDragTo: springboard.coordinate(withNormalizedOffset: CGVector(dx: 0.9, dy: 0.6)))
        sleep(2)
        springboard.buttons["Add Controls"].tap()
        sleep(2)
        let addControl = springboard.buttons.matching(NSPredicate(format: "label CONTAINS[c] 'Add a Control'")).firstMatch
        XCTAssertTrue(addControl.waitForExistence(timeout: 5))
        addControl.tap()
        sleep(2)
        let ours = springboard.buttons["GadgetControl"]
        if !ours.isHittable {
            let search = springboard.searchFields["Search Controls"]
            search.tap()
            search.typeText("gadg.at")
            sleep(2)
        }
        XCTAssertTrue(ours.waitForExistence(timeout: 5), springboard.debugDescription)
        ours.tap()
        sleep(3)
        // promptsForUserConfiguration: pick the action.
        let pick = springboard.buttons["Action"]
        XCTAssertTrue(pick.waitForExistence(timeout: 5), springboard.debugDescription)
        pick.tap()
        sleep(2)
        let choice = springboard.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "What's Due Today")).firstMatch
        XCTAssertTrue(choice.waitForExistence(timeout: 5), springboard.debugDescription)
        // Only actions without input are offered.
        XCTAssertFalse(springboard.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Add a Todo")).firstMatch.exists)
        choice.tap()
        sleep(1)
        XCUIDevice.shared.press(.home)
    }
}

