import Foundation
import SwiftJSX
import SwiftJSXCompiler

// A gadget as a share target ("Send to…"). It declares what it takes in
// manifest.json and exports a handler from `main`:
//
//     // manifest.json: "shareTarget": { "title": "Add to Todos", "accepts": ["text", "url"] }
//     export const shareTarget = defineShareTarget(({ text, url, title }) => {
//       collection("todo").add({ title: title ?? text ?? url ?? "", done: false });
//       return "Added";
//     });
//
// The share extension leaves the item in the App Group; the host runs the
// handler headless in the gadget's sandbox, like a Shortcuts action.

/// What a gadget takes from the share sheet (`manifest.json` → `shareTarget`).
public struct ShareDeclaration: Codable, Sendable, Hashable {
    /// What the share sheet's list says ("Add to Todos").
    public var title: String
    /// "text" and/or "url".
    public var accepts: [String]

    public init(title: String, accepts: [String]) {
        self.title = title
        self.accepts = accepts
    }

    public static let kinds = ["text", "url"]

    static func problems(_ share: ShareDeclaration?) -> [String] {
        guard let share else { return [] }
        var out: [String] = []
        if share.title.trimmingCharacters(in: .whitespaces).isEmpty { out.append("shareTarget: needs a title (\"Add to Todos\")") }
        if share.accepts.isEmpty { out.append("shareTarget: accepts needs \"text\" and/or \"url\"") }
        for kind in share.accepts where !kinds.contains(kind) { out.append("shareTarget: accepts \"\(kind)\" must be \"text\" or \"url\"") }
        return out
    }
}

extension MiniApp {
    /// The file the host adds to hand a shared item to the gadget.
    public static let shareEntryFile = "__share.tsx"

    public func shareBuildFiles(itemJSON: String) -> [String: String] {
        var files = sources
        let main = "./" + manifest.main.replacingOccurrences(of: #"\.tsx?$"#, with: "", options: .regularExpression)
        let missing = "\(manifest.main) must export the share handler: export const shareTarget = defineShareTarget(({ text, url, title }) => \"what it did\")"
        files[Self.shareEntryFile] = """
        import { render, Text } from "swiftjsx";
        import * as main from \(String(reflecting: main));
        const handler = (main as any).shareTarget;
        if (typeof handler !== "function") throw new Error(\(String(reflecting: missing)));
        (async () => {
          const result = await handler(JSON.parse(\(String(reflecting: itemJSON))));
          const text = result === undefined || result === null ? "" : typeof result === "string" ? result : JSON.stringify(result);
          render(<Text {...({ actionResult: true } as any)}>{text}</Text>);
        })().catch((error) => setTimeout(() => { throw error; }));
        """
        return files
    }
}

@MainActor
public enum ShareRunner {
    /// Hands `item` to `app`'s share handler in its sandbox; returns what it
    /// said. Its storage is saved before this returns.
    public static func run(_ app: MiniApp, item: SharedItem, compiler: GuestCompiler, storage: HostStorage,
                           timeout: Duration = .seconds(10)) async throws -> String {
        guard let share = app.manifest.shareTarget else { throw ActionError.failed("\(app.manifest.name) doesn't take shared things") }
        var payload: [String: Any] = [:]
        if share.accepts.contains("text"), let text = item.text { payload["text"] = text }
        if share.accepts.contains("url"), let url = item.url { payload["url"] = url }
        if let title = item.title { payload["title"] = title }
        guard payload["text"] != nil || payload["url"] != nil else {
            throw ActionError.failed("\(app.manifest.name) takes \(share.accepts.joined(separator: " or ")), and this was neither")
        }
        let itemJSON = String(decoding: try JSONSerialization.data(withJSONObject: payload), as: UTF8.self)
        let build = try await compiler.build(files: app.shareBuildFiles(itemJSON: itemJSON), entry: MiniApp.shareEntryFile)
        guard let bundle = build.bundle else { throw ActionError.build(build.errors) }
        let policy = app.manifest.policy(storageDirectory: storage.dataDirectory(for: app))
        let tree: ViewTreeNode
        do {
            tree = try await JSXRuntime.renderHeadless(app: bundle, guest: policy, settle: .milliseconds(20), timeout: timeout)
        } catch {
            throw ActionError.failed(String(describing: error))
        }
        policy.flushStorage()
        return tree.all(where: { $0.props["actionResult"] != nil }).first?.allText.joined() ?? ""
    }
}
