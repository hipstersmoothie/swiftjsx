import CoreSpotlight
import SwiftJSX
import SwiftJSXAgent
import SwiftJSXAtproto
import SwiftJSXCompiler
import SwiftJSXHost
import SwiftJSXMultiplayer
import SwiftUI

/// The host: a library of mini-apps, each run in its own guest runtime, and
/// a create screen where the agent builds an app on the phone.
@main
struct HostApp: App {
    @State private var library = Library.shared
    @Environment(\.scenePhase) private var scenePhase
    @UIApplicationDelegateAdaptor private var appDelegate: AppDelegate

    init() {
        // Rooms between phones (useRoom), over iroh.
        SwiftJSXMultiplayer.install()
        // Live Activities (and other OS surfaces) that gadgets start.
        GadgetDataStore.system = GadgetSystem.shared
        // Widget buttons run here: the system may launch the app in the
        // background just for one, before any scene (or view) exists.
        // Control Center's controls run gadgets' actions here too.
        SetGadgetToggleIntent.handler = { appID, toggle, on in
            let library = Library.shared
            guard let app = library.allApps.first(where: { $0.id == appID }) else { return }
            try await library.widgets.setToggle(app: app, toggle: toggle, on: on, all: library.allApps)
            if library.running?.app.id == appID { Task { await library.open(app) } }
        }
        RunControlActionIntent.handler = { appID, action in
            _ = try await Library.shared.runAction(appID: appID, action: action, input: nil)
        }
        WidgetButtonIntent.handler = { appID, widget, action, argsJSON in
            let library = Library.shared
            guard let app = library.allApps.first(where: { $0.id == appID }) else {
                Automation.log("widget button: no gadget \(appID)")
                return
            }
            try await library.widgets.perform(app: app, widget: widget, action: action, argsJSON: argsJSON)
            // Open, it would show stale data (and save over the change): restart it.
            if library.running?.app.id == appID { Task { await library.open(app) } }
            if let last = library.widgets.lastAction {
                Automation.log("widget button: \(appID) \(action) ran in \(last.ran), widgets redrawn after \(last.total)")
            }
        }
    }

    var body: some Scene {
        WindowGroup {
            AppRoot(library: library)
                .task { await Automation.runIfRequested(library) }
                .task { await library.deliverShared() }
                .onAppear { Device.limitWindows() }
                // https://gadg.at/<did>/<group>/<rkey>, a universal link.
                .onOpenURL { library.openLink($0) }
                // A gadget's own item from Spotlight (`useSearchableItems`).
                .onContinueUserActivity(CSSearchableItemActionType) { activity in
                    if let id = activity.userInfo?[CSSearchableItemActivityIdentifier] as? String { library.openSpotlightItem(id) }
                }
                .onContinueUserActivity(NSUserActivityTypeBrowsingWeb) { activity in
                    if let url = activity.webpageURL { library.openLink(url) }
                }
        }
        .onChange(of: scenePhase) { _, phase in
            if phase == .background {
                library.scheduleBackgroundRefresh()
                library.wentToBackground()
            }
            // Things shared to gadgets while the app was away.
            if phase == .active {
                library.cameToFront()
                Task { await library.deliverShared() }
                library.widgets.drawMissingPictures(apps: library.allApps)
            }
        }
        .commands { HostCommands(library: library) }
        // Widgets drawn again while the app isn't open (timelines that ran out,
        // data that changes with the date).
        .backgroundTask(.appRefresh(WidgetPublisher.refreshTask)) {
            await Library.shared.refreshWidgetsInBackground()
        }
    }
}

/// Sees the link the app was launched with before SwiftUI draws anything (`onOpenURL`
/// comes after the first frame): a gadget's Home Screen icon shows the gadget straight away.
final class AppDelegate: NSObject, UIApplicationDelegate {
    func application(_ application: UIApplication, configurationForConnecting session: UISceneSession,
                     options: UIScene.ConnectionOptions) -> UISceneConfiguration {
        for context in options.urlContexts { Library.shared.launchedFromHomeScreen(context.url) }
        return UISceneConfiguration(name: nil, sessionRole: session.role)
    }
}

/// The apps on this phone and the one that's open.
@MainActor @Observable
final class Library {
    /// The one library (widget buttons reach it without a view).
    static let shared = Library()

    let storage = HostStorage.standard
    /// The bundled examples (miniapps/ in the repo).
    private(set) var examples: [MiniApp] = []
    /// The user's apps (made or remixed here).
    private(set) var mine: [MiniApp] = []
    /// Gadgets installed from other people's spaces.
    private(set) var installed: [MiniApp] = []
    /// The user's atproto account (gadg.at).
    let account: GadgatAccount
    var showAccount = false
    /// The first-launch sign-in sheet (once, and not when automated).
    var showWelcome = false
    /// A gadget being published, or one being looked at before install.
    var publishing: MiniApp?
    /// The atmosphere group to publish to (preselected in the publish sheet).
    var publishGroup: AtmosphereGroup?
    /// The library's navigation: a group's page when one's open.
    var groupPath: [AtmosphereGroup] = []
    var gadgetSheet: GadgetSheet.Subject?
    /// A gadget being put on the Home Screen (what happens in Safari, then Safari).
    var addingToHomeScreen: MiniApp?
    /// A gadget whose widget is being added (how to, in `AddWidgetSheet`).
    var addingWidget: MiniApp?
    /// A gadget being exported as an app of its own (`ExportAppSheet`).
    var exporting: MiniApp?
    /// Automation: the publish sheet takes its picture right away.
    var publishTakesPicture = false
    /// The gadget on screen: up as soon as it's tapped (its splash while it builds), then
    /// running. Dismissing it ends the gadget's runtime.
    var shown: ShownGadget? {
        didSet {
            if shown?.id != oldValue?.id { fullScreen = shown.map(opensInFullScreen) ?? false }
            // Standalone, there's no sheet whose dismissal ends it: closing it is that.
            if shown == nil, standalone {
                standalone = false
                standaloneBare = false
                gadgetDismissed()
            }
        }
    }
    /// Opened from its own Home Screen icon, the shown gadget is the whole app: the app's
    /// root, with no library under it (HostApp's scene).
    private(set) var standalone = false
    /// …and nothing of gadg.at's on it either: no bar, no corner control, nothing to swipe
    /// away. It gets its bar back (Close, its menu) when the app comes to the front some other
    /// way (gadg.at's own icon, the app switcher), so the library is never out of reach.
    private(set) var standaloneBare = false
    /// The app went to the background standalone: back in front, it stays bare only if its
    /// Home Screen icon is what brought it back.
    @ObservationIgnored private var standaloneUnconfirmed = false
    struct ShownGadget: Identifiable {
        let app: MiniApp
        /// The tile or card it grew out of (the zoom transition's source), if any.
        var source: String?
        /// Shown full screen (a cover) rather than in a sheet: the person's setting, or
        /// it opens in full screen. Fixed while it's open; going full screen from a sheet
        /// covers the sheet instead.
        var covers = false
        var id: String { app.id }
    }
    /// Whether the shown gadget is full screen: no bar of ours, no status bar, just the
    /// gadget and a small control in the corner to leave. The gadget sees it in
    /// `useFullScreen()`.
    private(set) var fullScreen = false {
        didSet { running?.runtime.setFullScreen(fullScreen) }
    }
    /// The person's setting: gadgets open as a full-screen page (still with their bar)
    /// rather than in a card you swipe down.
    var opensGadgetsFullScreen = UserDefaults.standard.bool(forKey: "gadgat.opensGadgetsFullScreen") {
        didSet { UserDefaults.standard.set(opensGadgetsFullScreen, forKey: "gadgat.opensGadgetsFullScreen") }
    }
    /// Gadgets the person put in or took out of full screen themselves, by id: they
    /// open that way next time (over what their manifest says).
    private var fullScreenChoices = UserDefaults.standard.dictionary(forKey: "gadgat.fullScreenChoices") as? [String: Bool] ?? [:] {
        didSet { UserDefaults.standard.set(fullScreenChoices, forKey: "gadgat.fullScreenChoices") }
    }
    /// When the person last left full screen: for a moment after, the gadget can't
    /// put itself back (an effect that keeps asking would trap them).
    @ObservationIgnored private var leftFullScreen: ContinuousClock.Instant?

    private func opensInFullScreen(_ shown: ShownGadget) -> Bool {
        fullScreenChoices[shown.app.id] ?? shown.app.manifest.fullScreen
    }

    /// The person goes full screen or leaves it (the ⋯ menu, the corner control), and
    /// the gadget opens that way next time.
    func setFullScreen(_ on: Bool) {
        guard let shown else { return }
        fullScreenChoices[shown.app.id] = on
        if !on { leftFullScreen = .now }
        change(fullScreen: on)
    }

    /// In a cover, the bar slides away; over a sheet, full screen comes and goes at once
    /// (the gadget moves into it as it appears: a cover sliding up would carry it).
    private func change(fullScreen on: Bool) {
        guard on != fullScreen else { return }
        if shown?.covers == true {
            withAnimation(.snappy(duration: 0.3)) { fullScreen = on }
        } else {
            var instant = Transaction()
            instant.disablesAnimations = true
            withTransaction(instant) { fullScreen = on }
        }
    }

    /// Automation: every gadget opens as its manifest says again.
    func forgetFullScreenChoices() { fullScreenChoices = [:] }

    /// The gadget asks (`useFullScreen()`). Not remembered: it's the gadget's to ask again.
    private func gadgetAsksForFullScreen(_ on: Bool, from runtime: JSXRuntime) {
        guard shown != nil, running?.runtime === runtime else { return }
        if on, let left = leftFullScreen, ContinuousClock.now - left < .seconds(2) { return }
        change(fullScreen: on)
    }
    /// Why the shown gadget didn't start (on its splash, with Try Again).
    var launchFailure: String?
    /// What to do once the shown gadget's sheet is gone (Edit, Publish… from inside it).
    @ObservationIgnored private var afterClose: (() -> Void)?
    /// Gadgets opened lately, and a picture of each one's last screen.
    let recents = Recents()
    /// Automation: an example being photographed fresh for the library's gallery.
    var shooting: ShootingExample?
    struct ShootingExample: Identifiable {
        let app: MiniApp
        let shot: PreviewShot
        var id: String { app.id }
    }
    /// The app open now, in its own runtime. Replacing it (or dismissing its
    /// sheet, which sets it to nil) ends the old one.
    var running: RunningMiniApp? {
        didSet {
            guard oldValue !== running else { return }
            stage = running.map { GadgetStage(runtime: $0.runtime) }
            if let runtime = running?.runtime {
                runtime.setFullScreen(fullScreen)
                runtime.onFullScreenRequest = { [weak self, weak runtime] on in
                    guard let self, let runtime else { return }
                    gadgetAsksForFullScreen(on, from: runtime)
                }
            }
            guard let old = oldValue else { return }
            old.close()
            // Its data may have changed: draw its widgets (and read its toggles) again.
            if old.app.reachesOS { widgets.refresh(apps: allApps, only: [old.app.id]) }
        }
    }
    /// Where the running gadget is drawn: kept across moving it between the sheet and
    /// full screen, so its native views (a playing video, a game's world) carry on.
    private(set) var stage: GadgetStage?
    /// Renders gadgets' widgets for the widget extension.
    let widgets = WidgetPublisher(storage: HostStorage.standard)
    /// The app being made or edited.
    var editor: Editor?
    private(set) var launching: String?
    var alert: String?
    var showSettings = false
    /// Making or changing a gadget, held until an AI is connected (`AgentSetupView`).
    var settingUp: SetupReason?
    enum SetupReason: Identifiable {
        case create, createFor(AtmosphereGroup), edit(MiniApp)
        var id: String {
            switch self {
            case .create: "create"
            case .createFor(let group): "group:\(group.id)"
            case .edit(let app): "edit:\(app.id)"
            }
        }
        var isNew: Bool { if case .edit = self { false } else { true } }
    }
    /// What to do once the setup sheet is gone.
    @ObservationIgnored var afterSetup: (() -> Void)?
    /// A gadget waiting for a yes to delete it.
    var deleting: MiniApp?
    /// The agent's provider and model (the key is in the Keychain).
    var agentSettings = AgentSettings.load() {
        didSet { agentSettings.save(); refreshAgentReadiness() }
    }
    /// Whether the agent has a model and key (re-read after key changes).
    private(set) var agentReady: (model: ModelPreset, key: String?)?

    init() {
        Automation.resetIfRequested(storage)
        account = GadgatAccount(storage: storage)
        // The sign-in UI test starts signed out (see --atproto-browser in Automation).
        let restored = ProcessInfo.processInfo.arguments.contains("--atproto-browser") ? false : account.restore()
        let automated = ProcessInfo.processInfo.arguments.dropFirst().contains { $0.hasPrefix("--") }
        showWelcome = !restored && !automated && !UserDefaults.standard.bool(forKey: "gadgat.welcomed")
        reload()
        refreshAgentReadiness()
        // Takedowns apply signed out too.
        Task { await account.loadBlocklist() }
        widgets.refresh(apps: allApps)
    }

    /// The background refresh: things shared to gadgets, the gadgets'
    /// background handlers that are due, every gadget's widgets again, then the next refresh.
    func refreshWidgetsInBackground() async {
        let start = ContinuousClock.now
        await deliverShared()
        let ran = await runBackgroundHandlers(budget: .seconds(20))
        widgets.refresh(apps: allApps)
        await widgets.finish()
        scheduleBackgroundRefresh()
        Automation.log("widgets: background refresh took \(ContinuousClock.now - start) (\(ran) background handlers); next \(widgets.nextRefresh.map { "\($0)" } ?? "not scheduled")")
    }

    /// Asks iOS for the next wake-up: when a widget timeline runs out or a
    /// gadget's background handler is due, whichever is first.
    func scheduleBackgroundRefresh() {
        widgets.scheduleRefresh(backgroundDue: BackgroundRunner.nextDue(allApps, lastRun: backgroundRuns))
    }

    /// When each gadget's background handler last ran (gadget id → date).
    var backgroundRuns: [String: Date] {
        get { (UserDefaults.standard.dictionary(forKey: "gadgat.backgroundRuns") as? [String: Date]) ?? [:] }
        set { UserDefaults.standard.set(newValue, forKey: "gadgat.backgroundRuns") }
    }

    /// Runs the background handlers that are due, longest-waiting first, until
    /// `budget` is used up (iOS gives a refresh about 30 s). Returns how many ran.
    @discardableResult
    func runBackgroundHandlers(budget: Duration, force: Set<String> = []) async -> Int {
        let start = ContinuousClock.now
        let due = BackgroundRunner.due(allApps, lastRun: backgroundRuns) + allApps.filter { force.contains($0.id) }
        guard !due.isEmpty else { return 0 }
        let compiler = GuestCompiler(mode: .production, cacheDirectory: storage.buildCache)
        defer { compiler.close() }
        var ran = 0
        var changed: Set<String> = []
        for app in due {
            let left = budget - (ContinuousClock.now - start)
            guard left > .seconds(2) else { break }
            let began = ContinuousClock.now
            // Counted as run even if it fails, so a broken handler doesn't eat every refresh.
            backgroundRuns[app.id] = Date()
            do {
                let said = try await BackgroundRunner.run(app, compiler: compiler, storage: storage, timeout: min(BackgroundRunner.timeLimit, left))
                Automation.log("background: \(app.id) → \(said) in \(ContinuousClock.now - began)")
                changed.insert(app.id)
            } catch {
                Automation.log("background: \(app.id) failed: \(error)")
            }
            ran += 1
        }
        if let open = running?.app, changed.contains(open.id) { Task { await self.open(open) } }
        return ran
    }

    /// Runs a gadget's Shortcuts action (manifest.json → actions) in the
    /// background with its own data, then draws its widgets again. A gadget
    /// that's open restarts, so it shows the change (and doesn't overwrite it).
    func runAction(appID: String, action: String, input: String?) async throws -> String {
        guard let app = allApps.first(where: { $0.id == appID }) else { throw GadgetActionFailure("That gadget isn't installed any more.") }
        guard let declared = app.manifest.actions.first(where: { $0.id == action }) else {
            throw GadgetActionFailure("\(app.manifest.name) doesn't have that action any more.")
        }
        let value: Any? = declared.input?.type == "number" ? input.flatMap { Double($0.trimmingCharacters(in: .whitespaces)) } : input
        if declared.input?.type == "number", input != nil, value == nil { throw GadgetActionFailure("\(declared.input!.title) has to be a number.") }
        let compiler = GuestCompiler(mode: .production, cacheDirectory: storage.buildCache)
        defer { compiler.close() }
        let start = ContinuousClock.now
        let result: String
        do {
            result = try await ActionRunner.run(app, action: action, input: value, compiler: compiler, storage: storage)
        } catch {
            Automation.log("action: \(appID) \(action) failed: \(error)")
            throw GadgetActionFailure("\(app.manifest.name) couldn't do that: \(String(describing: error).prefix(200))")
        }
        Automation.log("action: \(appID) \(action) → \(result) in \(ContinuousClock.now - start)")
        if running?.app.id == appID { Task { await open(app) } }
        if app.reachesOS { widgets.refresh(apps: allApps, only: [appID]) }
        return result
    }

    /// What was shared to gadgets from the share sheet (the extension's inbox).
    let shareShelf = ShareShelf(appGroup: WidgetPublisher.appGroup)
    private var deliveringShared = false

    /// Hands each item waiting in the share inbox to its gadget's share handler
    /// (at launch, coming to the front, and in the background refresh).
    func deliverShared() async {
        guard let shareShelf, !deliveringShared else { return }
        let waiting = shareShelf.waiting()
        guard !waiting.isEmpty else { return }
        deliveringShared = true
        defer { deliveringShared = false }
        let compiler = GuestCompiler(mode: .production, cacheDirectory: storage.buildCache)
        defer { compiler.close() }
        var changed: Set<String> = []
        for item in waiting {
            defer { shareShelf.remove(item) }
            guard let app = allApps.first(where: { $0.id == item.appID }) else {
                Automation.log("share: \(item.appID) isn't installed any more")
                continue
            }
            let start = ContinuousClock.now
            do {
                let said = try await ShareRunner.run(app, item: item, compiler: compiler, storage: storage)
                Automation.log("share: \(app.id) → \(said) in \(ContinuousClock.now - start)")
                changed.insert(app.id)
            } catch {
                Automation.log("share: \(app.id) failed: \(error)")
                alert = "\(app.manifest.name) couldn't take what you shared: \(String(describing: error).prefix(200))"
            }
        }
        if let open = running?.app, changed.contains(open.id) { Task { await self.open(open) } }
        let withWidgets = changed.filter { id in allApps.first { $0.id == id }?.reachesOS == true }
        if !withWidgets.isEmpty { widgets.refresh(apps: allApps, only: withWidgets) }
    }

    /// Every app in the library.
    var allApps: [MiniApp] { mine + installed + examples }

    func refreshAgentReadiness() {
        agentReady = agentSettings.ready()
    }

    /// Plays the scripted demo through the agent instead (automation).
    var demoAgent = false
    /// How long each of its replies takes.
    var demoPause = Duration.milliseconds(400)

    /// An agent for an editor, when one is set up.
    func makeAgent(for session: EditSession) -> Agent? {
        if demoAgent {
            return Agent(session: session, model: .demo, provider: DemoProvider(script: ScriptStep.tipSplitter, base: session.app.manifest, pause: demoPause))
        }
        guard let (model, key) = agentReady else { return nil }
        return Agent(session: session, model: model, provider: Agent.provider(for: model, key: key))
    }

    func reload() {
        let folder = Bundle.main.resourceURL!.appendingPathComponent("miniapps")
        let names = (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []
        examples = names.compactMap { try? MiniApp.load(from: folder.appendingPathComponent($0)) }
            .sorted {
                let (a, b) = (ExampleShots.rank($0.id), ExampleShots.rank($1.id))
                return a == b ? $0.manifest.name.localizedStandardCompare($1.manifest.name) == .orderedAscending : a < b
            }
        widgets.examples = Set(examples.map(\.id))
        let apps = storage.installedApps()
        let fromOthers = Set(apps.filter { GadgetMeta.load(storage, $0.id).installedFrom != nil }.map(\.id))
        mine = apps.filter { !fromOthers.contains($0.id) }
        installed = apps.filter { fromOthers.contains($0.id) }
        // Shortcuts' phrases name gadgets' actions.
        GadgetShortcuts.updateAppShortcutParameters()
        GadgetSpotlight.index(allApps)
        prewarmSoon()
    }

    @ObservationIgnored private var prewarming: Task<Void, Never>?

    /// Builds every app whose build isn't cached yet, in the background a moment after the
    /// library changes (launch, save, install, update), so first opens are instant. Waits
    /// while an app is open or opening and while the editor is up. Not under automation,
    /// whose measurements include first opens.
    func prewarmSoon() {
        guard !ProcessInfo.processInfo.arguments.dropFirst().contains(where: { $0.hasPrefix("--") }) else { return }
        prewarming?.cancel()
        let apps = mine + installed + examples
        prewarming = Task { [weak self] in
            guard (try? await Task.sleep(for: .seconds(3))) != nil, let self else { return }
            let result = await BuildPrewarm.run(apps, storage: storage,
                                                busy: { [weak self] in self.map { $0.launching != nil || $0.running != nil || $0.editor != nil } ?? false })
            if !result.built.isEmpty || !result.failed.isEmpty {
                Automation.log("prewarm: built \(result.built.count), \(result.cached) cached, \(result.failed.count) failed, in \(result.duration)")
            }
        }
    }

    /// Shows the app (its splash right away), builds it (from the cache when it hasn't
    /// changed) and runs it. `source` is the tile or card it grows out of.
    @discardableResult
    func open(_ app: MiniApp, from source: String? = nil, standalone: Bool = false) async -> RunningMiniApp? {
        guard launching == nil else { return nil }
        if account.isTakenDown(app) {
            alert = "\(app.manifest.name) was taken down by gadg.at, so it won't open. You can delete it."
            return nil
        }
        launching = app.id
        defer { launching = nil }
        launchFailure = nil
        // Another gadget opened some other way (a widget, Siri) ends standalone: it opens over
        // the library as usual.
        if !standalone, self.standalone, shown?.app.id != app.id { shown = nil }
        if shown?.app.id != app.id {
            var next = ShownGadget(app: app, source: source)
            next.covers = standalone || opensGadgetsFullScreen || opensInFullScreen(next)
            if standalone {
                showStandalone(next)
            } else {
                shown = next
            }
        }
        recents.opened(app.id)
        // A compiler per launch: a cached build never loads it, and closing it
        // frees its ~25 MB while the app runs.
        let compiler = GuestCompiler(mode: .production, cacheDirectory: storage.buildCache)
        defer { compiler.close() }
        do {
            let running = try await RunningMiniApp.launch(app, compiler: compiler, storage: storage, fullScreen: fullScreen)
            // Closed while it was building.
            guard shown?.app.id == app.id else {
                running.close()
                return nil
            }
            self.running = running
            return running
        } catch {
            if shown?.app.id == app.id {
                launchFailure = "\(error)"
            } else {
                alert = "\(app.manifest.name) didn't start.\n\n\(error)"
            }
            return nil
        }
    }

    /// The gadget alone, at once (no sliding up): its splash until it runs.
    private func showStandalone(_ next: ShownGadget) {
        var instant = Transaction()
        instant.disablesAnimations = true
        withTransaction(instant) {
            standalone = true
            standaloneBare = true
            shown = next
        }
    }

    /// A cold start from a gadget's Home Screen icon (`AppDelegate`), before anything's drawn:
    /// the first thing on screen after the launch screen is the gadget's splash, not the library.
    func launchedFromHomeScreen(_ url: URL) {
        guard let (id, fromHomeScreen) = Self.openLink(url), fromHomeScreen,
              let app = allApps.first(where: { $0.id == id }), !account.isTakenDown(app) else { return }
        Automation.log("home screen: launched for \(id)")
        showWelcome = false
        startStandalone(app)
    }

    /// Shows the gadget alone right now (so nothing else is drawn first), then runs it.
    private func startStandalone(_ app: MiniApp) {
        if !account.isTakenDown(app), launching == nil {
            var next = ShownGadget(app: app)
            next.covers = true
            showStandalone(next)
        }
        Task { await open(app, standalone: true) }
    }

    /// A widget's tap (at.gadg:/open/<id>), or a gadget's Home Screen icon
    /// (at.gadg://open/<id>?from=home, from gadg.at/homescreen: HomeScreen.swift).
    private static func openLink(_ url: URL) -> (id: String, fromHomeScreen: Bool)? {
        let path = url.scheme != "at.gadg" ? [] : (url.host.map { [$0] } ?? []) + url.pathComponents.filter { $0 != "/" }
        guard path.count == 2, path[0] == "open" else { return nil }
        let fromHomeScreen = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?
            .contains { $0.name == "from" && $0.value == "home" } == true
        return (path[1], fromHomeScreen)
    }

    func closeRunning() {
        // Standalone, it slides down off the library (as a cover would).
        withAnimation(standalone ? .snappy(duration: 0.35) : nil) {
            shown = nil
            running = nil
        }
    }

    /// The shown gadget's sheet is gone: its runtime ends, then whatever was waiting on that.
    func gadgetDismissed() {
        running = nil
        launchFailure = nil
        if let afterClose {
            self.afterClose = nil
            // Presenting in the same pass as the dismissal can be dropped.
            Task { @MainActor in afterClose() }
        }
    }

    /// Closes the shown gadget, then does `action` (which may present a sheet of its own).
    func closeThen(_ action: @escaping () -> Void) {
        guard shown != nil else { return action() }
        afterClose = action
        shown = nil
    }

    /// A new app, from the blank starting point.
    func create() {
        guard canBuild else { settingUp = .create; return }
        // A new app that was never saved, from a launch that ended mid-edit.
        if let draft = storage.unsavedDrafts().first {
            editor = Editor(app: draft.app, library: self, script: [])
            return
        }
        editor = Editor(app: .blank(), library: self, script: [])
    }

    /// The scripted demo: a tip calculator made in four turns, with no AI and no key.
    func createDemo() {
        editor = Editor(app: .blank(), library: self, script: ScriptStep.demo)
    }

    /// Whether there's something to build with: a model and its key (or the automation's script).
    private var canBuild: Bool { agentReady != nil || demoAgent }

    /// The setup sheet is done: it goes, then what the person was after happens (or the demo).
    func finishSetup(demo: Bool = false) {
        let reason = settingUp
        afterSetup = { [weak self] in
            guard let self else { return }
            if demo { return createDemo() }
            guard canBuild else { return }
            switch reason {
            case .create, nil: create()
            case .createFor(let group): create(for: group)
            case .edit(let app): edit(app)
            }
        }
        settingUp = nil
    }

    /// The demo's last button: out of it, into connecting an AI.
    func setUpAfterDemo() {
        editor?.close()
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(600))  // after the create screen has gone
            settingUp = .create
        }
    }

    /// A new app for an atmosphere group: the agent knows who it's for, and Save offers
    /// to publish it to the group.
    func create(for group: AtmosphereGroup) {
        guard canBuild else { settingUp = .createFor(group); return }
        editor = Editor(app: .blank(), library: self, script: [], group: group)
    }

    /// Edits one of the user's apps, or a copy of an example.
    /// `asking`: a message to start with, in the message box.
    func edit(_ app: MiniApp, asking: String? = nil) {
        guard canBuild else { settingUp = .edit(app); return }
        defer { editor?.starting = asking }
        if mine.contains(where: { $0.id == app.id }) {
            editor = Editor(app: app, library: self, script: [])
        } else {
            var copy = app
            let base = installed.contains { $0.id == app.id } ? "remix" : String(app.manifest.id.split(separator: ".").last ?? "app")
            copy.manifest.id = "local.\(base)-\(UUID().uuidString.prefix(6).lowercased())"
            // A remix of an installed gadget points at the version it came from (published
            // as the record's forkedFrom); of an example, at its id.
            copy.manifest.forkedFrom = GadgetMeta.load(storage, app.id).installedFrom?.uri ?? app.id
            editor = Editor(app: copy, library: self, script: [])
        }
    }

    /// Opens a gadg.at link: the install sheet, or "ask for access". Or a
    /// widget's tap, `at.gadg:/open/<app id>`: that gadget.
    func openLink(_ url: URL) {
        if let (id, fromHomeScreen) = Self.openLink(url) {
            guard let app = allApps.first(where: { $0.id == id }) else {
                if fromHomeScreen {
                    alert = "That gadget isn't in gadg.at any more, so its Home Screen icon has nothing to open. You can remove the icon (hold it, then Remove)."
                }
                return
            }
            if fromHomeScreen {
                openFromHomeScreen(app)
            } else if running?.app.id != id {
                Task { await open(app) }
            }
            return
        }
        // A multiplayer invite: https://gadg.at/join/<id>#<ticket> or at.gadg://join/<id>#<ticket>.
        let joinPath = (url.scheme == "at.gadg" ? [url.host ?? ""] : []) + url.pathComponents.filter { $0 != "/" }
        if joinPath.count == 2, joinPath[0] == "join", url.fragment != nil {
            let id = joinPath[1]
            guard let app = allApps.first(where: { $0.id == id }) else {
                alert = "That invite is for a gadget you don't have (\(id)). Install it first, then tap the invite again."
                return
            }
            let link = "https://gadg.at/join/\(id)#\(url.fragment ?? "")"
            if let running, running.app.id == id {
                running.runtime.deliverInvite(link)
            } else {
                Task { await open(app)?.runtime.deliverInvite(link) }
            }
            return
        }
        guard let link = GadgetLink(url: url) else { return }
        let show = { [weak self] in
            guard let self else { return }
            gadgetSheet = .link(link)
            // Anyone can install a public gadget; a shared one needs the account it was shared with.
            if !account.isSignedIn && !link.isPublic { showAccount = true }
        }
        // Its sheet is the library's: a standalone gadget makes way.
        if standalone { closeThen(show) } else { show() }
    }

    /// The app went to the background, standalone or not.
    func wentToBackground() {
        if standalone { standaloneUnconfirmed = true }
    }

    /// The app's in front again. Standalone, unless it was the gadget's icon that brought it
    /// back (its link comes in around now), the gadget gets its bar back: this may be
    /// gadg.at's own icon, and the library mustn't be out of reach.
    func cameToFront() {
        guard standaloneUnconfirmed else { return }
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(600))
            guard standaloneUnconfirmed else { return }
            standaloneUnconfirmed = false
            Automation.log("home screen: back in front some other way, the bar's back")
            withAnimation(.snappy(duration: 0.3)) { standaloneBare = false }
        }
    }

    /// One of the library's own sheets is up (not a gadget, and not the create screen).
    var hasSheetUp: Bool {
        showWelcome || showAccount || showSettings || settingUp != nil || publishing != nil || gadgetSheet != nil
            || addingToHomeScreen != nil || addingWidget != nil || exporting != nil
    }

    /// A gadget's own Home Screen icon: the gadget as the whole app (`standalone`), with
    /// nothing of gadg.at's around it. Already standalone, it stays as it is (a game carries
    /// on) and gives up the bar it got back; another gadget's icon swaps it for that one.
    /// Open over the library, it opens again standalone. What else was up gives way to it,
    /// except the create screen, which keeps its work (the icon does nothing then).
    func openFromHomeScreen(_ app: MiniApp) {
        Automation.log("home screen: open \(app.id)")
        standaloneUnconfirmed = false
        if standalone {
            if shown?.app.id == app.id {
                if !standaloneBare { withAnimation(.snappy(duration: 0.3)) { standaloneBare = true } }
            } else {
                Task { await open(app, standalone: true) }
            }
            return
        }
        guard editor == nil else { return }
        let inTheWay = hasSheetUp || shown != nil
        showWelcome = false
        showAccount = false
        showSettings = false
        settingUp = nil
        publishing = nil
        gadgetSheet = nil
        addingToHomeScreen = nil
        addingWidget = nil
        exporting = nil
        let go: () -> Void = { [weak self] in self?.startStandalone(app) }
        if shown != nil {
            closeThen(go)
        } else if inTheWay {
            // Presenting while a sheet is still going away is dropped.
            Task { @MainActor in
                try? await Task.sleep(for: .milliseconds(450))
                go()
            }
        } else {
            go()
        }
    }

    func installed(_ app: MiniApp) {
        reload()
        widgets.refresh(apps: allApps, only: [app.id])
        Task { await open(app) }
    }

    func delete(_ app: MiniApp) {
        account.forgetInstall(app)
        // Signed in, its data is also a space on the user's PDS: delete that too.
        if account.isSignedIn {
            let store = GadgetDataStore.at(storage.dataDirectory(for: app))
            let name = app.manifest.name
            Task { [account] in
                do { try await account.dataSync.deleteRemoteData(store) } catch {
                    alert = "Deleted \(name) from this \(Device.noun), but couldn't delete its data from your account: \(error.localizedDescription)"
                }
            }
        }
        do {
            try storage.uninstall(app)
            storage.removeChat(for: app.id)
        } catch {
            alert = "Couldn't delete \(app.manifest.name): \(error)"
        }
        reload()
        recents.forget(app.id)
        widgets.refresh(apps: allApps, only: [])
        GadgetSystem.shared.forgetItems(appID: app.id)
    }

    /// A gadget's item was opened from Spotlight: open the gadget, which gets
    /// the item through `useOpenedItem` (at launch, or now if it's open).
    func openSpotlightItem(_ identifier: String) {
        guard let (appID, _) = GadgetSystem.shared.open(identifier: identifier),
              let app = allApps.first(where: { $0.id == appID }) else { return }
        if running?.app.id == appID {
            GadgetSystem.shared.deliverOpened(appID: appID, to: GadgetDataStore.at(storage.dataDirectory(for: app)))
        } else {
            Task { await open(app) }
        }
    }
}

extension MiniApp {
    /// Whether it has widgets or toggles to redraw when its data changes.
    var reachesOS: Bool { !manifest.widgets.isEmpty || !manifest.toggles.isEmpty }
}
