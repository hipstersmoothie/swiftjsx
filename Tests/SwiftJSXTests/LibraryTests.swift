import Foundation
import Testing
@testable import SwiftJSX

/// The preinstalled libraries (cli/libraries.mjs): loaded the first time app
/// code imports one, one copy each, and a clear error for anything else.
@MainActor
@Suite struct LibraryTests {
    /// Keep in sync with cli/libraries.mjs.
    static let libraries = [
        "zustand", "zustand/vanilla", "zustand/shallow", "zustand/react/shallow", "zustand/middleware",
        "zustand/middleware/immer", "@tanstack/react-query", "date-fns", "valibot", "immer", "nanoid", "jotai", "jotai/utils",
    ]

    func runtime() -> JSXRuntime {
        let runtime = JSXRuntime(threading: .main)
        runtime.load(app: "")
        return runtime
    }

    @Test func librariesLoadOnFirstImport() {
        let runtime = runtime()
        defer { runtime.close() }
        #expect(runtime.evaluateForTests(#"String("nanoid" in __swiftjsx_modules)"#) == "false")
        #expect(runtime.evaluateForTests(#"typeof __swiftjsx_require("nanoid").nanoid"#) == "function")
        #expect(runtime.evaluateForTests(#"String("nanoid" in __swiftjsx_modules)"#) == "true")
        #expect(runtime.evaluateForTests(#"String(__swiftjsx_require("nanoid") === __swiftjsx_require("nanoid"))"#) == "true")
        // React-based libraries use the runtime's React.
        #expect(runtime.evaluateForTests(#"typeof __swiftjsx_require("@tanstack/react-query").useQuery"#) == "function")
    }

    @Test func everyLibraryLoads() {
        let runtime = runtime()
        defer { runtime.close() }
        for name in Self.libraries {
            let keys = runtime.evaluateForTests("String(Object.keys(__swiftjsx_require(\(String(reflecting: name)))).length)")
            #expect((Int(keys ?? "") ?? 0) > 0, "\(name) exports nothing")
        }
        #expect(runtime.error == nil)
    }

    @Test func librariesShareOneCopyOfEachOther() {
        let runtime = runtime()
        defer { runtime.close() }
        // zustand's immer middleware uses the same immer apps import, so
        // immer's settings (enableMapSet…) apply to both.
        let check = """
        (function () {
          var immer = __swiftjsx_require("immer");
          immer.enableMapSet();
          var store = __swiftjsx_require("zustand/vanilla").createStore(
            __swiftjsx_require("zustand/middleware/immer").immer(function () { return { tags: new Set() }; }));
          store.setState(function (draft) { draft.tags.add("a"); });
          return String(store.getState().tags.has("a"));
        })()
        """
        #expect(runtime.evaluateForTests(check) == "true")
    }

    @Test func otherModulesExplainWhatIsAvailable() {
        let runtime = runtime()
        defer { runtime.close() }
        let message = runtime.evaluateForTests(#"(function () { try { __swiftjsx_require("left-pad"); } catch (e) { return e.message; } })()"#)
        #expect(message?.contains(#"The module "left-pad" isn't available"#) == true)
        #expect(message?.contains("zustand") == true)
    }
}
