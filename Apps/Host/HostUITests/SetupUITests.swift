import XCTest

/// Making a gadget without an AI connected: the setup sheet, a provider's page, and a key
/// that doesn't work, typed and pasted, said to be so where it was entered.
@MainActor final class SetupUITests: XCTestCase {
    override func setUp() { continueAfterFailure = false }

    func testAWrongKeyIsCaughtWhereItsPasted() throws {
        let app = XCUIApplication()
        app.launchArguments = ["-gadgat.welcomed", "YES"]
        app.launch()
        let new = app.buttons["New Gadget"].firstMatch
        XCTAssertTrue(new.waitForExistence(timeout: 15), app.debugDescription)
        new.tap()
        let openRouter = app.buttons["setup-openrouter"].firstMatch
        XCTAssertTrue(openRouter.waitForExistence(timeout: 10), app.debugDescription)
        openRouter.tap()

        // OpenRouter's answer, or (offline) that it couldn't be asked: never "connected".
        let problem = app.staticTexts.matching(NSPredicate(format: "label CONTAINS 'accept that key' OR label CONTAINS 'check the key'")).firstMatch
        app.buttons["Type It Instead"].firstMatch.tap()
        let field = app.secureTextFields.firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 5), app.debugDescription)
        field.tap()
        field.typeText("sk-or-not-a-key\n")
        XCTAssertTrue(problem.waitForExistence(timeout: 25), app.debugDescription)
        XCTAssertFalse(app.buttons["setupDone"].exists)

        // Copied while the page is up, as when coming back from the provider's site.
        UIPasteboard.general.string = "sk-or-not-a-key-either"
        app.activate()
        let paste = app.buttons["Paste"].firstMatch
        XCTAssertTrue(paste.waitForExistence(timeout: 5), app.debugDescription)
        let enabled = expectation(for: NSPredicate(format: "isEnabled == true"), evaluatedWith: paste)
        wait(for: [enabled], timeout: 5)
        let shot = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        shot.name = "setup-paste"; shot.lifetime = .keepAlways
        add(shot)
        paste.tap()
        XCTAssertTrue(app.staticTexts["Checking your key…"].waitForExistence(timeout: 3) || problem.waitForExistence(timeout: 25), app.debugDescription)
        XCTAssertTrue(problem.waitForExistence(timeout: 25), app.debugDescription)
    }
}
