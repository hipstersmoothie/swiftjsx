import Foundation
import SwiftJSX
import SwiftJSXCompiler

// Live Activities, drawn ahead of time like widgets. A gadget declares them in
// manifest.json and exports how each looks from `main`:
//
//     // manifest.json: "liveActivities": [{ "id": "timer", "title": "Cooking Timer" }]
//     export const liveActivities = defineLiveActivities({
//       timer: { render: (props) => …, compactTrailing: (props) => … },
//     });
//
// `startLiveActivity("timer", props)` in the gadget asks the host, which
// renders each place headless in the gadget's sandbox and hands ActivityKit
// the trees (`LiveActivityContent`); the widget extension draws them.

/// A Live Activity a gadget can start (`manifest.json` → `liveActivities`).
public struct LiveActivityDeclaration: Codable, Sendable, Hashable {
    /// Its key in the `liveActivities` export ("timer").
    public var id: String
    /// What it is, for the person ("Cooking Timer").
    public var title: String

    public init(id: String, title: String) {
        self.id = id
        self.title = title
    }

    static func problems(_ activities: [LiveActivityDeclaration]) -> [String] {
        var out: [String] = []
        var seen: Set<String> = []
        for activity in activities {
            if activity.id.isEmpty || !activity.id.allSatisfy({ $0.isLetter || $0.isNumber || $0 == "_" }) || activity.id.first!.isNumber {
                out.append("liveActivities: \"\(activity.id)\" must be an identifier (letters, digits, _), the key in `export const liveActivities = { \(activity.id.isEmpty ? "timer" : activity.id): … }`")
            }
            if !seen.insert(activity.id).inserted { out.append("liveActivities: \"\(activity.id)\" is declared twice") }
            if activity.title.trimmingCharacters(in: .whitespaces).isEmpty { out.append("liveActivities: \"\(activity.id)\" needs a title") }
        }
        if activities.count > 4 { out.append("liveActivities: at most 4") }
        return out
    }
}

extension MiniApp {
    /// The file the host adds to draw a Live Activity.
    public static let activityEntryFile = "__activity.tsx"

    /// `sources` plus an entry that draws `activity` with `propsJSON` in each
    /// place it defines, one child of the root per place.
    public func activityBuildFiles(activity: String, propsJSON: String) -> [String: String] {
        var files = sources
        let main = "./" + manifest.main.replacingOccurrences(of: #"\.tsx?$"#, with: "", options: .regularExpression)
        let missing = "\(manifest.main) must export the Live Activity: export const liveActivities = defineLiveActivities({ \(activity): { render: (props) => <HStack>…</HStack> } })"
        files[Self.activityEntryFile] = """
        import { render, ZStack } from "swiftjsx";
        import * as main from \(String(reflecting: main));
        const spec = ((main as any).liveActivities ?? {})[\(String(reflecting: activity))];
        const places: Record<string, any> = typeof spec === "function" ? { lockScreen: spec } : {
          lockScreen: spec?.render, compactLeading: spec?.compactLeading, compactTrailing: spec?.compactTrailing, minimal: spec?.minimal,
        };
        if (typeof places.lockScreen !== "function") throw new Error(\(String(reflecting: missing)));
        const props = JSON.parse(\(String(reflecting: propsJSON)));
        render(<>{Object.keys(places).filter((place) => typeof places[place] === "function").map((place) => {
          const Place = places[place];
          return (
            <ZStack key={place} {...({ activityPlace: place } as any)}>
              <Place {...props} place={place} />
            </ZStack>
          );
        })}</>);
        """
        return files
    }
}

public enum LiveActivityError: Error, CustomStringConvertible {
    case notDeclared(String)
    case build([Diagnostic])
    case render(String)
    case tooBig(Int)

    public var description: String {
        switch self {
        case .notDeclared(let id): "manifest.json doesn't declare a Live Activity \"\(id)\" (add it to \"liveActivities\")"
        case .build(let errors): errors.map(\.description).joined(separator: "\n")
        case .render(let message): message
        case .tooBig(let size):
            "the Live Activity's drawing is \(size) bytes packed, over the \(LiveActivityContent.packedBudget) that fit: draw less (fewer views, shorter text)"
        }
    }
}

@MainActor
public enum LiveActivityRenderer {
    /// Draws `activity` with `propsJSON` (a JSON object) in `app`'s sandbox.
    public static func render(_ app: MiniApp, activity: String, propsJSON: String,
                              compiler: GuestCompiler, storage: HostStorage,
                              timeout: Duration = .seconds(5)) async throws -> LiveActivityContent {
        guard app.manifest.liveActivities.contains(where: { $0.id == activity }) else { throw LiveActivityError.notDeclared(activity) }
        let props = (try? JSONSerialization.jsonObject(with: Data(propsJSON.utf8))) is [String: Any] ? propsJSON : "{}"
        let build = try await compiler.build(files: app.activityBuildFiles(activity: activity, propsJSON: props),
                                             entry: MiniApp.activityEntryFile)
        guard let bundle = build.bundle else { throw LiveActivityError.build(build.errors) }
        let policy = app.manifest.policy(storageDirectory: storage.dataDirectory(for: app))
        let root: ViewTreeNode
        do {
            root = try await JSXRuntime.renderHeadless(app: bundle, guest: policy, timeout: timeout)
        } catch {
            throw LiveActivityError.render(String(describing: error))
        }
        var places: [String: ViewTreeNode] = [:]
        for child in root.children {
            var tree = child
            guard case .string(let place) = tree.props.removeValue(forKey: "activityPlace") else { continue }
            places[place] = tree.compacted()
        }
        guard let lockScreen = places["lockScreen"] else { throw LiveActivityError.render("the Live Activity drew nothing") }
        let content = LiveActivityContent(lockScreen: lockScreen, compactLeading: places["compactLeading"],
                                          compactTrailing: places["compactTrailing"], minimal: places["minimal"])
        let size = try content.packed().count
        guard size <= LiveActivityContent.packedBudget else { throw LiveActivityError.tooBig(size) }
        return content
    }
}

extension ViewTreeNode {
    /// Without what only matters on the screen it was rendered on (frames),
    /// with small ids, so it packs small.
    func compacted() -> ViewTreeNode {
        var next = 1
        func visit(_ node: ViewTreeNode) -> ViewTreeNode {
            var copy = node
            copy.id = next
            next += 1
            copy.frame = nil
            copy.children = node.children.map(visit)
            return copy
        }
        return visit(self)
    }
}
