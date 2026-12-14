import SwiftJSX
import SwiftJSXCompiler
import SwiftJSXHost
import SwiftUI

/// The host: a library of mini-apps, each run in its own guest runtime, and
/// a create screen where an app is built on the phone (scripted edits until
/// the agent arrives in M3).
@main
struct HostApp: App {
    @State private var library = Library()

    var body: some Scene {
        WindowGroup {
            LibraryView(library: library)
                .task { await Automation.runIfRequested(library) }
        }
    }
}

/// The apps on this phone and the one that's open.
@MainActor @Observable
final class Library {
    let storage = HostStorage.standard
    /// The bundled examples (miniapps/ in the repo).
    private(set) var examples: [MiniApp] = []
    /// The user's apps (made or remixed here).
    private(set) var mine: [MiniApp] = []
    /// The app open now, in its own runtime. Replacing it (or dismissing its
    /// sheet, which sets it to nil) ends the old one.
    var running: RunningMiniApp? {
        didSet { if oldValue !== running { oldValue?.close() } }
    }
    /// The app being made or edited.
    var editor: Editor?
    private(set) var launching: String?
    var alert: String?

    init() {
        reload()
    }

    func reload() {
        let folder = Bundle.main.resourceURL!.appendingPathComponent("miniapps")
        let names = (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []
        examples = names.compactMap { try? MiniApp.load(from: folder.appendingPathComponent($0)) }
            .sorted { $0.manifest.name.localizedStandardCompare($1.manifest.name) == .orderedAscending }
        mine = storage.installedApps()
    }

    /// Builds the app (from the cache when it hasn't changed) and opens it.
    @discardableResult
    func open(_ app: MiniApp) async -> RunningMiniApp? {
        guard launching == nil else { return nil }
        launching = app.id
        defer { launching = nil }
        // A compiler per launch: a cached build never loads it, and closing it
        // frees its ~25 MB while the app runs.
        let compiler = GuestCompiler(mode: .production, cacheDirectory: storage.buildCache)
        defer { compiler.close() }
        do {
            let running = try await RunningMiniApp.launch(app, compiler: compiler, storage: storage)
            self.running = running
            return running
        } catch {
            alert = "\(app.manifest.name) didn't start.\n\n\(error)"
            return nil
        }
    }

    func closeRunning() {
        running = nil
    }

    /// A new app, from the blank starting point.
    func create() {
        editor = Editor(app: .blank(), library: self, script: ScriptStep.tipSplitter)
    }

    /// Edits one of the user's apps, or a copy of an example.
    func edit(_ app: MiniApp) {
        if mine.contains(where: { $0.id == app.id }) {
            editor = Editor(app: app, library: self, script: [])
        } else {
            var copy = app
            copy.manifest.id = "local.\(app.manifest.id.split(separator: ".").last ?? "app")-\(UUID().uuidString.prefix(6).lowercased())"
            copy.manifest.forkedFrom = app.id
            editor = Editor(app: copy, library: self, script: [])
        }
    }

    func delete(_ app: MiniApp) {
        do {
            try storage.uninstall(app)
        } catch {
            alert = "Couldn't delete \(app.manifest.name): \(error)"
        }
        reload()
    }
}
