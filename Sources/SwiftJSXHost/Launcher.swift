import Foundation
import SwiftJSX
import SwiftJSXCompiler

/// Where a host keeps mini-apps' data and builds.
public struct HostStorage: Sendable {
    /// Each app's storage (localStorage, AsyncStorage, files) lives in `<root>/data/<app id>`.
    public let root: URL

    public init(root: URL) {
        self.root = root
    }

    /// The default: Application Support/SwiftJSX Host.
    public static var standard: HostStorage {
        HostStorage(root: URL.applicationSupportDirectory.appendingPathComponent("SwiftJSX Host"))
    }

    public func dataDirectory(for app: MiniApp) -> URL {
        root.appendingPathComponent("data").appendingPathComponent(app.id)
    }

    /// Compiled files and builds (`GuestCompiler(cacheDirectory:)`).
    public var buildCache: URL { root.appendingPathComponent("build-cache") }

    /// The apps the user made or remixed, one package folder each.
    public var appsDirectory: URL { root.appendingPathComponent("apps") }

    public func packageDirectory(for app: MiniApp) -> URL {
        appsDirectory.appendingPathComponent(app.id)
    }

    /// The user's apps, by name. Packages that don't load are skipped.
    public func installedApps() -> [MiniApp] {
        let folders = (try? FileManager.default.contentsOfDirectory(at: appsDirectory, includingPropertiesForKeys: nil)) ?? []
        return folders.compactMap { try? MiniApp.load(from: $0) }
            .sorted { $0.manifest.name.localizedStandardCompare($1.manifest.name) == .orderedAscending }
    }

    /// Saves `app` as one of the user's apps (replacing an earlier version).
    public func install(_ app: MiniApp) throws {
        try app.save(to: packageDirectory(for: app))
    }

    /// Removes one of the user's apps and its data.
    public func uninstall(_ app: MiniApp) throws {
        try? FileManager.default.removeItem(at: dataDirectory(for: app))
        try FileManager.default.removeItem(at: packageDirectory(for: app))
    }
}

public enum LaunchError: Error, CustomStringConvertible {
    case invalidManifest([String])
    case buildFailed([Diagnostic])

    public var description: String {
        switch self {
        case .invalidManifest(let problems): "manifest.json:\n" + problems.joined(separator: "\n")
        case .buildFailed(let errors): errors.map(\.description).joined(separator: "\n\n")
        }
    }
}

/// A mini-app running in its own guest runtime, with the policy from its manifest.
@MainActor
public final class RunningMiniApp: Identifiable {
    public private(set) var app: MiniApp
    public let runtime: JSXRuntime
    public private(set) var build: GuestBuild
    public nonisolated let id: String
    private let sourceURL: URL

    private init(app: MiniApp, runtime: JSXRuntime, build: GuestBuild, sourceURL: URL) {
        self.app = app
        id = app.id
        self.runtime = runtime
        self.build = build
        self.sourceURL = sourceURL
    }

    /// Builds `app` (from the cache when it hasn't changed) and starts it.
    /// Production builds for apps people use; development builds (React
    /// Refresh) for the one being edited.
    /// `fullScreen`: it starts full screen, so its first render already knows (`useFullScreen()`).
    public static func launch(_ app: MiniApp, compiler: GuestCompiler, storage: HostStorage,
                              recordsFrames: Bool = false, fullScreen: Bool = false) async throws -> RunningMiniApp {
        let problems = app.manifest.problems()
        guard problems.isEmpty else { throw LaunchError.invalidManifest(problems) }
        let build = try await compiler.build(files: app.buildFiles, entry: MiniApp.entryFile)
        return try start(app, build: build, storage: storage, recordsFrames: recordsFrames, fullScreen: fullScreen)
    }

    /// Starts `app` from a build of it (`GuestCompiler.build(files: app.buildFiles, entry: MiniApp.entryFile)`).
    public static func start(_ app: MiniApp, build: GuestBuild, storage: HostStorage,
                             recordsFrames: Bool = false, fullScreen: Bool = false) throws -> RunningMiniApp {
        guard let bundle = build.bundle else { throw LaunchError.buildFailed(build.errors) }
        let policy = app.manifest.policy(storageDirectory: storage.dataDirectory(for: app))
        let runtime = JSXRuntime(guest: policy, recordsFrames: recordsFrames)
        let sourceURL = URL(string: "swiftjsx-app://\(app.id)/app.js")!
        let running = RunningMiniApp(app: app, runtime: runtime, build: build, sourceURL: sourceURL)
        running.useSourceMap(build)
        runtime.setFullScreen(fullScreen)
        runtime.load(app: bundle, sourceURL: sourceURL)
        return running
    }

    /// Applies a new build of the same app (an edited version of it) in
    /// place: React Refresh keeps state; production builds reload. The
    /// runtime's policy stays the one it started with.
    public func update(_ app: MiniApp, build: GuestBuild) {
        guard let bundle = build.bundle else { return }
        self.app = app
        self.build = build
        useSourceMap(build)
        runtime.hotUpdate(app: bundle, sourceURL: sourceURL)
    }

    /// Ends the app (its JS, timers, network, notifications routing…).
    public func close() {
        runtime.close()
    }

    private func useSourceMap(_ build: GuestBuild) {
        let map = build.sourceMap, url = sourceURL.absoluteString
        runtime.symbolicate = { map.symbolicate($0, sourceURL: url) }
    }
}
