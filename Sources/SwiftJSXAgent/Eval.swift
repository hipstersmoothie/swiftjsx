import Foundation
import SwiftJSX
import SwiftJSXHost

/// One prompt of the agent's eval set (evals/agent/prompts.json) and how to
/// grade what the agent made. The Mac runner (AgentEval) and the host's
/// `--agent-eval` run both use it.
public struct EvalPrompt: Decodable, Sendable {
    public let id: String
    public let prompt: String
    /// What the person says next, one request each, in the same chat (evals/agent/chats.json).
    public var then: [String]?
    public let expect: Expect

    public struct Expect: Decodable, Sendable {
        /// Each entry: node types, "A|B" for either, that must be on screen.
        public var nodes: [String]?
        /// At least one of these must appear (case-insensitive) in the view tree.
        public var anyText: [String]?
        /// A host the manifest must declare.
        public var network: String?
        /// A Home Screen widget it must have, rendered in every family it declares.
        public var widget: WidgetExpect?
        /// A Shortcuts action it must have that takes text: run with this input, it must say something.
        public var actionInput: String?
        /// It keeps its data with useCollection, over types (or a lexicon) in the manifest.
        public var data: Bool?
        /// A lexicon the manifest must declare (any access).
        public var lexicon: String?
        /// Records loaded from the network show on screen (at least three longer texts).
        public var records: Bool?
        /// Each entry: "Type.prop": a node of that type on screen has the prop (any value: an AR
        /// toggle that starts off counts).
        public var props: [String]?
        /// Permissions the manifest must declare ("camera", "health"…).
        public var permissions: [String]?
        /// Each entry: text the app's source must contain, "a|b" for either (an API it should use).
        public var source: [String]?

        public init(nodes: [String]? = nil, anyText: [String]? = nil, network: String? = nil, widget: WidgetExpect? = nil,
                    actionInput: String? = nil, data: Bool? = nil, lexicon: String? = nil, records: Bool? = nil) {
            self.nodes = nodes; self.anyText = anyText; self.network = network; self.widget = widget
            self.actionInput = actionInput; self.data = data; self.lexicon = lexicon; self.records = records
        }
    }

    public init(id: String, prompt: String, expect: Expect) {
        self.id = id; self.prompt = prompt; self.expect = expect
    }

    public struct WidgetExpect: Decodable, Sendable {
        /// At least one of these must appear in the rendered widget.
        public var anyText: [String]?
        /// Whether it needs a `<WidgetButton>` (that runs an action).
        public var button: Bool?
    }

    public static func load(from url: URL) throws -> [EvalPrompt] {
        try JSONDecoder().decode([EvalPrompt].self, from: Data(contentsOf: url))
    }

    /// Why the app fails the prompt; empty when it passes.
    @MainActor
    public func failures(_ session: EditSession, outcome: Agent.Outcome) async -> [String] {
        var failures: [String] = []
        if outcome != .finished { failures.append("outcome: \(outcome)") }
        failures += session.errors.map { "problem: " + $0.split(separator: "\n").prefix(2).joined(separator: " ") }
        let tree = session.runtime?.viewTree()
        let outline = tree?.outline().lowercased() ?? ""
        if tree == nil || outline.contains("describe the app you want") { failures.append("the app didn't change from the blank one") }
        func types(_ node: ViewTreeNode) -> [String] { [node.type] + node.children.flatMap(types) }
        let present = Set(tree.map(types) ?? [])
        for wanted in expect.nodes ?? [] where !wanted.split(separator: "|").contains(where: { present.contains(String($0)) }) {
            failures.append("no \(wanted) on screen")
        }
        if let words = expect.anyText, !words.contains(where: { outline.contains($0.lowercased()) }) {
            failures.append("none of \(words) on screen")
        }
        func nodes(_ node: ViewTreeNode) -> [ViewTreeNode] { [node] + node.children.flatMap(nodes) }
        for wanted in expect.props ?? [] {
            let parts = wanted.split(separator: ".", maxSplits: 1).map(String.init)
            guard parts.count == 2 else { continue }
            let found = (tree.map(nodes) ?? []).contains { node in
                guard node.type == parts[0], let value = node.props[parts[1]] else { return false }
                if case .null = value { return false }
                return true
            }
            if !found { failures.append("no \(parts[0]) with \(parts[1]) on screen") }
        }
        for permission in expect.permissions ?? [] where !session.app.manifest.permissions.contains(where: { $0.rawValue == permission }) {
            failures.append("the manifest doesn't ask for the \(permission) permission")
        }
        if let host = expect.network, !session.app.manifest.network.contains(host) {
            failures.append("\(host) isn't in the manifest's network list")
        }
        let source = session.app.sources.values.joined(separator: "\n")
        for wanted in expect.source ?? [] where !wanted.split(separator: "|").contains(where: { source.contains($0) }) {
            failures.append("the source doesn't use \(wanted)")
        }
        if expect.data == true {
            let m = session.app.manifest
            if m.data.isEmpty && !m.lexicons.values.contains(.write) { failures.append("no data types in the manifest") }
            if !source.contains("useCollection(") && !source.contains("collection(") { failures.append("doesn't keep its data with useCollection") }
        }
        if let nsid = expect.lexicon {
            if session.app.manifest.lexicons[nsid] == nil { failures.append("\(nsid) isn't in the manifest's lexicons") }
            if !source.contains(nsid) { failures.append("doesn't use \(nsid)") }
        }
        if expect.records == true {
            // Loading takes a moment: look again for a few seconds. Posts are longer texts.
            var loaded = false
            for _ in 0..<20 {
                if let tree = session.runtime?.viewTree(), tree.allText.filter({ $0.count >= 20 }).count >= 3 { loaded = true; break }
                try? await Task.sleep(for: .milliseconds(500))
            }
            if !loaded { failures.append("no records loaded on screen") }
        }
        if let wanted = expect.widget {
            failures += await widgetFailures(session, wanted)
        }
        if let input = expect.actionInput {
            if let action = session.app.manifest.actions.first(where: { $0.input?.type == "text" }) {
                // In a copy of the data, so the grade doesn't change the app's.
                let scratch = HostStorage(root: FileManager.default.temporaryDirectory.appendingPathComponent("eval-action-\(UUID().uuidString)"))
                defer { try? FileManager.default.removeItem(at: scratch.root) }
                do {
                    let said = try await session.runAction(action.id, input: input, in: scratch)
                    if said.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { failures.append("the \"\(action.id)\" action said nothing") }
                } catch {
                    failures.append("the \"\(action.id)\" action failed: \(String(describing: error).prefix(200))")
                }
            } else {
                failures.append("no Shortcuts action that takes text")
            }
        }
        return failures
    }

    @MainActor
    func widgetFailures(_ session: EditSession, _ wanted: WidgetExpect) async -> [String] {
        let declared = session.app.manifest.widgets
        guard !declared.isEmpty else { return ["no widget in the manifest"] }
        var failures: [String] = []
        var texts: [String] = []
        var buttons: [(widget: String, node: ViewTreeNode)] = []
        for widget in declared {
            for family in widget.families {
                do {
                    let timeline = try await session.renderWidget(widget.id, family: family)
                    if timeline.entries.isEmpty { failures.append("widget \(widget.id) \(family) rendered nothing") }
                    for entry in timeline.entries {
                        texts += entry.tree.allText
                        buttons += entry.tree.all(where: { $0.type == "Button" && $0.props["intent"] != nil }).map { (widget.id, $0) }
                    }
                } catch {
                    failures.append("widget \(widget.id) \(family) failed: \(String(describing: error).prefix(200))")
                }
            }
        }
        let text = texts.joined(separator: " ").lowercased()
        if let words = wanted.anyText, !words.contains(where: { text.contains($0.lowercased()) }) {
            failures.append("none of \(words) in the widget")
        }
        if wanted.button == true {
            if buttons.isEmpty { failures.append("no WidgetButton in the widget") }
            // Its action runs (in a copy of the data, so the grade doesn't change the app's).
            else if case .object(let intent)? = buttons[0].node.props["intent"], case .string(let action)? = intent["action"] {
                let args = intent["args"].flatMap { try? String(decoding: JSONEncoder().encode($0), as: UTF8.self) } ?? "{}"
                let scratch = HostStorage(root: FileManager.default.temporaryDirectory.appendingPathComponent("eval-widget-\(UUID().uuidString)"))
                defer { try? FileManager.default.removeItem(at: scratch.root) }
                do {
                    try await session.runWidgetAction(buttons[0].widget, action: action, argsJSON: args, in: scratch)
                } catch {
                    failures.append("the widget's \"\(action)\" action failed: \(String(describing: error).prefix(200))")
                }
            }
        }
        return failures
    }
}
