import Foundation
import Testing
@testable import SwiftJSX
import SwiftJSXCompiler
import SwiftJSXHost

/// A gadget's `background` handler: run by the host while gadg.at isn't open.
@MainActor
@Suite(.serialized) struct BackgroundTests {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent("SwiftJSXBackground-\(UUID().uuidString)")

    static func ticker(minutes: Int = 30) throws -> MiniApp {
        let data = try JSONDecoder().decode([String: JSONValue].self, from: Data("""
        { "tick": { "type": "object", "required": ["count"], "properties": { "count": { "type": "integer" } } } }
        """.utf8))
        let manifest = MiniAppManifest(id: "test.ticker", name: "Ticker", background: BackgroundDeclaration(minutes: minutes),
                                       data: data)
        return MiniApp(manifest: manifest, sources: ["App.tsx": """
        import { Text, collection, defineBackground, useCollection } from "swiftjsx";
        export const background = defineBackground(async () => {
          await new Promise((done) => setTimeout(done, 10));
          const count = (collection("tick").get("last")?.value.count ?? 0) + 1;
          collection("tick").put("last", { count });
          return `ticked ${count}`;
        });
        export default function App() {
          return <Text>{useCollection("tick").get("last")?.value.count ?? 0}</Text>;
        }
        """])
    }

    @Test func runsTheHandlerInTheGadgetsSandboxAndKeepsWhatItSaved() async throws {
        let app = try Self.ticker()
        #expect(app.manifest.problems().isEmpty, "\(app.manifest.problems())")
        let storage = HostStorage(root: root)
        let compiler = GuestCompiler(mode: .production, cacheDirectory: storage.buildCache)
        defer { compiler.close() }
        #expect(try await BackgroundRunner.run(app, compiler: compiler, storage: storage) == "ticked 1")
        let start = ContinuousClock.now
        #expect(try await BackgroundRunner.run(app, compiler: compiler, storage: storage) == "ticked 2")
        print("background: second run (cached build) \(ContinuousClock.now - start)")
    }

    @Test func aHandlerThatNeverFinishesIsStopped() async throws {
        var app = try Self.ticker()
        app = MiniApp(manifest: app.manifest, sources: ["App.tsx": """
        import { Text, defineBackground } from "swiftjsx";
        export const background = defineBackground(() => new Promise<string>(() => {}));
        export default function App() { return <Text>hi</Text>; }
        """])
        let storage = HostStorage(root: root)
        let compiler = GuestCompiler(mode: .production)
        defer { compiler.close() }
        let start = ContinuousClock.now
        await #expect(throws: (any Error).self) {
            _ = try await BackgroundRunner.run(app, compiler: compiler, storage: storage, timeout: .seconds(1))
        }
        #expect(ContinuousClock.now - start < .seconds(5))
    }

    @Test func dueOrderAndLimits() throws {
        let now = Date()
        let hourly = try Self.ticker(minutes: 60)
        var quarter = try Self.ticker(minutes: 15)
        quarter.manifest.id = "test.quarter"
        let lastRun = [hourly.id: now.addingTimeInterval(-30 * 60), quarter.id: now.addingTimeInterval(-20 * 60)]
        #expect(BackgroundRunner.due([hourly, quarter], lastRun: lastRun, now: now).map(\.id) == ["test.quarter"])
        #expect(BackgroundRunner.due([hourly, quarter], lastRun: [:], now: now).count == 2)
        #expect(BackgroundRunner.nextDue([hourly, quarter], lastRun: lastRun, now: now) == now)
        #expect(BackgroundRunner.nextDue([hourly], lastRun: lastRun, now: now) == now.addingTimeInterval(30 * 60))
        var tooOften = hourly.manifest
        tooOften.background = BackgroundDeclaration(minutes: 5)
        #expect(tooOften.problems().contains { $0.hasPrefix("background:") })
    }
}
