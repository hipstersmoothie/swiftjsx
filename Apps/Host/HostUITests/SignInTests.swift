import XCTest

/// Signs in to gadg.at through the in-app browser sheet, as a person would, against a
/// local PDS (spikes/atproto/dev-network.mjs), with gadg.at's real OAuth client: the PDS
/// fetches https://gadg.at/oauth/client-metadata.json and redirects to at.gadg:/oauth/callback.
///
///     TEST_RUNNER_GADGAT_DEV_NETWORK=http://127.0.0.1:2585 xcodebuild test -scheme Host …
final class SignInTests: XCTestCase {
    struct Account: Decodable { let handle: String; let password: String }
    struct Config: Decodable { let accounts: [Account] }

    func testSignInThroughTheBrowserSheet() throws {
        guard let devNetwork = ProcessInfo.processInfo.environment["GADGAT_DEV_NETWORK"], let base = URL(string: devNetwork) else {
            throw XCTSkip("Set TEST_RUNNER_GADGAT_DEV_NETWORK to a running dev-network.mjs")
        }
        let config = try JSONDecoder().decode(Config.self, from: Data(contentsOf: base.appendingPathComponent("config")))
        let account = try XCTUnwrap(config.accounts.first)

        let app = XCUIApplication()
        app.launchArguments = ["--atproto-browser", devNetwork]
        app.launch()

        app.buttons["Account"].firstMatch.tap()
        let handle = app.textFields["handle"]
        XCTAssertTrue(handle.waitForExistence(timeout: 10), dump(app))
        handle.tap()
        handle.typeText(account.handle)
        app.buttons["signIn"].tap()

        // "“gadg.at” Wants to Use “localhost” to Sign In"
        let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        let proceed = springboard.buttons["Continue"]
        if proceed.waitForExistence(timeout: 10) { proceed.tap() }

        // The PDS's sign-in page (the handle comes filled in from login_hint).
        let password = app.secureTextFields.firstMatch
        XCTAssertTrue(password.waitForExistence(timeout: 20), dump(app))
        // Typing into a web page's field in the simulator sometimes drops or doubles a key, so
        // show the password as text, check it, and type it again until it's right.
        app.webViews.buttons["Make visible"].firstMatch.tap()
        let field = app.webViews.textFields["Password"].firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 5), dump(app))
        for _ in 0..<4 {
            field.tap()
            let typed = field.value as? String ?? ""
            if typed == account.password { break }
            if !typed.isEmpty, typed != field.placeholderValue {
                field.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: typed.count + 2))
            }
            field.typeText(account.password)
            Thread.sleep(forTimeInterval: 0.5)
        }
        XCTAssertEqual(field.value as? String, account.password)
        // The keyboard covers the page's Sign In button (a tap there types a letter), so put it away first.
        app.webViews.staticTexts["Enter your password"].firstMatch.tap()
        let keyboardGone = expectation(for: NSPredicate(format: "exists == false"), evaluatedWith: app.keyboards.firstMatch)
        wait(for: [keyboardGone], timeout: 5)
        app.webViews.buttons["Sign in"].firstMatch.tap()

        // iOS offers to save the password.
        let notNow = app.alerts.buttons["Not Now"]
        if notNow.waitForExistence(timeout: 5) { notNow.tap() }

        // Its consent page.
        let accept = app.buttons.matching(NSPredicate(format: "label IN %@", ["Accept", "Authorize", "Allow", "Approve", "Continue"])).firstMatch
        XCTAssertTrue(accept.waitForExistence(timeout: 20), dump(app))
        accept.tap()

        let signedIn = app.descendants(matching: .any)["signedInAs"]
        XCTAssertTrue(signedIn.waitForExistence(timeout: 20), dump(app))
        XCTAssertEqual(signedIn.label, "Signed in as, @\(account.handle)")
    }

    private func dump(_ app: XCUIApplication) -> String { app.debugDescription }
}
