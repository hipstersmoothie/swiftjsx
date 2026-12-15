import Foundation

// Live Activities, drawn like widgets: the host app renders a gadget's
// activity headless (in its sandbox) and hands ActivityKit the trees; the
// widget extension draws them with `StaticTreeView` and never runs
// JavaScript. ActivityKit caps an activity's dynamic data at 4 KB, so the
// trees travel compressed (`packed`), which also works without an App Group.

/// What a Live Activity shows, in each of its places.
public struct LiveActivityContent: Codable, Sendable, Equatable {
    /// The Lock Screen banner (and the bottom of the expanded Dynamic Island).
    public var lockScreen: ViewTreeNode
    /// The Dynamic Island's left and right halves (compact), also the expanded one's sides.
    public var compactLeading: ViewTreeNode?
    public var compactTrailing: ViewTreeNode?
    /// The Dynamic Island's small circle, when another activity shares it.
    public var minimal: ViewTreeNode?

    public init(lockScreen: ViewTreeNode, compactLeading: ViewTreeNode? = nil, compactTrailing: ViewTreeNode? = nil, minimal: ViewTreeNode? = nil) {
        self.lockScreen = lockScreen
        self.compactLeading = compactLeading
        self.compactTrailing = compactTrailing
        self.minimal = minimal
    }

    /// The places a gadget can draw, by the name its render function gets.
    public static let places = ["lockScreen", "compactLeading", "compactTrailing", "minimal"]

    /// ActivityKit's limit on an activity's dynamic data (bytes).
    public static let maxPackedSize = 4096
    /// What `packed` may use, leaving room for ActivityKit's own encoding of the state.
    public static let packedBudget = 3200

    /// The content as compressed JSON (zlib), for an activity's content state.
    public func packed() throws -> Data {
        let json = try JSONEncoder().encode(self)
        return try (json as NSData).compressed(using: .zlib) as Data
    }

    public init(packed data: Data) throws {
        let json = try (data as NSData).decompressed(using: .zlib) as Data
        self = try JSONDecoder().decode(LiveActivityContent.self, from: json)
    }
}
