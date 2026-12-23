import Foundation

// Widget timelines as files: the host app renders them ahead of time (see
// `WidgetRenderer` in SwiftJSXHost) and the widget extension draws them with
// `StaticTreeView`. Both sides share these types, so they live in the engine,
// which the extension links without ever starting JavaScriptCore.

/// What a widget shows over time: one tree per entry, each from its date on.
public struct WidgetTimeline: Codable, Sendable {
    public struct Entry: Codable, Sendable {
        public var date: Date
        public var tree: ViewTreeNode
        /// Drawn edge to edge behind it. Nil: the system's background.
        public var background: ViewTreeNode?
        /// false: the contents go to the widget's edges too. Nil: inside iOS's margins.
        public var margins: Bool?

        public init(date: Date, tree: ViewTreeNode, background: ViewTreeNode? = nil, margins: Bool? = nil) {
            self.date = date
            self.tree = tree
            self.background = background
            self.margins = margins
        }
    }

    public var appID: String
    public var widget: String
    public var family: String
    public var renderedAt: Date
    public var entries: [Entry]
    /// Pictures the trees name ("still:<key>"), as `data:` URLs: each stored once, however many entries show it.
    public var images: [String: String]?
    /// true: rendered where the GPU couldn't be used, so some views are without
    /// their effect until it's rendered again with the app open.
    public var needsPictures: Bool?

    public init(appID: String, widget: String, family: String, renderedAt: Date = Date(), entries: [Entry]) {
        self.appID = appID
        self.widget = widget
        self.family = family
        self.renderedAt = renderedAt
        self.entries = entries
    }
}

/// Where the host leaves widget timelines for the extension (the App Group's
/// container): `widgets/index.json` lists them, each timeline is its own file.
public struct WidgetShelf: Sendable {
    public let root: URL

    public init(root: URL) {
        self.root = root
    }

    /// The shelf in an App Group's container, if this process has the group.
    public init?(appGroup: String) {
        guard let container = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: appGroup) else { return nil }
        root = container.appendingPathComponent("widgets", isDirectory: true)
    }

    /// One widget a gadget offers, for the widget's settings ("Todos: Today").
    public struct Item: Codable, Sendable, Hashable, Identifiable {
        public var appID: String
        public var appName: String
        public var widget: String
        public var title: String
        public var families: [String]
        public var symbol: String?
        public var color: String?
        /// Where the widget's settings list it, if not with the person's own ("Made with gadg.at").
        public var group: String?
        public var id: String { "\(appID)/\(widget)" }

        /// Not one the gadget designed: its icon and name, for a gadget with no widgets.
        /// (Not an identifier, so no gadget's widget can have this id.)
        public static let tile = "@icon"
        public var isTile: Bool { widget == Self.tile }

        /// A gadget's icon as a widget, in every size.
        public static func tile(appID: String, appName: String, symbol: String?, color: String?) -> Item {
            Item(appID: appID, appName: appName, widget: tile, title: appName, families: ["small", "medium", "large"], symbol: symbol, color: color)
        }

        public init(appID: String, appName: String, widget: String, title: String, families: [String], symbol: String?, color: String?, group: String? = nil) {
            self.group = group
            self.appID = appID
            self.appName = appName
            self.widget = widget
            self.title = title
            self.families = families
            self.symbol = symbol
            self.color = color
        }
    }

    public func url(appID: String, widget: String, family: String) -> URL {
        root.appendingPathComponent(appID, isDirectory: true).appendingPathComponent("\(widget).\(family).json")
    }

    public func items() -> [Item] {
        (try? Data(contentsOf: root.appendingPathComponent("index.json")))
            .flatMap { try? JSONDecoder().decode([Item].self, from: $0) } ?? []
    }

    public func setItems(_ items: [Item]) throws {
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        try JSONEncoder().encode(items).write(to: root.appendingPathComponent("index.json"), options: .atomic)
    }

    /// What a widget on the Home Screen shows, by the `Item.id` chosen for it. Only ever the
    /// one chosen: with none, or one whose gadget is gone, it says so. Standing in with another
    /// gadget (the first in the list, say) would give a widget away to whichever was made last.
    /// A gadget whose widgets changed keeps its place with one it has now: its icon gives way
    /// to the first widget designed for it.
    public enum Choice: Sendable, Hashable {
        case item(Item)
        case notChosen
        case gone
    }

    public func choice(_ id: String?) -> Choice {
        guard let id else { return .notChosen }
        let items = items()
        let appID = id.split(separator: "/").first.map(String.init)
        return (items.first { $0.id == id } ?? items.first { $0.appID == appID }).map(Choice.item) ?? .gone
    }

    /// What `item`'s gadget shows in a widget of this size: `item`, or when it doesn't come in
    /// the size, another of the gadget's widgets that does, or its icon.
    public func fitting(_ item: Item, family: String) -> Item {
        if item.families.contains(family) { return item }
        return items().first { $0.appID == item.appID && $0.families.contains(family) }
            ?? .tile(appID: item.appID, appName: item.appName, symbol: item.symbol, color: item.color)
    }

    /// A Shortcuts action a gadget offers, for Control Center's settings
    /// ("Todos: What's Due Today"). Only actions that need no input can be controls.
    public struct ActionItem: Codable, Sendable, Hashable, Identifiable {
        public var appID: String
        public var appName: String
        public var action: String
        public var title: String
        public var symbol: String?
        public var color: String?
        public var id: String { "\(appID)/\(action)" }

        public init(appID: String, appName: String, action: String, title: String, symbol: String?, color: String?) {
            self.appID = appID
            self.appName = appName
            self.action = action
            self.title = title
            self.symbol = symbol
            self.color = color
        }
    }

    public func actions() -> [ActionItem] {
        (try? Data(contentsOf: root.appendingPathComponent("actions.json")))
            .flatMap { try? JSONDecoder().decode([ActionItem].self, from: $0) } ?? []
    }

    public func setActions(_ actions: [ActionItem]) throws {
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        try JSONEncoder().encode(actions).write(to: root.appendingPathComponent("actions.json"), options: .atomic)
    }

    /// A gadget's on/off state for Control Center ("Habits: Drank Water Today"),
    /// as the app last read it.
    public struct ToggleItem: Codable, Sendable, Hashable, Identifiable {
        public var appID: String
        public var appName: String
        public var toggle: String
        public var title: String
        public var symbol: String?
        public var color: String?
        public var isOn: Bool
        public var id: String { "\(appID)/\(toggle)" }

        public init(appID: String, appName: String, toggle: String, title: String, symbol: String?, color: String?, isOn: Bool) {
            self.appID = appID
            self.appName = appName
            self.toggle = toggle
            self.title = title
            self.symbol = symbol
            self.color = color
            self.isOn = isOn
        }
    }

    public func toggles() -> [ToggleItem] {
        (try? Data(contentsOf: root.appendingPathComponent("toggles.json")))
            .flatMap { try? JSONDecoder().decode([ToggleItem].self, from: $0) } ?? []
    }

    public func setToggles(_ toggles: [ToggleItem]) throws {
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        try JSONEncoder().encode(toggles).write(to: root.appendingPathComponent("toggles.json"), options: .atomic)
    }

    /// When to render again: when the first timeline runs out (its last entry
    /// is due), at least `minimum` and at most `maximum` from `now` (data a
    /// widget shows may change without a date in its timeline).
    public func nextRefresh(after now: Date, minimum: TimeInterval = 15 * 60, maximum: TimeInterval = 60 * 60) -> Date {
        let ends = items().flatMap { item in
            item.families.compactMap { timeline(appID: item.appID, widget: item.widget, family: $0)?.entries.map(\.date).max() }
        }
        let soonest = ends.filter { $0 > now }.min() ?? now.addingTimeInterval(maximum)
        return min(max(soonest, now.addingTimeInterval(minimum)), now.addingTimeInterval(maximum))
    }

    /// The gadgets with a timeline to render again now that the app is open (`needsPictures`).
    public func needingPictures() -> Set<String> {
        Set(items().filter { item in
            item.families.contains { timeline(appID: item.appID, widget: item.widget, family: $0)?.needsPictures == true }
        }.map(\.appID))
    }

    public func timeline(appID: String, widget: String, family: String) -> WidgetTimeline? {
        (try? Data(contentsOf: url(appID: appID, widget: widget, family: family)))
            .flatMap { try? JSONDecoder().decode(WidgetTimeline.self, from: $0) }
    }

    public func save(_ timeline: WidgetTimeline) throws {
        let url = url(appID: timeline.appID, widget: timeline.widget, family: timeline.family)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try JSONEncoder().encode(timeline).write(to: url, options: .atomic)
    }

    /// Forgets the timelines of gadgets that aren't in `appIDs` any more.
    public func prune(keeping appIDs: Set<String>) {
        let folders = (try? FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: [.isDirectoryKey])) ?? []
        for folder in folders where folder.hasDirectoryPath && !appIDs.contains(folder.lastPathComponent) {
            try? FileManager.default.removeItem(at: folder)
        }
    }
}
