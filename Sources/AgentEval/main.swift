import Foundation
import SwiftJSX
import SwiftJSXAgent
import SwiftJSXHost

/// Runs the agent on the eval prompts (evals/agent/prompts.json) with a real
/// model, the same harness as the phone, and reports pass/fail and cost per app.
///
///     swift run AgentEval --model claude-opus-5-5 [--only todo,dice] [--budget 5] [--key-file path]
///     swift run AgentEval --openrouter qwen/qwen3-coder [--key-file path]
///
/// Keys: --key-file, or ANTHROPIC_API_KEY / OPENROUTER_API_KEY. Results go to
/// evals/agent/results/<model>-<time>.json, with each app's files.
@MainActor
struct AgentEval {
    struct Prompt: Decodable {
        let id: String
        let prompt: String
        let expect: Expect

        struct Expect: Decodable {
            /// Each entry: node types, "A|B" for either, that must be on screen.
            var nodes: [String]?
            /// At least one of these must appear (case-insensitive) in the view tree.
            var anyText: [String]?
            /// A host the manifest must declare.
            var network: String?
        }
    }

    struct Result: Encodable {
        let id: String
        let passed: Bool
        let failures: [String]
        let outcome: String
        let steps: Int
        let seconds: Double
        let inputTokens: Int
        let outputTokens: Int
        let cacheReadTokens: Int
        let cacheWriteTokens: Int
        let cost: Double?
        let files: [String: String]
        let transcript: [String]
    }

    static func main() async throws {
        // Progress as it happens, even into a file.
        setvbuf(stdout, nil, _IOLBF, 0)
        var args = Array(CommandLine.arguments.dropFirst())
        func take(_ flag: String) -> String? {
            guard let i = args.firstIndex(of: flag), i + 1 < args.count else { return nil }
            let value = args[i + 1]
            args.removeSubrange(i...(i + 1))
            return value
        }
        let root = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
        let only = take("--only").map { Set($0.split(separator: ",").map(String.init)) }
        let keyFile = take("--key-file")
        let maxSteps = take("--max-steps").flatMap(Int.init) ?? 30
        // Stops before the next app once this many dollars are spent.
        let budget = take("--budget").flatMap(Double.init)

        let model: ModelPreset
        if let id = take("--model") {
            guard let preset = ModelPreset.known.first(where: { $0.id == id }) else { fail("Unknown preset \(id); known: \(ModelPreset.known.map(\.id))") }
            model = preset
        } else if let id = take("--openrouter") {
            let catalog = try await OpenRouterCatalog.load()
            guard let preset = catalog.first(where: { $0.id == id }) else { fail("\(id) isn't in OpenRouter's catalog") }
            model = preset
        } else {
            fail("Pass --model <preset> or --openrouter <id>")
        }
        let envKey = model.provider.id == "anthropic" ? "ANTHROPIC_API_KEY" : "OPENROUTER_API_KEY"
        let key = try keyFile.map { try String(contentsOfFile: $0, encoding: .utf8).trimmingCharacters(in: .whitespacesAndNewlines) }
            ?? ProcessInfo.processInfo.environment[envKey]
        guard let key, !key.isEmpty else { fail("No key: --key-file or \(envKey)") }

        let prompts = try JSONDecoder().decode([Prompt].self, from: Data(contentsOf: root.appendingPathComponent("evals/agent/prompts.json")))
            .filter { only?.contains($0.id) ?? true }
        let storage = HostStorage(root: FileManager.default.temporaryDirectory.appendingPathComponent("agent-eval-\(UUID().uuidString)"))
        print("\(model.name) (\(model.id)) on \(prompts.count) prompts")

        var results: [Result] = []
        for prompt in prompts {
            if let budget, results.compactMap(\.cost).reduce(0, +) >= budget {
                print("Budget of $\(budget) reached: stopping before \(prompt.id).")
                break
            }
            print("… \(prompt.id)")
            let result = await run(prompt, model: model, key: key, storage: storage, maxSteps: maxSteps)
            results.append(result)
            let cost = result.cost.map { String(format: "$%.3f", $0) } ?? "?"
            print("\(result.passed ? "PASS" : "FAIL") \(prompt.id.padding(toLength: 16, withPad: " ", startingAt: 0)) \(result.steps) calls  \(Int(result.seconds)) s  \(result.inputTokens + result.cacheReadTokens + result.cacheWriteTokens) in / \(result.outputTokens) out  \(cost)"
                  + (result.failures.isEmpty ? "" : "\n     " + result.failures.joined(separator: "\n     ")))
        }
        let passed = results.filter(\.passed).count
        let total = results.compactMap(\.cost).reduce(0, +)
        print(String(format: "\n%d/%d passed, $%.3f total, $%.3f per app", passed, results.count, total, total / Double(max(results.count, 1))))

        let folder = root.appendingPathComponent("evals/agent/results")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let stamp = ISO8601DateFormatter().string(from: Date()).replacingOccurrences(of: ":", with: "")
        let file = folder.appendingPathComponent("\(model.id.replacingOccurrences(of: "/", with: "_"))-\(stamp).json")
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try encoder.encode(["model": AnyEncodable(model), "results": AnyEncodable(results)]).write(to: file)
        print("Results: \(file.path)")
    }

    static func run(_ prompt: Prompt, model: ModelPreset, key: String, storage: HostStorage, maxSteps: Int) async -> Result {
        var app = MiniApp.blank(id: "local.eval-\(prompt.id)")
        app.manifest.name = "New App"
        let session = EditSession(app: app, storage: storage)
        defer { session.close() }
        _ = await session.start()
        let checkpoint = FileManager.default.temporaryDirectory.appendingPathComponent("agent-eval-current/\(prompt.id)")
        let agent = Agent(session: session, model: model, provider: Checkpointing(
            base: Agent.provider(for: model, key: key), folder: checkpoint, files: { session.app.sources }))
        agent.limits.maxSteps = maxSteps
        let start = ContinuousClock.now
        let outcome = await agent.send(prompt.prompt)
        await session.settle(quiet: .milliseconds(500), timeout: .seconds(5))
        let seconds = start.duration(to: .now) / .seconds(1)

        var failures: [String] = []
        if outcome != .finished { failures.append("outcome: \(outcome)") }
        failures += session.errors.map { "problem: " + $0.split(separator: "\n").prefix(2).joined(separator: " ") }
        let tree = session.runtime?.viewTree()
        let outline = tree?.outline().lowercased() ?? ""
        if tree == nil || outline.contains("describe the app you want") { failures.append("the app didn't change from the blank one") }
        func types(_ node: ViewTreeNode) -> [String] { [node.type] + node.children.flatMap(types) }
        let present = Set(tree.map(types) ?? [])
        for wanted in prompt.expect.nodes ?? [] where !wanted.split(separator: "|").contains(where: { present.contains(String($0)) }) {
            failures.append("no \(wanted) on screen")
        }
        if let words = prompt.expect.anyText, !words.contains(where: { outline.contains($0.lowercased()) }) {
            failures.append("none of \(words) on screen")
        }
        if let host = prompt.expect.network, !session.app.manifest.network.contains(host) {
            failures.append("\(host) isn't in the manifest's network list")
        }
        return Result(
            id: prompt.id, passed: failures.isEmpty, failures: failures, outcome: "\(outcome)",
            steps: agent.turns.last?.steps ?? 0, seconds: seconds,
            inputTokens: agent.usage.input, outputTokens: agent.usage.output,
            cacheReadTokens: agent.usage.cacheRead, cacheWriteTokens: agent.usage.cacheWrite,
            cost: agent.usage.cost(model.prices), files: session.app.sources,
            transcript: agent.transcript.map { "\($0.kind)" })
    }

    static func fail(_ message: String) -> Never {
        FileHandle.standardError.write(Data((message + "\n").utf8))
        exit(1)
    }
}

/// Saves the app's files before each model call (in the temporary folder),
/// so a crash leaves the app that caused it behind.
struct Checkpointing: ModelProvider {
    let base: ModelProvider
    let folder: URL
    let files: @MainActor @Sendable () -> [String: String]

    func send(_ request: ModelRequest, onEvent: @escaping @Sendable (StreamEvent) -> Void) async throws -> ModelReply {
        let sources = await files()
        try? FileManager.default.removeItem(at: folder)
        for (path, text) in sources {
            let url = folder.appendingPathComponent(path)
            try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try? text.write(to: url, atomically: true, encoding: .utf8)
        }
        return try await base.send(request, onEvent: onEvent)
    }
}

struct AnyEncodable: Encodable {
    let value: any Encodable
    init(_ value: any Encodable) { self.value = value }
    func encode(to encoder: Encoder) throws { try value.encode(to: encoder) }
}

try await AgentEval.main()
