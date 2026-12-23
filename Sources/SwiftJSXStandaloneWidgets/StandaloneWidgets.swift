#if os(iOS)
import ActivityKit
import SwiftJSX
import SwiftUI
import WidgetKit

// The widget extension of a gadget that left gadg.at (`StandaloneExport` writes its Xcode
// project). As in gadg.at, the extension never runs JavaScript: the app draws the widgets
// ahead of time into the App Group, and this shows them.

/// What the app and its widget extension share.
public enum StandaloneShelf {
    /// The App Group both are in: `GadgetAppGroup` in each one's Info.plist.
    public static let appGroup = Bundle.main.object(forInfoDictionaryKey: "GadgetAppGroup") as? String

    /// The timelines, or nil when the app has no App Group (it has no widgets, or the
    /// capability isn't set up in Xcode yet).
    public static var widgets: WidgetShelf? { appGroup.flatMap { $0.isEmpty ? nil : WidgetShelf(appGroup: $0) } }

    /// The WidgetKit kind of one of the gadget's widgets, toggles or actions.
    public static func kind(_ id: String) -> String { "gadget.\(id)" }

    /// What the app last read for one of the gadget's Control Center toggles.
    public static func isOn(_ toggle: String) -> Bool {
        widgets?.toggles().first { $0.toggle == toggle }?.isOn ?? false
    }
}

public struct StandaloneEntry: TimelineEntry {
    public var date: Date
    var tree: ViewTreeNode?
    var background: ViewTreeNode?
    var margins = true
    var images: [String: String]?
}

/// The timeline the app drew for one of the gadget's widgets.
public struct StandaloneProvider: TimelineProvider {
    let widget: String

    public init(widget: String) { self.widget = widget }

    public func placeholder(in context: Context) -> StandaloneEntry { StandaloneEntry(date: Date()) }

    public func getSnapshot(in context: Context, completion: @escaping (StandaloneEntry) -> Void) {
        completion(entries(context.family)[0])
    }

    public func getTimeline(in context: Context, completion: @escaping (Timeline<StandaloneEntry>) -> Void) {
        // The app reloads timelines when the gadget's data may have changed.
        completion(Timeline(entries: entries(context.family), policy: .never))
    }

    /// From now on (the entry that's current first). Never empty.
    private func entries(_ family: WidgetFamily) -> [StandaloneEntry] {
        let name = family == .systemMedium ? "medium" : family == .systemLarge ? "large" : "small"
        guard let shelf = StandaloneShelf.widgets,
              let appID = shelf.items().first(where: { $0.widget == widget })?.appID,
              let timeline = shelf.timeline(appID: appID, widget: widget, family: name), !timeline.entries.isEmpty
        else { return [StandaloneEntry(date: Date())] }
        let now = Date()
        var list = timeline.entries.map {
            StandaloneEntry(date: $0.date, tree: $0.tree, background: $0.background, margins: $0.margins ?? true, images: timeline.images)
        }
        if let current = list.lastIndex(where: { $0.date <= now }) {
            list[current].date = now
            list.removeFirst(current)
        }
        return list
    }
}

/// One entry, drawn. `button` makes the widget's buttons (`<WidgetButton>`): App Intents have
/// to be compiled into the app and the extension themselves, so the project has them.
public struct StandaloneWidgetView: View {
    let entry: StandaloneEntry
    let button: @MainActor (_ action: String, _ argsJSON: String, _ label: AnyView) -> AnyView
    @Environment(\.widgetContentMargins) private var margins

    public init(entry: StandaloneEntry, button: @escaping @MainActor (_ action: String, _ argsJSON: String, _ label: AnyView) -> AnyView) {
        self.entry = entry
        self.button = button
    }

    public var body: some View {
        Group {
            if let tree = entry.tree {
                StaticTreeView(tree, images: entry.images) { intent, label in
                    let args = (intent["args"] as? [String: Any])
                        .flatMap { try? JSONSerialization.data(withJSONObject: $0) }
                        .map { String(decoding: $0, as: UTF8.self) } ?? "{}"
                    return button(intent["action"] as? String ?? "", args, label)
                }
            } else {
                Text("Open the app once to fill this in.")
                    .font(.caption).foregroundStyle(.secondary).multilineTextAlignment(.center)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding(entry.margins ? margins : EdgeInsets())
        .containerBackground(for: .widget) {
            if let background = entry.background {
                StaticTreeView(background, images: entry.images)
            } else {
                Rectangle().fill(.background)
            }
        }
    }
}

/// The gadget's Live Activities, as ActivityKit knows them.
public struct StandaloneActivityAttributes: ActivityAttributes {
    public struct ContentState: Codable, Hashable, Sendable {
        /// The drawing (`LiveActivityContent`), compressed to fit ActivityKit's 4 KB.
        public var packed: Data
        /// The props it was drawn from, so the gadget can list its activities.
        public var props: String

        public init(packed: Data, props: String) {
            self.packed = packed
            self.props = props
        }
    }

    /// Which of the gadget's activities ("timer").
    public var activity: String
    public var name: String
    public var symbol: String

    public init(activity: String, name: String, symbol: String) {
        self.activity = activity
        self.name = name
        self.symbol = symbol
    }
}

/// Draws the gadget's Live Activities from what the app rendered.
public struct StandaloneLiveActivity: Widget {
    public init() {}

    public var body: some WidgetConfiguration {
        ActivityConfiguration(for: StandaloneActivityAttributes.self) { context in
            Group {
                if let content = try? LiveActivityContent(packed: context.state.packed) {
                    StaticTreeView(content.lockScreen)
                } else {
                    Label(context.attributes.name, systemImage: context.attributes.symbol)
                }
            }
            .padding(16)
        } dynamicIsland: { context in
            let content = try? LiveActivityContent(packed: context.state.packed)
            let icon = Image(systemName: context.attributes.symbol).foregroundStyle(.tint)
            return DynamicIsland {
                DynamicIslandExpandedRegion(.leading) {
                    if let tree = content?.compactLeading { StaticTreeView(tree) } else { icon }
                }
                DynamicIslandExpandedRegion(.trailing) {
                    if let tree = content?.compactTrailing { StaticTreeView(tree) }
                }
                DynamicIslandExpandedRegion(.bottom) {
                    if let tree = content?.lockScreen { StaticTreeView(tree) }
                }
            } compactLeading: {
                if let tree = content?.compactLeading { StaticTreeView(tree) } else { icon }
            } compactTrailing: {
                if let tree = content?.compactTrailing { StaticTreeView(tree) }
            } minimal: {
                if let tree = content?.minimal { StaticTreeView(tree) } else { icon }
            }
        }
    }
}
#endif
