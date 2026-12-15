import Foundation
import SwiftJSX
import SwiftJSXCompiler

// Control Center toggles: an on/off state a gadget reports and can set. It
// declares them in manifest.json and exports them from `main`:
//
//     // manifest.json: "toggles": [{ "id": "water", "title": "Drank Water Today", "symbol": "drop.fill" }]
//     export const toggles = defineToggles({
//       water: { get: () => doneToday("water"), set: (on) => setDone("water", on) },
//     });
//
// The host reads every toggle's state headless (after launch, when the gadget
// closes or its data changes) and leaves it in the App Group for the control;
// flipping the control runs `set` in the app's process, then reads them again.

/// A toggle a gadget offers to Control Center (`manifest.json` → `toggles`).
public struct ToggleDeclaration: Codable, Sendable, Hashable {
    /// Its key in the `toggles` export ("water").
    public var id: String
    /// What the control says ("Drank Water Today").
    public var title: String
    /// An SF Symbol for the control (default: the gadget's).
    public var symbol: String?

    public init(id: String, title: String, symbol: String? = nil) {
        self.id = id
        self.title = title
        self.symbol = symbol
    }

    static func problems(_ toggles: [ToggleDeclaration]) -> [String] {
        var out: [String] = []
        var seen: Set<String> = []
        for toggle in toggles {
            if toggle.id.isEmpty || !toggle.id.allSatisfy({ $0.isLetter || $0.isNumber || $0 == "_" }) || toggle.id.first!.isNumber {
                out.append("toggles: \"\(toggle.id)\" must be an identifier (letters, digits, _), the key in `export const toggles = { \(toggle.id.isEmpty ? "water" : toggle.id): … }`")
            }
            if !seen.insert(toggle.id).inserted { out.append("toggles: \"\(toggle.id)\" is declared twice") }
            if toggle.title.trimmingCharacters(in: .whitespaces).isEmpty { out.append("toggles: \"\(toggle.id)\" needs a title") }
        }
        if toggles.count > 8 { out.append("toggles: at most 8") }
        return out
    }
}

extension MiniApp {
    /// The file the host adds to read (and set) toggles.
    public static let togglesEntryFile = "__toggles.tsx"

    /// `sources` plus an entry that sets `set` (if given), then renders every
    /// declared toggle's state, one marked Text each.
    public func togglesBuildFiles(set: (id: String, on: Bool)?) -> [String: String] {
        var files = sources
        let main = "./" + manifest.main.replacingOccurrences(of: #"\.tsx?$"#, with: "", options: .regularExpression)
        let ids = manifest.toggles.map(\.id)
        let idsJSON = String(decoding: (try? JSONSerialization.data(withJSONObject: ids)) ?? Data("[]".utf8), as: UTF8.self)
        let missing = "\(manifest.main) must export its toggles: export const toggles = defineToggles({ id: { get: () => boolean, set: (on) => … } })"
        let setLine = set.map { "await toggles[\(String(reflecting: $0.id))].set(\($0.on));" } ?? ""
        files[Self.togglesEntryFile] = """
        import { render, Text } from "swiftjsx";
        import * as main from \(String(reflecting: main));
        const toggles = (main as any).toggles ?? {};
        const ids: string[] = \(idsJSON);
        for (const id of ids) {
          if (typeof toggles[id]?.get !== "function" || typeof toggles[id]?.set !== "function") throw new Error(\(String(reflecting: missing)));
        }
        (async () => {
          \(setLine)
          const states = await Promise.all(ids.map(async (id) => Boolean(await toggles[id].get())));
          render(<>{ids.map((id, i) => <Text key={id} {...({ toggleId: id, isOn: states[i] } as any)}>{id}</Text>)}</>);
        })().catch((error) => setTimeout(() => { throw error; }));
        """
        return files
    }
}

@MainActor
public enum ToggleRunner {
    /// Sets toggle `set` (if given) in `app`'s sandbox, then returns every
    /// toggle's state. Its storage is saved before this returns.
    public static func run(_ app: MiniApp, set: (id: String, on: Bool)? = nil, compiler: GuestCompiler, storage: HostStorage,
                           timeout: Duration = .seconds(10)) async throws -> [String: Bool] {
        guard !app.manifest.toggles.isEmpty else { return [:] }
        if let set, !app.manifest.toggles.contains(where: { $0.id == set.id }) {
            throw ActionError.notDeclared(set.id)
        }
        let build = try await compiler.build(files: app.togglesBuildFiles(set: set), entry: MiniApp.togglesEntryFile)
        guard let bundle = build.bundle else { throw ActionError.build(build.errors) }
        let policy = app.manifest.policy(storageDirectory: storage.dataDirectory(for: app))
        let tree: ViewTreeNode
        do {
            tree = try await JSXRuntime.renderHeadless(app: bundle, guest: policy, settle: .milliseconds(20), timeout: timeout)
        } catch {
            throw ActionError.failed(String(describing: error))
        }
        policy.flushStorage()
        var states: [String: Bool] = [:]
        for node in tree.all(where: { $0.props["toggleId"] != nil }) {
            if case .string(let id) = node.props["toggleId"], case .bool(let on) = node.props["isOn"] { states[id] = on }
        }
        return states
    }
}
