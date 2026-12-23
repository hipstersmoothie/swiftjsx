import XCTest

/// The grabber under the create screen's preview stays under the finger: the preview
/// grows and shrinks by exactly as much as it's dragged.
@MainActor final class PreviewResizeUITests: XCTestCase {
    func testTheGrabberFollowsTheFinger() throws {
        let app = XCUIApplication()
        app.launchArguments = ["-gadgat.welcomed", "YES"]
        app.launch()
        let new = app.buttons["New Gadget"].firstMatch
        XCTAssertTrue(new.waitForExistence(timeout: 15), app.debugDescription)
        new.tap()
        let demo = app.buttons["Watch a Demo First"].firstMatch
        XCTAssertTrue(demo.waitForExistence(timeout: 10), app.debugDescription)
        demo.tap()
        // A gadget in the preview and a conversation under it, as when it's really dragged.
        let send = app.buttons["Send: Make me a tip calculator."].firstMatch
        XCTAssertTrue(send.waitForExistence(timeout: 20), app.debugDescription)
        send.tap()
        XCTAssertTrue(app.buttons["20%"].firstMatch.waitForExistence(timeout: 20), app.debugDescription)

        let grabber = app.descendants(matching: .any)["Resize the preview"].firstMatch
        XCTAssertTrue(grabber.waitForExistence(timeout: 20), app.debugDescription)
        for distance in [-120.0, 150.0] {
            let before = grabber.frame.midY
            let start = grabber.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
            start.press(forDuration: 0.1, thenDragTo: start.withOffset(CGVector(dx: 0, dy: distance)),
                        withVelocity: 120, thenHoldForDuration: 0.3)
            XCTAssertEqual(grabber.frame.midY - before, distance, accuracy: 4)
        }
    }
}
