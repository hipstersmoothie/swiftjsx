import Foundation
import Observation
import SwiftJSX
import SwiftJSXCompiler

/// One change to a mini-app being edited (what the agent's tools will make).
public enum Edit: Sendable {
    /// Creates or replaces a file in `source/`.
    case write(String, String)
    case delete(String)
    /// Changes the manifest (name, icon, permissions, network…). The id stays.
    case manifest(@Sendable (inout MiniAppManifest) -> Void)
}

/// An app open in the editor: a development build running as a guest beside
/// the compiler and the type checker. Each `apply` rebuilds, hot-updates the
/// running app (keeping its state) and re-checks the files that changed and
/// the files that import them.
///
/// - The checker and compiler start loading as soon as the session is made
///   (in the background), so the first edit doesn't wait for them.
/// - `close()` ends the app and frees the compiler and checker (~40–50 MB).
@MainActor @Observable
public final class EditSession {
    public private(set) var app: MiniApp
    /// The app as it runs now (nil until a build has succeeded).
    public private(set) var running: RunningMiniApp?
    public private(set) var lastBuild: GuestBuild?
    public private(set) var lastCheck: TypeCheckResult?
    /// Compiler errors and warnings of the last build.
    public private(set) var buildDiagnostics: [Diagnostic] = []
    /// Type errors of the whole app, as of the last check.
    public private(set) var typeDiagnostics: [Diagnostic] = []
    /// True while a build or check runs.
    public private(set) var isBusy = false
    public private(set) var isClosed = false

    public var runtime: JSXRuntime? { running?.runtime }
    /// Everything wrong now: build problems, type errors, then the app's own error.
    public var problems: [String] {
        (buildDiagnostics + typeDiagnostics).map(\.description) + (runtime?.error.map { ["Runtime error:\n\($0)"] } ?? [])
    }
    /// What's broken now (no warnings): build and type errors, then the app's own error.
    public var errors: [String] {
        (buildDiagnostics + typeDiagnostics).filter { $0.severity == .error }.map(\.description)
            + (runtime?.error.map { ["Runtime error:\n\($0)"] } ?? [])
    }

    @ObservationIgnored private let storage: HostStorage
    @ObservationIgnored private let compiler: GuestCompiler
    @ObservationIgnored private let checker = TypeChecker()
    /// Type errors by file; a check replaces the entries of the files it checked.
    @ObservationIgnored private var typeErrorsByFile: [String: [Diagnostic]] = [:]

    public init(app: MiniApp, storage: HostStorage) {
        self.app = app
        self.storage = storage
        compiler = GuestCompiler(mode: .development, cacheDirectory: storage.buildCache)
        let compiler = compiler, checker = checker
        Task.detached(priority: .utility) {
            try? await compiler.warmUp()
            try? await checker.warmUp()
        }
    }

    /// Builds the app as it is and starts it.
    @discardableResult
    public func start() async -> EditReport {
        await rebuild(relaunch: true, changed: Array(app.buildFiles.keys))
    }

    /// Starts the app again from scratch (its state goes; its storage stays):
    /// after something changed its data from outside, like an action.
    @discardableResult
    public func restart() async -> EditReport {
        await rebuild(relaunch: true, changed: [])
    }

    /// Applies `edits`, then rebuilds, hot-updates and re-checks.
    @discardableResult
    public func apply(_ edits: [Edit]) async -> EditReport {
        var changed: [String] = []
        var relaunch = running == nil
        for edit in edits {
            switch edit {
            case .write(let path, let text):
                app.sources[path] = text
                changed.append(path)
            case .delete(let path):
                app.sources[path] = nil
                typeErrorsByFile[path] = nil
                changed.append(path)
            case .manifest(let change):
                var manifest = app.manifest
                change(&manifest)
                manifest.id = app.manifest.id
                // A running guest keeps the policy it started with.
                let folder = storage.dataDirectory(for: app)
                if manifest.basePolicy(storageDirectory: folder) != app.manifest.basePolicy(storageDirectory: folder)
                    || manifest.main != app.manifest.main {
                    relaunch = true
                }
                if manifest.data != app.manifest.data || manifest.lexicons != app.manifest.lexicons {
                    GadgetDataStore.at(folder).configure(manifest)
                    changed.append(MiniAppManifest.dataTypesFile)
                }
                app.manifest = manifest
            }
        }
        return await rebuild(relaunch: relaunch, changed: changed)
    }

    /// Puts the app back to `snapshot` (an earlier `app`): undo.
    @discardableResult
    public func restore(_ snapshot: MiniApp) async -> EditReport {
        var edits: [Edit] = []
        for path in app.sources.keys where snapshot.sources[path] == nil { edits.append(.delete(path)) }
        for (path, text) in snapshot.sources where app.sources[path] != text { edits.append(.write(path, text)) }
        if snapshot.manifest != app.manifest {
            let manifest = snapshot.manifest
            edits.append(.manifest { $0 = manifest })
        }
        return await apply(edits)
    }

    /// Waits until the running app has rendered and gone quiet (no commit
    /// for `quiet`), or reported an error, up to `timeout`: so a runtime
    /// error from the last edit is in `runtime.error` before it's reported.
    public func settle(quiet: Duration = .milliseconds(250), timeout: Duration = .seconds(2)) async {
        let deadline = ContinuousClock.now + timeout
        while ContinuousClock.now < deadline, let runtime, runtime.error == nil {
            if let last = runtime.lastCommit, last.duration(to: .now) >= quiet { return }
            try? await Task.sleep(for: .milliseconds(20))
        }
    }

    /// Saves the app to the user's library.
    /// Renders one of the app's widgets as the widget extension would draw it
    /// (with the preview's data), for the agent to check.
    public func renderWidget(_ widget: String, family: String) async throws -> WidgetTimeline {
        try await WidgetRenderer.render(app, widget: widget, family: family, compiler: compiler, storage: storage)
    }

    /// Runs a widget button's action, with the preview's data or in `storage`.
    public func runWidgetAction(_ widget: String, action: String, argsJSON: String = "{}", in storage: HostStorage? = nil) async throws {
        try await WidgetRenderer.perform(app, widget: widget, action: action, argsJSON: argsJSON, compiler: compiler, storage: storage ?? self.storage)
    }

    /// Runs one of the app's Shortcuts actions, with the preview's data or in `storage`.
    public func runAction(_ action: String, input: Any? = nil, in storage: HostStorage? = nil) async throws -> String {
        try await ActionRunner.run(app, action: action, input: input, compiler: compiler, storage: storage ?? self.storage)
    }

    public func save() throws {
        try storage.install(app)
    }

    public func close() {
        guard !isClosed else { return }
        isClosed = true
        running?.close()
        running = nil
        compiler.close()
        checker.close()
    }

    private func rebuild(relaunch: Bool, changed: [String]) async -> EditReport {
        isBusy = true
        defer { isBusy = false }
        let problems = app.manifest.problems()
        guard problems.isEmpty else {
            buildDiagnostics = problems.map { Diagnostic(severity: .error, kind: .import, file: "manifest.json", line: 1, column: 1, message: $0) }
            return report(changed: changed)
        }
        let files = app.buildFiles
        do {
            let build = try await compiler.build(files: files, entry: MiniApp.entryFile)
            guard !isClosed else { return report(changed: changed) }
            lastBuild = build
            buildDiagnostics = build.diagnostics
            if build.bundle != nil {
                if relaunch || running == nil {
                    running?.close()
                    running = try RunningMiniApp.start(app, build: build, storage: storage)
                } else {
                    running?.update(app, build: build)
                }
            }
            // Beside the hot update, not before it: the app updates at once
            // and the type errors follow.
            var checked = files
            let (types, lexiconProblems) = await dataTypes()
            if let types { checked[MiniAppManifest.dataTypesFile] = types }
            buildDiagnostics += lexiconProblems
            let check = try await checker.check(files: checked)
            guard !isClosed else { return report(changed: changed) }
            lastCheck = check
            for file in check.checkedFiles { typeErrorsByFile[file] = [] }
            for diagnostic in check.errors { typeErrorsByFile[diagnostic.file, default: []].append(diagnostic) }
            for file in typeErrorsByFile.keys where checked[file] == nil { typeErrorsByFile[file] = nil }
            typeDiagnostics = typeErrorsByFile.keys.sorted().flatMap { typeErrorsByFile[$0]! }
        } catch {
            buildDiagnostics = [Diagnostic(severity: .error, kind: .syntax, file: "", line: 0, column: 0, message: "\(error)")]
        }
        return report(changed: changed)
    }

    /// `gadget-data.d.ts` for the manifest's data and lexicons (resolving lexicons
    /// that aren't at hand), and problems resolving them.
    private func dataTypes() async -> (String?, [Diagnostic]) {
        let manifest = app.manifest
        guard !manifest.data.isEmpty || !manifest.lexicons.isEmpty else { return (nil, []) }
        var docs: [LexiconDoc] = []
        var problems: [Diagnostic] = []
        for nsid in manifest.lexicons.keys.sorted() {
            do {
                docs += try await LexiconLibrary.shared.resolveAll([nsid])
            } catch {
                problems.append(Diagnostic(severity: .error, kind: .import, file: "manifest.json", line: 1, column: 1,
                                           message: "lexicons: couldn't resolve \(nsid) (\(error)). Check the NSID (find_lexicons), or use your own type in \"data\"."))
            }
        }
        GadgetDataStore.at(storage.dataDirectory(for: app)).addLexicons(docs)
        let schema = DataSchema(types: manifest.data, lexicons: manifest.lexicons, docs: docs)
        return (schema.typeScript(), problems)
    }

    private func report(changed: [String]) -> EditReport {
        EditReport(changed: changed, build: lastBuild, check: lastCheck,
                   buildDiagnostics: buildDiagnostics, typeDiagnostics: typeDiagnostics)
    }
}

/// What an edit did, for the person (a status line) and the agent (`summary`).
public struct EditReport: Sendable {
    public let changed: [String]
    public let build: GuestBuild?
    public let check: TypeCheckResult?
    public let buildDiagnostics: [Diagnostic]
    public let typeDiagnostics: [Diagnostic]

    public var errors: [Diagnostic] { (buildDiagnostics + typeDiagnostics).filter { $0.severity == .error } }

    /// "Built in 41 ms (1 file) · checked 2 files in 63 ms · no errors"
    public var statusLine: String {
        var parts: [String] = []
        if let build {
            parts.append(build.fromCache ? "built (cached)" : "built in \(ms(build.duration)) (\(build.compiledFiles.count) file\(build.compiledFiles.count == 1 ? "" : "s"))")
        }
        if let check { parts.append("checked \(check.checkedFiles.count) file\(check.checkedFiles.count == 1 ? "" : "s") in \(ms(check.duration))") }
        let count = errors.count
        parts.append(count == 0 ? "no errors" : "\(count) error\(count == 1 ? "" : "s")")
        return parts.joined(separator: " · ")
    }

    /// The status line and every problem with its code frame.
    public var summary: String {
        ([statusLine] + (buildDiagnostics + typeDiagnostics).map(\.description)).joined(separator: "\n\n")
    }

    private func ms(_ d: Duration) -> String { "\(Int((d / .milliseconds(1)).rounded())) ms" }
}
