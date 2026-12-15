import Foundation
import SwiftJSX
import SwiftJSXCompiler

// Actions for Shortcuts and Siri. A gadget declares them in manifest.json and
// exports them from `main`:
//
//     // manifest.json: "actions": [{ "id": "add", "title": "Add a Todo", "input": { "title": "Title", "type": "text" } }]
//     export const actions = defineActions({
//       add: (title: string) => { addTodo(title); return `Added “${title}”`; },
//     });
//
// The host runs one headless in the gadget's sandbox (its storage and hosts),
// like a widget button, and gives Shortcuts what it returned (a string).

/// An action a gadget offers to Shortcuts (`manifest.json` → `actions`).
public struct ActionDeclaration: Codable, Sendable, Hashable {
    /// Its key in the `actions` export ("add").
    public var id: String
    /// What Shortcuts shows ("Add a Todo").
    public var title: String
    public var description: String?
    /// What it asks for, if anything.
    public var input: Input?

    public struct Input: Codable, Sendable, Hashable {
        /// The parameter's name in Shortcuts ("Title").
        public var title: String
        /// "text" or "number".
        public var type: String

        public init(title: String, type: String = "text") {
            self.title = title
            self.type = type
        }
    }

    public init(id: String, title: String, description: String? = nil, input: Input? = nil) {
        self.id = id
        self.title = title
        self.description = description
        self.input = input
    }

    static func problems(_ actions: [ActionDeclaration]) -> [String] {
        var out: [String] = []
        var seen: Set<String> = []
        for action in actions {
            if action.id.isEmpty || !action.id.allSatisfy({ $0.isLetter || $0.isNumber || $0 == "_" }) || action.id.first!.isNumber {
                out.append("actions: \"\(action.id)\" must be an identifier (letters, digits, _), the key in `export const actions = { \(action.id.isEmpty ? "add" : action.id): … }`")
            }
            if !seen.insert(action.id).inserted { out.append("actions: \"\(action.id)\" is declared twice") }
            if action.title.trimmingCharacters(in: .whitespaces).isEmpty { out.append("actions: \"\(action.id)\" needs a title") }
            if let input = action.input {
                if !["text", "number"].contains(input.type) { out.append("actions: \"\(action.id)\" input type must be \"text\" or \"number\"") }
                if input.title.trimmingCharacters(in: .whitespaces).isEmpty { out.append("actions: \"\(action.id)\" input needs a title") }
            }
        }
        if actions.count > 16 { out.append("actions: at most 16") }
        return out
    }
}

extension MiniApp {
    /// The file the host adds to run an action.
    public static let actionEntryFile = "__action.tsx"

    /// `sources` plus an entry that runs `actions[action](input)` and renders
    /// what it returned, marked so the run can find it.
    public func actionBuildFiles(action: String, inputJSON: String) -> [String: String] {
        var files = sources
        let main = "./" + manifest.main.replacingOccurrences(of: #"\.tsx?$"#, with: "", options: .regularExpression)
        let missing = "\(manifest.main) must export the action: export const actions = defineActions({ \(action): (input) => \"what it did\" })"
        files[Self.actionEntryFile] = """
        import { render, Text } from "swiftjsx";
        import * as main from \(String(reflecting: main));
        const action = ((main as any).actions ?? {})[\(String(reflecting: action))];
        if (typeof action !== "function") throw new Error(\(String(reflecting: missing)));
        (async () => {
          const result = await action(JSON.parse(\(String(reflecting: inputJSON))));
          const text = result === undefined || result === null ? "" : typeof result === "string" ? result : JSON.stringify(result);
          render(<Text {...({ actionResult: true } as any)}>{text}</Text>);
        })().catch((error) => setTimeout(() => { throw error; }));
        """
        return files
    }
}

public enum ActionError: Error, CustomStringConvertible {
    case notDeclared(String)
    case build([Diagnostic])
    case failed(String)

    public var description: String {
        switch self {
        case .notDeclared(let id): "manifest.json doesn't declare an action \"\(id)\""
        case .build(let errors): errors.map(\.description).joined(separator: "\n")
        case .failed(let message): message
        }
    }
}

@MainActor
public enum ActionRunner {
    /// Runs `action` in `app`'s sandbox with `input` (a string, a number or
    /// nil) and returns what it returned, as text ("" for nothing). Its
    /// storage is saved before this returns.
    public static func run(_ app: MiniApp, action: String, input: Any? = nil,
                           compiler: GuestCompiler, storage: HostStorage,
                           timeout: Duration = .seconds(10)) async throws -> String {
        guard app.manifest.actions.contains(where: { $0.id == action }) else { throw ActionError.notDeclared(action) }
        let inputJSON = String(decoding: try JSONSerialization.data(withJSONObject: [input ?? NSNull()]), as: UTF8.self)
            .dropFirst().dropLast()
        let build = try await compiler.build(files: app.actionBuildFiles(action: action, inputJSON: String(inputJSON)),
                                             entry: MiniApp.actionEntryFile)
        guard let bundle = build.bundle else { throw ActionError.build(build.errors) }
        let policy = app.manifest.policy(storageDirectory: storage.dataDirectory(for: app))
        let tree: ViewTreeNode
        do {
            tree = try await JSXRuntime.renderHeadless(app: bundle, guest: policy, settle: .milliseconds(20), timeout: timeout)
        } catch {
            throw ActionError.failed(String(describing: error))
        }
        policy.flushStorage()
        guard let result = tree.all(where: { $0.props["actionResult"] != nil }).first else { return "" }
        return result.allText.joined()
    }
}
