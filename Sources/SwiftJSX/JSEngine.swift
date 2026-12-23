import Foundation
import JavaScriptCore
import SwiftJSXNodeAPI

/// Where JavaScript runs.
public enum JSThreading: Sendable {
    /// Everything on the main thread. Native events re-render synchronously,
    /// which makes tests deterministic, but heavy renders block the UI.
    case main
    /// A dedicated JS thread with its own run loop (the default). The UI never
    /// waits on React; commits are applied on the main thread as they arrive.
    case background
}

/// The optional `native` backend: NativeScript's Node-API add-on, giving JS
/// direct access to Objective-C / C APIs as `native.UIDevice…`.
public struct NativeOptions: Sendable {
    /// The add-on binary (`…/NativeScript.framework/NativeScript`), built with
    /// SwiftJSX's patches by `scripts/build-nativescript.sh`.
    public var addonURL: URL
    /// Throw a JS error when JS calls @MainActor API off the main thread
    /// (instead of crashing in UIKit). Needs an add-on that supports it.
    public var mainThreadGuard: Bool

    public init(addonURL: URL, mainThreadGuard: Bool = true) {
        self.addonURL = addonURL
        self.mainThreadGuard = mainThreadGuard
    }

    /// The add-on embedded in the app bundle (`Frameworks/NativeScript.framework`), if any.
    public static var embedded: NativeOptions? {
        guard let frameworks = Bundle.main.privateFrameworksPath else { return nil }
        let candidates = ["/NativeScript.framework/NativeScript", "/NativeScript.framework/Versions/A/NativeScript"]
        return candidates.map { URL(fileURLWithPath: frameworks + $0) }
            .first { FileManager.default.fileExists(atPath: $0.path) }
            .map { NativeOptions(addonURL: $0) }
    }
}

/// Results from JS, delivered on the main thread.
struct EngineCallbacks: Sendable {
    /// Ops of one React commit, the animation it runs in (`withAnimation` in
    /// JS), and a callback to resolve when that animation finishes (0: none).
    var commit: @MainActor @Sendable ([[String: Any]], Any?, Int) -> Void
    var command: @MainActor @Sendable (_ id: Int, _ name: String, _ args: [String: Any], _ callback: Int) -> Void
    var fatal: @MainActor @Sendable (String) -> Void
    /// console.log/info/debug/warn/error: (level, message).
    var log: @MainActor @Sendable (String, String) -> Void = { _, _ in }
}

/// The JS thread: a plain thread running a CFRunLoop. (A GCD queue won't do:
/// its worker threads change between jobs, and NativeScript ties callbacks to
/// the thread they were created on, which deadlocked.)
final class JSThread: Thread, @unchecked Sendable {
    private(set) var runLoop: CFRunLoop!
    private let ready = DispatchSemaphore(value: 0)

    override func main() {
        runLoop = CFRunLoopGetCurrent()
        var context = CFRunLoopSourceContext()   // keeps the run loop alive
        CFRunLoopAddSource(runLoop, CFRunLoopSourceCreate(nil, 0, &context), .commonModes)
        ready.signal()
        CFRunLoopRun()
    }

    func startAndWait() {
        name = "SwiftJSX.js"
        qualityOfService = .userInteractive
        start()
        ready.wait()
    }

    /// Set by `finish()`: work queued after it is dropped.
    private let ended = Atomic(false)
    /// The watchdog of the engine running here, told when each unit of work
    /// starts and ends (so it can tell a hang from a busy app).
    var watchdog: Watchdog?

    /// Runs `block` on the JS thread. Each unit of work first lets a waiting
    /// main thread into the VM (JSC's VM lock is unfair; see SwiftJSXNodeAPI.h).
    func perform(_ block: @escaping @Sendable () -> Void) {
        guard !ended.value else { return }
        CFRunLoopPerformBlock(runLoop, CFRunLoopMode.commonModes.rawValue) { [watchdog] in
            swiftjsx_wait_while_main_waiting()
            watchdog?.enter()
            block()
            watchdog?.exit()
        }
        CFRunLoopWakeUp(runLoop)
    }

    /// Runs `work` on the JS thread and waits for its result (setup only:
    /// never while JS may be running there).
    func sync<T>(_ work: @escaping () -> T) -> T {
        var result: T?
        let done = DispatchSemaphore(value: 0)
        let box = UncheckedSendable(work)
        let out = UncheckedSendable(Box<T>())
        CFRunLoopPerformBlock(runLoop, CFRunLoopMode.commonModes.rawValue) {
            out.value.value = box.value()
            done.signal()
        }
        CFRunLoopWakeUp(runLoop)
        done.wait()
        result = out.value.value
        return result!
    }

    /// Ends the thread once the work queued before this has run.
    func finish() {
        perform { [self] in
            ended.value = true
            CFRunLoopStop(runLoop)
        }
    }
}

final class Box<T> { var value: T? }

/// A flag several threads read and write.
final class Atomic<Value: Sendable>: @unchecked Sendable {
    private let lock = NSLock()
    private var stored: Value
    init(_ value: Value) { stored = value }
    var value: Value {
        get { lock.withLock { stored } }
        set { lock.withLock { stored = newValue } }
    }
}

/// NativeScript keeps process-wide state, so it's initialized once, into one
/// VM, bound to one JS thread. Every runtime with the native backend shares
/// them (each still gets its own app context).
final class NativeHost: @unchecked Sendable {
    let threading: JSThreading
    let thread: JSThread?
    /// Made on the JS thread (see JSEngine.init), or main in `.main` mode.
    let vm: JSVirtualMachine
    let addonPath: String
    private(set) var context: JSContext?
    private(set) var loadError: String?

    private static let lock = NSLock()
    nonisolated(unsafe) private static var shared: NativeHost?

    /// The process's native host, created on first use.
    static func host(threading: JSThreading, options: NativeOptions) -> Result<NativeHost, NativeHostError> {
        lock.withLock {
            if let shared {
                guard shared.threading == threading else { return .failure(.threadingMismatch(shared.threading)) }
                guard shared.addonPath == options.addonURL.path else { return .failure(.addonMismatch(shared.addonPath)) }
                return .success(shared)
            }
            let host = NativeHost(threading: threading, options: options)
            shared = host
            return .success(host)
        }
    }

    private init(threading: JSThreading, options: NativeOptions) {
        self.threading = threading
        addonPath = options.addonURL.path
        if threading == .background {
            let thread = JSThread()
            thread.startAndWait()
            self.thread = thread
            vm = thread.sync { JSVirtualMachine()! }
        } else {
            thread = nil
            vm = Thread.isMainThread ? JSVirtualMachine()! : DispatchQueue.main.sync { JSVirtualMachine()! }
        }
        let load: @Sendable () -> Void = { [self] in
            let nctx = JSContext(virtualMachine: vm)!
            nctx.name = "SwiftJSX native"
            swiftjsx_set_js_runloop(thread?.runLoop ?? CFRunLoopGetMain())
            let env = swiftjsx_napi_env_create(nctx.jsGlobalContextRef)
            if let error = swiftjsx_load_nativescript(env, addonPath, true, options.mainThreadGuard) {
                loadError = String(cString: error)
                free(error)
            } else {
                context = nctx
            }
        }
        // NativeScript records the thread it's initialized on as its JS thread.
        if let thread {
            let done = DispatchSemaphore(value: 0)
            thread.perform { load(); done.signal() }
            done.wait()
        } else if Thread.isMainThread {
            load()
        } else {
            DispatchQueue.main.sync(execute: load)
        }
    }
}

enum NativeHostError: Error, CustomStringConvertible {
    case threadingMismatch(JSThreading)
    case addonMismatch(String)

    var description: String {
        switch self {
        case .threadingMismatch(let t):
            "the native backend is already running with threading .\(t) in this process; use the same threading for every native runtime"
        case .addonMismatch(let path):
            "the native backend is already loaded from \(path) in this process"
        }
    }
}

/// Owns the JS contexts. JS normally runs on the JS thread (or main, in
/// `.main` mode); with the native backend, native callbacks can also run JS on
/// the thread that fires them (main, for UIKit), serialized by JSC's VM lock.
/// So the engine's own state is guarded by `lock`.
final class JSEngine: @unchecked Sendable {
    let threading: JSThreading
    private let thread: JSThread?
    private let callbacks: EngineCallbacks
    private let nativeOptions: NativeOptions?
    private let lock = NSLock()
    private var _context: JSContext?
    private var timers: [Int: AnyObject] = [:]   // CFRunLoopTimer or DispatchWorkItem
    private var generation = 0
    /// One VM for the engine's lifetime (reloads make a new app context in
    /// it). With the native backend, the VM and JS thread are the shared
    /// NativeHost's.
    private let vm: JSVirtualMachine
    private let nativeHost: NativeHost?
    private let nativeError: String?
    /// In-flight `fetch` requests (WebHost.swift).
    let fetches = FetchTasks()
    /// Open `WebSocket`s (WebSockets.swift).
    let sockets: WebSocketHub
    /// A guest's own session for `fetch` (its cookies and cache), made on
    /// its first request; the host's app uses `WebHost.session`.
    private var guestFetchSession: URLSession?
    /// A task for one `fetch`; nil once the engine stopped. Made under the lock `stop()` marks
    /// it stopped with: JS can still be running then, and asking an invalidated session for a
    /// task throws an Objective-C exception, which ends the whole app.
    func fetchTask(with request: URLRequest) -> URLSessionDataTask? {
        lock.withLock {
            stopped ? nil : lockedFetchSession().dataTask(with: request)
        }
    }

    /// The session `fetch` uses (under `lock`).
    private func lockedFetchSession() -> URLSession {
        guard guest != nil else { return WebHost.session }
        let session = guestFetchSession ?? URLSession(configuration: WebHost.guestConfiguration())
        guestFetchSession = session
        return session
    }
    var fetchSessionForTests: URLSession { lock.withLock { lockedFetchSession() } }
    /// What this engine's app may do (nil: it's the host's own app, which may do anything).
    let guest: GuestPolicy?
    /// Stops runaway JS (guests with a `hangTimeout`, and `terminate()`).
    let watchdog: Watchdog?
    /// After `stop()`: nothing more runs.
    private var stopped = false
    private let guestStorage: WebStorage?
    /// The guest's `GuestBridge` connection (released by `stop()`).
    private var bridgeConnection: AnyObject?
    /// `localStorage`: the guest's own, or the app's.
    var localStorage: WebStorage { guestStorage ?? WebStorage.shared }

    init(threading: JSThreading, native: NativeOptions? = nil, guest: GuestPolicy? = nil, callbacks: EngineCallbacks) {
        self.threading = threading
        self.callbacks = callbacks
        self.guest = guest
        sockets = WebSocketHub(configuration: guest != nil ? WebHost.guestConfiguration() : .default)
        guestStorage = guest.map { WebStorage.at($0.storageDirectory.appendingPathComponent("localStorage.json")) }
        // Guests never get the native backend.
        let native = guest == nil ? native : nil
        self.nativeOptions = native
        // Not with the native backend: its VM is shared by every native runtime.
        watchdog = native == nil ? Watchdog.make(hangTimeout: guest?.hangTimeout) : nil
        var host: NativeHost?
        var error: String?
        if let native {
            switch NativeHost.host(threading: threading, options: native) {
            case .success(let h): host = h; error = h.loadError
            case .failure(let e): error = e.description
            }
        }
        nativeHost = host?.context != nil ? host : nil
        nativeError = error
        if let host {
            vm = host.vm
            thread = host.thread
        } else {
            if threading == .background {
                let thread = JSThread()
                thread.watchdog = watchdog
                thread.startAndWait()
                self.thread = thread
                // Made on the JS thread: a VM schedules its garbage collection
                // timers on the run loop it was made on, and they take the VM
                // lock. Made on main, they'd block main for as long as JS runs
                // (a guest stuck in a loop would freeze the host).
                vm = thread.sync { JSVirtualMachine()! }
            } else {
                thread = nil
                vm = JSVirtualMachine()!
            }
        }
        if let watchdog {
            let vm = vm
            if let thread { thread.sync { watchdog.install(in: vm) } } else { watchdog.install(in: vm) }
        }
        if let bridge = guest?.bridge?.bridge {
            bridgeConnection = bridge.connect { [weak self] name, payload in
                self?.call("__swiftjsx_emit", [name, payload])
            }
        }
    }

    /// Whether the engine's own JS thread has exited (tests).
    var threadFinished: Bool { ownsThread ? thread?.isFinished ?? true : true }

    /// Whether this engine has its own JS thread (not the native host's).
    private var ownsThread: Bool { thread != nil && nativeHost == nil }

    private var context: JSContext? {
        lock.withLock { _context }
    }

    /// Run `block` where JS lives: the JS thread, or main in `.main` mode
    /// (inline if already on main).
    private func onJSThread(_ block: @escaping @Sendable () -> Void) {
        if let thread {
            thread.perform(block)
        } else if Thread.isMainThread {
            watchdog?.enter()
            block()
            watchdog?.exit()
        } else {
            DispatchQueue.main.async { [watchdog] in
                watchdog?.enter()
                block()
                watchdog?.exit()
            }
        }
    }

    /// Run `work` against the current app context on the JS thread.
    func perform(_ work: @escaping @Sendable (JSContext) -> Void) {
        guard !lock.withLock({ stopped }) else { return }
        onJSThread { [self] in context.map(work) }
    }

    /// Deliver a result to the main thread (inline if we're already there).
    private func toMain(_ work: @escaping @MainActor @Sendable () -> Void) {
        if Thread.isMainThread {
            MainActor.assumeIsolated(work)
        } else {
            DispatchQueue.main.async(execute: work)
        }
    }

    // MARK: Lifecycle

    /// Fresh app context: polyfills, then the runtime, then the app.
    /// `beforeApp`: global functions the runtime defines, called with their arguments
    /// before the app's code runs (what its first render should already know).
    func start(runtime: String, app: String, appURL: URL?, beforeApp: [(String, [Any])] = []) {
        guard !lock.withLock({ stopped }) else { return }
        let beforeApp = UncheckedSendable(beforeApp)
        onJSThread { [self] in
            stopTimers()
            let ctx = JSContext(virtualMachine: vm)!
            ctx.name = "SwiftJSX"
            ctx.exceptionHandler = { [weak self] _, exception in
                self?.reportException(exception)
            }
            lock.withLock { _context = ctx }
            installHost(in: ctx)
            installWeb(in: ctx)
            installNative(in: ctx)
            ctx.evaluateScript(Self.prelude)
            ctx.evaluateScript(runtime, withSourceURL: URL(string: "swiftjsx://runtime.js"))
            for (name, arguments) in beforeApp.value {
                ctx.objectForKeyedSubscript(name)?.call(withArguments: arguments)
            }
            ctx.evaluateScript(app, withSourceURL: appURL)
        }
    }

    /// Re-run an updated app bundle in the existing context and let React
    /// Refresh swap the changed components in place (state is kept).
    func hotUpdate(app: String, appURL: URL?) {
        perform { ctx in
            // hot.dispose() callbacks: stop what the old modules started.
            ctx.objectForKeyedSubscript("__swiftjsx_beforeHotUpdate")?.call(withArguments: [])
            ctx.evaluateScript(app, withSourceURL: appURL)
            ctx.objectForKeyedSubscript("__swiftjsx_hotUpdate")?.call(withArguments: [])
        }
    }

    /// Tears the engine down for good: timers, network requests and sockets
    /// stop, the context is released, and the JS thread (if it's this
    /// engine's own) exits. Safe to call more than once. If JS is stuck in a
    /// loop, call `terminate()` first.
    func stop() {
        let first = lock.withLock { () -> Bool in
            defer { stopped = true }
            return !stopped
        }
        guard first else { return }
        stopTimers()
        fetches.cancelAll()
        lock.withLock { guestFetchSession }?.invalidateAndCancel()
        sockets.closeAll()
        guestStorage?.flushSoon()
        lock.withLock { bridgeConnection = nil }
        onJSThread { [self] in
            stopTimers()
            let ctx = lock.withLock { () -> JSContext? in
                defer { _context = nil }
                return _context
            }
            ctx?.exceptionHandler = nil
            if let ctx { JSGarbageCollect(ctx.jsGlobalContextRef) }
        }
        if ownsThread { thread?.finish() }
        MemoryTrim.soon()
    }

    /// Stops JS that's running right now (an infinite loop) at its next
    /// check, within a fraction of a second. JS that isn't running is unaffected.
    func terminate() {
        watchdog?.requestTermination()
    }

    // MARK: Calls into JS

    func dispatch(_ id: Int, _ event: String, _ payload: Any?, seq: Int?, callback: Int? = nil) {
        let args = UncheckedSendable([id, event, payload ?? NSNull(), seq ?? NSNull(), callback ?? NSNull()] as [Any])
        perform { ctx in
            ctx.objectForKeyedSubscript("__dispatch")?.call(withArguments: args.value)
        }
    }

    func resolve(callback: Int, value: Any) {
        call("__resolveCommand", [callback, value])
    }

    /// Synchronously evaluates `script` (tests; `.main` threading only).
    func evaluateForTests(_ script: String) -> String? {
        context?.evaluateScript(script)?.toString()
    }

    /// Calls a global JS function on the JS thread.
    func call(_ function: String, _ arguments: [Any]) {
        let args = UncheckedSendable(arguments)
        perform { ctx in
            ctx.objectForKeyedSubscript(function)?.call(withArguments: args.value)
        }
    }

    // MARK: Host functions (called by JS; usually on the JS thread)

    private func installHost(in ctx: JSContext) {
        let native = JSValue(newObjectIn: ctx)!
        let callbacks = self.callbacks

        let commit: @convention(block) (JSValue, JSValue, JSValue) -> Void = { [weak self] ops, animation, completion in
            let list = UncheckedSendable(ops.toArray() as? [[String: Any]] ?? [])
            let spec = UncheckedSendable(animation.isUndefined || animation.isNull ? nil : animation.toObject())
            let done = completion.isNumber ? Int(completion.toInt32()) : 0
            self?.toMain { callbacks.commit(list.value, spec.value, done) }
        }
        let command: @convention(block) (Int, String, JSValue, Int) -> Void = { [weak self] id, name, args, callback in
            let dict = UncheckedSendable(args.isObject ? (args.toDictionary() as? [String: Any] ?? [:]) : [:])
            self?.toMain { callbacks.command(id, name, dict.value, callback) }
        }
        let schedule: @convention(block) (Int, Double) -> Void = { [weak self] id, ms in
            self?.schedule(id, ms)
        }
        let cancel: @convention(block) (Int) -> Void = { [weak self] id in
            self?.cancelTimer(id)
        }
        let log: @convention(block) (String, String) -> Void = { [weak self] level, message in
            print("[js:\(level)] \(message)")
            self?.toMain { callbacks.log(level, message) }
        }
        let fatal: @convention(block) (String) -> Void = { [weak self] message in
            self?.toMain { callbacks.fatal(message) }
        }
        // A preinstalled library (cli/libraries.mjs), the first time app code
        // imports it: evaluates its file, which adds it to __swiftjsx_modules.
        // The guest's host services (GuestBridge): JSON in, JSON out, synchronous.
        if let bridge = guest?.bridge?.bridge {
            let host = JSValue(newObjectIn: ctx)!
            let call: @convention(block) (String, String) -> String = { name, json in
                do {
                    let args = try JSONSerialization.jsonObject(with: Data(json.utf8), options: .fragmentsAllowed)
                    let result = try bridge.call(name, args)
                    let data = try JSONSerialization.data(withJSONObject: ["ok": result], options: [])
                    return String(decoding: data, as: UTF8.self)
                } catch {
                    let message = String(describing: error)
                    let data = (try? JSONSerialization.data(withJSONObject: ["error": message])) ?? Data(#"{"error":"failed"}"#.utf8)
                    return String(decoding: data, as: UTF8.self)
                }
            }
            host.setObject(call, forKeyedSubscript: "call" as NSString)
            ctx.setObject(host, forKeyedSubscript: "__host" as NSString)
        }
        let loadLibrary: @convention(block) (String) -> Bool = { name in
            guard let context = JSContext.current(), let script = Libraries.script(name) else { return false }
            context.evaluateScript(script, withSourceURL: URL(string: "swiftjsx://libraries/\(name).js"))
            return context.exception == nil
        }

        native.setObject(commit, forKeyedSubscript: "commit" as NSString)
        native.setObject(command, forKeyedSubscript: "command" as NSString)
        native.setObject(schedule, forKeyedSubscript: "schedule" as NSString)
        native.setObject(cancel, forKeyedSubscript: "cancel" as NSString)
        native.setObject(log, forKeyedSubscript: "log" as NSString)
        native.setObject(fatal, forKeyedSubscript: "fatal" as NSString)
        native.setObject(loadLibrary, forKeyedSubscript: "loadLibrary" as NSString)
        ctx.setObject(native, forKeyedSubscript: "__native" as NSString)
    }

    private func reportException(_ exception: JSValue?) {
        if let watchdog, watchdog.consumeTermination() {
            // The app is gone: its JS was interrupted mid-work, so nothing
            // it holds can be trusted to be consistent. Stop it for good.
            let callbacks = self.callbacks
            let message = watchdog.terminationMessage
            DispatchQueue.main.async { [weak self] in
                self?.stop()
                MainActor.assumeIsolated { callbacks.fatal(message) }
            }
            return
        }
        let message = exception?.toString() ?? "unknown error"
        let stack = exception?.objectForKeyedSubscript("stack")?.toString() ?? ""
        let callbacks = self.callbacks
        toMain { callbacks.fatal("\(message)\n\(stack)") }
    }

    // MARK: Native backend

    /// Exposes NativeScript (its own context in our VM, so its ~90k globals
    /// stay out of the app's scope) as `native`.
    private func installNative(in ctx: JSContext) {
        guard let options = nativeOptions else { return }
        if let nativeError {
            let callbacks = self.callbacks
            toMain { callbacks.fatal("native backend unavailable: \(nativeError)") }
            return
        }
        guard let nativeContext = nativeHost?.context else { return }
        ctx.setObject(JSValue(jsValueRef: JSContextGetGlobalObject(nativeContext.jsGlobalContextRef), in: ctx),
                      forKeyedSubscript: "native" as NSString)
        ctx.setObject(swiftjsx_nativescript_has_main_thread_guard() && options.mainThreadGuard,
                      forKeyedSubscript: "__swiftjsx_mainThreadGuard" as NSString)

        // onMain(fn): run fn on the main thread, settle back on the JS thread.
        // (js/native.ts wraps fn so it never throws across the hop.)
        let background = threading == .background
        let hop: @convention(block) (JSValue, JSValue) -> Void = { [weak self] fn, settle in
            let values = UncheckedSendable((fn, settle))
            DispatchQueue.main.async {
                if background { swiftjsx_main_enter() }
                let result = UncheckedSendable(values.value.0.call(withArguments: []))
                if background { swiftjsx_main_exit() }
                self?.onJSThread { values.value.1.call(withArguments: [result.value as Any]) }
            }
        }
        ctx.setObject(hop, forKeyedSubscript: "__swiftjsx_mainHop" as NSString)
    }

    // MARK: Timers

    private func schedule(_ id: Int, _ ms: Double) {
        let delay = max(ms, 0) / 1000
        let generation = lock.withLock { self.generation }
        let fire: @Sendable () -> Void = { [weak self] in
            guard let self else { return }
            let live = self.lock.withLock { () -> Bool in
                guard self.generation == generation else { return false }
                return self.timers.removeValue(forKey: id) != nil
            }
            guard live else { return }
            self.context?.objectForKeyedSubscript("__fireTimer")?.call(withArguments: [id])
        }
        let timer: AnyObject
        if let thread {
            let t = CFRunLoopTimerCreateWithHandler(kCFAllocatorDefault, CFAbsoluteTimeGetCurrent() + delay, 0, 0, 0) { [watchdog] _ in
                swiftjsx_wait_while_main_waiting()
                watchdog?.enter()
                fire()
                watchdog?.exit()
            }!
            CFRunLoopAddTimer(thread.runLoop, t, .commonModes)
            timer = t
        } else {
            let item = DispatchWorkItem { [watchdog] in
                watchdog?.enter()
                fire()
                watchdog?.exit()
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: item)
            timer = item
        }
        let previous = lock.withLock { () -> AnyObject? in
            let previous = timers[id]
            timers[id] = timer
            return previous
        }
        previous.map(Self.invalidate)
    }

    private func cancelTimer(_ id: Int) {
        lock.withLock { timers.removeValue(forKey: id) }.map(Self.invalidate)
    }

    private func stopTimers() {
        let all = lock.withLock { () -> [AnyObject] in
            generation += 1
            defer { timers = [:] }
            return Array(timers.values)
        }
        all.forEach(Self.invalidate)
    }

    private static func invalidate(_ timer: AnyObject) {
        if let item = timer as? DispatchWorkItem {
            item.cancel()
        } else {
            CFRunLoopTimerInvalidate((timer as! CFRunLoopTimer))
        }
    }

    /// The bits of a browser/Node environment that React and the scheduler
    /// expect: timers, microtasks, console, performance.now.
    /// Timer callbacks live in JS; Swift only stores ids, so no JSValues are
    /// retained across the bridge.
    static let prelude = #"""
    (function () {
      var g = globalThis, timers = new Map(), nextId = 1;
      function add(fn, ms, args, repeat) {
        var id = nextId++;
        timers.set(id, { fn: fn, args: args, ms: ms || 0, repeat: repeat });
        __native.schedule(id, ms || 0);
        return id;
      }
      function clear(id) { if (timers.delete(id)) __native.cancel(id); }
      g.setTimeout = function (fn, ms) { return add(fn, ms, [].slice.call(arguments, 2), false); };
      g.setInterval = function (fn, ms) { return add(fn, ms, [].slice.call(arguments, 2), true); };
      g.clearTimeout = g.clearInterval = clear;
      g.__fireTimer = function (id) {
        var t = timers.get(id);
        if (!t) return;
        if (t.repeat) __native.schedule(id, t.ms); else timers.delete(id);
        t.fn.apply(null, t.args);
      };
      if (typeof g.queueMicrotask !== "function")
        g.queueMicrotask = function (fn) { Promise.resolve().then(fn); };
      if (typeof g.performance === "undefined")
        g.performance = { now: function () { return Date.now(); } };
      function fmt(args) {
        return [].map.call(args, function (a) {
          if (typeof a === "string") return a;
          if (a instanceof Error) return a.message + "\n" + a.stack;
          try { return JSON.stringify(a); } catch (e) { return String(a); }
        }).join(" ");
      }
      g.console = {
        log: function () { __native.log("log", fmt(arguments)); },
        info: function () { __native.log("info", fmt(arguments)); },
        debug: function () { __native.log("debug", fmt(arguments)); },
        warn: function () { __native.log("warn", fmt(arguments)); },
        error: function () { __native.log("error", fmt(arguments)); },
      };
    })();
    """#
}

/// Foundation values decoded from JS (dictionaries of NSNumber/NSString…) are
/// immutable once built; this lets them cross to the main thread.
struct UncheckedSendable<T>: @unchecked Sendable {
    let value: T
    init(_ value: T) { self.value = value }
}

/// The preinstalled libraries' scripts (Resources/libraries, built by
/// scripts/build.mjs from cli/libraries.mjs), read once and shared by all runtimes.
enum Libraries {
    private static let lock = NSLock()
    nonisolated(unsafe) private static var scripts: [String: String] = [:]

    static func script(_ name: String) -> String? {
        lock.lock()
        defer { lock.unlock() }
        if let script = scripts[name] { return script }
        // Same mapping as libraryFile() in cli/libraries.mjs.
        let file = String(name.drop(while: { $0 == "@" })).replacingOccurrences(of: "/", with: "__")
        guard let url = Bundle.module.url(forResource: file, withExtension: "js", subdirectory: "libraries"),
              let script = try? String(contentsOf: url, encoding: .utf8) else { return nil }
        scripts[name] = script
        return script
    }
}

/// After a runtime closes, hands the pages malloc keeps for reuse back to the
/// system (VISION, Risks: ~50 MB stayed held after closing gadgets). Once, a
/// moment later, when its VM has been freed; closing several at once trims once.
enum MemoryTrim {
    private static let lock = NSLock()
    nonisolated(unsafe) private static var pending = false

    static func soon(after seconds: Double = 2) {
        let schedule = lock.withLock { () -> Bool in
            defer { pending = true }
            return !pending
        }
        guard schedule else { return }
        DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + seconds) {
            lock.withLock { pending = false }
            _ = now()
        }
    }

    /// Trims now; returns the bytes given back.
    @discardableResult
    static func now() -> Int {
        Int(malloc_zone_pressure_relief(nil, 0))
    }
}
