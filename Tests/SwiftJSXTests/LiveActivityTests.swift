import Foundation
import Testing
@testable import SwiftJSX
import SwiftJSXCompiler
@testable import SwiftJSXHost

/// Live Activities: drawn ahead of time like widgets, packed small enough for
/// ActivityKit, and started by a gadget through the host.
@MainActor
@Suite(.serialized) struct LiveActivityTests {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent("SwiftJSXActivities-\(UUID().uuidString)")

    @Test func recipesTimersDrawEveryPlaceAndFit() async throws {
        let app = try MiniApp.load(from: MiniAppTests.folder.appendingPathComponent("recipes"))
        #expect(app.manifest.liveActivities.map(\.id) == ["timers"])
        let storage = HostStorage(root: root)
        let compiler = GuestCompiler(mode: .production, cacheDirectory: storage.buildCache)
        defer { compiler.close() }
        let ends = Date().timeIntervalSince1970 * 1000 + 9 * 60_000
        let props = """
        {"timers":[{"label":"Boil pasta","recipeName":"Spaghetti Carbonara","endsAt":\(ends),"remaining":540,"state":"running"},
                   {"label":"Rest the sauce","recipeName":"Spaghetti Carbonara","endsAt":null,"remaining":125,"state":"paused"},
                   {"label":"Toast bread","recipeName":"Bruschetta","endsAt":\(ends + 60_000),"remaining":600,"state":"running"}]}
        """
        let start = ContinuousClock.now
        let content = try await LiveActivityRenderer.render(app, activity: "timers", propsJSON: props, compiler: compiler, storage: storage)
        let first = ContinuousClock.now - start
        let text = content.lockScreen.allText
        #expect(text.contains("Boil pasta") && text.contains("Toast bread") && text.contains("Bruschetta"), "\(text)")
        // The paused one shows what's left; the running ones count on their own (a timer Text).
        #expect(text.contains("2:05"), "\(text)")
        #expect(content.lockScreen.all { $0.props["dateStyle"] == .string("timer") }.count == 2)
        #expect(content.compactLeading != nil && content.minimal != nil)
        #expect(content.compactTrailing?.all { $0.props["dateStyle"] == .string("timer") }.count == 1)

        let packed = try content.packed()
        #expect(packed.count <= LiveActivityContent.packedBudget)
        #expect(try LiveActivityContent(packed: packed) == content)

        let again = ContinuousClock.now
        _ = try await LiveActivityRenderer.render(app, activity: "timers", propsJSON: props, compiler: compiler, storage: storage)
        print("recipes live activity: \(packed.count) bytes packed (\(try JSONEncoder().encode(content).count) as JSON); first draw \(first), again \(ContinuousClock.now - again)")
    }

    @Test func undeclaredOrTooBigActivitiesSayWhy() async throws {
        let app = MiniApp(manifest: MiniAppManifest(id: "dev.test.big", name: "Big",
                                                    liveActivities: [LiveActivityDeclaration(id: "big", title: "Big")]),
                          sources: ["App.tsx": """
                          import { Text, VStack } from "swiftjsx";
                          export default function App() { return <Text>app</Text>; }
                          export const liveActivities = {
                            big: { render: ({ n }: { n: number }) => (
                              <VStack>{Array.from({ length: n }, (_, i) => <Text key={i}>{`${i} ${Math.random().toString(36)}`}</Text>)}</VStack>
                            ) },
                          };
                          """])
        let storage = HostStorage(root: root)
        let compiler = GuestCompiler(mode: .production)
        defer { compiler.close() }
        await #expect(throws: LiveActivityError.self) {
            _ = try await LiveActivityRenderer.render(app, activity: "other", propsJSON: "{}", compiler: compiler, storage: storage)
        }
        let small = try await LiveActivityRenderer.render(app, activity: "big", propsJSON: #"{"n":3}"#, compiler: compiler, storage: storage)
        #expect(small.lockScreen.allText.count == 3)
        do {
            _ = try await LiveActivityRenderer.render(app, activity: "big", propsJSON: #"{"n":400}"#, compiler: compiler, storage: storage)
            Issue.record("expected too big")
        } catch LiveActivityError.tooBig(let size) {
            #expect(size > LiveActivityContent.packedBudget)
        }
        #expect(MiniAppManifest(id: "x", name: "X", liveActivities: [LiveActivityDeclaration(id: "1x", title: "")]).problems().count == 2)
    }

    struct Ended: Error, CustomStringConvertible { var description: String { "it ended" } }

    /// What the host app does (ActivityKit), recorded.
    final class FakeSystem: GadgetSystemService, @unchecked Sendable {
        var calls: [(appID: String, name: String, args: [String: Any])] = []
        /// What "spotlight.opened" answers (an item opened from Spotlight).
        var opened: String?
        let lock = NSLock()
        func call(appID: String, name: String, args: [String: Any]) throws -> Any {
            lock.withLock { calls.append((appID, name, args)) }
            switch name {
            case "spotlight.set": return NSNull()
            case "spotlight.opened": return lock.withLock { opened } ?? NSNull()
            default: return [["id": "a1", "activity": "timer", "props": ["n": 1]]]
            }
        }
        func callAsync(appID: String, name: String, args: [String: Any]) async throws -> Any {
            lock.withLock { calls.append((appID, name, args)) }
            if name == "activity.update" { throw Ended() }
            return "a1"
        }
    }

    @Test func aGadgetStartsAndUpdatesAnActivityThroughTheHost() async throws {
        let system = FakeSystem()
        GadgetDataStore.system = system
        defer { GadgetDataStore.system = nil }
        let app = MiniApp(manifest: MiniAppManifest(id: "dev.test.activity", name: "Activity",
                                                    liveActivities: [LiveActivityDeclaration(id: "timer", title: "Timer")]),
                          sources: ["App.tsx": """
                          import { useEffect, useState } from "react";
                          import { Text, startLiveActivity, updateLiveActivity, runningLiveActivities } from "swiftjsx";
                          export default function App() {
                            const [said, setSaid] = useState("starting");
                            useEffect(() => {
                              (async () => {
                                const id = await startLiveActivity("timer", { n: 1 });
                                const listed = runningLiveActivities().map((a) => a.id).join(",");
                                try { await updateLiveActivity(id, { n: 2 }); } catch (error) { setSaid(`started ${id} listed ${listed} update failed: ${(error as Error).message}`); }
                              })();
                            }, []);
                            return <Text>{said}</Text>;
                          }
                          export const liveActivities = { timer: { render: () => <Text>t</Text> } };
                          """])
        let storage = HostStorage(root: root)
        let compiler = GuestCompiler(mode: .production)
        defer { compiler.close() }
        let running = try await RunningMiniApp.launch(app, compiler: compiler, storage: storage)
        defer { running.close() }
        #expect(await eventually { running.runtime.texts().contains { $0.hasPrefix("started") } }, "\(running.runtime.texts())")
        #expect(running.runtime.texts().contains("started a1 listed a1 update failed: it ended"), "\(running.runtime.texts())")
        let calls = system.lock.withLock { system.calls }
        #expect(calls.map(\.name) == ["activity.start", "activity.list", "activity.update"])
        #expect(calls.allSatisfy { $0.appID == "dev.test.activity" })
        #expect((calls.first?.args["props"] as? [String: Any])?["n"] as? Int == 1)
    }

    @Test func todosIndexesItsOpenTodosAndOpensOneFromSpotlight() async throws {
        let system = FakeSystem()
        system.opened = "starter-1"
        GadgetDataStore.system = system
        defer { GadgetDataStore.system = nil }
        let app = try MiniApp.load(from: MiniAppTests.folder.appendingPathComponent("todos"))
        let storage = HostStorage(root: root)
        let compiler = GuestCompiler(mode: .production, cacheDirectory: storage.buildCache)
        defer { compiler.close() }
        let running = try await RunningMiniApp.launch(app, compiler: compiler, storage: storage)
        defer { running.close() }
        // Opened from Spotlight: the todo's details.
        #expect(await eventually { running.runtime.find("Screen") { $0.string("title") == "Details" } != nil },
                "\(running.runtime.findAll("Screen").map { $0.string("title") ?? "" })")
        let sets = system.lock.withLock { system.calls.filter { $0.name == "spotlight.set" } }
        let items = try #require(sets.last?.args["items"] as? [[String: Any]])
        #expect(items.count >= 5, "\(items.count)")
        let first = try #require(items.first { $0["id"] as? String == "starter-1" })
        #expect(first["title"] as? String != nil && (first["subtitle"] as? String)?.isEmpty == false, "\(first)")
        #expect(system.lock.withLock { system.calls.contains { $0.name == "spotlight.opened" } })
    }
}

/// "Send to…": the share extension leaves an item in the App Group's inbox;
/// the host hands it to the gadget's share handler.
@MainActor
@Suite(.serialized) struct ShareTargetTests {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent("SwiftJSXShare-\(UUID().uuidString)")

    @Test func aSharedLinkBecomesATodo() async throws {
        let app = try MiniApp.load(from: MiniAppTests.folder.appendingPathComponent("todos"))
        #expect(app.manifest.shareTarget == ShareDeclaration(title: "Add to Todos", accepts: ["text", "url"]))
        let storage = HostStorage(root: root)
        let compiler = GuestCompiler(mode: .production, cacheDirectory: storage.buildCache)
        defer { compiler.close() }

        // Through the inbox, as the extension and the app do.
        let shelf = ShareShelf(root: root.appendingPathComponent("group/share"))
        try shelf.send(SharedItem(appID: app.id, url: "https://example.com/recipe", title: "Lemon pasta"))
        let item = try #require(shelf.waiting().first)
        let said = try await ShareRunner.run(app, item: item, compiler: compiler, storage: storage)
        shelf.remove(item)
        #expect(said == "Added “Lemon pasta” to the Inbox.")
        #expect(shelf.waiting().isEmpty)

        let store = GadgetDataStore.at(storage.dataDirectory(for: app))
        let fields = store.items("todo").compactMap { item -> [String: JSONValue]? in
            if case .object(let object) = item.value { object } else { nil }
        }
        let todo = try #require(fields.first { $0["title"] == .string("Lemon pasta") })
        #expect(todo["notes"] == .string("https://example.com/recipe"))
        #expect(todo["listId"] == .string("inbox"))

        await #expect(throws: ActionError.self) {
            _ = try await ShareRunner.run(app, item: SharedItem(appID: app.id), compiler: compiler, storage: storage)
        }
        #expect(MiniAppManifest(id: "x", name: "X", shareTarget: ShareDeclaration(title: "", accepts: ["image"])).problems().count == 2)
    }
}

/// Control Center toggles: read and flipped headless in the gadget's sandbox.
@MainActor
@Suite(.serialized) struct ToggleTests {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent("SwiftJSXToggles-\(UUID().uuidString)")

    @Test func habitsWaterToggleReadsAndSetsTodaysCheckIn() async throws {
        let app = try MiniApp.load(from: MiniAppTests.folder.appendingPathComponent("habits"))
        #expect(app.manifest.toggles.map(\.id) == ["water"])
        let storage = HostStorage(root: root)
        let compiler = GuestCompiler(mode: .production, cacheDirectory: storage.buildCache)
        defer { compiler.close() }
        // Never opened: no habits yet, so off.
        #expect(try await ToggleRunner.run(app, compiler: compiler, storage: storage) == ["water": false])
        // Opened once: the sample habits.
        let running = try await RunningMiniApp.launch(app, compiler: compiler, storage: storage)
        #expect(await eventually { GadgetDataStore.at(storage.dataDirectory(for: app)).items("habit").count >= 4 })
        running.close()

        let start = ContinuousClock.now
        let before = try await ToggleRunner.run(app, compiler: compiler, storage: storage)["water"]
        let read = ContinuousClock.now - start
        let flipped = try await ToggleRunner.run(app, set: ("water", !(before ?? false)), compiler: compiler, storage: storage)
        #expect(flipped == ["water": !(before ?? false)])
        let back = try await ToggleRunner.run(app, set: ("water", before ?? false), compiler: compiler, storage: storage)
        #expect(back == ["water": before ?? false])
        print("habits toggle: read \(read)")

        await #expect(throws: ActionError.self) {
            _ = try await ToggleRunner.run(app, set: ("coffee", true), compiler: compiler, storage: storage)
        }
    }
}
