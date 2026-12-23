import BackgroundTasks
import SwiftJSX
import SwiftJSXCompiler
import SwiftJSXHost
import SwiftUI
import WidgetKit

/// Renders gadgets' widgets ahead of time into the App Group, where the
/// widget extension (Apps/Host/Widgets) draws them without running any
/// JavaScript. Runs after launch (every gadget with widgets) and when a
/// gadget closes (its data may have changed).
@MainActor
final class WidgetPublisher {
    static let appGroup = "group.gadgat.app"
    /// Nil when this build has no App Group (device builds until the App ID has
    /// the capability; see README).
    let shelf = WidgetShelf(appGroup: WidgetPublisher.appGroup)
    private let storage: HostStorage
    private var queue: Task<Void, Never>?
    /// The bundled examples: listed after the person's gadgets, and only for the widgets they designed.
    var examples: Set<String> = []
    private(set) var lastRun: (apps: Int, timelines: Int, seconds: Double, errors: [String])?

    init(storage: HostStorage) {
        self.storage = storage
    }

    /// The screen width the renders assume (widget sizes depend on the phone).
    private var screenWidth: Double {
        let scene = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first
        return Double(scene?.screen.bounds.width ?? 402)
    }

    /// Lists every gadget's widgets for the extension and renders `only` (or all of them).
    func refresh(apps: [MiniApp], only: Set<String>? = nil) {
        guard let shelf else { return }
        let withWidgets = apps.filter { !$0.manifest.widgets.isEmpty }
        let items = apps.flatMap { app in
            let icon = app.manifest.icon
            let isExample = examples.contains(app.id)
            // Every gadget can be a widget: with none of its own, its icon is one.
            if app.manifest.widgets.isEmpty {
                return isExample ? [] : [WidgetShelf.Item.tile(appID: app.id, appName: app.manifest.name, symbol: icon.symbol, color: icon.color)]
            }
            return app.manifest.widgets.map {
                WidgetShelf.Item(appID: app.id, appName: app.manifest.name, widget: $0.id, title: $0.title,
                                 families: $0.families, symbol: icon.symbol, color: icon.color, group: isExample ? "Made with gadg.at" : nil)
            }
        }
        try? shelf.setItems(items)
        // Control Center lists gadgets' actions that need no input.
        try? shelf.setActions(apps.flatMap { app in
            app.manifest.actions.filter { $0.input == nil }.map {
                WidgetShelf.ActionItem(appID: app.id, appName: app.manifest.name, action: $0.id, title: $0.title,
                                       symbol: app.manifest.icon.symbol, color: app.manifest.icon.color)
            }
        })
        ControlCenter.shared.reloadAllControls()
        // The share sheet lists gadgets that take shared things.
        try? ShareShelf(appGroup: Self.appGroup)?.setTargets(apps.compactMap { app in
            app.manifest.shareTarget.map {
                ShareShelf.Target(appID: app.id, appName: app.manifest.name, title: $0.title, accepts: $0.accepts,
                                  symbol: app.manifest.icon.symbol, color: app.manifest.icon.color)
            }
        })
        shelf.prune(keeping: Set(withWidgets.map(\.id)))
        // Control Center's toggles: every gadget's, with the states last read.
        let withToggles = apps.filter { !$0.manifest.toggles.isEmpty }
        writeToggles(withToggles, states: [:])
        let toRead = withToggles.filter { only?.contains($0.id) ?? true }
        let toRender = withWidgets.filter { only?.contains($0.id) ?? true }
        guard !toRender.isEmpty || !toRead.isEmpty else { WidgetCenter.shared.reloadAllTimelines(); return }
        let previous = queue
        let width = screenWidth
        queue = Task { [storage] in
            await previous?.value
            let start = ContinuousClock.now
            // One compiler for the batch, closed after (cached builds skip it).
            let compiler = GuestCompiler(mode: .production, cacheDirectory: storage.buildCache)
            defer { compiler.close() }
            var count = 0
            var errors: [String] = []
            for app in toRender {
                for widget in app.manifest.widgets {
                    for family in widget.families {
                        do {
                            try shelf.save(try await self.render(app, widget.id, family, width: width, compiler: compiler))
                            count += 1
                        } catch {
                            errors.append("\(app.id) \(widget.id) \(family): \(error)")
                        }
                    }
                }
            }
            var states: [String: [String: Bool]] = [:]
            for app in toRead {
                do {
                    states[app.id] = try await ToggleRunner.run(app, compiler: compiler, storage: storage)
                } catch {
                    errors.append("\(app.id) toggles: \(error)")
                }
            }
            if !toRead.isEmpty { self.writeToggles(withToggles, states: states) }
            let seconds = Double((ContinuousClock.now - start).components.attoseconds) / 1e18 + Double((ContinuousClock.now - start).components.seconds)
            self.lastRun = (toRender.count, count, seconds, errors)
            WidgetCenter.shared.reloadAllTimelines()
        }
    }

    /// One widget's timeline, with the pictures of its last one where they still hold.
    private func render(_ app: MiniApp, _ widget: String, _ family: String, width: Double, compiler: GuestCompiler) async throws -> WidgetTimeline {
        try await WidgetRenderer.render(app, widget: widget, family: family, screenWidth: width, compiler: compiler, storage: storage,
                                        previous: shelf?.timeline(appID: app.id, widget: widget, family: family),
                                        drawsEffects: UIApplication.shared.applicationState != .background)
    }

    /// The app is in front, so it can use the GPU: renders again the widgets that went
    /// without pictures of their effects (drawn in the background, or as the app launched).
    func drawMissingPictures(apps: [MiniApp]) {
        guard let shelf else { return }
        Task {
            await finish()
            let missing = await Task.detached { shelf.needingPictures() }.value
            if !missing.isEmpty { refresh(apps: apps, only: missing) }
        }
    }

    /// Writes the toggles of `apps` for Control Center: `states` (gadget → toggle
    /// → on) where given, else what was there.
    private func writeToggles(_ apps: [MiniApp], states: [String: [String: Bool]]) {
        guard let shelf else { return }
        let previous = Dictionary(shelf.toggles().map { ($0.id, $0.isOn) }, uniquingKeysWith: { a, _ in a })
        let items = apps.flatMap { app in
            app.manifest.toggles.map { toggle in
                WidgetShelf.ToggleItem(appID: app.id, appName: app.manifest.name, toggle: toggle.id, title: toggle.title,
                                       symbol: toggle.symbol ?? app.manifest.icon.symbol, color: app.manifest.icon.color,
                                       isOn: states[app.id]?[toggle.id] ?? previous["\(app.id)/\(toggle.id)"] ?? false)
            }
        }
        guard items != shelf.toggles() else { return }
        try? shelf.setToggles(items)
        ControlCenter.shared.reloadControls(ofKind: "GadgetToggle")
    }

    /// A Control Center toggle was flipped: sets it in the gadget's sandbox
    /// (after the work queued so far), reads its toggles again and redraws its
    /// widgets. Returns once Control Center has the new state.
    func setToggle(app: MiniApp, toggle: String, on: Bool, all apps: [MiniApp]) async throws {
        let previous = queue
        let width = screenWidth
        let task = Task { [storage] () throws -> Void in
            await previous?.value
            let compiler = GuestCompiler(mode: .production, cacheDirectory: storage.buildCache)
            defer { compiler.close() }
            let start = ContinuousClock.now
            let states = try await ToggleRunner.run(app, set: (toggle, on), compiler: compiler, storage: storage)
            self.writeToggles(apps.filter { !$0.manifest.toggles.isEmpty }, states: [app.id: states])
            Automation.log("toggle: \(app.id) \(toggle) → \(on) (now \(states)) in \(ContinuousClock.now - start)")
            for declared in app.manifest.widgets {
                for family in declared.families {
                    if let timeline = try? await self.render(app, declared.id, family, width: width, compiler: compiler) {
                        try? self.shelf?.save(timeline)
                    }
                }
            }
            if !app.manifest.widgets.isEmpty { WidgetCenter.shared.reloadAllTimelines() }
        }
        queue = Task { _ = try? await task.value }
        try await task.value
    }

    /// A widget button was tapped: runs its action in the gadget's sandbox
    /// (after the renders queued so far), draws that gadget's widgets again and
    /// reloads them. Returns when the widgets are saved, so the intent that
    /// called it finishes after the new timelines are there.
    func perform(app: MiniApp, widget: String, action: String, argsJSON: String) async throws {
        let previous = queue
        let width = screenWidth
        let task = Task { [storage, shelf] () throws -> Void in
            await previous?.value
            let compiler = GuestCompiler(mode: .production, cacheDirectory: storage.buildCache)
            defer { compiler.close() }
            let start = ContinuousClock.now
            try await WidgetRenderer.perform(app, widget: widget, action: action, argsJSON: argsJSON,
                                             compiler: compiler, storage: storage)
            let ran = ContinuousClock.now - start
            for declared in app.manifest.widgets {
                for family in declared.families {
                    if let timeline = try? await self.render(app, declared.id, family, width: width, compiler: compiler) {
                        try? shelf?.save(timeline)
                    }
                }
            }
            self.lastAction = (app.id, action, ran, ContinuousClock.now - start)
            WidgetCenter.shared.reloadAllTimelines()
        }
        queue = Task { _ = try? await task.value }
        try await task.value
    }
    /// The last widget button's action: how long running it took, and running plus drawing again.
    private(set) var lastAction: (appID: String, action: String, ran: Duration, total: Duration)?

    /// The background task that renders every widget again (Info.plist lists it).
    static let refreshTask = "at.gadg.app.widgets.refresh"

    /// Asks iOS to wake the app when the first timeline runs out (within
    /// 15 min to an hour; iOS picks the time, and may wait longer).
    /// `backgroundDue`: when a gadget's background handler is next due, if any.
    func scheduleRefresh(backgroundDue: Date? = nil) {
        let widgetsDue = shelf.flatMap { $0.items().allSatisfy(\.isTile) ? nil : $0.nextRefresh(after: Date()) }
        guard let earliest = [widgetsDue, backgroundDue].compactMap({ $0 }).min() else { return }
        let request = BGAppRefreshTaskRequest(identifier: Self.refreshTask)
        request.earliestBeginDate = earliest
        do {
            try BGTaskScheduler.shared.submit(request)
            nextRefresh = request.earliestBeginDate
        } catch {
            nextRefresh = nil
            Automation.log("widgets: background refresh not scheduled: \(error)")
        }
    }
    /// When the last scheduled refresh may start, if iOS took it.
    private(set) var nextRefresh: Date?

    /// Waits for the renders queued so far.
    func finish() async {
        await queue?.value
    }

    /// What the extension measured about itself (memory), if it has run.
    var extensionReport: [String: Any]? {
        guard let shelf else { return nil }
        return (try? Data(contentsOf: shelf.root.appendingPathComponent("extension.json")))
            .flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] }
    }
}
