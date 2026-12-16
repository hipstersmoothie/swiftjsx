import XCTest

/// "Send to…" a gadget: the system share sheet (shown by the app with a link),
/// the gadg.at share extension, Todos picked; the extension leaves the link in
/// the App Group and the app adds it to Todos the next time it runs.
@MainActor final class ShareUITests: XCTestCase {
    func testALinkSharedToTodosBecomesATodo() throws {
        let link = "https://example.com/lemon-pasta-\(Int.random(in: 1000...9999))"
        let app = XCUIApplication()
        app.launchArguments = ["--share-sheet", link]
        app.launch()

        // The share sheet's row of apps: gadg.at (the extension).
        let sheetApp = NSPredicate(format: "label == 'gadg.at'")
        let cell = app.cells.matching(sheetApp).firstMatch
        let button = app.buttons.matching(sheetApp).firstMatch
        let deadline = Date().addingTimeInterval(15)
        while !cell.exists && !button.exists && Date() < deadline { sleep(1) }
        if !cell.exists && !button.exists { print(app.debugDescription) }
        XCTAssertTrue(cell.exists || button.exists, "no gadg.at in the share sheet")
        (cell.exists ? cell : button).tap()

        // The extension's list of gadgets that take links.
        let todos = app.buttons["share-dev.swiftjsx.todos"]
        XCTAssertTrue(todos.waitForExistence(timeout: 15), app.debugDescription)
        todos.tap()
        // It says "Sent to Todos" and closes itself after a moment (too quick to check reliably).
        sleep(3)

        // Next launch: the app hands it to Todos, which puts it in the Inbox.
        app.terminate()
        app.launchArguments = []
        app.launch()
        sleep(3)  // it delivers what was shared at launch
        let icon = app.buttons["dev.swiftjsx.todos"]
        // Near the end of the library's gallery: scroll to it.
        _ = app.buttons["New Gadget"].firstMatch.waitForExistence(timeout: 10)
        for _ in 0..<24 where !(icon.exists && icon.isHittable) {
            app.swipeUp(velocity: .slow)
        }
        XCTAssertTrue(icon.waitForExistence(timeout: 10), app.debugDescription)
        icon.tap()
        let inbox = app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH 'Inbox'")).firstMatch
        XCTAssertTrue(inbox.waitForExistence(timeout: 20), app.debugDescription)
        inbox.tap()
        let todo = app.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", String(link.dropFirst(8)))).firstMatch
        XCTAssertTrue(todo.waitForExistence(timeout: 10), app.debugDescription)
    }
}
