#if os(iOS)
import BackgroundTasks
import SwiftJSX
import SwiftJSXCompiler
import SwiftJSXHost
import SwiftJSXStandaloneWidgets
import SwiftUI
import WidgetKit

/// A gadget that left gadg.at: the one gadget of its own app. The app's bundle has its
/// package in `Gadget/` (manifest.json and source/), which is compiled on the phone the
/// first time each version opens, then comes from the cache. `StandaloneExport` writes the
/// Xcode project around it.
@MainActor @Observable
public final class StandaloneGadget {
    public static let shared = StandaloneGadget()

    /// Nil when `Gadget/` didn't load (`failure` says why).
    public let app: MiniApp?
    public let storage: HostStorage
    /// Why it didn't start, for whoever is editing it in Xcode.
    public private(set) var failure: String?
    private(set) var running: RunningMiniApp?
    /// The gadget is full screen (its manifest, or `useFullScreen()`): no status bar.
    private(set) var fullScreen = false
    @ObservationIgnored private var opening = false
    /// Work on the gadget's data outside its screen (widgets, actions), one at a time.
    @ObservationIgnored private var queue: Task<Void, Never>?

    init(bundle: Bundle = .main, storage: HostStorage = HostStorage(root: URL.applicationSupportDirectory.appendingPathComponent("Gadget"))) {
        self.storage = storage
        let folder = bundle.bundleURL.appendingPathComponent("Gadget")
        do {
            let app = try MiniApp.load(from: folder)
            self.app = app
            fullScreen = app.manifest.fullScreen
            Self.bringData(from: bundle.bundleURL.appendingPathComponent("MyData"), to: storage.dataDirectory(for: app))
        } catch {
            app = nil
            failure = "Gadget/ didn't load: \(error)"
        }
        GadgetDataStore.system = StandaloneSystem.shared
    }

    /// The first time the app runs, it starts with the data that came along from gadg.at
    /// (`MyData/`, which only Debug builds have in them).
    static func bringData(from source: URL, to target: URL) {
        let fm = FileManager.default
        guard fm.fileExists(atPath: source.path), !fm.fileExists(atPath: target.path) else { return }
        try? fm.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? fm.copyItem(at: source, to: target)
    }

    // MARK: Its screen

    /// Starts the gadget, or starts it again (its data changed under it).
    func open() async {
        guard let app, !opening else { return }
        opening = true
        defer { opening = false }
        let compiler = compiler()
        defer { compiler.close() }
        do {
            let next = try await RunningMiniApp.launch(app, compiler: compiler, storage: storage, fullScreen: fullScreen)
            next.runtime.onFullScreenRequest = { [weak self] on in
                self?.fullScreen = on
                self?.running?.runtime.setFullScreen(on)
            }
            running?.close()
            running = next
            failure = nil
        } catch {
            failure = String(describing: error)
        }
    }

    private func reopen() {
        guard running != nil else { return }
        Task { await open() }
    }

    private func compiler() -> GuestCompiler {
        GuestCompiler(mode: .production, cacheDirectory: storage.buildCache)
    }

    // MARK: Siri, widgets and Control Center

    public struct Failure: Error, CustomStringConvertible, CustomLocalizedStringResourceConvertible {
        public let description: String
        public var localizedStringResource: LocalizedStringResource { "\(description)" }
    }

    /// Runs one of its Shortcuts actions, without opening it, and returns what it says.
    public func run(action: String, input: Any? = nil) async throws -> String {
        try await change { app, compiler, storage in
            try await ActionRunner.run(app, action: action, input: input, compiler: compiler, storage: storage)
        }
    }

    /// A widget's button was tapped.
    public func perform(widget: String, action: String, argsJSON: String) async throws {
        try await change { app, compiler, storage in
            try await WidgetRenderer.perform(app, widget: widget, action: action, argsJSON: argsJSON, compiler: compiler, storage: storage)
        }
    }

    /// A Control Center toggle was flipped.
    public func set(toggle: String, on: Bool) async throws {
        try await change { app, compiler, storage in
            _ = try await ToggleRunner.run(app, set: (toggle, on), compiler: compiler, storage: storage)
        }
    }

    /// Runs `work` on the gadget's data after what's queued, then draws its widgets again (done
    /// when this returns, so an intent finishes with them in place) and restarts its screen,
    /// which would show the old data and save over the new.
    private func change<Result: Sendable>(
        _ work: @escaping @MainActor (MiniApp, GuestCompiler, HostStorage) async throws -> Result
    ) async throws -> Result {
        guard let app else { throw Failure(description: failure ?? "The app didn't load.") }
        let previous = queue
        let task = Task { [storage] () throws -> Result in
            await previous?.value
            let compiler = self.compiler()
            defer { compiler.close() }
            let result: Result
            do {
                result = try await work(app, compiler, storage)
            } catch {
                throw Failure(description: "\(app.manifest.name) couldn't do that: \(String(describing: error).prefix(200))")
            }
            await self.draw(app, compiler)
            return result
        }
        queue = Task { _ = try? await task.value }
        let result = try await task.value
        reopen()
        return result
    }

    /// Draws the gadget's widgets and reads its toggles again.
    func refreshWidgets() {
        guard let app, StandaloneShelf.widgets != nil else { return }
        let previous = queue
        queue = Task {
            await previous?.value
            let compiler = self.compiler()
            defer { compiler.close() }
            await self.draw(app, compiler)
        }
    }

    private func draw(_ app: MiniApp, _ compiler: GuestCompiler) async {
        guard let shelf = StandaloneShelf.widgets else { return }
        let icon = app.manifest.icon
        try? shelf.setItems(app.manifest.widgets.map {
            WidgetShelf.Item(appID: app.id, appName: app.manifest.name, widget: $0.id, title: $0.title,
                             families: $0.families, symbol: icon.symbol, color: icon.color)
        })
        let scene = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first
        let width = Double(scene?.screen.bounds.width ?? 402)
        for widget in app.manifest.widgets {
            for family in widget.families {
                do {
                    try shelf.save(try await WidgetRenderer.render(
                        app, widget: widget.id, family: family, screenWidth: width, compiler: compiler, storage: storage,
                        previous: shelf.timeline(appID: app.id, widget: widget.id, family: family),
                        drawsEffects: UIApplication.shared.applicationState != .background))
                } catch {
                    print("widget \(widget.id) (\(family)): \(error)")
                }
            }
        }
        if !app.manifest.toggles.isEmpty {
            do {
                let states = try await ToggleRunner.run(app, compiler: compiler, storage: storage)
                try shelf.setToggles(app.manifest.toggles.map {
                    WidgetShelf.ToggleItem(appID: app.id, appName: app.manifest.name, toggle: $0.id, title: $0.title,
                                           symbol: $0.symbol ?? icon.symbol, color: icon.color, isOn: states[$0.id] ?? false)
                })
                ControlCenter.shared.reloadAllControls()
            } catch {
                print("toggles: \(error)")
            }
        }
        WidgetCenter.shared.reloadAllTimelines()
    }

    // MARK: In the background

    /// The one background task, which the project's Info.plist permits.
    nonisolated static var refreshTask: String { "\(Bundle.main.bundleIdentifier ?? "gadget").refresh" }
    private static let lastRunKey = "gadget.backgroundRun"

    private var lastRun: [String: Date] {
        guard let app, let date = UserDefaults.standard.object(forKey: Self.lastRunKey) as? Date else { return [:] }
        return [app.id: date]
    }

    /// The app is leaving the screen: its widgets show what it last had, and iOS is asked for
    /// the next wake-up (when a widget runs out of entries, or its background work is due).
    func wentToBackground() {
        guard let app else { return }
        // A gadget with widgets needs a moment after the app is gone to draw them.
        let assertion = UIApplication.shared.beginBackgroundTask()
        Task {
            // Its last changes reach the disk within 200 ms.
            try? await Task.sleep(for: .milliseconds(300))
            refreshWidgets()
            await queue?.value
            schedule(app)
            UIApplication.shared.endBackgroundTask(assertion)
        }
    }

    private func schedule(_ app: MiniApp) {
        let widgets = app.manifest.widgets.isEmpty ? nil : StandaloneShelf.widgets?.nextRefresh(after: Date())
        guard let earliest = [widgets, BackgroundRunner.nextDue([app], lastRun: lastRun)].compactMap({ $0 }).min() else { return }
        let request = BGAppRefreshTaskRequest(identifier: Self.refreshTask)
        request.earliestBeginDate = earliest
        try? BGTaskScheduler.shared.submit(request)
    }

    /// iOS woke the app: its background work if it's due, its widgets, and the next wake-up.
    func refreshInBackground() async {
        guard let app else { return }
        if !BackgroundRunner.due([app], lastRun: lastRun).isEmpty {
            // Counted as run even if it fails, so a broken handler doesn't eat every refresh.
            UserDefaults.standard.set(Date(), forKey: Self.lastRunKey)
            let compiler = compiler()
            defer { compiler.close() }
            _ = try? await BackgroundRunner.run(app, compiler: compiler, storage: storage)
            reopen()
        }
        refreshWidgets()
        await queue?.value
        schedule(app)
    }
}
#endif
