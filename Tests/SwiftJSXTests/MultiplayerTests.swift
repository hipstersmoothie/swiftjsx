import Foundation
import Testing
@testable import SwiftJSX
import SwiftJSXCompiler
import SwiftJSXMultiplayer

/// Rooms between two gadgets on this Mac over iroh (no relays): one starts a
/// room, the other joins by its invite; shared state and messages flow both ways.
@MainActor
@Suite(.serialized) struct MultiplayerTests {
    static let fixture = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        .appendingPathComponent("Fixtures/multiplayer/App.tsx")

    @Test func invitesAreScopedToTheGadget() throws {
        let ticket = MultiplayerDriver.Ticket(k: MultiplayerDriver.randomSecret(), p: ["{}"])
        let link = MultiplayerDriver.link(appID: "multi.test", ticket: ticket.encoded())
        #expect(link.hasPrefix("https://gadg.at/join/multi.test#"))
        let text = try MultiplayerDriver.ticket(from: link, appID: "multi.test").get()
        #expect(MultiplayerDriver.Ticket.decode(text)?.k == ticket.k)
        #expect(try MultiplayerDriver.ticket(from: "at.gadg://join/multi.test#\(text)", appID: "multi.test").get() == text)
        if case .failure(let error) = MultiplayerDriver.ticket(from: link, appID: "other.app") {
            #expect(error.message.contains("another gadget"))
        } else { Issue.record("an invite for another gadget") }
        #expect(MultiplayerDriver.topic(appID: "a", secret: ticket.k) != MultiplayerDriver.topic(appID: "b", secret: ticket.k))
    }

    @Test func twoGadgetsShareARoom() async throws {
        SwiftJSXMultiplayer.install()
        guard MultiplayerDriver.isBuiltIn else { return }
        MultiplayerDriver.localOnly = true
        let compiler = GuestCompiler()
        defer { compiler.close() }
        let build = try await compiler.build(files: [
            "App.tsx": String(contentsOf: Self.fixture, encoding: .utf8),
            "main.tsx": "import App from \"./App\";\nimport { render } from \"swiftjsx\";\nrender(<App />);",
        ], entry: "main.tsx")
        #expect(build.errors.isEmpty, "\(build.errors)")
        let bundle = try #require(build.bundle)
        func gadget(_ capabilities: Set<GuestCapability>) -> JSXRuntime {
            let root = FileManager.default.temporaryDirectory.appendingPathComponent("SwiftJSXRoom-\(UUID().uuidString)")
            return JSXRuntime(guest: GuestPolicy(appID: "multi.test", storageDirectory: root, capabilities: capabilities, network: .hosts([])))
        }
        func text(_ runtime: JSXRuntime, _ prefix: String) -> String {
            runtime.texts().first { $0.hasPrefix(prefix + " ") }.map { String($0.dropFirst(prefix.count + 1)) } ?? ""
        }

        let a = gadget([.multiplayer])
        defer { a.close() }
        a.load(app: bundle)
        #expect(await eventually { text(a, "status") == "waiting" }, "\(a.texts()) \(a.error ?? "")")
        let invite = text(a, "invite")
        #expect(invite.hasPrefix("https://gadg.at/join/multi.test#"), "\(invite)")
        a.press("Add")
        a.press("Add")
        #expect(await eventually { text(a, "count") == "2" })

        let b = gadget([.multiplayer])
        defer { b.close() }
        b.deliverInvite(invite)
        b.load(app: bundle)
        #expect(await eventually { text(b, "status") == "connected" && text(a, "status") == "connected" },
                "a: \(a.texts()) b: \(b.texts())")
        #expect(await eventually { text(b, "count") == "2" }, "state reaches a newcomer: \(b.texts())")
        #expect(await eventually { text(a, "peers") == "player" && text(b, "peers") == "player" })

        b.press("Wave")
        #expect(await eventually { text(a, "last") == "wave from player" }, "\(a.texts())")
        b.press("Add")
        #expect(await eventually { text(a, "count") == "3" }, "\(a.texts())")
        a.press("Add")
        #expect(await eventually { text(b, "count") == "4" }, "\(b.texts())")

        // Without the permission, the room fails with the reason.
        let c = gadget([])
        defer { c.close() }
        c.load(app: bundle)
        #expect(await eventually { text(c, "status") == "error" })
        #expect(text(c, "error").contains("multiplayer"), "\(c.texts())")
    }
}
