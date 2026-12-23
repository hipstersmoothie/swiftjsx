import Foundation
import SwiftJSXAgent
import SwiftJSXHost

/// A chat in full, to read: what the person said, what the agent wrote, every tool call with
/// its arguments and what came back. And the app it made, in the shape the host bundles.
@MainActor
enum ChatLog {
    static func write(_ agent: Agent, app: MiniApp, prompt: EvalPrompt, failures: [String], to folder: URL) {
        let files = FileManager.default
        try? files.createDirectory(at: folder, withIntermediateDirectories: true)
        var lines = ["# \(prompt.id)", ""]
        for (n, turn) in agent.turns.enumerated() {
            lines.append("- \(n + 1). “\(turn.prompt)”: \(turn.outcome), \(turn.steps) calls, \(turn.cost.map { String(format: "$%.3f", $0) } ?? "?"), "
                + "\(turn.usage.totalInput) in (\(turn.usage.cacheRead) cached), \(turn.usage.output) out")
        }
        lines += failures.isEmpty ? ["- Passed"] : failures.map { "- Failed: \($0)" }
        var shots = 0
        for message in agent.history {
            switch message.role {
            case .user: lines += ["", "## Person", "", message.text]
            case .assistant:
                lines += ["", "## Agent"]
                if !message.text.isEmpty { lines += ["", message.text] }
                for call in message.toolCalls { lines += ["", "→ `\(call.name)`", ""] + arguments(call) }
            case .tool:
                lines += ["", "← `\(message.toolName ?? "tool")`\(message.isError ? " **error**" : "")", "", "```", message.text, "```"]
            }
            for png in message.images {
                shots += 1
                try? png.write(to: folder.appendingPathComponent("shot-\(shots).png"))
                lines += ["", "![](shot-\(shots).png)"]
            }
        }
        try? lines.joined(separator: "\n").write(to: folder.appendingPathComponent("chat.md"), atomically: true, encoding: .utf8)

        let out = folder.appendingPathComponent("app")
        for (path, text) in app.sources {
            let url = out.appendingPathComponent("source/\(path)")
            try? files.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try? text.write(to: url, atomically: true, encoding: .utf8)
        }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try? encoder.encode(app.manifest).write(to: out.appendingPathComponent("manifest.json"))
    }

    /// A call's arguments: long text (a file) as it reads, the rest as JSON.
    private static func arguments(_ call: ToolCall) -> [String] {
        guard var fields = call.parsedArguments?.object else { return ["```", call.arguments, "```"] }
        var lines: [String] = []
        if let content = fields["content"]?.string {
            fields["content"] = nil
            lines = ["```tsx", content, "```"]
        }
        return (fields.isEmpty ? [] : ["```json", JSON.object(fields).text, "```"]) + lines
    }
}
