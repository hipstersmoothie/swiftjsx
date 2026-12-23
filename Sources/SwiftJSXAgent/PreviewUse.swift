import Foundation
import SwiftJSX

/// `use_preview`: taps, typing and the rest, sent to the preview as the events
/// SwiftUI would send. Without it the agent tried a flow by rewriting App.tsx with
/// timers that pressed things for it (Dinner Party: a dozen rewrites in one request,
/// and probe titles written over the person's dinners).
@MainActor
enum PreviewUse {
    struct Message: Error { let text: String }

    /// Does `args["action"]` on `runtime`; says what it did.
    static func perform(_ args: [String: JSON], on runtime: JSXRuntime) -> Result<String, Message> {
        let tree = runtime.viewTree()
        let action = args["action"]?.string ?? "tap"
        var id = args["id"]?.number.map { Int($0) }
        if id == nil, let label = args["label"]?.string, !label.isEmpty, action != "back", action != "close" {
            guard let match = labelled(label, for: action, in: tree) else {
                return .failure(Message(text: "Nothing to \(action) says \"\(label)\". \(usable(in: tree))"))
            }
            id = match.id
        }
        let path = id.flatMap { find($0, in: tree) }
        if let id, path == nil, action != "back" {
            return .failure(Message(text: "There's no view #\(id) now. \(usable(in: tree))"))
        }
        switch action {
        case "tap":
            guard let path else { return .failure(Message(text: "tap needs the view's \"label\" or \"id\". \(usable(in: tree))")) }
            // The view itself, or what it's in (a Text in a Button, a row's HStack).
            for node in path.reversed() {
                for event in ["onPress", "onTapGesture"] where node.props[event] == .bool(true) {
                    runtime.dispatch(node.id, event, event == "onTapGesture" ? ["x": 0, "y": 0] : nil)
                    return .success("Tapped \(describe(node)).")
                }
                if node.type == "Sheet" { break }
            }
            let target = path.last!
            if target.props["onChange"] == .bool(true) {
                return .failure(Message(text: "\(describe(target)) isn't tapped: use action \"type\" or \"set\" for it."))
            }
            return .failure(Message(text: "Nothing happens when \(describe(target)) is tapped: it and the views it's in have no onPress or onTapGesture. \(usable(in: tree))"))
        case "type", "set":
            guard let target = path?.last else { return .failure(Message(text: "\(action) needs the view's \"label\" or \"id\". \(usable(in: tree))")) }
            guard target.props["onChange"] == .bool(true) else {
                return .failure(Message(text: "\(describe(target)) has no onChange, so nothing would hear it."))
            }
            let value: Any
            if action == "type" {
                guard let text = args["text"]?.string ?? args["value"]?.string else { return .failure(Message(text: "type needs \"text\".")) }
                guard ["TextField", "TextEditor", "SecureField"].contains(target.type) else {
                    return .failure(Message(text: "\(describe(target)) isn't a text field: use action \"set\"."))
                }
                value = text
            } else if let bool = args["value"]?.bool {
                value = bool
            } else if let number = args["value"]?.number {
                value = number
            } else if let string = args["value"]?.string {
                // Sent as text by models that keep to the schema.
                value = string == "true" ? true : string == "false" ? false
                    : target.type == "Picker" ? string : Double(string).map { $0 as Any } ?? string
            } else {
                return .failure(Message(text: "set needs \"value\": true/false, a number or a Picker's value."))
            }
            runtime.dispatch(target.id, "onChange", value)
            return .success("Set \(describe(target)) to \(value).")
        case "close":
            let sheet = path?.last { ["Sheet", "Alert", "ConfirmationDialog"].contains($0.type) }
                ?? all(tree).last { ["Sheet", "Alert", "ConfirmationDialog"].contains($0.type) && $0.props["isPresented"] == .bool(true) }
            guard let sheet else { return .failure(Message(text: "No sheet is open.")) }
            runtime.dispatch(sheet.id, "onDismiss")
            if sheet.type == "Sheet" { runtime.dispatch(sheet.id, "onDismissed") }
            return .success("Closed \(describe(sheet)) (as if swiped down).")
        case "back":
            let stacks = (path ?? []).filter { $0.type == "NavigationStack" }
            let stack = stacks.last ?? all(tree).last { $0.type == "NavigationStack" && pages($0) > 1 }
            guard let stack, pages(stack) > 1 else { return .failure(Message(text: "It's on its first screen: there's nothing to go back to.")) }
            runtime.dispatch(stack.id, "onPathChange", pages(stack) - 2)
            return .success("Went back a screen.")
        default:
            return .failure(Message(text: "action is tap, type, set, close or back."))
        }
    }

    /// What a person would call a view: its words (or, for a control with only a symbol, that).
    static func names(_ node: ViewTreeNode) -> [String] {
        var names = ["title", "label", "accessibilityLabel", "placeholder"].compactMap { key -> String? in
            if case .string(let text)? = node.props[key] { text } else { nil }
        }
        if node.type != "Section", node.type != "Screen" { names += all(node).compactMap(\.text) }
        if names.isEmpty {
            names = all(node).flatMap { n in ["systemImage", "systemName"].compactMap { if case .string(let s)? = n.props[$0] { s } else { nil } } }
        }
        return names
    }

    /// The views `action` works on: what's tappable, or what takes a value.
    static func targets(for action: String, in tree: ViewTreeNode) -> [ViewTreeNode] {
        all(tree).filter { node in
            action == "tap" ? node.props["onPress"] == .bool(true) || node.props["onTapGesture"] == .bool(true)
                : node.props["onChange"] == .bool(true) && ["TextField", "TextEditor", "SecureField"].contains(node.type) == (action == "type")
        }
    }

    /// The view that says `label`: exactly, else as part of what it says. In what's on top
    /// (a sheet comes after what it covers).
    static func labelled(_ label: String, for action: String, in tree: ViewTreeNode) -> ViewTreeNode? {
        let wanted = label.lowercased().trimmingCharacters(in: .whitespaces)
        let found = targets(for: action, in: tree)
        return found.last { names($0).contains { $0.lowercased() == wanted } }
            ?? found.last { names($0).contains { $0.lowercased().contains(wanted) } }
    }

    /// What can be used now, so a wrong guess doesn't cost a view_tree.
    static func usable(in tree: ViewTreeNode) -> String {
        let nodes = all(tree).filter { $0.props["onPress"] == .bool(true) || $0.props["onTapGesture"] == .bool(true) || $0.props["onChange"] == .bool(true) }
        guard !nodes.isEmpty else { return "There's nothing on screen to use." }
        let list = nodes.prefix(20).map { "\($0.type) #\($0.id)" + (names($0).first.map { " \"\($0.prefix(30))\"" } ?? "") }
        return "You can use: \(list.joined(separator: ", "))" + (nodes.count > 20 ? ", … (\(nodes.count - 20) more in view_tree)." : ".")
    }

    /// The views from the root to `id`.
    static func find(_ id: Int, in node: ViewTreeNode) -> [ViewTreeNode]? {
        if node.id == id { return [node] }
        for child in node.children {
            if let path = find(id, in: child) { return [node] + path }
        }
        return nil
    }

    static func all(_ node: ViewTreeNode) -> [ViewTreeNode] {
        [node] + node.children.flatMap(all)
    }

    static func pages(_ stack: ViewTreeNode) -> Int {
        stack.children.filter { $0.type == "NavigationPage" }.count
    }

    static func describe(_ node: ViewTreeNode) -> String {
        var label = "\(node.type) #\(node.id)"
        if case .string(let title)? = node.props["title"] { label += " \"\(title)\"" }
        else if let text = node.text ?? all(node).first(where: { $0.type == "Text" })?.text { label += " \"\(text.prefix(40))\"" }
        return label
    }
}
