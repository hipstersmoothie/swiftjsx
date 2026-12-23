import Foundation
import Testing
@testable import SwiftJSX
import SwiftJSXCompiler
import SwiftJSXHost

/// The editor's loop without the UI: the scripted tip splitter, built,
/// hot-updated and type-checked step by step, then saved to the library.
@MainActor
@Suite(.serialized) struct EditSessionTests {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent("SwiftJSXEdit-\(UUID().uuidString)")

    @Test func theScriptedTipSplitterBuildsHotUpdatesAndTypeChecks() async throws {
        let storage = HostStorage(root: root)
        let session = EditSession(app: .blank(id: "local.tips"), storage: storage)
        defer { session.close() }

        let first = await session.start()
        #expect(first.errors.isEmpty, "\(first.summary)")
        let runtime = try #require(session.runtime)
        #expect(await eventually { runtime.texts().contains("Your gadget shows up here.") })

        let steps = ScriptStep.tipSplitter
        // 1. A first version (and a name and icon: no relaunch for those).
        var report = await session.apply(steps[0].edits)
        #expect(report.errors.isEmpty, "\(report.summary)")
        #expect(session.app.manifest.name == "Tip Splitter")
        #expect(session.runtime === runtime)
        #expect(await eventually { runtime.texts().contains("$49.56") })

        // 2. A new feature (a new hook: React Refresh remounts the component).
        report = await session.apply(steps[1].edits)
        #expect(report.errors.isEmpty, "\(report.summary)")
        #expect(report.build?.compiledFiles == ["App.tsx"])
        #expect(await eventually { runtime.texts().contains("$24.78") }, "\(runtime.texts())")

        // 3. A refactor with a type error: the app still updates (and shows
        // $NaN: the string bill got concatenated), the checker says why.
        report = await session.apply(steps[2].edits)
        #expect(report.buildDiagnostics.filter { $0.severity == .error }.isEmpty, "\(report.summary)")
        #expect(report.typeDiagnostics.count == 1, "\(report.summary)")
        let typeError = try #require(report.typeDiagnostics.first)
        #expect(typeError.file == "App.tsx")
        #expect(typeError.message.contains("not assignable to parameter of type 'number'"), "\(typeError.message)")
        #expect(await eventually { runtime.find("Toggle") != nil && runtime.texts().contains("$NaN") }, "\(runtime.texts())")

        // The person changes something; 4. the fix keeps it (same hooks), and
        // only App.tsx and what imports it are re-checked.
        let picker = try #require(runtime.find("Picker"))
        runtime.dispatch(picker.id, "onChange", "20")
        #expect(await eventually { runtime.texts().contains("$8.40") })
        report = await session.apply(steps[3].edits)
        #expect(report.errors.isEmpty, "\(report.summary)")
        #expect(session.typeDiagnostics.isEmpty)
        #expect(report.check?.checkedFiles.contains("split.ts") == false)
        #expect(await eventually { runtime.texts().contains("$25.20") }, "\(runtime.texts())")

        // 5. A last touch; the 20 % tip is still picked.
        report = await session.apply(steps[4].edits)
        #expect(report.errors.isEmpty, "\(report.summary)")
        #expect(await eventually { runtime.texts().contains("Each person pays") })
        #expect(runtime.texts().contains("$25.20"))
        #expect(runtime.error == nil, "\(runtime.error ?? "")")
        #expect(session.runtime === runtime)

        // Saved, it's in the library and launches like any other app.
        try session.save()
        let installed = storage.installedApps()
        #expect(installed.map(\.id) == ["local.tips"])
        #expect(installed.first == session.app)
        let running = try await RunningMiniApp.launch(installed[0], compiler: GuestCompiler(mode: .production, cacheDirectory: storage.buildCache), storage: storage)
        defer { running.close() }
        #expect(await eventually { running.runtime.texts().contains("Each person pays") })
    }

    /// `export { x } from` and `export *` are getters on the exports object; a
    /// hot update re-runs the module on the same object (an agent found this:
    /// editing a re-exported file crashed the preview).
    @Test func reExportedModulesHotUpdate() async throws {
        let session = EditSession(app: .blank(id: "local.reexport"), storage: HostStorage(root: root))
        defer { session.close() }
        await session.start()
        let label = { (n: Int) in """
        export const label = "v\(n)";
        export const other = 1;
        """ }
        let app = """
        import { Text } from "swiftjsx";
        import { label } from "./reexports";
        export default function App() { return <Text>{label}</Text>; }
        """
        let reexports = """
        export { label } from "./label";
        export * from "./label";
        """
        await session.apply([.write("label.ts", label(1)), .write("reexports.ts", reexports), .write("App.tsx", app)])
        let runtime = try #require(session.runtime)
        #expect(await eventually { runtime.texts().contains("v1") })
        for n in 2...3 {
            await session.apply([.write("label.ts", label(n))])
            #expect(await eventually { runtime.texts().contains("v\(n)") }, "\(session.problems)")
            #expect(runtime.error == nil, "\(runtime.error ?? "")")
        }
        #expect(session.runtime === runtime, "hot-updated, not restarted")
    }

    @Test func aManifestChangeToThePolicyRestartsTheApp() async throws {
        let session = EditSession(app: .blank(id: "local.policy"), storage: HostStorage(root: root))
        defer { session.close() }
        await session.start()
        let before = try #require(session.runtime)
        await session.apply([.manifest { $0.network = ["api.example.com"] }])
        let after = try #require(session.runtime)
        #expect(before !== after)
        #expect(after.guest?.network == .hosts(["api.example.com"]))
        #expect(before.isClosed)
    }

    @Test func badManifestsAndSyntaxErrorsAreReportedNotThrown() async throws {
        let session = EditSession(app: .blank(id: "local.errors"), storage: HostStorage(root: root))
        defer { session.close() }
        await session.start()
        var report = await session.apply([.manifest { $0.permissions = []; $0.network = ["https://x.com/"] }])
        #expect(report.errors.first?.file == "manifest.json")
        report = await session.apply([.manifest { $0.network = [] }, .write("App.tsx", "export default function App() { return <Text> }\n")])
        #expect(report.errors.first?.kind == .syntax)
        #expect(report.errors.first?.file == "App.tsx")
        // The last good version keeps running.
        #expect(session.runtime?.error == nil)
    }

    /// The demo people watch before they've connected an AI: every turn of it works.
    @Test func theDemoWorksAtEveryStep() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("demo-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        let session = EditSession(app: .blank(), storage: HostStorage(root: root))
        defer { session.close() }
        _ = await session.start()
        for step in ScriptStep.demo {
            _ = await session.apply(step.edits)
            #expect(session.problems.isEmpty, "\(step.prompt): \(session.problems)")
        }
    }
}
