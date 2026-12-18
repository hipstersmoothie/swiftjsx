import Foundation
import SwiftJSX
import SwiftJSXCompiler

// Widgets, rendered ahead of time. A gadget declares its widgets in
// manifest.json and exports them from `main`:
//
//     // manifest.json: "widgets": [{ "id": "today", "title": "Today", "families": ["small", "medium"] }]
//     export const widgets = {
//       today: {
//         render: ({ family, date }) => <VStack>…</VStack>,
//         // Optional: several entries for later times (otherwise one, now).
//         background: ({ date }) => <MeshGradient … />, // optional, edge to edge
//         timeline: async ({ family, now }) => [{ date: now, props: { … } }, …],
//       },
//     };
//
// The host runs that in the gadget's own sandbox (its storage, its network
// hosts), renders each entry headless to a `ViewTreeNode`, and writes the
// timeline where the widget extension reads it. The extension never runs
// JavaScript: it draws the trees with `StaticTreeView`. That keeps it far
// inside a widget extension's memory limit whatever JavaScriptCore costs.

/// A widget a gadget offers (`manifest.json` → `widgets`).
public struct WidgetDeclaration: Codable, Sendable, Hashable {
    /// Its key in the `widgets` export ("today").
    public var id: String
    /// What the widget gallery and the widget's settings call it.
    public var title: String
    public var description: String?
    /// "small", "medium", "large".
    public var families: [String]

    public init(id: String, title: String, description: String? = nil, families: [String] = ["small"]) {
        self.id = id
        self.title = title
        self.description = description
        self.families = families
    }

    public static let familyNames = ["small", "medium", "large"]

    static func problems(_ widgets: [WidgetDeclaration]) -> [String] {
        var out: [String] = []
        var seen: Set<String> = []
        for widget in widgets {
            if widget.id.isEmpty || !widget.id.allSatisfy({ $0.isLetter || $0.isNumber || $0 == "_" }) || widget.id.first!.isNumber {
                out.append("widgets: \"\(widget.id)\" must be an identifier (letters, digits, _), the key in `export const widgets = { \(widget.id.isEmpty ? "today" : widget.id): … }`")
            }
            if !seen.insert(widget.id).inserted { out.append("widgets: \"\(widget.id)\" is declared twice") }
            if widget.title.trimmingCharacters(in: .whitespaces).isEmpty { out.append("widgets: \"\(widget.id)\" needs a title") }
            if widget.families.isEmpty { out.append("widgets: \"\(widget.id)\" needs families, some of \"small\", \"medium\", \"large\"") }
            for family in widget.families where !familyNames.contains(family) {
                out.append("widgets: \"\(widget.id)\" family \"\(family)\" must be \"small\", \"medium\" or \"large\"")
            }
        }
        if widgets.count > 8 { out.append("widgets: at most 8") }
        return out
    }

    /// A widget's size in points on a phone `screenWidth` points wide (what
    /// the render tells the gadget; the extension lays the tree out again at
    /// the real size).
    public static func size(family: String, screenWidth: Double) -> (width: Double, height: Double) {
        let (small, wide, large): (Double, Double, Double) =
            screenWidth >= 430 ? (170, 364, 382) : screenWidth >= 393 ? (158, 338, 354) : (155, 329, 345)
        switch family {
        case "medium": return (wide, small)
        case "large": return (wide, large)
        default: return (small, small)
        }
    }
}

extension MiniApp {
    /// The file the host adds to render a widget's timeline.
    public static let widgetEntryFile = "__widget.tsx"

    /// `sources` plus an entry that renders `widget`'s timeline for `family`:
    /// one child of the root per entry, its date in `widgetDate` (and one with
    /// its `widgetBackground`), each in a frame the size the widget gives it.
    public func widgetBuildFiles(widget: String, family: String, width: Double, height: Double) -> [String: String] {
        var files = sources
        let main = "./" + manifest.main.replacingOccurrences(of: #"\.tsx?$"#, with: "", options: .regularExpression)
        let missing = "\(manifest.main) must export the widget: export const widgets = { \(widget): { render: (props) => <VStack>…</VStack> } }"
        files[Self.widgetEntryFile] = """
        import { render, ZStack } from "swiftjsx";
        import * as main from \(String(reflecting: main));
        const spec = ((main as any).widgets ?? {})[\(String(reflecting: widget))];
        const Widget = typeof spec === "function" ? spec : spec?.render;
        if (typeof Widget !== "function") throw new Error(\(String(reflecting: missing)));
        const timeline = typeof spec === "function" ? undefined : spec.timeline;
        const context = { family: \(String(reflecting: family)), width: \(width), height: \(height), now: new Date() };
        (async () => {
          const raw = timeline ? await timeline(context) : undefined;
          const list = Array.isArray(raw) && raw.length > 0 ? raw : [{ date: context.now }];
          const entries = list.slice(0, \(WidgetRenderer.maxEntries)).map((entry: any) => ({
            date: new Date(entry?.date ?? context.now), props: entry?.props ?? {},
          }));
          const Background = typeof spec === "function" ? undefined : spec.background;
          const margins = typeof spec === "function" || spec.margins !== false;
          const inset = margins ? \(WidgetTimeline.margin * 2) : 0;
          const full = { maxWidth: "infinity", maxHeight: "infinity" } as const;
          render(<>
            {Background == null ? null : entries.map((entry, i) => (
              <ZStack key={`background${i}`} frame={{ width: context.width, height: context.height }} {...({ widgetBackground: i } as any)}>
                {typeof Background === "function" ? <Background {...context} {...entry.props} date={entry.date} /> : <ZStack frame={full} background={Background} />}
              </ZStack>
            ))}
            {entries.map((entry, i) => (
              <ZStack key={i} frame={{ width: context.width - inset, height: context.height - inset }}
                {...({ widgetDate: entry.date.getTime(), widgetIndex: i, widgetMargins: margins } as any)}>
                <Widget {...context} {...entry.props} date={entry.date} />
              </ZStack>
            ))}
          </>);
        })().catch((error) => setTimeout(() => { throw error; }));
        """
        return files
    }
}

extension MiniApp {
    /// The file the host adds to run a widget button's action.
    public static let widgetActionFile = "__widgetaction.tsx"

    /// `sources` plus an entry that runs `widgets[widget].actions[action](args)`
    /// and then renders a marker (so the headless run knows it's done).
    public func widgetActionBuildFiles(widget: String, action: String, argsJSON: String) -> [String: String] {
        var files = sources
        let main = "./" + manifest.main.replacingOccurrences(of: #"\.tsx?$"#, with: "", options: .regularExpression)
        let missing = "\(manifest.main) must export the action: export const widgets = { \(widget): { render, actions: { \(action): (args) => { … } } } }"
        files[Self.widgetActionFile] = """
        import { render, Text } from "swiftjsx";
        import * as main from \(String(reflecting: main));
        const spec = ((main as any).widgets ?? {})[\(String(reflecting: widget))];
        const action = typeof spec === "object" && spec ? (spec.actions ?? {})[\(String(reflecting: action))] : undefined;
        if (typeof action !== "function") throw new Error(\(String(reflecting: missing)));
        (async () => {
          await action(JSON.parse(\(String(reflecting: argsJSON))));
          render(<Text>done</Text>);
        })().catch((error) => setTimeout(() => { throw error; }));
        """
        return files
    }
}

public enum WidgetRenderError: Error, CustomStringConvertible {
    case notDeclared(String)
    case build([Diagnostic])
    case render(String)

    public var description: String {
        switch self {
        case .notDeclared(let id): "manifest.json doesn't declare a widget \"\(id)\""
        case .build(let errors): errors.map(\.description).joined(separator: "\n")
        case .render(let message): message
        }
    }
}

/// Renders gadgets' widget timelines (in the host app, ahead of time).
@MainActor
public enum WidgetRenderer {
    /// Entries per timeline, at most.
    public nonisolated static let maxEntries = 24

    /// Builds and runs `widget`'s timeline for `family` in `app`'s sandbox and
    /// returns each entry as a tree that draws with nothing running.
    /// - `previous`: the timeline it replaces, whose pictures of effects are used again.
    /// - `drawsEffects`: false when the app is in the background, where it can't
    ///   use the GPU: views with a shader effect it has no picture of go without.
    public static func render(_ app: MiniApp, widget: String, family: String, screenWidth: Double = 402,
                              compiler: GuestCompiler, storage: HostStorage,
                              previous: WidgetTimeline? = nil, drawsEffects: Bool = true,
                              timeout: Duration = .seconds(5)) async throws -> WidgetTimeline {
        guard app.manifest.widgets.contains(where: { $0.id == widget }) else { throw WidgetRenderError.notDeclared(widget) }
        let size = WidgetDeclaration.size(family: family, screenWidth: screenWidth)
        let build = try await compiler.build(files: app.widgetBuildFiles(widget: widget, family: family, width: size.width, height: size.height),
                                             entry: MiniApp.widgetEntryFile)
        guard let bundle = build.bundle else { throw WidgetRenderError.build(build.errors) }
        let policy = app.manifest.policy(storageDirectory: storage.dataDirectory(for: app))
        let root: ViewTreeNode
        do {
            root = try await JSXRuntime.renderHeadless(app: bundle, guest: policy, timeout: timeout,
                                                        sceneSnapshots: CGSize(width: size.width, height: size.height))
        } catch {
            throw WidgetRenderError.render(String(describing: error))
        }
        let now = Date()
        var backgrounds: [Int: ViewTreeNode] = [:]
        for child in root.children {
            var tree = child
            guard case .number(let index) = tree.props.removeValue(forKey: "widgetBackground") else { continue }
            tree.props["frame"] = nil
            backgrounds[Int(index)] = tree
        }
        // The entries are the root's children that carry a date (the runtime adds others, like its portal).
        let entries = root.children.compactMap { child -> WidgetTimeline.Entry? in
            var tree = child
            guard case .number(let ms) = tree.props.removeValue(forKey: "widgetDate") else { return nil }
            // The frame was for drawing ahead of time: the widget has its own size.
            tree.props["frame"] = nil
            let index = tree.props.removeValue(forKey: "widgetIndex"), margins = tree.props.removeValue(forKey: "widgetMargins")
            var background: ViewTreeNode?
            if case .number(let i) = index { background = backgrounds[Int(i)] }
            return WidgetTimeline.Entry(date: Date(timeIntervalSince1970: ms / 1000), tree: tree, background: background,
                                        margins: margins == .bool(false) ? false : nil)
        }.sorted { $0.date < $1.date }
        var timeline = WidgetTimeline(appID: app.id, widget: widget, family: family, renderedAt: now, entries: entries)
        timeline.bakeEffects(width: size.width, height: size.height, reusing: previous, draws: drawsEffects)
        return timeline
    }

    /// Runs a widget button's action (`<WidgetButton intent={{ action, args }}>`)
    /// in `app`'s sandbox, and saves what it stored. The caller re-renders the
    /// gadget's widgets afterwards.
    public static func perform(_ app: MiniApp, widget: String, action: String, argsJSON: String = "{}",
                               compiler: GuestCompiler, storage: HostStorage,
                               timeout: Duration = .seconds(5)) async throws {
        guard app.manifest.widgets.contains(where: { $0.id == widget }) else { throw WidgetRenderError.notDeclared(widget) }
        let args = (try? JSONSerialization.jsonObject(with: Data(argsJSON.utf8))) is [String: Any] ? argsJSON : "{}"
        let build = try await compiler.build(files: app.widgetActionBuildFiles(widget: widget, action: action, argsJSON: args),
                                             entry: MiniApp.widgetActionFile)
        guard let bundle = build.bundle else { throw WidgetRenderError.build(build.errors) }
        let policy = app.manifest.policy(storageDirectory: storage.dataDirectory(for: app))
        do {
            _ = try await JSXRuntime.renderHeadless(app: bundle, guest: policy, settle: .milliseconds(20), timeout: timeout)
        } catch {
            throw WidgetRenderError.render(String(describing: error))
        }
        policy.flushStorage()
    }
}
