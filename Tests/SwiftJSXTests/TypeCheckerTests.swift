import Foundation
import Testing
import SwiftJSXCompiler
import SwiftJSXHost

/// The on-device type checker: guest types only, re-checks what an edit can
/// affect, and reports errors at `file:line`.
@Suite(.serialized) struct TypeCheckerTests {
    @Test func checksAnAppAndReChecksEditsWithTheirImporters() async throws {
        let checker = TypeChecker()
        try await checker.warmUp()
        var files = try GuestCompilerTests.counter()
        let first = try await checker.check(files: files)
        #expect(first.diagnostics.isEmpty, "\(first.diagnostics)")
        #expect(Set(first.checkedFiles) == ["App.tsx", "Label.tsx", "main.tsx"])

        // Nothing changed: nothing to check.
        #expect(try await checker.check(files: files).checkedFiles.isEmpty)

        // Label's props change: the error is in App.tsx, which imports it.
        files["Label.tsx"] = files["Label.tsx"]!.replacingOccurrences(of: "{ count }: { count: number }", with: "{ count }: { count: string }")
        let edit = try await checker.check(files: files)
        #expect(edit.checkedFiles == ["App.tsx", "Label.tsx", "main.tsx"])
        let error = try #require(edit.errors.first)
        #expect(error.kind == .type)
        #expect(error.file == "App.tsx" && error.line == 17, "\(error)")
        #expect(error.message.contains("Type 'number' is not assignable to type 'string'"), "\(error.message)")
        #expect(error.frame?.contains("> 17 |") == true)
    }

    /// A file that imports one that doesn't exist yet is re-checked once it
    /// does (an agent often writes App.tsx before the files it imports).
    @Test func addingAMissingFileReChecksItsImporters() async throws {
        let checker = TypeChecker()
        var files = ["App.tsx": """
        import { Text } from "swiftjsx";
        import { greeting } from "./lib/greeting";
        export default function App() { return <Text>{greeting("Ada")}</Text>; }
        """]
        let missing = try await checker.check(files: files)
        #expect(missing.errors.first?.message.contains("Cannot find module './lib/greeting'") == true, "\(missing.diagnostics)")

        files["lib/greeting.ts"] = "export function greeting(name: string) { return `Hi ${name}`; }\n"
        let added = try await checker.check(files: files)
        #expect(added.checkedFiles.contains("App.tsx"), "\(added.checkedFiles)")
        #expect(added.errors.isEmpty, "\(added.diagnostics)")

        // And the other way: deleting it brings the error back to App.tsx.
        files["lib/greeting.ts"] = nil
        let deleted = try await checker.check(files: files)
        #expect(deleted.checkedFiles.contains("App.tsx"), "\(deleted.checkedFiles)")
        #expect(deleted.errors.count == 1, "\(deleted.diagnostics)")
    }

    @Test func guestsGetOnlyGuestTypes() async throws {
        let checker = TypeChecker()
        let result = try await checker.check(files: ["App.tsx": """
        import { Text, VStack } from "swiftjsx";
        import { create } from "zustand";
        import * as v from "valibot";
        import { format } from "date-fns";
        export const useStore = create<{ n: number }>(() => ({ n: 0 }));
        export const Schema = v.object({ name: v.string() });
        // key is fine on any component (a virtual file system without
        // "react/" as a directory rejects it).
        export const list = [1, 2].map((n) => <Text key={n}>{format(new Date(n), "yyyy")}</Text>);
        export const stack = <VStack spacing={4}>{list}</VStack>;
        const el = document.body;
        import left from "left-pad";
        """])
        let messages = result.errors.map { "\($0.line): \($0.message)" }
        #expect(messages.count == 2, "\(messages)")
        #expect(messages.contains { $0.hasPrefix("11:") && $0.contains("Cannot find name 'document'") }, "\(messages)")
        #expect(messages.contains { $0.hasPrefix("12:") && $0.contains("'left-pad'") }, "\(messages)")
    }

    @Test(arguments: ["hacker-news", "recipes", "calculator"])
    func exampleAppsTypeCheck(_ name: String) async throws {
        let checker = TypeChecker()
        var files = try GuestCompilerTests.example(name)
        // With the types its manifest's data declarations generate, as in the editor.
        let app = try MiniApp.load(from: GuestCompilerTests.repo.appendingPathComponent("miniapps/\(name)"))
        files[MiniAppManifest.dataTypesFile] = DataSchema(types: app.manifest.data).typeScript()
        let result = try await checker.check(files: files)
        #expect(result.errors.isEmpty, "\(result.errors)")
    }
}
