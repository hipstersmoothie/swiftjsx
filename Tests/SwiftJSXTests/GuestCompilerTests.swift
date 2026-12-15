import Foundation
import Testing
@testable import SwiftJSX
import SwiftJSXCompiler

/// The on-device compiler: builds apps from source in JavaScriptCore, runs
/// them as guests, hot-updates them after edits, and reports problems at
/// `file:line`.
@MainActor
@Suite(.serialized) struct GuestCompilerTests {
    nonisolated static let repo = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
    let root = FileManager.default.temporaryDirectory.appendingPathComponent("SwiftJSXCompiler-\(UUID().uuidString)")
    let sourceURL = URL(string: "swiftjsx-app://test/app.js")!

    /// An app's .ts/.tsx files, keyed by path relative to its folder.
    nonisolated static func sources(_ folder: URL) throws -> [String: String] {
        var files: [String: String] = [:]
        let enumerator = FileManager.default.enumerator(at: folder, includingPropertiesForKeys: nil)
        while let url = enumerator?.nextObject() as? URL {
            guard ["ts", "tsx"].contains(url.pathExtension) else { continue }
            let path = String(url.standardizedFileURL.path.dropFirst(folder.standardizedFileURL.path.count + 1))
            files[path] = try String(contentsOf: url, encoding: .utf8)
        }
        return files
    }

    nonisolated static func counter() throws -> [String: String] {
        try sources(repo.appendingPathComponent("Tests/Fixtures/apps/counter"))
    }

    /// Example apps export their root component (the gallery mounts them): add an entry that renders it.
    nonisolated static func example(_ name: String) throws -> [String: String] {
        var files = try sources(repo.appendingPathComponent("miniapps/\(name)/source"))
        files["main.tsx"] = """
        import type { FC } from "react";
        import * as app from "./App";
        import { render } from "swiftjsx";
        const Root = Object.values(app).find((v) => typeof v === "function") as FC;
        render(<Root />);
        """
        return files
    }

    func policy(_ id: String) -> GuestPolicy {
        GuestPolicy(appID: id, storageDirectory: root.appendingPathComponent(id), network: .hosts([]))
    }

    @Test func buildsAnAppAndRunsItAsAGuest() async throws {
        let compiler = GuestCompiler()
        let build = try await compiler.build(files: Self.counter(), entry: "main.tsx")
        #expect(build.errors.isEmpty, "\(build.errors)")
        #expect(Set(build.compiledFiles) == ["main.tsx", "App.tsx", "Label.tsx"])
        let bundle = try #require(build.bundle)

        let runtime = JSXRuntime(guest: policy("compiled.counter"))
        defer { runtime.close() }
        runtime.load(app: bundle, sourceURL: sourceURL)
        #expect(await eventually { runtime.texts().contains("Count: 0") })
        runtime.press("Add")
        // zustand comes from the runtime's preinstalled copy.
        #expect(await eventually { runtime.texts().contains("Count: 1") && runtime.texts().contains("Taps: 1") })
        #expect(runtime.error == nil, "\(runtime.error ?? "")")
    }

    @Test func anEditRecompilesOneFileAndHotUpdatesKeepingState() async throws {
        let compiler = GuestCompiler()
        var files = try Self.counter()
        let runtime = JSXRuntime(guest: policy("compiled.edit"))
        defer { runtime.close() }
        runtime.load(app: try #require(try await compiler.build(files: files, entry: "main.tsx").bundle), sourceURL: sourceURL)
        #expect(await eventually { runtime.button("Add") != nil })
        runtime.press("Add")
        runtime.press("Add")
        #expect(await eventually { runtime.texts().contains("Count: 2") })

        files["Label.tsx"] = files["Label.tsx"]!.replacingOccurrences(of: "Count: ", with: "Total: ")
        let edit = try await compiler.build(files: files, entry: "main.tsx")
        #expect(edit.compiledFiles == ["Label.tsx"])
        runtime.hotUpdate(app: try #require(edit.bundle), sourceURL: sourceURL)
        #expect(await eventually { runtime.texts().contains("Total: 2") }, "\(runtime.texts())")
        #expect(runtime.texts().contains("Taps: 2"))
        #expect(runtime.error == nil, "\(runtime.error ?? "")")
    }

    @Test func aHotUpdateRerunsOnlyTheChangedModules() async throws {
        let compiler = GuestCompiler()
        var files = try Self.counter()
        files["session.ts"] = """
        import { hot } from "swiftjsx";
        export const session = (hot.data.session ??= { runs: 0, disposed: 0 });
        session.runs++;
        hot.dispose(() => { session.disposed++; });
        """
        files["main.tsx"] = "import \"./session\";\n" + files["main.tsx"]!
        let runtime = JSXRuntime(guest: policy("compiled.modules"), threading: .main)
        defer { runtime.close() }
        let session = { runtime.evaluateForTests("JSON.stringify(globalThis.__swiftjsx_hot.data.session)") }
        runtime.load(app: try #require(try await compiler.build(files: files, entry: "main.tsx").bundle), sourceURL: sourceURL)
        #expect(session() == #"{"runs":1,"disposed":0}"#)

        // Label.tsx exports only a component: it takes the update itself.
        files["Label.tsx"] = files["Label.tsx"]!.replacingOccurrences(of: "Count: ", with: "Total: ")
        runtime.hotUpdate(app: try #require(try await compiler.build(files: files, entry: "main.tsx").bundle), sourceURL: sourceURL)
        #expect(session() == #"{"runs":1,"disposed":0}"#)
        #expect(runtime.texts().contains("Total: 0"))

        // session.ts re-runs after its dispose callback (then main.tsx, which imports it).
        files["session.ts"]! += "\n// edited\n"
        runtime.hotUpdate(app: try #require(try await compiler.build(files: files, entry: "main.tsx").bundle), sourceURL: sourceURL)
        #expect(session() == #"{"runs":2,"disposed":1}"#)
        #expect(runtime.error == nil, "\(runtime.error ?? "")")
    }

    @Test func theDiskCacheSkipsWorkAcrossSessions() async throws {
        let cache = root.appendingPathComponent("cache")
        var files = try Self.counter()
        let first = try await GuestCompiler(cacheDirectory: cache).build(files: files, entry: "main.tsx")
        #expect(first.compiledFiles.count == 3 && !first.fromCache)

        // A new session, same files: the whole build comes from disk.
        let again = try await GuestCompiler(cacheDirectory: cache).build(files: files, entry: "main.tsx")
        #expect(again.fromCache && again.compiledFiles.isEmpty)
        #expect(again.bundle == first.bundle)

        // A new session after an edit: only the edited file compiles.
        files["Label.tsx"] = files["Label.tsx"]!.replacingOccurrences(of: "Count: ", with: "Total: ")
        let edited = try await GuestCompiler(cacheDirectory: cache).build(files: files, entry: "main.tsx")
        #expect(!edited.fromCache && edited.compiledFiles == ["Label.tsx"])
        #expect(edited.bundle?.contains("Total: ") == true)

        // Production output is cached separately.
        let production = try await GuestCompiler(mode: .production, cacheDirectory: cache).build(files: files, entry: "main.tsx")
        #expect(production.compiledFiles.count == 3)
    }

    @Test func problemsComeBackAsDiagnosticsAtFileAndLine() async throws {
        let compiler = GuestCompiler()
        var files = try Self.counter()
        files["Label.tsx"] = "import { Text } from \"swiftjsx\";\nexport function Label( {\n"
        files["App.tsx"] = "import { format } from \"date-fns/format\";\nimport pad from \"left-pad\";\n" + files["App.tsx"]!
            .replacingOccurrences(of: "import { Label } from \"./Label\";", with: "import { Label } from \"./Label\";\nimport { Missing } from \"./Missing\";")
        let build = try await compiler.build(files: files, entry: "main.tsx")
        #expect(build.bundle == nil)
        let errors = build.errors.map { "\($0.kind) \($0.file):\($0.line)" }
        #expect(errors.contains("syntax Label.tsx:3"), "\(errors)")
        #expect(errors.contains("import App.tsx:1"))
        #expect(errors.contains("import App.tsx:2"))
        #expect(errors.contains("import App.tsx:7"))
        let dateFns = try #require(build.errors.first { $0.file == "App.tsx" && $0.line == 1 })
        #expect(dateFns.message == #"Import from "date-fns" instead of "date-fns/format""#)
        #expect(dateFns.frame?.contains("> 1 | import { format }") == true)

        // React Compiler bail-outs are warnings, at the line that breaks a rule.
        files = try Self.counter()
        files["Ref.tsx"] = """
        import { useRef } from "react";
        export function Ref() {
          const renders = useRef(0);
          renders.current = renders.current + 1;
          return null;
        }
        """
        let warned = try await compiler.build(files: files, entry: "main.tsx")
        #expect(warned.bundle != nil)
        let warning = try #require(warned.warnings.first)
        #expect(warning.kind == .reactCompiler)
        #expect(warning.file == "Ref.tsx" && warning.line == 4, "\(warning)")
    }

    @Test func runtimeErrorsMapBackToTheSource() async throws {
        let compiler = GuestCompiler()
        let build = try await compiler.build(files: Self.counter(), entry: "main.tsx")
        let runtime = JSXRuntime(guest: policy("compiled.crash"))
        defer { runtime.close() }
        runtime.symbolicate = { build.sourceMap.symbolicate($0, sourceURL: "swiftjsx-app://test/app.js") }
        runtime.load(app: try #require(build.bundle), sourceURL: sourceURL)
        #expect(await eventually { runtime.button("Crash") != nil })
        runtime.press("Crash")
        #expect(await eventually { runtime.error != nil })
        let error = runtime.error ?? ""
        #expect(error.contains("Crashed on purpose"))
        #expect(error.contains("App.tsx:26:"), "\(error)")
    }

    // Mini-apps that keep data with useCollection need the gadg.at host
    // (MiniAppTests runs them); these use zustand and TanStack Query alone.
    @Test(arguments: ["shop", "bluesky", "calculator"])
    func exampleAppsRunAsGuests(_ name: String) async throws {
        let compiler = GuestCompiler()
        let build = try await compiler.build(files: Self.example(name), entry: "main.tsx")
        #expect(build.errors.isEmpty, "\(build.errors)")
        let tree = try await JSXRuntime.renderHeadless(app: try #require(build.bundle), guest: policy("example.\(name)"))
        #expect(!tree.children.isEmpty)
    }
}
