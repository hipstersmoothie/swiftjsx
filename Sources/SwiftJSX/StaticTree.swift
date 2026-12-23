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
        case .string(let s):
            s.hasPrefix(Self.dateMark) ? (try? Self.dateFormat.parse(String(s.dropFirst(Self.dateMark.count)))) ?? s : s
        case .array(let a): a.map(\.propValue)
        case .object(let o): o.mapValues(\.propValue)
        }
    }
}

extension Node {
    /// A node (and its subtree) rebuilt from data, detached from any runtime.
    /// `images`: a timeline's shared pictures, put back where the tree names one.
    static func rebuilt(from tree: ViewTreeNode, images: [String: String] = [:]) -> Node {
        func value(_ prop: JSONValue) -> Any {
            images.isEmpty ? prop.propValue : prop.mapStrings { text in
                text.hasPrefix(WidgetTimeline.reference) ? images[String(text.dropFirst(WidgetTimeline.reference.count))] ?? text : text
            }.propValue
        }
        let node = tree.type == "#text"
            ? Node(id: tree.id, type: "#text", text: tree.text ?? "")
            : Node(id: tree.id, type: tree.type, props: tree.props.mapValues(value))
        for subtree in tree.children {
            let child = rebuilt(from: subtree, images: images)
            child.parent = node
            node.children.append(child)
        }
        node.updateDecorated()
        return node
    }
}

/// Builds the button for a `<WidgetButton intent>` (its `intent` prop, and the
/// label): in a widget, `Button(intent:)` with an App Intent that runs it.
public typealias IntentButtonBuilder = @MainActor (_ intent: [String: Any], _ label: AnyView) -> AnyView

extension EnvironmentValues {
    @Entry var intentButton: IntentButtonBuilder? = nil
}

/// Draws a `ViewTreeNode` (its children, like `ReactView` draws its root's)
/// without a runtime: for widgets, whose extension never starts JavaScriptCore.
/// Views that need a runtime or the network (web views, video, remote images
/// not yet cached) draw empty, and nothing uses a shader (see WidgetStills.swift). Buttons do nothing, except `<WidgetButton>`s
/// when there's an `intentButton` builder.
public struct StaticTreeView: View {
    private let root: Node
    private let intentButton: IntentButtonBuilder?
    private let drawing: StaticDrawing

    /// `images`: the pictures of the timeline the tree is from (`WidgetTimeline.images`).
    public init(_ tree: ViewTreeNode, images: [String: String]? = nil, intentButton: IntentButtonBuilder? = nil) {
        root = Node.rebuilt(from: tree, images: images ?? [:])
        self.intentButton = intentButton
        drawing = .archived
    }

    init(_ tree: ViewTreeNode, drawing: StaticDrawing) {
        root = Node.rebuilt(from: tree)
        intentButton = nil
        self.drawing = drawing
    }

    public var body: some View {
        ZStack { Children(node: root) }
            .environment(\.intentButton, intentButton)
            .environment(\.staticDrawing, drawing)
    }
}
