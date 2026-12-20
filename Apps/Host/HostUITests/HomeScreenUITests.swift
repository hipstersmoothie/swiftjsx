import XCTest

/// A gadget on the Home Screen, as a person adds it: ⋯ → Add to Home Screen in gadg.at,
/// Continue in Safari, then Safari's ⋯ → Share → View More → Add to Home Screen → Add. Then
/// the icon opens the gadget in gadg.at: from a cold start, with the app in the background
/// showing the gadget, and with it showing the library.
///
/// It edits the simulator's Home Screen, so it runs only with TEST_RUNNER_GADGAT_HOME_SCREEN_TEST=1.
/// TEST_RUNNER_GADGAT_SITE is the page to use instead of https://gadg.at/homescreen: a local copy
/// of site/public served over https, with a certificate the simulator trusts (`xcrun simctl
/// keychain <udid> add-root-cert cert.pem`), at /homescreen (see the README).
@MainActor final class HomeScreenUITests: XCTestCase {
    let app = XCUIApplication()
    var safari: XCUIApplication { XCUIApplication(bundleIdentifier: "com.apple.mobilesafari") }
    var springboard: XCUIApplication { XCUIApplication(bundleIdentifier: "com.apple.springboard") }
    let gadget = (id: "dev.swiftjsx.water", name: "Water")

    override func setUp() {
        continueAfterFailure = false
    }

    func testAddAGadgetToTheHomeScreenAndOpenIt() throws {
        let env = ProcessInfo.processInfo.environment
        guard env["GADGAT_HOME_SCREEN_TEST"] != nil else {
            throw XCTSkip("Set TEST_RUNNER_GADGAT_HOME_SCREEN_TEST=1 (it edits the simulator's Home Screen)")
        }
        XCUIDevice.shared.press(.home)
        removeIcons()

        app.launchArguments = ["--forget-full-screen", "--opens-full-screen", "off"]
            + (env["GADGAT_SITE"].map { ["--site", $0] } ?? [])
        app.launch()
        open(gadget.id)
        let close = app.buttons["closeGadget"].firstMatch
        XCTAssertTrue(close.waitForExistence(timeout: 20), app.debugDescription)

        // gadg.at: ⋯ → Add to Home Screen, what will happen, Continue in Safari.
        app.buttons["More"].firstMatch.tap()
        app.buttons["Add to Home Screen"].firstMatch.tap()
        let next = app.buttons["continueInSafari"]
        XCTAssertTrue(next.waitForExistence(timeout: 5), app.debugDescription)
        shot("1-sheet")
        next.tap()

        // Safari, on the page, which says how.
        XCTAssertTrue(safari.wait(for: .runningForeground, timeout: 10))
        XCTAssertTrue(safari.staticTexts["Add \(gadget.name) to your Home Screen"].waitForExistence(timeout: 15), safari.debugDescription)
        sleep(1)
        shot("2-safari")
        addToHomeScreenInSafari()

        // On the Home Screen with its own icon and name.
        XCUIDevice.shared.press(.home)
        let icon = springboard.icons[gadget.name].firstMatch
        XCTAssertTrue(icon.waitForExistence(timeout: 10), springboard.debugDescription)
        reveal(icon)
        shot("3-home-screen")

        // From a cold start: the gadget, as a page of its own.
        app.terminate()
        var start = Date()
        reveal(icon)
        icon.tap()
        XCTAssertTrue(app.wait(for: .runningForeground, timeout: 10), "gadg.at didn't open (a prompt?)")
        XCTAssertTrue(close.waitForExistence(timeout: 20), app.debugDescription)
        print("home screen: cold start, \(gadget.name) up \(String(format: "%.1f", Date().timeIntervalSince(start))) s after the tap")
        shot("4-opened-cold")

        // Again, with gadg.at in the background showing it: just back to it.
        XCUIDevice.shared.press(.home)
        start = Date()
        reveal(icon)
        icon.tap()
        XCTAssertTrue(app.wait(for: .runningForeground, timeout: 10), "gadg.at didn't open the second time")
        XCTAssertTrue(close.waitForExistence(timeout: 10), app.debugDescription)
        print("home screen: warm, back in \(String(format: "%.1f", Date().timeIntervalSince(start))) s")

        // Closed (gadg.at on its library), the icon opens it again.
        close.tap()
        XCTAssertTrue(close.waitForNonExistence(timeout: 5), app.debugDescription)
        XCUIDevice.shared.press(.home)
        start = Date()
        reveal(icon)
        icon.tap()
        XCTAssertTrue(app.wait(for: .runningForeground, timeout: 10))
        XCTAssertTrue(close.waitForExistence(timeout: 20), app.debugDescription)
        print("home screen: from the library, \(gadget.name) up in \(String(format: "%.1f", Date().timeIntervalSince(start))) s")
        shot("5-opened-from-library")

        XCUIDevice.shared.press(.home)
        // TEST_RUNNER_GADGAT_HOME_SCREEN_KEEP=1 leaves the icon, for testOpenTheIcon.
        if env["GADGAT_HOME_SCREEN_KEEP"] == nil { removeIcons() }
    }

    /// Just the icon, for watching (or recording) what opening it looks like: from a cold
    /// start, then again from the Home Screen with gadg.at in the background. Needs the icon
    /// (testAddAGadgetToTheHomeScreenAndOpenIt with TEST_RUNNER_GADGAT_HOME_SCREEN_KEEP=1).
    func testOpenTheIcon() throws {
        guard ProcessInfo.processInfo.environment["GADGAT_HOME_SCREEN_TEST"] != nil else {
            throw XCTSkip("Set TEST_RUNNER_GADGAT_HOME_SCREEN_TEST=1 (it uses the simulator's Home Screen)")
        }
        app.terminate()
        XCUIDevice.shared.press(.home)
        let icon = springboard.icons[gadget.name].firstMatch
        guard icon.waitForExistence(timeout: 5) else { throw XCTSkip("No \(gadget.name) icon on the Home Screen") }
        reveal(icon)
        sleep(2)
        icon.tap()
        XCTAssertTrue(app.buttons["closeGadget"].firstMatch.waitForExistence(timeout: 20), app.debugDescription)
        sleep(3)
        XCUIDevice.shared.press(.home)
        reveal(icon)
        sleep(2)
        icon.tap()
        XCTAssertTrue(app.buttons["closeGadget"].firstMatch.waitForExistence(timeout: 10), app.debugDescription)
        sleep(3)
    }

    /// Safari on iOS 26: ⋯ → Share → View More → Add to Home Screen → Add.
    private func addToHomeScreenInSafari() {
        // First-run tips over the toolbar.
        let tip = safari.buttons["xmark.circle.fill"]
        if tip.exists { tip.tap() }
        let more = safari.buttons["MoreMenuButton"]
        XCTAssertTrue(more.waitForExistence(timeout: 5), safari.debugDescription)
        more.tap()
        let share = safari.buttons["ShareButton"]
        XCTAssertTrue(share.waitForExistence(timeout: 5), safari.debugDescription)
        share.tap()
        // Under View More, down the list.
        let add = safari.descendants(matching: .any).matching(NSPredicate(format: "label == 'Add to Home Screen' AND (elementType == %d OR elementType == %d)",
                                                                           XCUIElement.ElementType.button.rawValue, XCUIElement.ElementType.cell.rawValue)).firstMatch
        let viewMore = safari.cells["View More"].firstMatch
        if viewMore.waitForExistence(timeout: 3) { viewMore.tap() }
        for _ in 0..<4 where !(add.exists && add.isHittable) {
            safari.swipeUp()
        }
        XCTAssertTrue(add.waitForExistence(timeout: 5), safari.debugDescription)
        add.tap()
        let confirm = safari.buttons["Add"].firstMatch
        XCTAssertTrue(confirm.waitForExistence(timeout: 5), safari.debugDescription)
        // The keyboard's first-run tip covers the sheet the first time.
        for button in [springboard.buttons["Continue"].firstMatch, safari.buttons["Continue"].firstMatch] where button.exists {
            button.tap()
        }
        shot("2b-add-sheet")
        confirm.tap()
        sleep(2)
    }

    /// Goes to the Home Screen page with `icon` on it (pressing Home goes back to the first).
    private func reveal(_ icon: XCUIElement) {
        for _ in 0..<4 where !icon.isHittable {
            springboard.swipeLeft()
            sleep(1)
        }
        XCTAssertTrue(icon.isHittable, springboard.debugDescription)
    }

    /// Takes the gadget's icons off the Home Screen (from earlier runs).
    private func removeIcons() {
        for _ in 0..<5 {
            let icon = springboard.icons[gadget.name].firstMatch
            guard icon.waitForExistence(timeout: 2) else { return }
            for _ in 0..<4 where !icon.isHittable { springboard.swipeLeft(); sleep(1) }
            icon.press(forDuration: 1.2)
            let remove = springboard.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Remove' OR label BEGINSWITH 'Delete'")).firstMatch
            guard remove.waitForExistence(timeout: 3) else { return }
            remove.tap()
            // "Delete Bookmark?" / "Remove from Home Screen?"
            let confirm = springboard.alerts.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Delete' OR label BEGINSWITH 'Remove'")).firstMatch
            if confirm.waitForExistence(timeout: 3) { confirm.tap() }
            sleep(1)
        }
    }

    private func open(_ id: String) {
        let icon = app.buttons[id]
        for _ in 0..<24 where !(icon.exists && icon.isHittable) {
            app.swipeUp(velocity: .slow)
        }
        XCTAssertTrue(icon.waitForExistence(timeout: 15), app.debugDescription)
        reveal(icon)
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
