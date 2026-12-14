import Foundation
import JavaScriptCore
import ObjectiveC

/// Stops runaway JS: a guest stuck in a loop past its `hangTimeout`, or any
/// engine the host force-quits (`JSXRuntime.forceQuit()`).
///
/// Built on JavaScriptCore's execution time limit
/// (`JSContextGroupSetExecutionTimeLimit`): after JS has run for `checkEvery`
/// without returning, JSC asks us whether to stop it (and, since we re-arm
/// the limit each time, again every `checkEvery` after that). Stopping throws an uncatchable termination out of
/// the running script. That function isn't in the public SDK headers (it's
/// exported, and has been stable for years), so it's looked up at runtime and
/// the watchdog is simply absent if it's missing: guests then can't be
/// interrupted, only abandoned (their thread keeps spinning).
final class Watchdog: @unchecked Sendable {
    typealias ShouldTerminate = @convention(c) (JSContextRef?, UnsafeMutableRawPointer?) -> Bool
    private typealias SetLimit = @convention(c) (JSContextGroupRef?, Double, ShouldTerminate?, UnsafeMutableRawPointer?) -> Void

    private static let setLimit: SetLimit? = {
        guard let handle = dlopen(nil, RTLD_NOW), let symbol = dlsym(handle, "JSContextGroupSetExecutionTimeLimit") else { return nil }
        return unsafeBitCast(symbol, to: SetLimit.self)
    }()

    /// Whether this JavaScriptCore can stop running JS.
    static var isAvailable: Bool { setLimit != nil }

    /// How often JSC checks with us while JS runs without returning.
    static let checkEvery: Double = 0.1

    private let hangTimeout: Double?
    private let lock = NSLock()
    /// Nested entries into JS (main-thread mode can nest), and when the
    /// outermost one started.
    private var depth = 0
    private var turnStart: ContinuousClock.Instant?
    private var terminationRequested = false
    private var terminatedForHang = false
    private var terminated = false

    static func make(hangTimeout: Duration?) -> Watchdog? {
        isAvailable ? Watchdog(hangTimeout: hangTimeout) : nil
    }

    private init(hangTimeout: Duration?) {
        self.hangTimeout = hangTimeout.map { Double($0.components.seconds) + Double($0.components.attoseconds) / 1e18 }
    }

    /// Arms the time limit on `vm`'s context group. The VM keeps the watchdog
    /// alive (JSC holds only a raw pointer to it).
    func install(in vm: JSVirtualMachine) {
        guard let setLimit = Self.setLimit, let ctx = JSContext(virtualMachine: vm) else { return }
        objc_setAssociatedObject(vm, &Self.associationKey, self, .OBJC_ASSOCIATION_RETAIN)
        setLimit(JSContextGetGroup(ctx.jsGlobalContextRef), Self.checkEvery, Self.callback, Unmanaged.passUnretained(self).toOpaque())
    }

    /// JSC asks once per run after `checkEvery`; if we say "keep going" it
    /// doesn't ask again during that run, so re-arm the limit each time.
    private static let callback: ShouldTerminate = { ctx, info in
        guard let info else { return false }
        let watchdog = Unmanaged<Watchdog>.fromOpaque(info).takeUnretainedValue()
        if watchdog.shouldTerminate() { return true }
        if let ctx, let setLimit { setLimit(JSContextGetGroup(ctx), checkEvery, callback, info) }
        return false
    }
    nonisolated(unsafe) private static var associationKey: UInt8 = 0

    /// A unit of work (a dispatched event, a timer) starts running JS.
    func enter() {
        lock.withLock {
            if depth == 0 { turnStart = .now }
            depth += 1
        }
    }

    func exit() {
        lock.withLock {
            depth = max(depth - 1, 0)
            if depth == 0 { turnStart = nil }
        }
    }

    /// Stop whatever JS is running now, at the next check.
    func requestTermination() {
        lock.withLock { terminationRequested = true }
    }

    private func shouldTerminate() -> Bool {
        lock.withLock {
            if terminationRequested {
                terminated = true
                return true
            }
            if let hangTimeout, let turnStart, turnStart.duration(to: .now) > .seconds(hangTimeout) {
                terminated = true
                terminatedForHang = true
                return true
            }
            return false
        }
    }

    /// Whether the exception being reported is our termination (once).
    func consumeTermination() -> Bool {
        lock.withLock {
            defer { terminated = false }
            return terminated
        }
    }

    var terminationMessage: String {
        lock.withLock {
            if terminatedForHang, let hangTimeout {
                return "This app stopped responding: its JavaScript ran for more than \(Int(hangTimeout)) seconds without a break (an infinite loop?), so it was stopped."
            }
            return "This app was force-quit."
        }
    }
}
