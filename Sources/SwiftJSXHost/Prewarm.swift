import Foundation
import SwiftJSXCompiler

/// Builds apps ahead of time into the build cache, so opening one for the first time is
/// as quick as opening it again (on an iPhone 15 Pro Max without a JIT: Recipes 3.5 s the
/// first time, 0.13 s from the cache). Run it in the background after launch and after
/// installing or updating a gadget.
public enum BuildPrewarm {
    public struct Result: Sendable, Hashable {
        /// Apps built now.
        public var built: [String] = []
        /// Apps whose build was already cached.
        public var cached = 0
        /// Apps that don't build (they'll show their errors when opened).
        public var failed: [String] = []
        public var duration: Duration = .zero
    }

    /// Builds each app that isn't cached, one at a time, with one production compiler
    /// (loaded only if something needs building, closed at the end). Before each app it
    /// waits while `busy()` (an app opening or open, the editor) so it never competes with
    /// what the person is doing, and it stops when the task is cancelled.
    @MainActor
    public static func run(_ apps: [MiniApp], storage: HostStorage, busy: @MainActor () -> Bool = { false },
                           log: @MainActor (String) -> Void = { _ in }) async -> Result {
        let start = ContinuousClock.now
        var result = Result()
        let compiler = GuestCompiler(mode: .production, cacheDirectory: storage.buildCache)
        defer { compiler.close() }
        for app in apps {
            guard app.manifest.problems().isEmpty else { continue }
            let files = app.buildFiles
            if compiler.isCached(files: files, entry: MiniApp.entryFile) { result.cached += 1; continue }
            while busy() {
                guard (try? await Task.sleep(for: .seconds(1))) != nil else { break }
            }
            if Task.isCancelled { break }
            let appStart = ContinuousClock.now
            do {
                let build = try await compiler.build(files: files, entry: MiniApp.entryFile)
                if build.bundle != nil { result.built.append(app.id) } else { result.failed.append(app.id) }
                log("prewarmed \(app.manifest.name) in \(appStart.duration(to: .now))")
            } catch {
                result.failed.append(app.id)
            }
        }
        result.duration = start.duration(to: .now)
        return result
    }
}
