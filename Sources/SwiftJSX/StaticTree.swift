import SwiftUI

// Drawing a view tree with no JavaScript: what a widget extension does with
// the timelines the host renders ahead of time (`renderHeadless`, then
// `ViewTreeNode` as JSON in the App Group). The same `NodeView` draws it, so it
// looks exactly like the app; events have nowhere to go and do nothing.

extension JSONValue {
    /// The value as the bridge hands props to nodes (NSNumber, String, arrays, dictionaries).
    var propValue: Any {
        switch self {
        case .null: NSNull()
        case .bool(let b): NSNumber(value: b)
        case .number(let n): NSNumber(value: n)
        case .string(let s): s
        case .array(let a): a.map(\.propValue)
        case .object(let o): o.mapValues(\.propValue)
        }
    }
}

extension Node {
    /// A node (and its subtree) rebuilt from data, detached from any runtime.
    static func rebuilt(from tree: ViewTreeNode) -> Node {
        let node = tree.type == "#text"
            ? Node(id: tree.id, type: "#text", text: tree.text ?? "")
            : Node(id: tree.id, type: tree.type, props: tree.props.mapValues(\.propValue))
        for subtree in tree.children {
            let child = rebuilt(from: subtree)
            child.parent = node
            node.children.append(child)
        }
        node.updateDecorated()
        return node
    }
}

/// Draws a `ViewTreeNode` (its children, like `ReactView` draws its root's)
/// without a runtime: for widgets, whose extension never starts JavaScriptCore.
/// Views that need a runtime or the network (web views, video, remote images
/// not yet cached) draw empty.
public struct StaticTreeView: View {
    private let root: Node

    public init(_ tree: ViewTreeNode) {
        root = Node.rebuilt(from: tree)
    }

    public var body: some View {
        ZStack { Children(node: root) }
    }
}
