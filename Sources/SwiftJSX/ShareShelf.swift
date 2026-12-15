import Foundation

// "Send to…" a gadget from the share sheet. The share extension can't run a
// gadget (its storage is the app's), so it leaves what was shared in the App
// Group's inbox; the app hands each item to the gadget's `share` handler the
// next time it runs (launch, coming to the front, a background refresh).

/// Something shared to a gadget.
public struct SharedItem: Codable, Sendable, Hashable, Identifiable {
    public var id: String
    /// The gadget it's for.
    public var appID: String
    public var text: String?
    public var url: String?
    /// The page's or item's title, when the sharing app gave one.
    public var title: String?
    public var date: Date

    public init(id: String = UUID().uuidString, appID: String, text: String? = nil, url: String? = nil, title: String? = nil, date: Date = Date()) {
        self.id = id
        self.appID = appID
        self.text = text
        self.url = url
        self.title = title
        self.date = date
    }
}

/// The App Group folder the share extension and the app share:
/// `share/targets.json` (gadgets that accept things) and `share/inbox/*.json`.
public struct ShareShelf: Sendable {
    public let root: URL

    public init(root: URL) {
        self.root = root
    }

    public init?(appGroup: String) {
        guard let container = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: appGroup) else { return nil }
        root = container.appendingPathComponent("share", isDirectory: true)
    }

    /// A gadget that accepts shared things, for the share sheet's list.
    public struct Target: Codable, Sendable, Hashable, Identifiable {
        public var appID: String
        public var appName: String
        /// What it says it does ("Add to Todos").
        public var title: String
        /// "text", "url".
        public var accepts: [String]
        public var symbol: String?
        public var color: String?
        public var id: String { appID }

        public init(appID: String, appName: String, title: String, accepts: [String], symbol: String?, color: String?) {
            self.appID = appID
            self.appName = appName
            self.title = title
            self.accepts = accepts
            self.symbol = symbol
            self.color = color
        }
    }

    private var targetsURL: URL { root.appendingPathComponent("targets.json") }
    private var inbox: URL { root.appendingPathComponent("inbox", isDirectory: true) }

    public func targets() -> [Target] {
        (try? Data(contentsOf: targetsURL)).flatMap { try? JSONDecoder().decode([Target].self, from: $0) } ?? []
    }

    public func setTargets(_ targets: [Target]) throws {
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        try JSONEncoder().encode(targets).write(to: targetsURL, options: .atomic)
    }

    /// Leaves `item` for the app (the share extension).
    public func send(_ item: SharedItem) throws {
        try FileManager.default.createDirectory(at: inbox, withIntermediateDirectories: true)
        try JSONEncoder().encode(item).write(to: inbox.appendingPathComponent("\(item.id).json"), options: .atomic)
    }

    /// What's waiting, oldest first.
    public func waiting() -> [SharedItem] {
        let files = (try? FileManager.default.contentsOfDirectory(at: inbox, includingPropertiesForKeys: nil)) ?? []
        return files.filter { $0.pathExtension == "json" }
            .compactMap { (try? Data(contentsOf: $0)).flatMap { try? JSONDecoder().decode(SharedItem.self, from: $0) } }
            .sorted { $0.date < $1.date }
    }

    /// Takes an item out of the inbox (handed over, or given up on).
    public func remove(_ item: SharedItem) {
        try? FileManager.default.removeItem(at: inbox.appendingPathComponent("\(item.id).json"))
    }
}
