import Foundation
import SwiftJSX
import SwiftJSXAgent
import SwiftJSXAtproto
import SwiftJSXHost
import SwiftUI

/// Runs the agent on the eval prompts (evals/agent/prompts.json) with a real
/// model, the same harness as the phone, and reports pass/fail and cost per app.
///
///     swift run AgentEval --model claude-opus-5-5 [--only todo,dice] [--budget 5] [--key-file path]
///     swift run AgentEval --openrouter qwen/qwen3-coder [--key-file path]
///
///     swift run AgentEval --openrouter … --prompts evals/agent/chats.json   (chats with follow-ups)
///
/// Keys: --key-file, or ANTHROPIC_API_KEY / GEMINI_API_KEY / OPENROUTER_API_KEY. Results go to
/// evals/agent/results/<model>-<time>.json, with each app's files. A folder of the same name has
/// each chat in full (<id>/chat.md: every message, tool call and result, with its screenshots)
/// and the app as the host bundles them (<id>/app: manifest.json and source/).
///
/// `--budget` dollars is checked before every model call. On OpenRouter, so is the account's
/// balance: it stops before spending the last `--keep` dollars (0.25 when it isn't given).
@MainActor
struct AgentEval {
    typealias Prompt = EvalPrompt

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
        // Stops before the next model call once this many dollars are spent.
        let budget = take("--budget").flatMap(Double.init)
        let keep = take("--keep").flatMap(Double.init) ?? 0.25
        let promptsFile = take("--prompts") ?? "evals/agent/prompts.json"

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
        let envKey = ["anthropic": "ANTHROPIC_API_KEY", "gemini": "GEMINI_API_KEY"][model.provider.id] ?? "OPENROUTER_API_KEY"
        let key = try keyFile.map { try String(contentsOfFile: $0, encoding: .utf8).trimmingCharacters(in: .whitespacesAndNewlines) }
            ?? ProcessInfo.processInfo.environment[envKey]
        guard let key, !key.isEmpty else { fail("No key: --key-file or \(envKey)") }

        let prompts = try EvalPrompt.load(from: URL(fileURLWithPath: promptsFile, relativeTo: root))
            .filter { only?.contains($0.id) ?? true }
        let storage = HostStorage(root: FileManager.default.temporaryDirectory.appendingPathComponent("agent-eval-\(UUID().uuidString)"))
        // Signed out, like a new user: data stays local, public records come from the network.
        let dataSync = DataSync()
        GadgetDataStore.service = dataSync
        LexiconLibrary.shared.resolver = LexiconLibrary.atprotoResolver(dataSync.resolver)
        print("\(model.name) (\(model.id)) on \(prompts.count) prompts")

        let purse = Purse(budget: budget, keep: keep, openRouterKey: model.provider.id == "openrouter" ? key : nil)
        let folder = root.appendingPathComponent("evals/agent/results")
        let stamp = ISO8601DateFormatter().string(from: Date()).replacingOccurrences(of: ":", with: "")
        let runName = "\(model.id.replacingOccurrences(of: "/", with: "_"))-\(stamp)"

        var results: [Result] = []
        for prompt in prompts {
            if let why = await purse.empty() {
                print("\(why): stopping before \(prompt.id).")
                break
            }
            print("… \(prompt.id)")
            let result = await run(prompt, model: model, key: key, storage: storage, maxSteps: maxSteps, purse: purse,
                                   folder: folder.appendingPathComponent("\(runName)/\(prompt.id)"))
            results.append(result)
            let cost = result.cost.map { String(format: "$%.3f", $0) } ?? "?"
            print("\(result.passed ? "PASS" : "FAIL") \(prompt.id.padding(toLength: 16, withPad: " ", startingAt: 0)) \(result.steps) calls  \(Int(result.seconds)) s  \(result.inputTokens + result.cacheReadTokens + result.cacheWriteTokens) in / \(result.outputTokens) out  \(cost)"
                  + (result.failures.isEmpty ? "" : "\n     " + result.failures.joined(separator: "\n     ")))
        }
        let passed = results.filter(\.passed).count
        let total = results.compactMap(\.cost).reduce(0, +)
        print(String(format: "\n%d/%d passed, $%.3f total, $%.3f per app", passed, results.count, total, total / Double(max(results.count, 1))))

        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let file = folder.appendingPathComponent("\(runName).json")
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try encoder.encode(["model": AnyEncodable(model), "results": AnyEncodable(results)]).write(to: file)
        print("Results: \(file.path)")
    }

    static func run(_ prompt: Prompt, model: ModelPreset, key: String, storage: HostStorage, maxSteps: Int, purse: Purse, folder: URL) async -> Result {
        var app = MiniApp.blank(id: "local.eval-\(prompt.id)")
        app.manifest.name = "New App"
        let session = EditSession(app: app, storage: storage)
        defer { session.close() }
        let window = PreviewWindow(session)
        defer { window.close() }
        _ = await session.start()
        let checkpoint = FileManager.default.temporaryDirectory.appendingPathComponent("agent-eval-current/\(prompt.id)")
        let agent = Agent(session: session, model: model, provider: Checkpointing(
            base: Agent.provider(for: model, key: key), folder: checkpoint, files: { session.app.sources },
            purse: purse, prices: model.prices))
        agent.limits.maxSteps = maxSteps
        // Someone who'd rather not decide: the first choice, or "you decide".
        let answering = Task {
            while !Task.isCancelled {
                if let question = agent.question { agent.answer(question.choices.first ?? "You decide.") }
                try? await Task.sleep(for: .milliseconds(200))
            }
        }
        defer { answering.cancel() }
        let start = ContinuousClock.now
        var outcome = Agent.Outcome.finished
        for (n, message) in ([prompt.prompt] + (prompt.then ?? [])).enumerated() {
            outcome = await agent.send(message)
            if let turn = agent.turns.last, prompt.then != nil {
                print("    \(n + 1). \(turn.steps) calls, \(turn.cost.map { String(format: "$%.3f", $0) } ?? "?"), \(turn.outcome): \(message.prefix(60))")
            }
            if outcome != .finished { break }
        }
        await session.settle(quiet: .milliseconds(500), timeout: .seconds(5))
        let seconds = start.duration(to: .now) / .seconds(1)

        let failures = await prompt.failures(session, outcome: outcome)
        ChatLog.write(agent, app: session.app, prompt: prompt, failures: failures, to: folder)
        return Result(
            id: prompt.id, passed: failures.isEmpty, failures: failures, outcome: "\(outcome)",
            steps: agent.turns.map(\.steps).reduce(0, +), seconds: seconds,
            inputTokens: agent.usage.input, outputTokens: agent.usage.output,
            cacheReadTokens: agent.usage.cacheRead, cacheWriteTokens: agent.usage.cacheWrite,
            cost: agent.usage.cost(model.prices), files: session.app.sources.merging(["manifest.json": (try? String(decoding: JSONEncoder().encode(session.app.manifest), as: UTF8.self)) ?? ""]) { a, _ in a },
            transcript: agent.transcript.map { "\($0.kind)" })
    }

    static func fail(_ message: String) -> Never {
        FileHandle.standardError.write(Data((message + "\n").utf8))
        exit(1)
    }
}

/// The preview in a window (never shown), as the create screen has it on the phone: without
/// one, screenshots draw lists, fields and navigation as a "not allowed" sign, and the agent
/// spends its steps on finding out why.
@MainActor
struct PreviewWindow {
    private struct Preview: View {
        let session: EditSession
        var body: some View {
            if let runtime = session.runtime { ReactView(runtime: runtime).id(ObjectIdentifier(runtime)) } else { Color.clear }
        }
    }

    private let window: NSWindow

    init(_ session: EditSession) {
        _ = NSApplication.shared
        window = NSWindow(contentRect: CGRect(x: 0, y: 0, width: 393, height: 852), styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.appearance = NSAppearance(named: .aqua)
        window.contentView = NSHostingView(rootView: Preview(session: session).frame(width: 393, height: 852).background(Color.white))
        // Off the side of every screen: laid out and drawn, never seen.
        window.setFrameOrigin(CGPoint(x: -10_000, y: -10_000))
        window.orderBack(nil)
    }

    func close() {
        window.contentView = nil
        window.close()
    }
}

/// Saves the app's files before each model call (in the temporary folder),
/// so a crash leaves the app that caused it behind.
struct Checkpointing: ModelProvider {
    let base: ModelProvider
    let folder: URL
    let files: @MainActor @Sendable () -> [String: String]
    let purse: Purse
    let prices: ModelPrices?

    func send(_ request: ModelRequest, onEvent: @escaping @Sendable (StreamEvent) -> Void) async throws -> ModelReply {
        let sources = await files()
        try? FileManager.default.removeItem(at: folder)
        for (path, text) in sources {
            let url = folder.appendingPathComponent(path)
            try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try? text.write(to: url, atomically: true, encoding: .utf8)
        }
        if let why = await purse.empty() { throw ProviderError.unavailable(why) }
        let reply = try await base.send(request, onEvent: onEvent)
        await purse.spend(reply.usage.cost(prices) ?? 0)
        return reply
    }
}

struct AnyEncodable: Encodable {
    let value: any Encodable
    init(_ value: any Encodable) { self.value = value }
    func encode(to encoder: Encoder) throws { try value.encode(to: encoder) }
}

try await AgentEval.main()
