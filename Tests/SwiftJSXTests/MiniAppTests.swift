import Foundation
import Testing
@testable import SwiftJSX
import SwiftJSXCompiler
import SwiftJSXHost

/// Mini-app packages (miniapps/): manifests, policies, building and launching.
@MainActor
@Suite(.serialized) struct MiniAppTests {
    nonisolated static let folder = GuestCompilerTests.repo.appendingPathComponent("miniapps")
    let root = FileManager.default.temporaryDirectory.appendingPathComponent("SwiftJSXMiniApps-\(UUID().uuidString)")

    nonisolated static func all() throws -> [(String, MiniApp)] {
        try FileManager.default.contentsOfDirectory(atPath: folder.path).sorted().map { name in
            (name, try MiniApp.load(from: folder.appendingPathComponent(name)))
        }
    }

    @Test func everyMiniAppIsAValidPackageThatBuildsAndTypeChecks() async throws {
        let apps = try Self.all()
        #expect(apps.count == 23)
        let compiler = GuestCompiler(mode: .production)
        let checker = TypeChecker()
        for (name, app) in apps {
            #expect(app.manifest.problems().isEmpty, "\(name): \(app.manifest.problems())")
            #expect(app.id == "dev.swiftjsx.\(name)")
            #expect(app.sources[app.manifest.main] != nil, "\(name): no \(app.manifest.main)")
            let build = try await compiler.build(files: app.buildFiles, entry: MiniApp.entryFile)
            #expect(build.errors.isEmpty, "\(name): \(build.errors)")
            // With the types its manifest's data and lexicons generate (as in the editor).
            var files = app.sources
            if !app.manifest.data.isEmpty || !app.manifest.lexicons.isEmpty {
                let docs = try await LexiconLibrary.shared.resolveAll(app.manifest.lexicons.keys.sorted())
                files[MiniAppManifest.dataTypesFile] = DataSchema(types: app.manifest.data, lexicons: app.manifest.lexicons, docs: docs).typeScript()
            }
            let types = try await checker.check(files: files, all: true)
            #expect(types.errors.isEmpty, "\(name): \(types.errors)")
        }
    }

    @Test func manifestProblemsAreExplained() throws {
        let json = #"{ "id": "my app!", "name": " ", "sdkVersion": 99, "main": "App.js", "permissions": ["bluetooth", "clipboard"], "network": ["https://api.example.com/v1", "*.cdn.example"], "openURL": "sometimes" }"#
        let manifest = try JSONDecoder().decode(MiniAppManifest.self, from: Data(json.utf8))
        let problems = manifest.problems()
        #expect(problems.count == 7, "\(problems)")
        #expect(problems.contains { $0.hasPrefix("id:") })
        #expect(problems.contains { $0.hasPrefix("permissions: \"bluetooth\"") })
        #expect(problems.contains { $0.hasPrefix("network: \"https://api.example.com/v1\"") })
        #expect(!problems.contains { $0.contains("*.cdn.example") })
        #expect(manifest.permissions == [.clipboard])
    }

    @Test func theManifestBecomesTheGuestPolicy() throws {
        let manifest = MiniAppManifest(id: "dev.test.policy", name: "Policy", permissions: [.notifications], network: ["api.test"], openURL: "none")
        let policy = manifest.policy(storageDirectory: root)
        #expect(policy.appID == "dev.test.policy")
        #expect(policy.capabilities == [.notifications])
        #expect(policy.network.allows(URL(string: "https://api.test/x")!))
        #expect(!policy.network.allows(URL(string: "https://other.test/x")!))
        #expect(!policy.openURL.allows(URL(string: "https://example.com")!))
    }

    @Test func packagesRoundTripThroughDisk() throws {
        let app = MiniApp(manifest: MiniAppManifest(id: "dev.test.roundtrip", name: "Round trip"),
                          sources: ["App.tsx": "export default function App() { return null; }\n", "lib/util.ts": "export const x = 1;\n"])
        let folder = root.appendingPathComponent("roundtrip")
        try app.save(to: folder)
        let loaded = try MiniApp.load(from: folder)
        #expect(loaded == app)
    }

    @Test func launchRunsTheAppAsAGuestAndUsesTheBuildCache() async throws {
        let app = try MiniApp.load(from: Self.folder.appendingPathComponent("todos"))
        let storage = HostStorage(root: root)
        let running = try await RunningMiniApp.launch(app, compiler: GuestCompiler(mode: .production, cacheDirectory: storage.buildCache), storage: storage)
        #expect(running.runtime.guest?.appID == "dev.swiftjsx.todos")
        #expect(await eventually { !running.runtime.texts().isEmpty })
        #expect(running.runtime.error == nil, "\(running.runtime.error ?? "")")
        running.close()

        // Launching it again (a new compiler, as after a restart) comes from the cache.
        let again = try await RunningMiniApp.launch(app, compiler: GuestCompiler(mode: .production, cacheDirectory: storage.buildCache), storage: storage)
        defer { again.close() }
        #expect(again.build.fromCache)
        #expect(await eventually { !again.runtime.texts().isEmpty })
    }

    /// Prewarming builds what isn't cached (and waits while the host is busy), so the
    /// first launch afterwards comes from the cache.
    @Test func prewarmingMakesTheFirstLaunchACachedOne() async throws {
        let apps = try ["calculator", "flashcards"].map { try MiniApp.load(from: Self.folder.appendingPathComponent($0)) }
        let storage = HostStorage(root: root.appendingPathComponent("prewarm"))
        var busyChecks = 0
        let first = await BuildPrewarm.run(apps, storage: storage, busy: { busyChecks += 1; return busyChecks == 1 })
        #expect(first.built.sorted() == ["dev.swiftjsx.calculator", "dev.swiftjsx.flashcards"])
        #expect(first.cached == 0 && first.failed.isEmpty)
        #expect(busyChecks >= 3, "waited once while busy")
        let second = await BuildPrewarm.run(apps, storage: storage)
        #expect(second.built.isEmpty && second.cached == 2)

        let running = try await RunningMiniApp.launch(apps[0], compiler: GuestCompiler(mode: .production, cacheDirectory: storage.buildCache), storage: storage)
        defer { running.close() }
        #expect(running.build.fromCache)
    }

    /// Every mini-app that keeps data with useCollection runs, and its first launch's
    /// records (if it seeds any) are in its store.
    @Test func miniAppsWithDataRunAndSeed() async throws {
        let storage = HostStorage(root: root.appendingPathComponent("data-apps"))
        var seeded: [String: Int] = [:]
        for (name, app) in try Self.all() where !app.manifest.data.isEmpty {
            let running = try await RunningMiniApp.launch(app, compiler: GuestCompiler(mode: .production), storage: storage)
            #expect(await eventually { !running.runtime.texts().isEmpty }, "\(name)")
            #expect(running.runtime.error == nil, "\(name): \(running.runtime.error ?? "")")
            let store = GadgetDataStore.at(storage.dataDirectory(for: app))
            seeded[name] = app.manifest.data.keys.reduce(0) { $0 + store.items($1).count }
            running.close()
        }
        #expect(seeded["todos"] == 12, "\(seeded)")  // 3 lists, 9 todos
        #expect(seeded["weather"] == 3, "\(seeded)")
        #expect(seeded["notes"] ?? 0 >= 10, "\(seeded)")
        #expect(seeded["habits"] ?? 0 >= 4, "\(seeded)")
        #expect(seeded["kanban"] ?? 0 >= 2, "\(seeded)")
        #expect(seeded["flashcards"] ?? 0 >= 10, "\(seeded)")
        #expect(seeded["recipes"] == 0, "\(seeded)")
    }

    @Test func aMainWithoutADefaultExportSaysSo() async throws {
        let app = MiniApp(manifest: MiniAppManifest(id: "dev.test.nodefault", name: "No default"),
                          sources: ["App.tsx": "export const value = 1;\n"])
        let running = try await RunningMiniApp.launch(app, compiler: GuestCompiler(), storage: HostStorage(root: root))
        defer { running.close() }
        #expect(await eventually { running.runtime.error != nil })
        #expect(running.runtime.error?.contains("App.tsx must export the app's root component") == true)
    }
}
