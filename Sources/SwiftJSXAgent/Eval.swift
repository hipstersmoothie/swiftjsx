import Foundation
import SwiftJSX
import SwiftJSXHost

/// One prompt of the agent's eval set (evals/agent/prompts.json) and how to
/// grade what the agent made. The Mac runner (AgentEval) and the host's
/// `--agent-eval` run both use it.
public struct EvalPrompt: Decodable, Sendable {
    public let id: String
    public let prompt: String
    public let expect: Expect

    public struct Expect: Decodable, Sendable {
        /// Each entry: node types, "A|B" for either, that must be on screen.
        public var nodes: [String]?
        /// At least one of these must appear (case-insensitive) in the view tree.
        public var anyText: [String]?
        /// A host the manifest must declare.
        public var network: String?
    }

    public static func load(from url: URL) throws -> [EvalPrompt] {
        try JSONDecoder().decode([EvalPrompt].self, from: Data(contentsOf: url))
    }

    /// Why the app fails the prompt; empty when it passes.
    @MainActor
    public func failures(_ session: EditSession, outcome: Agent.Outcome) -> [String] {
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
        if let host = expect.network, !session.app.manifest.network.contains(host) {
            failures.append("\(host) isn't in the manifest's network list")
        }
        return failures
    }
}
