import Darwin
import Foundation
import Testing
@testable import SwiftJSX

/// Guest apps: policy enforcement, per-guest storage, containment, teardown.
@MainActor
@Suite(.serialized) struct GuestTests {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent("SwiftJSXGuests-\(UUID().uuidString)")

    func policy(_ id: String, network: GuestNetworkPolicy = .hosts(["mock.test"]), hangTimeout: Duration? = .seconds(10)) -> GuestPolicy {
        GuestPolicy(appID: id, storageDirectory: root.appendingPathComponent(id), network: network, hangTimeout: hangTimeout)
    }

    func guest(_ fixture: String, _ policy: GuestPolicy) throws -> JSXRuntime {
        let runtime = JSXRuntime(guest: policy)
        runtime.load(app: try fixtureSource(fixture))
        return runtime
    }

    @Test func policyIsEnforcedOnTheSwiftSide() async throws {
        useMockServer()
        let runtime = try guest("Guest", policy("guest.test"))
        defer { runtime.close() }
        // Some checks make several trips through the main actor in a row; in the full
        // parallel run (network suites included) 10 s wasn't always enough. Alone: 0.25 s.
        try await expectChecksPass(runtime, timeout: .seconds(30))
    }

    @Test func imagesAndVideosFollowTheNetworkPolicy() {
        let runtime = JSXRuntime(guest: policy("guest.media", network: .hosts(["cdn.test"])))
        defer { runtime.close() }
        #expect(runtime.loadRefusal(URL(string: "https://cdn.test/a.png")!) == nil)
        #expect(runtime.loadRefusal(URL(string: "data:image/png;base64,AA==")!) == nil)
        #expect(runtime.loadRefusal(URL(string: "https://tracker.test/pixel.gif")!)?.contains("tracker.test") == true)
        #expect(runtime.loadRefusal(URL(string: "file:///etc/hosts")!) != nil)
        let host = JSXRuntime()
        defer { host.close() }
        #expect(host.loadRefusal(URL(string: "https://tracker.test/pixel.gif")!) == nil)
    }

    @Test func eachGuestHasItsOwnImageCacheAndSessions() async throws {
        useMockServer()
        let pixel = URL(string: "https://mock.test/pixel.png")!
        var runtime = try guest("GuestImages", policy("guest.images"))
        // The system may empty an NSCache at any moment when memory is short (seen in the
        // full run), so a guest that lost its image gets another try, from the start.
        for attempt in 1...3 {
            let settled = await eventually { runtime.texts() == ["mine true tracker refused"] }
            #expect(settled, "\(runtime.texts()) \(runtime.error ?? "")")
            if runtime.images.cached(pixel) != nil || attempt == 3 { break }
            runtime.close()
            runtime = try guest("GuestImages", policy("guest.images"))
        }
        let other = JSXRuntime(guest: policy("guest.other"))
        defer { other.close() }
        // Its own cache: nothing another guest (or the host) can see or time.
        #expect(runtime.images !== ImageLoader.shared && runtime.images !== other.images)
        #expect(runtime.images.cached(pixel) != nil)
        #expect(other.images.cached(pixel) == nil && ImageLoader.shared.cached(pixel) == nil)
        // Its own sessions (cookies, HTTP cache): ephemeral, not the host's.
        #expect(runtime.fetchSessionForTests !== WebHost.session)
        #expect(runtime.fetchSessionForTests !== other.fetchSessionForTests)
        #expect(runtime.fetchSessionForTests.configuration.httpCookieStorage !== HTTPCookieStorage.shared)
        // Closing it drops the cache.
        runtime.close()
        #expect(runtime.images.cached(pixel) == nil)
        let host = JSXRuntime()
        defer { host.close() }
        #expect(host.images === ImageLoader.shared && host.fetchSessionForTests === WebHost.session)
    }

    @Test func networkPolicyMatchesHosts() {
        let policy = GuestNetworkPolicy.hosts(["api.example.com", "*.cdn.test"])
        #expect(policy.allows(URL(string: "https://api.example.com/x")!))
        #expect(policy.allows(URL(string: "wss://API.example.com/socket")!))
        #expect(!policy.allows(URL(string: "https://example.com/")!))
        #expect(!policy.allows(URL(string: "https://api.example.com.evil.test/")!))
        #expect(policy.allows(URL(string: "https://cdn.test/a")!))
        #expect(policy.allows(URL(string: "https://img.cdn.test/a")!))
        #expect(!policy.allows(URL(string: "https://notcdn.test/a")!))
        #expect(!policy.allows(URL(string: "file:///etc/passwd")!))
        #expect(!GuestNetworkPolicy.any.allows(URL(string: "file:///etc/passwd")!))
        #expect(GuestNetworkPolicy.hosts([]).allows(URL(string: "data:text/plain,hi")!))
        #expect(GuestURLPolicy.web.allows(URL(string: "https://example.com")!))
        #expect(!GuestURLPolicy.web.allows(URL(string: "tel:123")!))
        #expect(GuestPolicy.isValidAppID("com.example.todo-2_x"))
        #expect(!GuestPolicy.isValidAppID("../etc"))
        #expect(!GuestPolicy.isValidAppID("a/b"))
        #expect(!GuestPolicy.isValidAppID(""))
    }

    @Test func eachGuestHasItsOwnStorage() async throws {
        func launch(_ id: String) async throws -> String {
            let runtime = try guest("GuestStorage", policy(id))
            defer { runtime.close() }
            #expect(await eventually { runtime.texts().first?.hasPrefix("local") == true })
            return runtime.texts().first ?? ""
        }
        #expect(try await launch("a.storage") == "local 1 async 1")
        #expect(try await launch("a.storage") == "local 2 async 2")
        #expect(try await launch("b.storage") == "local 1 async 1")
        // On disk, under each guest's own folder.
        let files = try FileManager.default.contentsOfDirectory(atPath: root.appendingPathComponent("a.storage").path).sorted()
        #expect(files == ["AsyncStorage", "localStorage.json"])
    }

    @Test func aCrashingOrHangingGuestLeavesTheOtherFine() async throws {
        let a = try guest("Hang", policy("a.hang", hangTimeout: .seconds(1)))
        let b = try guest("Hang", policy("b.hang", hangTimeout: .seconds(1)))
        defer { a.close(); b.close() }
        #expect(await eventually { a.texts() == ["count 0"] && b.texts() == ["count 0"] })

        // An uncaught error: a red box for A, nothing for B.
        a.press("throw")
        #expect(await eventually { a.error?.contains("guest blew up") == true })
        b.press("tap")
        #expect(await eventually { b.texts() == ["count 1"] })
        #expect(b.error == nil)

        // An infinite loop: A is stopped after its hang timeout. Meanwhile
        // main (this test) and B keep running.
        let started = ContinuousClock.now
        a.press("hang")
        b.press("tap")
        #expect(await eventually { b.texts() == ["count 2"] })
        #expect(await eventually { a.error?.contains("stopped responding") == true })
        let stoppedAfter = started.duration(to: .now)
        #expect(stoppedAfter < .seconds(5), "took \(stoppedAfter)")
        #expect(await eventually { a.jsThreadFinished })
        b.press("tap")
        #expect(await eventually { b.texts() == ["count 3"] })
    }

    @Test func forceQuitStopsAGuestStuckInALoop() async throws {
        let a = try guest("Hang", policy("a.quit", hangTimeout: nil))
        let b = try guest("Hang", policy("b.quit", hangTimeout: nil))
        defer { b.close() }
        #expect(await eventually { a.texts() == ["count 0"] && b.texts() == ["count 0"] })
        a.press("hang")
        try await Task.sleep(for: .milliseconds(300))
        a.forceQuit()
        #expect(a.isClosed)
        #expect(a.tree.root.children.isEmpty)
        #expect(await eventually(timeout: .seconds(3)) { a.jsThreadFinished })
        b.press("tap")
        #expect(await eventually { b.texts() == ["count 1"] })
    }

    @Test func closingReleasesEverything() async throws {
        weak var runtime: JSXRuntime?
        weak var engine: AnyObject?
        do {
            let strong = try guest("Hooks", policy("release.test"))
            #expect(await eventually { !strong.tree.root.children.isEmpty })
            runtime = strong
            engine = strong.engineForTests
            strong.close()
            #expect(await eventually { strong.jsThreadFinished })
        }
        #expect(await eventually { runtime == nil })
        #expect(await eventually { engine == nil })
    }

    /// A gadget closed as its JS starts a request: URLSession throws (and the whole app goes
    /// down) if it's asked for a task after it's invalidated.
    @Test func closingInTheMiddleOfAFetchIsSafe() async throws {
        useMockServer()
        for i in 0..<10 {
            let runtime = try guest("FetchOnClose", policy("fetch.close"))
            #expect(await eventually { runtime.texts() == ["ready"] })
            try await Task.sleep(for: .milliseconds(35 + i * 3))
            runtime.close()
            #expect(await eventually { runtime.jsThreadFinished })
        }
    }

    /// An image asked for as (or after) the gadget closes fails; it doesn't crash.
    @Test func loadingAnImageAfterClosingIsSafe() async throws {
        useMockServer()
        let pixel = URL(string: "https://mock.test/pixel.png")!
        for _ in 0..<50 {
            let images = ImageLoader.guest()
            async let racing = try? images.load(pixel)
            images.close()
            _ = await racing
            await #expect(throws: (any Error).self) { try await images.load(pixel) }
        }
    }

    /// Open and close 50 guests: every runtime, engine and JS thread goes
    /// away, and memory comes back to where it was. (Other suites run at the
    /// same time, so the process-wide numbers get a margin; run this suite
    /// alone for clean ones: `swift test --filter GuestTests`.)
    @Test func fiftyOpenCloseCyclesReturnToBaseline() async throws {
        useMockServer()
        var released: [() -> Bool] = []
        func cycle(_ i: Int) async throws {
            weak var weakRuntime: JSXRuntime?
            weak var weakEngine: AnyObject?
            do {
                let runtime = try guest("Kit", policy("cycle.\(i % 5)"))
                weakRuntime = runtime
                weakEngine = runtime.engineForTests
                #expect(await eventually { !runtime.tree.root.children.isEmpty })
                runtime.close()
                #expect(await eventually { runtime.jsThreadFinished })
            }
            released.append { weakRuntime == nil && weakEngine == nil }
        }
        for i in 0..<5 { try await cycle(i) }  // warm up caches (runtime source, fonts, formatters)
        try await settle()
        let threads = threadCount(), footprint = physFootprint()
        for i in 0..<50 { try await cycle(i) }
        try await settle()
        #expect(await eventually { released.allSatisfy { $0() } }, "runtimes still alive after close")
        let threadsAfter = threadCount(), footprintAfter = physFootprint()
        let growth = (Double(footprintAfter) - Double(footprint)) / 1_048_576
        print("[guests] 50 cycles: threads \(threads) → \(threadsAfter), footprint \(mb(footprint)) → \(mb(footprintAfter)) MB (\(String(format: "%+.1f", growth)) MB)")
        #expect(growth < 40, "footprint grew \(growth) MB")
    }

    private func settle() async throws {
        for _ in 0..<5 {
            try await Task.sleep(for: .milliseconds(100))
            autoreleasepool {}
        }
    }
}

func mb(_ bytes: UInt64) -> String { String(format: "%.1f", Double(bytes) / 1_048_576) }

/// The process's memory as the OS counts it against limits (Xcode's gauge).
func physFootprint() -> UInt64 {
    var info = task_vm_info_data_t()
    var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<natural_t>.size)
    let result = withUnsafeMutablePointer(to: &info) {
        $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count) }
    }
    return result == KERN_SUCCESS ? info.phys_footprint : 0
}

func threadCount() -> Int {
    var threads: thread_act_array_t?
    var count = mach_msg_type_number_t(0)
    guard task_threads(mach_task_self_, &threads, &count) == KERN_SUCCESS, let threads else { return 0 }
    vm_deallocate(mach_task_self_, vm_address_t(UInt(bitPattern: threads)), vm_size_t(Int(count) * MemoryLayout<thread_t>.stride))
    return Int(count)
}
