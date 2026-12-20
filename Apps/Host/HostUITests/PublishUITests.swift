import XCTest

/// The share sheet, as a person uses it, against a local network (spikes/atproto/dev-network.mjs):
/// share a gadget with a person on a new list, then with everyone (signing in again for the
/// scope through the dev helper), then stop sharing it with everyone. Screenshots are
/// attachments, and PNGs in `TEST_RUNNER_SHOTS` when it's set.
///
///     TEST_RUNNER_GADGAT_DEV_NETWORK=http://127.0.0.1:2585 xcodebuild test -scheme Host \
///       -only-testing:HostUITests/PublishUITests …
@MainActor final class PublishUITests: XCTestCase {
    struct Account: Decodable { let handle: String; let password: String }
    struct Config: Decodable { let accounts: [Account] }

    func testShareWithPeopleThenEveryoneThenStop() throws {
        guard let devNetwork = ProcessInfo.processInfo.environment["GADGAT_DEV_NETWORK"], let base = URL(string: devNetwork) else {
            throw XCTSkip("Set TEST_RUNNER_GADGAT_DEV_NETWORK to a running dev-network.mjs")
        }
        let config = try JSONDecoder().decode(Config.self, from: Data(contentsOf: base.appendingPathComponent("config")))
        let alice = config.accounts[0], bob = config.accounts[1]
        // A fresh copy each run (its own id), so earlier runs' lists and links don't show.
        let example = "todos"
        let launch = ["--atproto-dev", devNetwork, "--atproto-login", alice.handle, alice.password, "--share-gadget", example]

        // 1. People: a new list with bob on it.
        var app = XCUIApplication()
        app.launchArguments = launch
        app.launch()
        let people = app.buttons["destination-people"]
        XCTAssertTrue(people.waitForExistence(timeout: 30), app.debugDescription)
        shot("share-1-opened")
        people.tap()
        let listName = app.textFields["listName"]
        if listName.waitForExistence(timeout: 2) {
            listName.tap()
            listName.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: 12) + "Testers\n")
        }
        let add = app.textFields["addPerson"]
        XCTAssertTrue(add.waitForExistence(timeout: 5))
        add.tap()
        add.typeText(bob.handle + "\n")
        XCTAssertTrue(app.buttons["Remove @\(bob.handle)"].waitForExistence(timeout: 15), app.debugDescription)
        shot("share-2-people")
        app.buttons["share"].tap()
        XCTAssertTrue(app.staticTexts["sharedLink"].waitForExistence(timeout: 30), app.debugDescription)
        shot("share-3-shared-with-people")
        app.buttons["Done"].tap()

        // 2. Everyone: the first time signs in again for the scope.
        app = XCUIApplication()
        app.launchArguments = launch
        app.launch()
        let everyone = app.buttons["destination-everyone"]
        XCTAssertTrue(everyone.waitForExistence(timeout: 30), app.debugDescription)
        XCTAssertTrue(app.otherElements["sharedWith-testers"].exists || app.descendants(matching: .any)["sharedWith-testers"].exists,
                      "the list it's on shows under Shared With")
        everyone.tap()
        shot("share-4-everyone")
        app.buttons["share"].tap()
        let link = app.staticTexts["sharedLink"]
        XCTAssertTrue(link.waitForExistence(timeout: 40), app.debugDescription)
        shot("share-5-on-gadgat")
        let url = link.label
        XCTAssertTrue(url.hasPrefix("https://gadg.at/did:"), url)
        XCTAssertEqual(url.split(separator: "/").count, 4, "a public link is /<did>/<rkey>: \(url)")
        app.buttons["Done"].tap()

        // 3. Stop sharing with everyone.
        app = XCUIApplication()
        app.launchArguments = launch
        app.launch()
        let row = app.descendants(matching: .any)["sharedWith-everyone"]
        XCTAssertTrue(row.waitForExistence(timeout: 30), app.debugDescription)
        shot("share-6-shared-with-both")
        row.buttons["More"].tap()
        let stop = app.buttons["Stop Sharing…"]
        XCTAssertTrue(stop.waitForExistence(timeout: 5))
        stop.tap()
        let confirm = app.buttons["Stop Sharing"]
        XCTAssertTrue(confirm.waitForExistence(timeout: 5))
        confirm.tap()
        let gone = expectation(for: NSPredicate(format: "exists == false"), evaluatedWith: row)
        wait(for: [gone], timeout: 20)
        XCTAssertTrue(app.descendants(matching: .any)["sharedWith-testers"].exists)
        shot("share-7-stopped")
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
