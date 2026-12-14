import Foundation
import JavaScriptCore

/// Type-checks a guest app on the device: a TypeScript 6 language service
/// (host/typecheck) in a JSContext on its own thread, loaded with only what
/// guests can use (the ES2023 libs without the DOM, React's types, SwiftJSX's
/// declarations and the preinstalled libraries' types).
///
/// Use one while an app is being edited:
/// - `warmUp()` when the editor opens, in the background, so the first check
///   is quick (loading takes ~0.2 s and the first check ~1.3 s on an iPhone 15 Pro Max).
/// - `check(files:)` after each edit, beside the hot reload rather than
///   before it: it re-checks the changed files and every file that imports
///   them (~0.1–0.3 s for a small app).
/// - `close()` when the editor closes: the service holds 70–280 MB.
public final class TypeChecker: Sendable {
    private let worker = ScriptWorker(name: "SwiftJSX type checker")

    public init() {}

    deinit {
        worker.close()
    }

    /// Loads TypeScript and the type files, and checks a small file that
    /// imports React and SwiftJSX, so they're parsed before the first real check.
    public func warmUp() async throws {
        _ = try await worker.run { context in
            try Self.prepare(context)
            let warm = #"{"__warm.tsx":"import { useState } from \"react\";\nimport { Text } from \"swiftjsx\";\nexport function W() { const [n] = useState(0); return <Text>{n}</Text>; }\n"}"#
            return try context.callOrThrow("__swiftjsx_check", [warm, true]).toString() ?? ""
        }
    }

    /// Checks the app. `files` is the whole app (paths relative to its folder,
    /// as for `GuestCompiler.build`); only the files that changed since the
    /// last check, and the files that import them, are checked (`all`: every
    /// file). Diagnostics are `.type` errors at `file:line:column`.
    public func check(files: [String: String], all: Bool = false) async throws -> TypeCheckResult {
        let input = String(decoding: try JSONEncoder().encode(files), as: UTF8.self)
        let output = try await worker.run { context -> String in
            try Self.prepare(context)
            return try context.callOrThrow("__swiftjsx_check", [input, all]).toString()
        }
        let raw = try JSONDecoder().decode(Raw.self, from: Data(output.utf8))
        return TypeCheckResult(diagnostics: raw.diagnostics, checkedFiles: raw.checked, duration: .milliseconds(raw.ms))
    }

    /// Frees the language service and ends its thread (also on deinit).
    public func close() {
        worker.close()
    }

    // MARK: -

    private static func prepare(_ context: JSContext) throws {
        guard context.objectForKeyedSubscript("__swiftjsx_check")?.isUndefined ?? true else { return }
        guard let typescript = resource("typescript", "js") else { throw ScriptError.missingResource("typescript.js") }
        guard let checker = resource("checker", "js") else { throw ScriptError.missingResource("checker.js") }
        guard let libs = resource("guest-libs", "json"), let swiftjsx = resource("swiftjsx-types", "json") else {
            throw ScriptError.missingResource("guest-libs.json / swiftjsx-types.json")
        }
        try context.evaluateOrThrow(typescript, sourceURL: "swiftjsx://typescript.js")
        try context.evaluateOrThrow(checker, sourceURL: "swiftjsx://checker.js")
        context.setObject(libs, forKeyedSubscript: "__swiftjsx_libs" as NSString)
        context.setObject(swiftjsx, forKeyedSubscript: "__swiftjsx_types" as NSString)
        try context.evaluateOrThrow("""
        (function () {
          var checker = SwiftJSXTypeChecker.create(JSON.parse(__swiftjsx_libs), JSON.parse(__swiftjsx_types));
          delete globalThis.__swiftjsx_libs;
          delete globalThis.__swiftjsx_types;
          globalThis.__swiftjsx_check = function (files, all) { return checker.check(files, all); };
        })();
        """, sourceURL: "swiftjsx://checker-setup.js")
    }

    private static func resource(_ name: String, _ ext: String) -> String? {
        Bundle.module.url(forResource: name, withExtension: ext).flatMap { try? String(contentsOf: $0, encoding: .utf8) }
    }

    private struct Raw: Decodable {
        var diagnostics: [Diagnostic]
        var checked: [String]
        var ms: Double
    }
}

/// The result of `TypeChecker.check`.
public struct TypeCheckResult: Sendable {
    public let diagnostics: [Diagnostic]
    /// The files checked (the changed ones and their importers).
    public let checkedFiles: [String]
    public let duration: Duration

    public var errors: [Diagnostic] { diagnostics.filter { $0.severity == .error } }
}

/// The type declarations guests compile against, for documentation lookups.
public enum GuestTypes {
    /// SwiftJSX's .d.ts files: path ("/node_modules/swiftjsx/components.d.ts") → text.
    public static let swiftJSX: [String: String] = load("swiftjsx-types")

    private static func load(_ name: String) -> [String: String] {
        guard let url = Bundle.module.url(forResource: name, withExtension: "json"),
              let data = try? Data(contentsOf: url),
              let files = try? JSONDecoder().decode([String: String].self, from: data) else { return [:] }
        return files
    }
}
