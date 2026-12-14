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

    /// - Parameter reactCompiler: run the React Compiler (default). Off, builds
    ///   are 4–5x faster but nothing is auto-memoized.
    public init(mode: Mode = .development, reactCompiler: Bool = true) {
        self.mode = mode
        self.reactCompiler = reactCompiler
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
        let dev = mode == .development, compiler = reactCompiler
        let input = String(decoding: try JSONEncoder().encode(files), as: UTF8.self)
        let output = try await worker.run { context -> String in
            try Self.prepare(context, dev: dev, reactCompiler: compiler)
            return try context.callOrThrow("__swiftjsx_build", [input, entry]).toString()
        }
        let raw = try JSONDecoder().decode(RawBuild.self, from: Data(output.utf8))
        return GuestBuild(
            bundle: raw.bundle,
            diagnostics: raw.diagnostics,
            compiledFiles: raw.compiled,
            compileTime: .milliseconds(raw.timings.compile),
            linkTime: .milliseconds(raw.timings.link),
            sourceMap: BundleSourceMap(modules: raw.modules.map { ($0.file, $0.line) }, mappings: raw.maps)
        )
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
          globalThis.__swiftjsx_build = function (files, entry) {
            return JSON.stringify(project.build(JSON.parse(files), entry));
          };
        })();
        """, sourceURL: "swiftjsx://compiler-setup.js")
    }

    private static let compilerScript: String? = Bundle.module.url(forResource: "compiler", withExtension: "js")
        .flatMap { try? String(contentsOf: $0, encoding: .utf8) }

    private struct RawBuild: Decodable {
        struct Module: Decodable { var file: String; var line: Int }
        struct Timings: Decodable { var compile: Double; var link: Double }
        var bundle: String?
        var modules: [Module]
        var maps: [String: String]
        var diagnostics: [Diagnostic]
        var compiled: [String]
        var timings: Timings
    }
}

/// The result of `GuestCompiler.build`.
public struct GuestBuild: Sendable {
    /// The app bundle to run, or nil when `diagnostics` has errors.
    public let bundle: String?
    /// Errors (the bundle wasn't made) and warnings (React Compiler bail-outs), in file order.
    public let diagnostics: [Diagnostic]
    /// The files compiled for this build (the rest came from the cache).
    public let compiledFiles: [String]
    public let compileTime: Duration
    public let linkTime: Duration
    /// Maps runtime errors' bundle positions back to the app's files.
    public let sourceMap: BundleSourceMap

    public var errors: [Diagnostic] { diagnostics.filter { $0.severity == .error } }
    public var warnings: [Diagnostic] { diagnostics.filter { $0.severity == .warning } }
}
