import Foundation
import Observation
import SwiftUI
#if canImport(UIKit)
import UIKit
#elseif canImport(AppKit)
import AppKit
#endif

/// Runs a React app (an app bundle built by `scripts/build.mjs`) and keeps a
/// `NodeTree` in sync with what it renders. Mount it with `ReactView`.
@MainActor @Observable
public final class JSXRuntime {
    public let tree = NodeTree()
    /// Last uncaught JS error, shown as a red-box overlay by `ReactView`.
    public private(set) var error: String?

    @ObservationIgnored private var engine: JSEngine!
    @ObservationIgnored private(set) var worklets: WorkletRuntime!
    @ObservationIgnored private var appEvents: AppEvents?
    @ObservationIgnored private var waiting: [Int: CheckedContinuation<Void, Never>] = [:]
    @ObservationIgnored private var nextWait = 1
    /// The SwiftUI environment JS sees through useEnvironment() (sent again after reloads).
    @ObservationIgnored private var environment: [String: String] = [:]
    @ObservationIgnored private var bundleURL: URL?
    @ObservationIgnored private var watcher: Timer?
    @ObservationIgnored private var lastModified: Date?
    @ObservationIgnored private var loadStarted: ContinuousClock.Instant?
    /// Whether an app was loaded (there's JS to tell things to).
    @ObservationIgnored private var hasLoaded = false

    /// The guest policy this runtime enforces; nil for the host's own app.
    public let guest: GuestPolicy?
    /// Its image cache: a guest's own (emptied on close), or the shared one.
    @ObservationIgnored let images: ImageLoader
    /// After `close()`: the app is gone and this runtime can't be reused.
    public private(set) var isClosed = false
    /// Whether every node's frame is recorded for `viewTree()` (a little
    /// layout work per node; for previews the agent inspects, and tests).
    @ObservationIgnored public let recordsFrames: Bool
    /// Rewrites uncaught errors before they're shown and stored in `error`:
    /// the host maps bundle positions back to the app's source files
    /// (`GuestBuild.sourceMap.symbolicate`).
    @ObservationIgnored public var symbolicate: ((String) -> String)?
    /// The app's recent console output (the last 200 lines), oldest first.
    @ObservationIgnored public private(set) var logs: [LogLine] = []

    public struct LogLine: Sendable, Hashable {
        /// "log", "info", "debug", "warn" or "error".
        public let level: String
        public let message: String
    }

    private func appendLog(_ level: String, _ message: String) {
        logs.append(LogLine(level: level, message: message))
        if logs.count > 200 { logs.removeFirst(logs.count - 200) }
    }

    /// When React last committed (nil: not yet since loading).
    @ObservationIgnored public private(set) var lastCommit: ContinuousClock.Instant?

    /// Whether the host shows the app full screen now, without a frame of its own around it
    /// (gadg.at's sheet and bar). The app sees it in `useFullScreen()`; the host sets it
    /// (`setFullScreen(_:)`), whether the app asked or the person did.
    public private(set) var isFullScreen = false
    /// What the host does when the app asks to go full screen or back (`useFullScreen()`'s
    /// setter): it may refuse, and calls `setFullScreen(_:)` when it goes. Nil: the app
    /// can't change it (a standalone app is already the whole screen).
    @ObservationIgnored public var onFullScreenRequest: ((Bool) -> Void)?

    /// Tells the app whether it's full screen (`useFullScreen()` re-renders).
    public func setFullScreen(_ on: Bool) {
        guard on != isFullScreen else { return }
        isFullScreen = on
        // Before loading, `load` sends it.
        guard !isClosed, hasLoaded else { return }
        engine.call("__swiftjsx_fullScreen", [on])
    }
    #if canImport(UIKit)
    /// The view `ReactView` is drawn in (for `screenshot()`).
    @ObservationIgnored weak var hostView: UIView?
    #elseif canImport(AppKit)
    @ObservationIgnored weak var hostView: NSView?
    #endif

    /// - Parameter native: enable the `native` backend (direct Objective-C / C
    ///   access from JS via NativeScript). `nil` (the default) leaves it off.
    public convenience init(threading: JSThreading = .background, native: NativeOptions? = nil) {
        self.init(threading: threading, native: native, guest: nil)
    }

    /// A runtime for a guest app: it runs in its own JS context, VM and
    /// thread, may only do what `policy` allows, keeps its storage in the
    /// policy's folder, and never gets the `native` backend. Call `close()`
    /// when the user closes the app.
    public convenience init(guest policy: GuestPolicy, threading: JSThreading = .background, recordsFrames: Bool = false) {
        precondition(GuestPolicy.isValidAppID(policy.appID), "invalid guest app id \(policy.appID)")
        self.init(threading: threading, native: nil, guest: policy, recordsFrames: recordsFrames)
    }

    private init(threading: JSThreading, native: NativeOptions?, guest: GuestPolicy?, recordsFrames: Bool = false) {
        self.guest = guest
        images = guest != nil ? .guest() : .shared
        self.recordsFrames = recordsFrames
        asyncStorage = guest.map { KeyValueFiles.at($0.storageDirectory.appendingPathComponent("AsyncStorage")) } ?? .shared
        engine = JSEngine(threading: threading, native: native, guest: guest, callbacks: EngineCallbacks(
            commit: { [weak self] ops, animation, completion in
                guard let self, !isClosed else { return }
                lastCommit = .now
                if let animation = parseAnimation(animation) {
                    SwiftJSXDiagnostics.animatedCommits += 1
                    if completion > 0 {
                        withAnimation(animation, completionCriteria: .logicallyComplete) { tree.apply(ops) } completion: { [weak self] in
                            self?.engine.resolve(callback: completion, value: NSNull())
                        }
                    } else {
                        withAnimation(animation) { tree.apply(ops) }
                    }
                } else {
                    tree.apply(ops)
                    if completion > 0 { engine.resolve(callback: completion, value: NSNull()) }
                }
                if let started = loadStarted {
                    loadStarted = nil
                    print(String(format: "[swiftjsx] first render %.0f ms after load (%@ runtime)",
                                 started.duration(to: .now) / .milliseconds(1), isProduction ? "production" : "development"))
                }
            },
            command: { [weak self] id, name, args, callback in self?.handleCommand(id, name, args, callback) },
            fatal: { [weak self] message in self?.report(message) },
            log: { [weak self] level, message in self?.appendLog(level, message) }
        ))
        worklets = WorkletRuntime(
            tree: tree,
            callJS: { [weak self] id, args in self?.engine.call("__swiftjsx_callJS", [id, args]) },
            syncToJS: { [weak self] values in self?.engine.call("__swiftjsx_sharedValues", [values]) },
            report: { [weak self] message in self?.report(message) }
        )
        tree.worklets = worklets
        worklets.command = { [weak self] name, args in
            guard let self, AudioCommands.all[name] == .some(nil) else { return }
            self.handleAudioCommand(name, args) { _ in }
        }
        // Not named `engine`: Swift 6.3 binds the callbacks' `engine` (above) to it.
        let jsEngine = engine!
        appEvents = AppEvents(
            send: { type in jsEngine.call("__swiftjsx_windowEvent", [type]) },
            afterJS: { done in jsEngine.perform { _ in done() } }
        )
        // Early, so a notification tap that launched the app isn't missed.
        NotificationHub.shared.install()
    }

    /// Load an app bundle from disk. With `hotReload`, the file is watched and
    /// changes are applied with React Refresh (pair with `npm run dev`).
    public convenience init(bundleURL: URL, hotReload: Bool = false, threading: JSThreading = .background,
                            native: NativeOptions? = nil) {
        self.init(threading: threading, native: native)
        load(bundleAt: bundleURL, hotReload: hotReload)
    }

    /// Loads an app bundle from disk; with `hotReload`, changes to the file are
    /// applied with React Refresh.
    public func load(bundleAt url: URL, hotReload: Bool = false) {
        bundleURL = url
        reload()
        if hotReload, watcher == nil { watch() }
    }

    isolated deinit {
        close()
    }

    /// Ends the app: its JS stops (context, timers, thread), network requests
    /// and sockets are cancelled, speech and location stop, its notification
    /// routing, keep-awake and portal windows go, and the view tree empties.
    /// Idempotent. If its JS may be stuck in a loop, use `forceQuit()`.
    public func close() {
        guard !isClosed else { return }
        isClosed = true
        watcher?.invalidate()
        watcher = nil
        devServer?.stop()
        devServer = nil
        engine.stop()
        if guest != nil { images.close() }
        appEvents = nil
        worklets.close()
        gamepadHub?.close()
        speaker?.close()
        speaker = nil
        device.close()
        cameras.close()
        motion?.close()
        motion = nil
        haptics?.close()
        haptics = nil
        audio?.close()
        audio = nil
        multiplayer?.close()
        multiplayer = nil
        models?.close()
        models = nil
        files.close()
        locator?.close()
        locator = nil
        KeepAwake.release(self)
        NotificationHub.shared.detach(self)
        #if os(iOS)
        portals?.close()
        portals = nil
        #endif
        for continuation in waiting.values { continuation.resume() }
        waiting = [:]
        tree.reset()
    }

    /// Stops the app even if its JS is stuck in a loop (it's interrupted
    /// within about 0.1 s), then closes it. The host stays responsive either
    /// way, since guests run on their own threads.
    public func forceQuit() {
        engine.terminate()
        close()
    }

    @ObservationIgnored private var devServer: DevServerClient?

    /// Where React DevTools runs (`npx react-devtools`, port 8097): development
    /// bundles connect after loading. Set by the dev server client (the Mac
    /// serving the app) and for the simulator's on-disk bundle (loopback).
    public var devToolsHost: String? {
        didSet {
            if let devToolsHost, devToolsHost != oldValue, !isProduction, !tree.root.children.isEmpty {
                engine.call("__swiftjsx_connectDevTools", [devToolsHost])
            }
        }
    }

    func startDevServerClient(_ servers: [URL], fallback: URL?) {
        devServer = DevServerClient(runtime: self, servers: servers, fallback: fallback)
    }

    /// A failed dev build: show its errors (the red box) until the next good one.
    func showBuildError(_ message: String) {
        print("[swiftjsx] build failed:\n\(message)")
        error = message
    }

    /// Mount an app bundle from scratch (fresh JS context, empty tree).
    ///
    /// Production bundles (`build/app.production.js`) run on React's production
    /// build; others on the development build, which Fast Refresh needs.
    public func load(app: String, sourceURL: URL? = nil) {
        guard !isClosed else { return }
        tree.reset()
        lastCommit = nil
        error = nil
        isProduction = app.hasPrefix(Self.productionBanner)
        loadStarted = .now
        hasLoaded = true
        let name = isProduction ? "runtime.production" : "runtime"
        guard let runtime = Self.runtimeScript(name) else {
            return report("SwiftJSX: \(name).js is missing from the package resources. Run `npm run build`.")
        }
        engine.start(runtime: runtime, app: app, appURL: sourceURL,
                     beforeApp: isFullScreen ? [("__swiftjsx_fullScreen", [true])] : [])
        if !environment.isEmpty { engine.call("__swiftjsx_environment", [environment]) }
        if let devToolsHost, !isProduction { engine.call("__swiftjsx_connectDevTools", [devToolsHost]) }
        NotificationHub.shared.attach(self)
    }

    /// An event for JS listeners (`__swiftjsx_emit`): notifications, speech.
    func emit(_ name: String, _ payload: Any) {
        engine.call("__swiftjsx_emit", [name, payload])
    }

    func resolveCommand(_ callback: Int, _ value: Any) {
        engine.resolve(callback: callback, value: value)
    }

    @ObservationIgnored private var speaker: Speaker?
    @ObservationIgnored private var locator: Locator?
    @ObservationIgnored private lazy var device = DeviceServices()
    @ObservationIgnored private var motion: MotionDriver?
    @ObservationIgnored private var haptics: HapticPlayer?
    @ObservationIgnored private var audio: AudioDriver?
    @ObservationIgnored private var models: LanguageModels?
    @ObservationIgnored private lazy var files = FileServices()
    /// `<DrawingCanvas>`s showing, for their refs.
    @ObservationIgnored lazy var drawings = DrawingRegistry()
    /// `<CameraView>`s that are showing, for `capturePhoto` on their refs.
    @ObservationIgnored lazy var cameras = CameraRegistry()
    /// `<Scene3D>`s that are showing, for entity refs (`applyImpulse`, `getTransform`).
    @ObservationIgnored var scenes = NSHashTable<SceneModelBox>.weakObjects()
    /// `<Scene2D>`s that are showing, for sprite refs (`push`, `setVelocity`, `getState`).
    @ObservationIgnored var scenes2D = NSHashTable<Scene2DBox>.weakObjects()
    /// Stills of scenes for offscreen drawing (`prepareStillScenes`), by node id.
    @ObservationIgnored var stillScenes: [Int: String] = [:]
    /// While recording (`recordCanvases`): what each `<Canvas>` drew, by node id.
    @ObservationIgnored var recordedCanvases: [Int: (size: CGSize, commands: [Any])]?
    /// AsyncStorage: the guest's own folder, or the app's.
    @ObservationIgnored private let asyncStorage: KeyValueFiles
    #if os(iOS)
    /// Windows showing this runtime's `<Portal>`s (made on the first one).
    @ObservationIgnored var portals: PortalWindows?
    #endif

    private func speakerMade() -> Speaker {
        if let speaker { return speaker }
        let made = Speaker(runtime: self)
        speaker = made
        return made
    }

    /// Game input (`useGamepad`, `<VirtualPad>`, keyboards and controllers).
    @ObservationIgnored private var gamepadHub: GamepadHub?
    var gamepad: GamepadHub {
        if let gamepadHub { return gamepadHub }
        let hub = GamepadHub()
        hub.push = { [weak self] id, value, final in self?.worklets.stream(id, value: value, final: final) }
        hub.pressed = { [weak self] button in self?.emit("gamepad:press", button) }
        gamepadHub = hub
        return hub
    }

    @ObservationIgnored var multiplayer: MultiplayerDriver?
    /// A room invite the gadget was opened with, until `useRoom` takes it.
    @ObservationIgnored var pendingInvite: String?

    var multiplayerDriver: MultiplayerDriver {
        if let multiplayer { return multiplayer }
        let made = MultiplayerDriver(appID: guest?.appID ?? "app")
        made.emit = { [weak self] name, payload in self?.emit(name, payload) }
        multiplayer = made
        return made
    }

    var audioDriver: AudioDriver {
        if let audio { return audio }
        let made = AudioDriver()
        made.refusal = { [weak self] url in self?.loadRefusal(url) }
        made.push = { [weak self] id, value in self?.worklets.stream(id, value: value, final: false) }
        made.emit = { [weak self] name, payload in self?.emit(name, payload) }
        audio = made
        return made
    }

    private func locatorMade() -> Locator {
        if let locator { return locator }
        let made = Locator(runtime: self)
        locator = made
        return made
    }

    /// Refuses a command from a guest: its promise rejects with `message`.
    /// Why this runtime may not load `url` for an image or a video (nil: it
    /// may). Guests load only from their manifest's network hosts.
    func loadRefusal(_ url: URL) -> String? {
        guard let guest, !guest.network.allows(url) else { return nil }
        return GuestDenial.network(url, appID: guest.appID)
    }

    private func deny(_ callback: Int, _ message: String) {
        print("[swiftjsx] \(guest?.appID ?? "app"): \(message)")
        engine.resolve(callback: callback, value: ["__swiftjsxDenied": message])
    }

    /// Whether the guest may use `capability` (always, for the host's own app).
    private func granted(_ capability: GuestCapability) -> Bool {
        guest.map { $0.capabilities.contains(capability) } ?? true
    }

    func setEnvironment(_ values: [String: String]) {
        guard values != environment else { return }
        environment = values
        engine.call("__swiftjsx_environment", [values])
    }

    /// Whether the loaded bundle is a production build.
    public private(set) var isProduction = false

    /// Full reload from disk: state is lost. (Saving a file hot-updates instead.)
    public func reload() {
        guard let url = bundleURL else { return }
        lastModified = modificationDate(url)
        do {
            load(app: try String(contentsOf: url, encoding: .utf8), sourceURL: url)
        } catch {
            report("Couldn't read \(url.path): \(error.localizedDescription)\nRun `npm run build` first.")
        }
    }

    /// Deliver a native event (button press, text change…) to the React
    /// handler prop named `event` on node `id`.
    public func dispatch(_ id: Int, _ event: String, _ payload: Any? = nil, seq: Int? = nil) {
        engine.dispatch(id, event, payload, seq: seq)
    }

    /// Delivers an event and waits until the handler (and the promise it
    /// returns, if any) is done. For `onRefresh`.
    func dispatchAndWait(_ id: Int, _ event: String, _ payload: Any? = nil) async {
        await withCheckedContinuation { continuation in
            let callback = nextWait
            nextWait += 1
            waiting[callback] = continuation
            engine.dispatch(id, event, payload, seq: nil, callback: callback)
        }
    }

    /// Delivers a gesture event: a worklet handler runs right here on the main
    /// thread; a regular one is dispatched to React on the JS thread.
    func fire(_ node: Node, _ event: String, _ payload: Any? = nil) {
        if WorkletRuntime.isWorklet(node.props[event]) {
            worklets.run(node, event, payload)
        } else {
            dispatch(node.id, event, payload)
        }
    }

    // MARK: Refs

    private func handleCommand(_ id: Int, _ name: String, _ args: [String: Any], _ callback: Int) {
        guard !isClosed, let node = tree.node(id) else { return }
        if let guest, let refusal = refusal(name, args, guest) {
            return deny(callback, refusal)
        }
        switch name {
        case "worklet":
            worklets.handle(args)
        case "eventDone":
            if let callback = (args["callback"] as? NSNumber)?.intValue { waiting.removeValue(forKey: callback)?.resume() }
        case "loadFont":
            guard let url = (args["url"] as? String).flatMap(URL.init(string:)) else {
                return engine.resolve(callback: callback, value: ["error": "Invalid URL"])
            }
            Task { [engine] in
                let result: [String: Any]
                do { result = try await FontLoader.load(url) } catch { result = ["error": error.localizedDescription] }
                let sendable = UncheckedSendable(result)
                await MainActor.run { engine?.resolve(callback: callback, value: sendable.value) }
            }
        case "asyncStorage":
            asyncStorage.perform(args["op"] as? String ?? "", args) { [weak engine] value in
                let sendable = UncheckedSendable(value)
                DispatchQueue.main.async { engine?.resolve(callback: callback, value: sendable.value) }
            }
        case "share":
            let url = (args["url"] as? String).flatMap(URL.init(string:))
            shareItems(text: args["text"] as? String, url: url) { [engine] shared in
                engine?.resolve(callback: callback, value: shared)
            }
        case "prefetchImage":
            guard let url = (args["url"] as? String).flatMap(URL.init(string:)) else {
                return engine.resolve(callback: callback, value: false)
            }
            Task { [engine, images] in
                let loaded = (try? await images.load(url)) != nil
                engine?.resolve(callback: callback, value: loaded)
            }
        case "notificationsStatus" where !granted(.notifications):
            engine.resolve(callback: callback, value: "denied")
        case "notificationsRequest", "notificationsStatus", "notificationsSchedule", "notificationsCancel", "notificationsPending", "notificationsCategories", "badge":
            handleNotificationCommand(name, args, namespace: guest?.appID, network: guest?.network) { [engine] value in
                engine?.resolve(callback: callback, value: value)
            }
        case "keepAwake":
            KeepAwake.set(self, args["on"] as? Bool ?? false)
            engine.resolve(callback: callback, value: NSNull())
        case "setFullScreen":
            // The host decides (and may say no); the answer is where it ended up.
            onFullScreenRequest?(args["on"] as? Bool ?? false)
            engine.resolve(callback: callback, value: isFullScreen)
        case "speak":
            speakerMade().speak(args, callback: callback)
        case "speechStop", "speechPause", "speechResume":
            speaker?.control(name)
            engine.resolve(callback: callback, value: NSNull())
        case "speechVoices":
            // Listing voices can take seconds the first time: not on main.
            Task.detached { [engine] in
                let voices = UncheckedSendable(Speaker.voices())
                await MainActor.run { engine?.resolve(callback: callback, value: voices.value) }
            }
        case "locationGet":
            guard granted(.location) else {
                return engine.resolve(callback: callback, value: ["error": ["code": 1, "message": GuestDenial.capability(.location, appID: guest?.appID ?? "", feature: "Location")]])
            }
            locatorMade().get(args, callback: callback)
        case "locationWatch":
            if granted(.location) {
                locatorMade().watch(args)
            } else {
                emit("locationError", ["code": 1, "message": GuestDenial.capability(.location, appID: guest?.appID ?? "", feature: "Location")])
            }
            engine.resolve(callback: callback, value: NSNull())
        case "locationClear":
            locator?.clear(args)
            engine.resolve(callback: callback, value: NSNull())
        case "announce":
            // VoiceOver reads it out (a toast, a finished upload).
            AccessibilityNotification.Announcement(args["text"] as? String ?? "").post()
            engine.resolve(callback: callback, value: NSNull())
        case "push2D", "setVelocity2D", "getState2D":
            let scene = scenes2D.allObjects.compactMap(\.model).first { $0.sprite(for: node.id) != nil }
            switch name {
            case "push2D": engine.resolve(callback: callback, value: scene?.push(node.id, Scene2DModel.vector(args["velocity"]) ?? .zero) ?? false)
            case "setVelocity2D": engine.resolve(callback: callback, value: scene?.setVelocity(node.id, Scene2DModel.vector(args["velocity"]) ?? .zero) ?? false)
            default: engine.resolve(callback: callback, value: scene?.state(of: node.id) ?? NSNull())
            }
        case "applyImpulse", "getTransform", "setVelocity3D":
            let scene = scenes.allObjects.compactMap(\.model).first { $0.entity(for: node.id) != nil }
            if name == "setVelocity3D" {
                engine.resolve(callback: callback, value: scene?.setVelocity(node.id, vector(args["velocity"]) ?? .zero) ?? false)
            } else if name == "applyImpulse" {
                let pushed = scene?.applyImpulse(node.id, vector(args["impulse"]) ?? .zero, torque: vector(args["torque"])) ?? false
                engine.resolve(callback: callback, value: pushed)
            } else {
                // Not showing (yet): where the props put it.
                let p = vector(node.prop("position")) ?? .zero, r = vector(node.prop("rotation")) ?? .zero
                let declared: [String: Any] = ["position": [p.x, p.y, p.z].map(Double.init), "rotation": [r.x, r.y, r.z].map(Double.init)]
                engine.resolve(callback: callback, value: scene?.transform(of: node.id) ?? declared)
            }
        case "capturePhoto":
            cameras.capture(node.id, maxSize: CGFloat((args["maxSize"] as? NSNumber)?.doubleValue ?? 1600)) { [engine] result in
                switch result {
                case .success(let value): engine?.resolve(callback: callback, value: value)
                case .failure(let error): engine?.resolve(callback: callback, value: ["__swiftjsxDenied": error.message])
                }
            }
        case _ where DeviceCommands.all.keys.contains(name):
            device.handle(name, args) { [engine] result in
                switch result {
                case .success(let value): engine?.resolve(callback: callback, value: value)
                case .failure(let error): engine?.resolve(callback: callback, value: ["__swiftjsxDenied": error.message])
                }
            }
        case "haptic":
            playHaptic(args["kind"] as? String)
            engine.resolve(callback: callback, value: NSNull())
        case "playHaptics":
            switch HapticPlayer.events(args["pattern"]) {
            case .failure(let error):
                engine.resolve(callback: callback, value: ["__swiftjsxDenied": error.message])
            case .success(let events):
                if haptics == nil { haptics = HapticPlayer() }
                do {
                    try haptics?.play(events)
                    engine.resolve(callback: callback, value: NSNull())
                } catch {
                    engine.resolve(callback: callback, value: ["__swiftjsxDenied": "Couldn't play the haptic pattern: \(error.localizedDescription)"])
                }
            }
        case _ where VisionServices.commands.contains(name):
            Task { [weak self, engine] in
                do {
                    let value = try await VisionServices.run(name, args) { self?.loadRefusal($0) }
                    engine?.resolve(callback: callback, value: value)
                } catch {
                    engine?.resolve(callback: callback, value: ["__swiftjsxDenied": (error as? VisionServices.VisionError)?.message ?? error.localizedDescription])
                }
            }
        case "filterImage":
            Task { [weak self, engine] in
                do {
                    let value = try await ImageFilters.apply(args) { self?.loadRefusal($0) }
                    engine?.resolve(callback: callback, value: value)
                } catch {
                    engine?.resolve(callback: callback, value: ["__swiftjsxDenied": (error as? ImageFilters.FilterError)?.message ?? error.localizedDescription])
                }
            }
        case "pickFile", "exportFile":
            let finish: (Result<Any, FileServices.FileError>) -> Void = { [engine] result in
                switch result {
                case .success(let value): engine?.resolve(callback: callback, value: value)
                case .failure(let error): engine?.resolve(callback: callback, value: ["__swiftjsxDenied": error.message])
                }
            }
            if name == "pickFile" { files.pick(args, done: finish) } else { files.export(args, done: finish) }
        case "drawingExport", "drawingClear", "drawingUndo", "drawingRedo", "drawingData":
            switch drawings.handle(node.id, name, args) {
            case .success(let value): engine.resolve(callback: callback, value: value)
            case .failure(let error): engine.resolve(callback: callback, value: ["__swiftjsxDenied": error.message])
            }
        case "aiAvailability":
            engine.resolve(callback: callback, value: LanguageModels.availability())
        case "aiGenerate":
            if models == nil {
                let made = LanguageModels()
                made.emit = { [weak self] name, payload in self?.emit(name, payload) }
                models = made
            }
            models?.generate(args) { [engine] result in
                switch result {
                case .success(let value): engine?.resolve(callback: callback, value: value)
                case .failure(let error): engine?.resolve(callback: callback, value: ["__swiftjsxDenied": error.message])
                }
            }
        case "aiCancel":
            models?.cancel((args["request"] as? NSNumber)?.intValue ?? 0)
            engine.resolve(callback: callback, value: NSNull())
        case "aiCloseSession":
            models?.closeSession((args["session"] as? NSNumber)?.intValue ?? 0)
            engine.resolve(callback: callback, value: NSNull())
        case _ where AudioCommands.all.keys.contains(name):
            handleAudioCommand(name, args) { [engine] value in engine?.resolve(callback: callback, value: value) }
        case _ where Self.multiplayerCommands.contains(name):
            handleMultiplayerCommand(name, args) { [engine] value in engine?.resolve(callback: callback, value: value) }
        case "motionStart":
            guard let id = (args["id"] as? NSNumber)?.intValue else { return engine.resolve(callback: callback, value: false) }
            if motion == nil {
                let driver = MotionDriver()
                driver.push = { [weak self] id, value in self?.worklets.stream(id, value: value, final: false) }
                motion = driver
            }
            motion?.start(id, interval: (args["interval"] as? NSNumber)?.doubleValue ?? 1.0 / 60)
            engine.resolve(callback: callback, value: motion?.isAvailable ?? false)
        case "gamepadStart":
            if let id = (args["id"] as? NSNumber)?.intValue { gamepad.start(id) }
            engine.resolve(callback: callback, value: NSNull())
        case "gamepadStop":
            if let id = (args["id"] as? NSNumber)?.intValue { gamepadHub?.stop(id) }
            engine.resolve(callback: callback, value: NSNull())
        case "motionStop":
            if let id = (args["id"] as? NSNumber)?.intValue { motion?.stop(id) }
            engine.resolve(callback: callback, value: NSNull())
        case "clipboardWrite":
            writeClipboard(args["text"] as? String ?? "")
            engine.resolve(callback: callback, value: NSNull())
        case "clipboardRead":
            engine.resolve(callback: callback, value: readClipboard())
        case "openURL":
            guard let url = (args["url"] as? String).flatMap(URL.init(string:)) else {
                return engine.resolve(callback: callback, value: false)
            }
            openExternal(url, inApp: args["inApp"] as? Bool ?? false) { [engine] opened in
                engine?.resolve(callback: callback, value: opened)
            }
        case "canOpenURL":
            let url = (args["url"] as? String).flatMap(URL.init(string:))
            let allowed = url.map { guest?.openURL.allows($0) ?? true } ?? false
            engine.resolve(callback: callback, value: allowed && url.map(canOpenExternal) == true)
        case "setSelection":
            let start = (args["start"] as? NSNumber)?.intValue ?? 0
            node.selectionRequest = SelectionRequest(seq: node.selectionRequest.seq + 1, start: start,
                                                     end: (args["end"] as? NSNumber)?.intValue ?? start)
        case "focus", "blur":
            node.focusRequest = FocusRequest(seq: node.focusRequest.seq + 1, focused: name == "focus")
        case "scrollTo":
            var target: AnyHashable =
                (args["offset"] as? [String: Any]).map {
                    AnyHashable(ScrollOffset(x: ($0["x"] as? NSNumber).map { CGFloat($0.doubleValue) },
                                             y: ($0["y"] as? NSNumber).map { CGFloat($0.doubleValue) }))
                }
                ?? (args["node"] as? NSNumber).map { AnyHashable($0.intValue) }
                ?? (args["index"] as? NSNumber).map { AnyHashable($0.intValue) }
                ?? AnyHashable(args["edge"] as? String == "end" ? ScrollEdge.end : ScrollEdge.top)
            if node.type != "VirtualList", let id = scrollTarget(in: node, args) { target = AnyHashable(id) }
            node.scrollRequest = ScrollRequest(
                seq: (node.scrollRequest?.seq ?? 0) + 1,
                target: target,
                anchor: unitPoint(args["anchor"] as? String),
                animated: args["animated"] as? Bool ?? true
            )
        case "measure":
            node.measure { [engine] f in
                engine?.resolve(callback: callback, value: ["x": f.minX, "y": f.minY, "width": f.width, "height": f.height])
            }
        default:
            print("[swiftjsx] unknown command \(name)")
        }
    }

    /// Why a guest may not run command `name` (nil: it may). Checked before
    /// anything happens; the message is what the guest's JS sees.
    private func refusal(_ name: String, _ args: [String: Any], _ guest: GuestPolicy) -> String? {
        let url = (args["url"] as? String).flatMap(URL.init(string:))
        switch name {
        case "notificationsRequest", "notificationsSchedule", "notificationsCancel", "notificationsPending", "notificationsCategories":
            return granted(.notifications) ? nil
                : GuestDenial.capability(.notifications, appID: guest.appID, feature: "Notifications")
        case "badge":
            return GuestDenial.unavailable("The app icon badge")
        case "capturePhoto":
            return granted(.camera) ? nil : GuestDenial.capability(.camera, appID: guest.appID, feature: "The camera")
        case _ where DeviceCommands.all.keys.contains(name):
            if let needed = DeviceCommands.all[name] ?? nil, !granted(needed) {
                return GuestDenial.capability(needed, appID: guest.appID, feature: DeviceCommands.feature(name))
            }
            if name == "savePhoto", let image = (args["uri"] as? String).flatMap(URL.init(string:)), !guest.network.allows(image) {
                return GuestDenial.network(image, appID: guest.appID)
            }
            return nil
        case _ where AudioCommands.all.keys.contains(name):
            guard let needed = AudioCommands.all[name] ?? nil, !granted(needed) else { return nil }
            return GuestDenial.capability(needed, appID: guest.appID, feature: needed == .speech ? "Speech recognition" : "The microphone")
        case "roomJoin":
            return granted(.multiplayer) ? nil : GuestDenial.capability(.multiplayer, appID: guest.appID, feature: "Multiplayer rooms")
        case "clipboardRead":
            return granted(.clipboard) ? nil
                : GuestDenial.capability(.clipboard, appID: guest.appID, feature: "Reading the clipboard")
        case "openURL":
            guard let url else { return nil }
            return guest.openURL.allows(url) ? nil : GuestDenial.openURL(url, policy: guest.openURL)
        case "loadFont", "prefetchImage":
            guard let url else { return nil }
            return guest.network.allows(url) ? nil : GuestDenial.network(url, appID: guest.appID)
        default:
            return nil
        }
    }

    /// The id to scroll to in a ScrollView, List or Form (VirtualList rows are
    /// found by index instead). An index is the n-th child; in a List or Form,
    /// a ref to a view inside a row scrolls to that row, since lists only
    /// know their rows' ids.
    private func scrollTarget(in container: Node, _ args: [String: Any]) -> Int? {
        if let index = (args["index"] as? NSNumber)?.intValue {
            let children = container.children.filter { !$0.isAttachment }
            return children.indices.contains(index) ? children[index].id : nil
        }
        guard container.type == "List" || container.type == "Form" else { return nil }
        if let edge = args["edge"] as? String {
            let children = container.children.filter { !$0.isAttachment }
            return (edge == "end" ? children.last : children.first)?.id
        }
        guard var row = (args["node"] as? NSNumber).flatMap({ tree.node($0.intValue) }) else { return nil }
        while let parent = row.parent, parent !== container, parent.type != "Section" {
            row = parent
        }
        return row.id
    }

    private func report(_ message: String) {
        let message = symbolicate?(message) ?? message
        print("[js:uncaught] \(message)")
        error = message
    }

    // MARK: Hot reload

    private func watch() {
        watcher = Timer.scheduledTimer(withTimeInterval: 0.25, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.checkForUpdate() }
        }
    }

    private func checkForUpdate() {
        guard let url = bundleURL, let date = modificationDate(url), date != lastModified else { return }
        lastModified = date
        guard let app = try? String(contentsOf: url, encoding: .utf8), !app.isEmpty else { return }
        print("[swiftjsx] hot update")
        hotUpdate(app: app, sourceURL: url)
    }

    /// The engine, for tests that check it's released (hold it weakly).
    var engineForTests: AnyObject { engine }
    /// The session its `fetch` uses (tests).
    var fetchSessionForTests: URLSession { engine.fetchSessionForTests }
    /// Whether the JS thread has exited (tests).
    var jsThreadFinished: Bool { engine.threadFinished }

    /// Evaluates a script in the app's context and returns its string value (tests only).
    func evaluateForTests(_ script: String) -> String? {
        engine.evaluateForTests(script)
    }

    /// Re-runs an updated app bundle in the live context: React Refresh swaps
    /// the changed components in place and keeps their state. (Production
    /// bundles reload from scratch instead.)
    public func hotUpdate(app: String, sourceURL: URL? = nil) {
        // React Refresh only exists in the development runtime; reload instead.
        if isProduction || app.hasPrefix(Self.productionBanner) {
            return load(app: app, sourceURL: sourceURL)
        }
        error = nil
        engine.hotUpdate(app: app, appURL: sourceURL)
    }

    private func modificationDate(_ url: URL) -> Date? {
        (try? FileManager.default.attributesOfItem(atPath: url.path))?[.modificationDate] as? Date
    }

    /// First line of production app bundles (keep in sync with scripts/build.mjs).
    static let productionBanner = "/* swiftjsx:production */"

    static func runtimeScript(_ name: String) -> String? {
        if let cached = runtimeScripts[name] { return cached }
        let script = Bundle.module.url(forResource: name, withExtension: "js")
            .flatMap { try? String(contentsOf: $0, encoding: .utf8) }
        runtimeScripts[name] = script
        return script
    }
    private static var runtimeScripts: [String: String] = [:]
}
