import CryptoKit
import Foundation
import JavaScriptCore

/// Builds a guest app from its TypeScript/TSX files, on the device: Babel with
/// the React Compiler, worklets and React Refresh, then a small linker
/// (host/compiler, bundled as Resources/compiler.js), in a JSContext on its
/// own thread.
///
/// Keep one per app being edited: it remembers each file's output, so a
/// build after an edit recompiles only the changed files and relinks. Run
/// the bundle with `JSXRuntime.load(app:sourceURL:)` the first time and
/// `hotUpdate(app:sourceURL:)` after edits (state is kept).
///
/// With a `cacheDirectory`, compiled files and whole builds are kept on disk,
/// keyed by their source and the compiler: reopening an app that hasn't
/// changed returns its last build without loading the compiler at all, and
/// an edited one recompiles only what changed since any earlier session.
public final class GuestCompiler: Sendable {
    public enum Mode: Sendable {
        /// React Refresh and React's development build: for editing.
        case development
        /// React's production build, smaller and faster: for apps people use.
        case production
    }

    public let mode: Mode
    private let worker = ScriptWorker(name: "SwiftJSX compiler")
    private let reactCompiler: Bool
    private let cache: BuildCache?

    /// - Parameters:
    ///   - reactCompiler: run the React Compiler (default). Off, builds are
    ///     4–5x faster but nothing is auto-memoized.
    ///   - cacheDirectory: where to keep compiled files and builds between
    ///     sessions (nil: in memory only). Safe to share between apps and
    ///     compilers; delete it to free the space.
    public init(mode: Mode = .development, reactCompiler: Bool = true, cacheDirectory: URL? = nil) {
        self.mode = mode
        self.reactCompiler = reactCompiler
        cache = cacheDirectory.map { BuildCache(directory: $0, options: "\(mode == .development ? "dev" : "prod") rc:\(reactCompiler)") }
    }

    deinit {
        worker.close()
    }

    /// Loads the compiler (~3 MB of JS) now, so the first build doesn't wait
    /// for it: call it when the user opens an app to edit.
    public func warmUp() async throws {
        let dev = mode == .development, compiler = reactCompiler
        try await worker.run { context in try Self.prepare(context, dev: dev, reactCompiler: compiler) }
    }

    /// Builds the app. `files` maps paths relative to the app's folder
    /// ("App.tsx", "screens/Home.tsx") to their source; `entry` is the file
    /// that renders the app. Throws only if the compiler itself fails; problems
    /// in the app come back as `diagnostics` (with `bundle` nil on errors).
    public func build(files: [String: String], entry: String) async throws -> GuestBuild {
        let start = ContinuousClock.now
        let bundleKey = cache?.bundleKey(files: files, entry: entry)
        if let cache, let bundleKey, let data = cache.read("builds", bundleKey),
           let raw = try? JSONDecoder().decode(RawBuild.self, from: data) {
            return GuestBuild(raw, compiledFiles: [], compileTime: .zero, linkTime: .zero, fromCache: true, total: start.duration(to: .now))
        }
        let dev = mode == .development, compiler = reactCompiler
        let input = String(decoding: try JSONEncoder().encode(files), as: UTF8.self)
        // Files compiled in an earlier session, as JSON text: { file: result }.
        var known: [String] = []
        if let cache {
            for (file, source) in files {
                guard let data = cache.read("files", cache.fileKey(file, source)) else { continue }
                known.append("\(String(reflecting: file)):\(String(decoding: data, as: UTF8.self))")
            }
        }
        let cached = "{\(known.joined(separator: ","))}"
        let output = try await worker.run { context -> String in
            try Self.prepare(context, dev: dev, reactCompiler: compiler)
            return try context.callOrThrow("__swiftjsx_build", [input, entry, cached]).toString()
        }
        var raw = try JSONDecoder().decode(RawBuild.self, from: Data(output.utf8))
        if let cache {
            // Each freshly compiled file, then the whole build if it worked.
            for (file, result) in raw.fresh ?? [:] {
                guard let source = files[file] else { continue }
                cache.write("files", cache.fileKey(file, source), Data(result.utf8))
            }
            raw.fresh = nil
            if raw.bundle != nil, let bundleKey, let json = try? JSONEncoder().encode(raw) {
                cache.write("builds", bundleKey, json)
            }
        }
        return GuestBuild(raw, compiledFiles: raw.compiled, compileTime: .milliseconds(raw.timings.compile),
                          linkTime: .milliseconds(raw.timings.link), fromCache: false, total: start.duration(to: .now))
    }

    /// Whether a build of these files is on disk, so `build` would return it without
    /// compiling (always false without a cache directory).
    public func isCached(files: [String: String], entry: String) -> Bool {
        guard let cache else { return false }
        return cache.exists("builds", cache.bundleKey(files: files, entry: entry))
    }

    /// Ends the compiler's thread and frees its memory (also on deinit).
    public func close() {
        worker.close()
    }

    // MARK: -

    private static func prepare(_ context: JSContext, dev: Bool, reactCompiler: Bool) throws {
        guard context.objectForKeyedSubscript("__swiftjsx_build")?.isUndefined ?? true else { return }
        guard let script = compilerScript else { throw ScriptError.missingResource("compiler.js") }
        try context.evaluateOrThrow(script, sourceURL: "swiftjsx://compiler.js")
        try context.evaluateOrThrow("""
        (function () {
          var project = SwiftJSXCompiler.createProject({ dev: \(dev), compiler: \(reactCompiler) });
          globalThis.__swiftjsx_build = function (files, entry, cached) {
            var result = project.build(JSON.parse(files), entry, JSON.parse(cached || "{}"));
            var fresh = {};
            for (var file in result.fresh) fresh[file] = JSON.stringify(result.fresh[file]);
            result.fresh = fresh;
            return JSON.stringify(result);
          };
        })();
        """, sourceURL: "swiftjsx://compiler-setup.js")
    }

    static let compilerScript: String? = Bundle.module.url(forResource: "compiler", withExtension: "js")
        .flatMap { try? String(contentsOf: $0, encoding: .utf8) }

    struct RawBuild: Codable {
        struct Module: Codable { var file: String; var line: Int }
        struct Timings: Codable { var compile: Double; var link: Double }
        var bundle: String?
        var modules: [Module]
        var maps: [String: String]
        var diagnostics: [Diagnostic]
        var compiled: [String]
        var timings: Timings
        /// Results compiled now, as JSON text: { file: result } (for the disk cache).
        var fresh: [String: String]?
    }
}

/// Compiled files and builds on disk: `files/<key>.json` (one file's result,
/// keyed by the compiler, its options, the path and the source) and
/// `builds/<key>.json` (a whole build, keyed by all of the app's files).
struct BuildCache: Sendable {
    let directory: URL
    let options: String

    func fileKey(_ file: String, _ source: String) -> String {
        Self.hash([Self.compilerVersion, options, file, source])
    }

    func bundleKey(files: [String: String], entry: String) -> String {
        Self.hash([Self.compilerVersion, options, entry] + files.keys.sorted().flatMap { [$0, files[$0]!] })
    }

    func read(_ kind: String, _ key: String) -> Data? {
        try? Data(contentsOf: url(kind, key))
    }

    func exists(_ kind: String, _ key: String) -> Bool {
        FileManager.default.fileExists(atPath: url(kind, key).path)
    }

    func write(_ kind: String, _ key: String, _ data: Data) {
        let url = url(kind, key)
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? data.write(to: url, options: .atomic)
    }

    private func url(_ kind: String, _ key: String) -> URL {
        directory.appendingPathComponent(kind).appendingPathComponent("\(key).json")
    }

    /// Changes whenever compiler.js does (a new compiler never reuses old output).
    static let compilerVersion: String = hash([GuestCompiler.compilerScript ?? ""])

    static func hash(_ parts: [String]) -> String {
        var hasher = SHA256()
        for part in parts {
            hasher.update(data: Data(part.utf8))
            hasher.update(data: Data([0]))
        }
        return hasher.finalize().prefix(16).map { String(format: "%02x", $0) }.joined()
    }
}

/// The result of `GuestCompiler.build`.
public struct GuestBuild: Sendable {
    init(_ raw: GuestCompiler.RawBuild, compiledFiles: [String], compileTime: Duration, linkTime: Duration, fromCache: Bool, total: Duration) {
        bundle = raw.bundle
        diagnostics = raw.diagnostics
        self.compiledFiles = compiledFiles
        self.compileTime = compileTime
        self.linkTime = linkTime
        self.fromCache = fromCache
        duration = total
        sourceMap = BundleSourceMap(modules: raw.modules.map { ($0.file, $0.line) }, mappings: raw.maps)
    }

    /// The app bundle to run, or nil when `diagnostics` has errors.
    public let bundle: String?
    /// Errors (the bundle wasn't made) and warnings (React Compiler bail-outs), in file order.
    public let diagnostics: [Diagnostic]
    /// The files compiled for this build (the rest came from the cache).
    public let compiledFiles: [String]
    public let compileTime: Duration
    public let linkTime: Duration
    /// The whole build came from the disk cache (the compiler wasn't needed).
    public let fromCache: Bool
    /// Wall time for `build`, cache lookups included.
    public let duration: Duration
    /// Maps runtime errors' bundle positions back to the app's files.
    public let sourceMap: BundleSourceMap

    public var errors: [Diagnostic] { diagnostics.filter { $0.severity == .error } }
    public var warnings: [Diagnostic] { diagnostics.filter { $0.severity == .warning } }
}
