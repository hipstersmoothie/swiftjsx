import Foundation
import Testing
@testable import SwiftJSX
@testable import SwiftJSXAgent
import SwiftJSXCompiler
import SwiftJSXHost

/// A model that follows a script: each step sees the request and returns a
/// reply. Requests are recorded, so tests can check what the model was sent.
final class ScriptedProvider: ModelProvider, @unchecked Sendable {
    typealias Step = @Sendable (ModelRequest) throws -> ModelReply
    private let lock = NSLock()
    private var steps: [Step]
    private(set) var requests: [ModelRequest] = []

    init(_ steps: [Step]) { self.steps = steps }

    func send(_ request: ModelRequest, onEvent: @escaping @Sendable (StreamEvent) -> Void) async throws -> ModelReply {
        let step: Step = try lock.withLock {
            requests.append(request)
            guard !steps.isEmpty else { throw ProviderError.badResponse("script ended") }
            return steps.removeFirst()
        }
        let reply = try step(request)
        if !reply.message.text.isEmpty { onEvent(.text(reply.message.text)) }
        return reply
    }

    var requestCount: Int { lock.withLock { requests.count } }
    var lastRequest: ModelRequest? { lock.withLock { requests.last } }
}

/// A reply with tool calls (`[(name, arguments)]`).
func calls(_ list: [(String, JSON)], text: String = "", usage: Usage = Usage(input: 1_000, output: 200)) -> ScriptedProvider.Step {
    let message = ChatMessage(role: .assistant, text: text, toolCalls: list.map { name, args in
        ToolCall(id: "call_\(UUID().uuidString.prefix(8))", name: name, arguments: args.text)
    })
    return { _ in ModelReply(message: message, usage: usage, stop: .toolUse) }
}

/// A final reply with no tool calls.
func done(_ text: String, usage: Usage = Usage(input: 1_000, output: 50)) -> ScriptedProvider.Step {
    { _ in ModelReply(message: ChatMessage(role: .assistant, text: text), usage: usage, stop: .endTurn) }
}

let testModel = ModelPreset(id: "test-model", name: "Test", provider: .openRouter, contextTokens: 200_000,
                            maxOutputTokens: 8_000, vision: false, nativeTools: true,
                            prices: ModelPrices(input: 1, output: 5))

let counterApp = """
import { useState } from "react";
import { VStack, Text, Button } from "swiftjsx";

export default function App() {
  const [count, setCount] = useState(0);
  return (
    <VStack spacing={12}>
      <Text>Count: {count}</Text>
      <Button title="Add" onPress={() => setCount(count + 1)} />
    </VStack>
  );
}
"""

@MainActor
@Suite(.serialized) struct AgentTests {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent("SwiftJSXAgent-\(UUID().uuidString)")

    func session() async -> EditSession {
        let session = EditSession(app: .blank(id: "local.agent"), storage: HostStorage(root: root))
        _ = await session.start()
        return session
    }

    // MARK: The loop

    @Test func writesAFileSeesTheResultAndFinishes() async throws {
        let session = await session()
        defer { session.close() }
        let provider = ScriptedProvider([
            calls([("set_manifest", ["name": "Counter", "icon_symbol": "plus.circle", "icon_color": "blue"]),
                   ("write_file", ["path": "App.tsx", "content": .string(counterApp)])],
                  text: "Making a counter."),
            { request in
                // The build result came back on the last edit's result.
                let results = request.messages.suffix(2)
                #expect(results.allSatisfy { $0.role == .tool })
                #expect(results.last?.text.contains("no errors. The preview is updated.") == true, "\(results.last?.text ?? "")")
                return try done("A counter: tap Add.")(request)
            },
        ])
        let agent = Agent(session: session, model: testModel, provider: provider)
        let outcome = await agent.send("make a counter")
        #expect(outcome == .finished)
        #expect(session.app.manifest.name == "Counter")
        let runtime = try #require(session.runtime)
        #expect(await eventually { runtime.texts().contains("Count: 0") }, "\(runtime.texts())")

        // The system prompt carries the reference; the person's message carries the app's state.
        let first = try #require(provider.requests.first)
        #expect(first.system.contains("# SwiftJSX reference"))
        #expect(first.messages.first?.text.contains("<app_state>") == true)
        #expect(first.tools.map(\.name).contains("write_file"))
        #expect(!first.tools.map(\.name).contains("screenshot"), "no vision, no screenshot tool")

        // Usage and cost: 2 calls, (2,000 in × $1 + 250 out × $5) per million.
        #expect(agent.usage.input == 2_000 && agent.usage.output == 250)
        #expect(abs(agent.cost - (2_000 * 1 + 250 * 5) / 1_000_000) < 1e-12)
        #expect(agent.turns.count == 1 && agent.turns[0].steps == 2)

        // The chat: the person, the reply, what it did, the build status, the last reply.
        let kinds = agent.transcript.map(\.kind)
        #expect(kinds.first == .person("make a counter"))
        #expect(kinds.contains(.activity("Wrote App.tsx", isError: false)))
        #expect(kinds.contains(.status("Built, no errors", isError: false)))
        #expect(kinds.last == .reply("A counter: tap Add."))
    }

    @Test func fixesAnErrorItWasShown() async throws {
        let session = await session()
        defer { session.close() }
        let broken = counterApp.replacingOccurrences(of: "setCount(count + 1)", with: "setCount(count + \"1\")")
        let provider = ScriptedProvider([
            calls([("write_file", ["path": "App.tsx", "content": .string(broken)])]),
            { request in
                let result = request.messages.last?.text ?? ""
                #expect(result.contains("App.tsx:"), "the problem has a file and line: \(result)")
                #expect(result.contains("string"), "\(result)")
                return try calls([("write_file", ["path": "App.tsx", "content": .string(counterApp)])])(request)
            },
            done("Fixed."),
        ])
        let agent = Agent(session: session, model: testModel, provider: provider)
        #expect(await agent.send("make a counter") == .finished)
        #expect(session.typeDiagnostics.isEmpty)
        let statuses = agent.transcript.compactMap { entry -> Bool? in
            if case .status(_, let isError) = entry.kind { return isError } else { return nil }
        }
        #expect(statuses == [true, false])
    }

    @Test func aMissingExportListsWhatTheFileExports() async throws {
        let session = await session()
        defer { session.close() }
        let main = """
        import { Text } from "swiftjsx";
        import { SEED } from "./data/seed";
        export default function App() { return <Text>{SEED.length}</Text>; }
        """
        let seed = "export const seedEvents = [1, 2];\nexport type Event = { id: string };\n"
        let provider = ScriptedProvider([
            calls([("write_file", ["path": "data/seed.ts", "content": .string(seed)]),
                   ("write_file", ["path": "App.tsx", "content": .string(main)])]),
            { request in
                let result = request.messages.last?.text ?? ""
                #expect(result.contains("Hint: data/seed.ts exports: seedEvents, Event."), "\(result)")
                return try done("Oops.")(request)
            },
        ])
        let agent = Agent(session: session, model: testModel, provider: provider)
        await agent.send("events")
    }

    @Test func stopsWhenTheSameProblemComesBack() async throws {
        let session = await session()
        defer { session.close() }
        let broken = "export default function App() { return <Nope />; }"
        let write = calls([("write_file", ["path": "App.tsx", "content": .string(broken)])])
        let provider = ScriptedProvider([write, write, write, write, write])
        let agent = Agent(session: session, model: testModel, provider: provider)
        let outcome = await agent.send("make something")
        guard case .repeatedProblem(let problem) = outcome else { Issue.record("\(outcome)"); return }
        #expect(problem.contains("Nope"))
        #expect(provider.requestCount == 3)
        if case .notice(let text) = agent.transcript.last?.kind {
            #expect(text.hasPrefix("Stopped: the same problem"))
        } else {
            Issue.record("no notice")
        }
    }

    @Test func stopsAfterTheStepLimitAndTheTokenBudget() async throws {
        let session = await session()
        defer { session.close() }
        let look = calls([("list_files", [:])])
        let provider = ScriptedProvider(Array(repeating: look, count: 10))
        let agent = Agent(session: session, model: testModel, provider: provider)
        agent.limits.maxSteps = 3
        #expect(await agent.send("look around") == .tooManySteps)
        #expect(provider.requestCount == 3)

        let big = calls([("list_files", [:])], usage: Usage(input: 600_000, output: 1_000))
        let expensive = ScriptedProvider(Array(repeating: big, count: 10))
        agent.use(testModel, provider: expensive)
        agent.limits.maxSteps = 30
        agent.limits.maxTokens = 1_000_000
        #expect(await agent.send("look again") == .tokenBudget)
        #expect(expensive.requestCount == 2)
    }

    @Test func capsScreenshotsAndNudgesAWorkingAppToFinish() async throws {
        let session = await session()
        defer { session.close() }
        var vision = testModel
        vision.vision = true
        let shot = calls([("screenshot", [:])])
        let provider = ScriptedProvider([
            calls([("write_file", ["path": "App.tsx", "content": .string(counterApp)])]),
            shot, shot, shot, shot,
            { request in
                // The fourth screenshot is refused, and the app has been clean for 4 steps.
                let result = request.messages.last?.text ?? ""
                #expect(result.contains("this request's 3 screenshots"), "\(result)")
                #expect(result.contains("stop now"), "\(result)")
                return try done("A counter.")(request)
            },
        ])
        let agent = Agent(session: session, model: vision, provider: provider)
        #expect(await agent.send("make a counter") == .finished)
        // Three screenshots went through before the cap.
        let images = provider.lastRequest?.messages.filter { !$0.images.isEmpty }.count ?? 0
        #expect(images == 3)
    }

    @Test func capsDocsReadingBeforeTheFirstEdit() async throws {
        let session = await session()
        defer { session.close() }
        let read = calls(Array(repeating: ("docs", ["topic": "Button"] as JSON), count: Toolbox.docsBeforeEditing + 1))
        let provider = ScriptedProvider([
            read,
            { request in
                let results = request.messages.suffix(Toolbox.docsBeforeEditing + 1)
                #expect(results.dropLast().allSatisfy { !$0.text.contains("enough reading") })
                #expect(results.last?.text.contains("enough reading") == true)
                return try calls([("write_file", ["path": "App.tsx", "content": .string(counterApp)])])(request)
            },
            calls([("docs", ["topic": "Button"])]),
            { request in
                // After an edit, lookups are fine again.
                #expect(request.messages.last?.text.contains("enough reading") == false)
                return try done("Done.")(request)
            },
        ])
        let agent = Agent(session: session, model: testModel, provider: provider)
        #expect(await agent.send("make a counter") == .finished)
    }

    @Test func warnsWhenTheStepsRunOut() {
        #expect(Agent.stopNote(step: 5, maxSteps: 30, cleanSince: nil) == nil)
        #expect(Agent.stopNote(step: 5, maxSteps: 30, cleanSince: 3) == nil)
        #expect(Agent.stopNote(step: 7, maxSteps: 30, cleanSince: 3)?.contains("stop now") == true)
        #expect(Agent.stopNote(step: 28, maxSteps: 30, cleanSince: nil)?.contains("2 model calls left") == true)
        #expect(Agent.stopNote(step: 29, maxSteps: 30, cleanSince: nil)?.contains("1 model call left") == true)
    }

    @Test func theConversationIsSavedAndPickedUpAgain() async throws {
        let session = await session()
        defer { session.close() }
        var vision = testModel
        vision.vision = true
        let provider = ScriptedProvider([
            calls([("write_file", ["path": "App.tsx", "content": .string(counterApp)]), ("screenshot", [:])]),
            done("A counter."),
        ])
        let agent = Agent(session: session, model: vision, provider: provider)
        await agent.send("make a counter")

        // Saved to disk and back, then into a new agent on a new session.
        let storage = HostStorage(root: root)
        try storage.saveDraft(.init(app: session.app, chat: agent.saved))
        let draft = try #require(storage.loadDraft(for: session.app.id))
        #expect(draft.app.sources["App.tsx"] == counterApp)
        #expect(storage.unsavedDrafts().map(\.app.id) == [session.app.id])
        #expect(!draft.chat.history.contains { !$0.images.isEmpty }, "screenshots aren't kept")

        let reopened = EditSession(app: draft.app, storage: storage)
        _ = await reopened.start()
        defer { reopened.close() }
        let next = ScriptedProvider([
            { request in
                #expect(request.messages.contains { $0.text.contains("make a counter") }, "the model sees the earlier request")
                return try done("Still a counter.")(request)
            },
        ])
        let again = Agent(session: reopened, model: vision, provider: next)
        again.restore(draft.chat)
        #expect(again.transcript == agent.transcript)
        #expect(again.cost == agent.cost && again.turns.count == 1)
        await again.send("anything else?")
        #expect(Set(again.transcript.map(\.id)).count == again.transcript.count, "ids stay unique")

        // Undo still reaches the turn from before the restore.
        #expect(await again.undo())
        #expect(await again.undo())
        #expect(reopened.app.sources["App.tsx"] != counterApp)
        storage.removeChat(for: session.app.id)
        #expect(storage.loadDraft(for: session.app.id) == nil)
    }

    @Test func aLongConversationIsReplacedByASummary() async throws {
        let session = await session()
        defer { session.close() }
        let provider = ScriptedProvider([
            calls([("write_file", ["path": "App.tsx", "content": .string(counterApp)])]),
            done("A counter."),
            { request in
                // The summary call: the same system prompt and tools (a cached prefix), no new tools.
                #expect(request.messages.last?.text.contains("replaced by your summary") == true)
                #expect(!request.tools.isEmpty)
                return try done("They wanted a counter; App.tsx has it, with an Add button.")(request)
            },
            { request in
                #expect(request.messages.count == 1, "\(request.messages.map(\.text))")
                let text = request.messages.first?.text ?? ""
                #expect(text.contains("App.tsx has it, with an Add button."))
                #expect(text.contains("make it count by two"))
                #expect(text.contains("<app_state>"))
                return try done("Done.")(request)
            },
        ])
        let agent = Agent(session: session, model: testModel, provider: provider)
        await agent.send("make a counter")
        agent.limits.compactAt = 100
        #expect(await agent.send("make it count by two") == .finished)
        #expect(agent.transcript.contains { $0.kind == .notice("Summarized the earlier conversation to keep requests small") })
        #expect(agent.turns.count == 2 && agent.turns[1].usage.total > 0, "the summary counts toward the turn")
        #expect(agent.history.count == 2)
    }

    @Test func batchesEditsAndChecksThemTogether() async throws {
        let session = await session()
        defer { session.close() }
        let main = """
        import { Text } from "swiftjsx";
        import { greeting } from "./greeting";
        export default function App() { return <Text>{greeting("Ada")}</Text>; }
        """
        let helper = "export function greeting(name: string) { return `Hello, ${name}`; }\n"
        let provider = ScriptedProvider([
            // App.tsx first, importing a file that doesn't exist yet: checked together, it's fine.
            calls([("write_file", ["path": "App.tsx", "content": .string(main)]),
                   ("write_file", ["path": "greeting.ts", "content": .string(helper)]),
                   ("read_file", ["path": "greeting.ts"])]),
            { request in
                let results = request.messages.suffix(3).map(\.text)
                #expect(results[0].contains("results below"), "\(results[0])")
                #expect(results[1].contains("no errors. The preview is updated."), "\(results[1])")
                #expect(results[2].contains("Hello, ${name}"))
                return try done("Done.")(request)
            },
        ])
        let agent = Agent(session: session, model: testModel, provider: provider)
        #expect(await agent.send("greet Ada") == .finished)
        let runtime = try #require(session.runtime)
        #expect(await eventually { runtime.texts().contains("Hello, Ada") })
    }

    // MARK: What went wrong building Dinner Party in the create chat

    /// A forgotten import of a SwiftJSX or React name is added for it, not left as an error
    /// to spend a step on ("Cannot find name 'VStack'" came back five times in one chat).
    @Test func addsMissingImports() async throws {
        let session = await session()
        defer { session.close() }
        let forgetful = """
        import { Text } from "swiftjsx";
        export default function App() {
          const [n] = useState(2);
          return <VStack><Text>{"n " + n}</Text><Button title="Go" onPress={() => {}} /></VStack>;
        }
        """
        let toolbox = Toolbox(session: session, model: testModel)
        let call = ToolCall(id: "1", name: "write_file", arguments: JSON.object(["path": "App.tsx", "content": .string(forgetful)]).text)
        let result = await toolbox.run([call])[0].text
        #expect(result.contains("Added the missing imports: useState from \"react\" in App.tsx; VStack, Button from \"swiftjsx\" in App.tsx"), "\(result)")
        #expect(result.contains("no errors"), "\(result)")
        let source = try #require(session.app.sources["App.tsx"])
        #expect(source.contains("import { Text, VStack, Button } from \"swiftjsx\";"))
        #expect(source.contains("import { useState } from \"react\";"))
        #expect(await eventually { session.runtime?.texts().contains("n 2") == true })
        #expect(Autofix.missingImports([Diagnostic(severity: .error, kind: .type, file: "a.tsx", line: 1, column: 1, message: "Cannot find name 'differenceInDays'.")]).isEmpty,
                "only names SwiftJSX and React export")
    }

    /// The agent tries a flow the way the person would, instead of rewriting App.tsx with
    /// timers that press things (which wrote probe titles over the person's dinners).
    @Test func usesThePreviewLikeThePerson() async throws {
        let session = await session()
        defer { session.close() }
        let app = """
        import { useState } from "react";
        import { Navigator, Screen, VStack, Text, TextField, Toggle, Button, Sheet, useNavigation } from "swiftjsx";
        function Detail() { return <Screen title="Detail"><Text>detail</Text></Screen>; }
        function Home() {
          const nav = useNavigation();
          const [name, setName] = useState("");
          const [on, setOn] = useState(false);
          const [open, setOpen] = useState(false);
          return (
            <Screen title="Home">
              <VStack>
                <Text>{"name " + name + " " + (on ? "on" : "off")}</Text>
                <TextField value={name} onChange={setName} placeholder="Name" />
                <Toggle label="On" value={on} onChange={setOn} />
                <Button onPress={() => setOpen(true)}><Text>Open the sheet</Text></Button>
                <Button title="More" onPress={() => nav.push(<Detail />)} />
              </VStack>
              <Sheet isPresented={open} onDismiss={() => setOpen(false)}><Text>in the sheet</Text></Sheet>
            </Screen>
          );
        }
        export default function App() { return <Navigator><Home /></Navigator>; }
        """
        _ = await session.apply([.write("App.tsx", app)])
        let runtime = try #require(session.runtime)
        #expect(await eventually { runtime.texts().contains("name  off") }, "\(runtime.texts())")
        let toolbox = Toolbox(session: session, model: testModel)
        func use(_ args: JSON) async -> ChatMessage {
            await toolbox.run([ToolCall(id: "u", name: "use_preview", arguments: args.text)])[0]
        }
        let field = try #require(runtime.find("TextField"))
        _ = await use(["action": "type", "id": .number(Double(field.id)), "text": "Ada"])
        let toggle = try #require(runtime.find("Toggle"))
        let set = await use(["action": "set", "id": .number(Double(toggle.id)), "value": true])
        #expect(set.text.contains("name Ada on"), "the tree after it: \(set.text)")

        // A tap on the Text inside a Button presses the Button.
        let label = try #require(runtime.find("Text") { $0.textContent == "Open the sheet" })
        let tapped = await use(["action": "tap", "id": .number(Double(label.id))])
        #expect(tapped.text.hasPrefix("Tapped Button"), "\(tapped.text)")
        #expect(runtime.find("Sheet")?.bool("isPresented") == true)
        _ = await use(["action": "close"])
        #expect(await eventually { runtime.find("Sheet")?.bool("isPresented") == false })

        _ = await use(["action": "tap", "id": .number(Double(try #require(runtime.button("More")).id))])
        #expect(await eventually { runtime.texts().contains("detail") })
        _ = await use(["action": "back"])
        #expect(await eventually { !runtime.texts().contains("detail") })

        let nothing = await use(["action": "tap", "id": .number(Double(try #require(runtime.find("Text")).id))])
        #expect(nothing.isError && nothing.text.contains("no onPress"), "\(nothing.text)")
        let gone = await use(["action": "tap", "id": 99_999])
        #expect(gone.isError && gone.text.contains("\"Open the sheet\""), "it says what there is: \(gone.text)")

        // By the words on it, so the agent needn't read the tree for an id.
        let byLabel = await use(["action": "tap", "label": "open the sheet"])
        #expect(byLabel.text.hasPrefix("Tapped Button"), "\(byLabel.text)")
        _ = await use(["action": "close"])
        let typed = await use(["action": "type", "label": "Name", "text": "Grace"])
        #expect(typed.text.contains("name Grace on"), "\(typed.text)")
        let missing = await use(["action": "tap", "label": "Start"])
        #expect(missing.isError && missing.text.contains("\"More\""), "\(missing.text)")
    }

    /// Dark text on a dark button is pointed out after the build ("the button is hard to read").
    @Test func pointsOutTextThatsHardToRead() async throws {
        let session = await session()
        defer { session.close() }
        let app = """
        import { VStack, Text, Button } from "swiftjsx";
        export default function App() {
          return (
            <VStack foregroundStyle="#2c2723" background="#fdfaf6">
              <Text>Fine on linen</Text>
              <Button buttonStyle="plain" onPress={() => {}} padding={14} background="#231f1c" cornerRadius={12}>
                <Text>See the table</Text>
              </Button>
              <Button buttonStyle="plain" onPress={() => {}} padding={14} background="#231f1c">
                <Text foregroundStyle="#fdfaf6">Readable</Text>
              </Button>
              <Button buttonStyle="borderedProminent" title="System colors" onPress={() => {}} />
            </VStack>
          );
        }
        """
        let toolbox = Toolbox(session: session, model: testModel)
        let call = ToolCall(id: "1", name: "write_file", arguments: JSON.object(["path": "App.tsx", "content": .string(app)]).text)
        let result = await toolbox.run([call])[0].text
        #expect(result.contains("Hard to read"), "\(result)")
        #expect(result.contains("\"See the table\" is #2c2723 on #231f1c"), "\(result)")
        #expect(!result.contains("Readable") && !result.contains("Fine on linen") && !result.contains("System colors"), "\(result)")
        #expect(Contrast.parse(.string("white/70")).map { abs($0.a - 0.7) < 0.001 } == true)
    }

    /// A problem in a file the agent isn't changing doesn't count as a failed fix: it was
    /// stopped mid-request while working elsewhere ("the same problem came back three times").
    @Test func aProblemElsewhereDoesntStopIt() async throws {
        let session = await session()
        defer { session.close() }
        let broken = "export const status: \"in\" | \"out\" = String(\"in\");\n"
        let provider = ScriptedProvider([
            calls([("write_file", ["path": "status.ts", "content": .string(broken)]),
                   ("write_file", ["path": "App.tsx", "content": .string(counterApp)])]),
            calls([("write_file", ["path": "Other.tsx", "content": "export const a = 1;\n"])]),
            calls([("write_file", ["path": "Other.tsx", "content": "export const a = 2;\n"])]),
            calls([("write_file", ["path": "Other.tsx", "content": "export const a = 3;\n"])]),
            calls([("write_file", ["path": "status.ts", "content": "export const status: \"in\" | \"out\" = \"in\";\n"])]),
            done("Fixed."),
        ])
        let agent = Agent(session: session, model: testModel, provider: provider)
        #expect(await agent.send("go") == .finished)
        #expect(Agent.file(of: "src/PartySheet.tsx:46:47: error: Type 'string'…") == "src/PartySheet.tsx")
    }

    @Test func rejectsBadPathsAndBadArguments() async throws {
        let session = await session()
        defer { session.close() }
        let provider = ScriptedProvider([
            { _ in
                ModelReply(message: ChatMessage(role: .assistant, toolCalls: [
                    ToolCall(id: "a", name: "write_file", arguments: #"{"path": "../evil.tsx", "content": "x"}"#),
                    ToolCall(id: "b", name: "write_file", arguments: #"{"path": "styles.css", "content": "x"}"#),
                    ToolCall(id: "c", name: "write_file", arguments: #"{"path": "App.tsx", "content": "trunc"#),
                ]), usage: Usage(), stop: .maxTokens)
            },
            { request in
                let results = request.messages.suffix(3)
                #expect(results.allSatisfy { $0.isError })
                #expect(results.last?.text.contains("output limit") == true)
                return try done("Sorry.")(request)
            },
        ])
        let agent = Agent(session: session, model: testModel, provider: provider)
        #expect(await agent.send("go") == .finished)
        #expect(session.app.sources.keys.sorted() == ["App.tsx"])
    }

    @Test func asksThePersonAndWaitsForTheAnswer() async throws {
        let session = await session()
        defer { session.close() }
        let provider = ScriptedProvider([
            calls([("ask_user", ["question": "Celsius or Fahrenheit?", "choices": ["Celsius", "Fahrenheit"]])]),
            { request in
                #expect(request.messages.last?.text == "They answered: Celsius")
                return try done("Celsius it is.")(request)
            },
        ])
        let agent = Agent(session: session, model: testModel, provider: provider)
        let work = Task { await agent.send("a thermometer") }
        #expect(await eventually { agent.question != nil })
        #expect(agent.question?.choices == ["Celsius", "Fahrenheit"])
        agent.answer("Celsius")
        #expect(await work.value == .finished)
        #expect(agent.question == nil)
    }

    @Test func undoPutsTheAppBackAndTellsTheModel() async throws {
        let session = await session()
        defer { session.close() }
        let before = session.app
        let provider = ScriptedProvider([
            calls([("write_file", ["path": "App.tsx", "content": .string(counterApp)]),
                   ("set_manifest", ["name": "Counter"])]),
            done("Made it."),
            { request in
                #expect(request.messages.last?.text.contains("undid your changes") == true)
                return try done("OK.")(request)
            },
        ])
        let agent = Agent(session: session, model: testModel, provider: provider)
        await agent.send("make a counter")
        #expect(session.app.manifest.name == "Counter")
        #expect(await agent.undo())
        #expect(session.app.sources == before.sources)
        #expect(session.app.manifest.name == before.manifest.name)
        let runtime = try #require(session.runtime)
        #expect(await eventually { runtime.texts().contains("Your gadget shows up here.") }, "\(runtime.texts())")
        await agent.send("what now?")
        #expect(await agent.undo())
        #expect(await agent.undo() == false)
    }

    @Test func aTurnKnowsItsPlaceInTheConversation() async throws {
        let session = await session()
        defer { session.close() }
        let provider = ScriptedProvider([
            done("Hi."),
            calls([("write_file", ["path": "App.tsx", "content": .string(counterApp)])]),
            done("Made it."),
        ])
        let agent = Agent(session: session, model: testModel, provider: provider)
        await agent.send("hello")
        let firstEnd = try #require(agent.transcript.last?.id)
        await agent.send("make a counter")
        let first = try #require(agent.turns.first?.entries), second = try #require(agent.turns.last?.entries)
        #expect(first.upperBound == firstEnd + 1)
        #expect(second.lowerBound == first.upperBound)
        #expect(agent.transcript.filter { second.contains($0.id) }.count == agent.transcript.count - first.count)
    }

    @Test func aConversationSavedMidRequestCanBeUndoneAndGoesOn() async throws {
        let session = await session()
        defer { session.close() }
        let before = session.app
        let provider = ScriptedProvider([
            calls([("write_file", ["path": "App.tsx", "content": .string(counterApp)])]),
            calls([("ask_user", ["question": "Which color?"])]),
        ])
        let agent = Agent(session: session, model: testModel, provider: provider)
        let work = Task { await agent.send("make a counter") }
        #expect(await eventually { agent.question != nil })
        let saved = agent.saved
        agent.cancel()
        _ = await work.value

        // The request so far, as if it had been stopped: undoable, nothing left hanging.
        let turn = try #require(saved.turns.last)
        #expect(turn.outcome == .cancelled)
        #expect(saved.transcript.allSatisfy { turn.entries?.contains($0.id) == true })
        guard case .notice = saved.transcript.last?.kind else { Issue.record("no notice"); return }
        #expect(saved.history.last?.toolCalls.isEmpty == true)
        #expect(saved.note?.contains("interrupted") == true)

        let next = ScriptedProvider([{ request in
            #expect(request.messages.last?.text.contains("interrupted") == true)
            return try done("OK.")(request)
        }])
        let again = Agent(session: session, model: testModel, provider: next)
        again.restore(saved)
        #expect(await again.undo())
        #expect(session.app.sources == before.sources)
        await again.send("start over")
        #expect(next.requestCount == 1)
    }

    @Test func retriesWhenTheAPIIsBusyAndReportsFailures() async throws {
        let session = await session()
        defer { session.close() }
        let provider = ScriptedProvider([
            { _ in throw ProviderError.http(status: 529, message: "Overloaded") },
            done("Hi."),
            { _ in throw ProviderError.http(status: 401, message: "bad key") },
        ])
        let agent = Agent(session: session, model: testModel, provider: provider)
        agent.limits.retryDelays = [.milliseconds(10)]
        #expect(await agent.send("hello") == .finished)
        #expect(agent.transcript.contains { if case .notice(let t) = $0.kind { t.contains("busy") } else { false } })
        let outcome = await agent.send("again")
        guard case .failed(let message) = outcome else { Issue.record("\(outcome)"); return }
        #expect(message.contains("rejected"))
        // The failure's notice is the turn's (what Try Again goes by).
        #expect(agent.turns.last?.entries?.contains(try #require(agent.transcript.last?.id)) == true)
    }

    /// iOS closes a suspended app's connections: the request goes on when it's opened again.
    @Test func goesOnAfterTheConnectionDrops() async throws {
        let session = await session()
        defer { session.close() }
        let provider = ScriptedProvider([
            calls([("write_file", .object(["path": "App.tsx", "content": .string(counterApp)]))]),
            { _ in throw URLError(.networkConnectionLost) },
            done("A counter."),
            { _ in throw URLError(.badURL) },
        ])
        let agent = Agent(session: session, model: testModel, provider: provider)
        agent.limits.retryDelays = [.milliseconds(10)]
        #expect(await agent.send("a counter") == .finished)
        #expect(agent.transcript.contains { if case .notice(let t) = $0.kind { t.contains("connection dropped") } else { false } })
        // The first step said nothing in the chat, and still counts; the retry isn't a new one.
        #expect(agent.step == 2)
        // Other failures aren't worth another try.
        guard case .failed = await agent.send("again") else { Issue.record("didn't fail"); return }
        #expect(provider.requestCount == 4)
    }

    /// A background task whose progress stops for a while is ended by iOS.
    @Test func progressMovesEverySecondOfAStep() {
        var last: Int64 = -1
        for step in 1...3 {
            for second in 0...600 {
                let now = Agent.progress(step: step, seconds: Double(second))
                #expect(now > last, "step \(step), second \(second)")
                last = now
            }
        }
        #expect(last < 3 * Agent.unitsPerStep)
    }

    @Test func aRefusalStopsTheTurn() async throws {
        let session = await session()
        defer { session.close() }
        let provider = ScriptedProvider([
            { _ in ModelReply(message: ChatMessage(role: .assistant), usage: Usage(), stop: .refusal("Not that.")) },
        ])
        let agent = Agent(session: session, model: testModel, provider: provider)
        #expect(await agent.send("something") == .refused("Not that."))
    }

    @Test func modelsWithoutNativeToolsUseTheTextProtocol() async throws {
        let session = await session()
        defer { session.close() }
        let reply = """
        I'll write it.
        <tool name="write_file" path="App.tsx">
        \(counterApp)
        </tool>
        """
        let provider = ScriptedProvider([
            { request in
                // No native tools: they're described in the system prompt instead.
                #expect(request.tools.isEmpty)
                #expect(request.system.contains("<tool name=\"write_file\""))
                return ModelReply(message: ChatMessage(role: .assistant, text: reply), usage: Usage(), stop: .endTurn)
            },
            { request in
                // Results come back as a user message.
                let last = try #require(request.messages.last)
                #expect(last.role == .user)
                #expect(last.text.contains("<tool_result name=\"write_file\""), "\(last.text)")
                return ModelReply(message: ChatMessage(role: .assistant, text: "Done: a counter."), usage: Usage(), stop: .endTurn)
            },
        ])
        let agent = Agent(session: session, model: .unknown("small-model", provider: .openRouter), provider: provider)
        #expect(await agent.send("a counter") == .finished)
        let runtime = try #require(session.runtime)
        #expect(await eventually { runtime.texts().contains("Count: 0") })
        // The tool block is hidden in the chat.
        #expect(agent.transcript.contains { $0.kind == .reply("I'll write it.") })
    }

    @Test func templatesStartAnApp() async throws {
        let session = await session()
        defer { session.close() }
        let provider = ScriptedProvider([
            calls([("use_template", ["name": "list-detail"])]),
            done("Started."),
        ])
        let agent = Agent(session: session, model: testModel, provider: provider)
        #expect(await agent.send("a list app") == .finished)
        #expect(session.app.sources.keys.sorted() == ["App.tsx"])
        #expect(session.app.manifest.data.keys.sorted() == ["item"])
        #expect(session.problems.isEmpty, "\(session.problems)")
    }

    /// The scripted tip splitter, played as a model through the real loop.
    @Test func theDemoProviderPlaysTheScriptThroughTheLoop() async throws {
        let session = await session()
        defer { session.close() }
        let agent = Agent(session: session, model: .demo,
                          provider: DemoProvider(script: ScriptStep.tipSplitter, base: session.app.manifest))
        for step in ScriptStep.tipSplitter {
            #expect(await agent.send(step.prompt) == .finished)
        }
        #expect(session.app.manifest.name == "Tip Splitter")
        let runtime = try #require(session.runtime)
        #expect(await eventually { runtime.find("Toggle") != nil })
        #expect(session.problems.isEmpty, "\(session.problems)")
        #expect(agent.turns.count == ScriptStep.tipSplitter.count)
        // A type error came and went (step 3, fixed in step 4).
        let statuses = agent.transcript.compactMap { entry -> Bool? in
            if case .status(_, let isError) = entry.kind { return isError } else { return nil }
        }
        #expect(statuses.contains(true) && statuses.last == false, "\(statuses)")
    }

    @Test func openRouterCatalogBecomesPresets() {
        let json = """
        {"data": [
          {"id": "acme/coder", "name": "Acme: Coder", "context_length": 262144,
           "architecture": {"input_modalities": ["text", "image"], "output_modalities": ["text"]},
           "pricing": {"prompt": "0.0000003", "completion": "0.0000012", "input_cache_read": "0.00000003"},
           "top_provider": {"max_completion_tokens": 65536},
           "supported_parameters": ["tools", "tool_choice", "max_tokens"]},
          {"id": "acme/painter", "name": "Acme: Painter",
           "architecture": {"input_modalities": ["text"], "output_modalities": ["image"]}},
          {"id": "acme/tiny", "name": "Acme: Tiny", "context_length": 8192,
           "architecture": {"input_modalities": ["text"], "output_modalities": ["text"]},
           "pricing": {"prompt": "0", "completion": "0"}, "supported_parameters": ["max_tokens"]}
        ]}
        """
        let models = OpenRouterCatalog.parse(Data(json.utf8))
        #expect(models.map(\.id) == ["acme/coder", "acme/tiny"])
        let coder = models[0]
        #expect(coder.vision && coder.nativeTools && coder.contextTokens == 262_144 && coder.maxOutputTokens == 32_000)
        #expect(abs((coder.prices?.input ?? 0) - 0.3) < 1e-9 && abs((coder.prices?.output ?? 0) - 1.2) < 1e-9)
        #expect(abs((coder.prices?.cacheRead ?? 0) - 0.03) < 1e-9)
        #expect(!models[1].nativeTools && !models[1].vision && models[1].prices?.input == 0)
        #expect(models[0].provider == .openRouter)
    }

    @Test func settingsNeedAKeyWhenTheProviderDoes() {
        var settings = AgentSettings()
        #expect(settings.ready(keys: { _ in "k" }) == nil, "no model")
        settings.model = .claudeSonnet
        #expect(settings.ready(keys: { _ in nil }) == nil)
        #expect(settings.ready(keys: { _ in "sk" })?.key == "sk")
        settings.model = .unknown("qwen", provider: .custom(baseURL: URL(string: "http://mac.local:11434/v1")!))
        #expect(settings.ready(keys: { _ in nil })?.model.id == "qwen", "local servers need no key")
        let defaults = UserDefaults(suiteName: "AgentTests-\(UUID())")!
        settings.save(defaults)
        #expect(AgentSettings.load(defaults) == settings)
    }

    // MARK: Help content

    /// set_manifest declares data types and lexicons; the app is typed by them, and
    /// resolve_lexicon shows a lexicon's type (a bundled one: no network).
    @Test func declaresDataAndResolvesALexicon() async throws {
        let session = await session()
        defer { session.close() }
        let toolbox = Toolbox(session: session, model: .claudeSonnet)
        let manifest: JSON = ["data": ["note": ["type": "object", "required": ["text"], "properties": ["text": ["type": "string"]]]],
                              "lexicons": ["community.lexicon.calendar.event": "write"]]
        let app = """
        import { useCollection, Text, VStack } from "swiftjsx";
        export default function App() {
          const notes = useCollection("note");
          const events = useCollection("community.lexicon.calendar.event");
          return <VStack><Text>{notes.items.map((n) => n.value.text).join(", ")}</Text><Text>{events.items.length}</Text></VStack>;
        }
        """
        let results = await toolbox.run([
            ToolCall(id: "a", name: "set_manifest", arguments: manifest.text),
            ToolCall(id: "b", name: "write_file", arguments: (["path": "App.tsx", "content": .string(app)] as JSON).text),
            ToolCall(id: "c", name: "resolve_lexicon", arguments: #"{"nsid": "community.lexicon.calendar.event"}"#),
            ToolCall(id: "d", name: "set_manifest", arguments: #"{"lexicons": {"app.bsky.feed.post": "shout"}}"#),
        ])
        #expect(session.app.manifest.data.keys.sorted() == ["note"])
        #expect(session.app.manifest.lexicons == ["community.lexicon.calendar.event": .write])
        #expect(session.problems.isEmpty, "\(session.problems)")
        #expect(results[2].text.contains("CommunityLexiconCalendarEvent"), "\(results[2].text.prefix(300))")
        #expect(results[2].text.contains("startsAt"))
        #expect(results[3].text.contains("must be \"read\""))

        // A field the type doesn't have is a type error the agent sees.
        _ = await toolbox.run([ToolCall(id: "e", name: "write_file", arguments: (["path": "App.tsx", "content": .string(app.replacingOccurrences(of: "n.value.text", with: "n.value.body"))] as JSON).text)])
        #expect(session.problems.contains { $0.contains("body") }, "\(session.problems)")
    }

    /// Every template builds, type-checks and runs without an error.
    @Test func everyTemplateBuildsAndTypeChecks() async throws {
        #expect(Templates.all.count >= 6)
        let session = await session()
        defer { session.close() }
        for template in Templates.all {
            let edits: [Edit] = session.app.sources.keys.filter { template.files[$0] == nil }.map { .delete($0) }
                + template.files.map { .write($0.key, $0.value) } + [.manifest { template.apply(to: &$0); $0.lexicons = [:] }]
            let report = await session.apply(edits)
            await session.settle()
            #expect(report.errors.isEmpty, "\(template.name): \(report.summary)")
            #expect(session.problems.isEmpty, "\(template.name): \(session.problems)")
            // What it declares works: its actions run and its widgets draw.
            for action in template.parts.actions ?? [] where action.input == nil {
                #expect(try await !session.runAction(action.id, input: nil).isEmpty, "\(template.name): \(action.id)")
            }
            for widget in template.parts.widgets ?? [] {
                for family in widget.families {
                    let timeline = try await WidgetRenderer.render(session.app, widget: widget.id, family: family, compiler: GuestCompiler(mode: .production),
                                                                   storage: HostStorage(root: FileManager.default.temporaryDirectory.appendingPathComponent("template-widgets-\(UUID())")))
                    let entry = try #require(timeline.entries.first)
                    #expect(Toolbox.widgetImage(entry, images: timeline.images, width: family == "small" ? 158 : 338, height: 158, scale: 2) != nil)
                }
            }
        }
    }

    /// The Water example is the daily-goal template, file for file: what people see in the
    /// library is what the agent starts from. (Change one, copy it to the other.)
    @Test func theWaterExampleIsTheDailyGoalTemplate() throws {
        let template = try #require(Templates.named("daily-goal"))
        let water = try MiniApp.load(from: GuestCompilerTests.repo.appendingPathComponent("miniapps/water"))
        #expect(water.sources == template.files)
        var manifest = water.manifest
        template.apply(to: &manifest)
        #expect(manifest == water.manifest)
    }

    /// Starting from a template declares its widgets and actions, and drops the ones of the app before it.
    @Test func aTemplateBringsItsWidgetsAndActions() async throws {
        let session = await session()
        defer { session.close() }
        let provider = ScriptedProvider([
            calls([("use_template", ["name": "daily-goal"])]),
            { request in
                let said = request.messages.last?.text ?? ""
                #expect(said.contains("widget \"today\"") && said.contains("action \"add\"") && said.contains("no errors"), "\(said)")
                return try calls([("use_template", ["name": "form"])])(request)
            },
            done("Done."),
        ])
        let agent = Agent(session: session, model: testModel, provider: provider)
        #expect(await agent.send("a water tracker, then a form") == .finished)
        #expect(session.app.manifest.widgets.isEmpty && session.app.manifest.actions.isEmpty && session.app.manifest.liveActivities.isEmpty)
    }

    /// The eval's props, permissions and source checks (the 3D and device prompts).
    @Test func gradesPropsPermissionsAndSource() async throws {
        let session = await session()
        defer { session.close() }
        let app = """
        import { Scene3D, Sphere, pickPhoto } from "swiftjsx";
        export default function App() {
          return <Scene3D ar frame={{ height: 300 }} onTapGesture={() => void pickPhoto()}><Sphere radius={0.05} /></Scene3D>;
        }
        """
        let report = await session.apply([.write("App.tsx", app), .manifest { $0.permissions = [.camera] }])
        await session.settle()
        #expect(report.errors.isEmpty, "\(report.summary)")
        let prompts = try JSONDecoder().decode([EvalPrompt].self, from: Data("""
        [{"id": "a", "prompt": "", "expect": {"nodes": ["Scene3D"], "props": ["Scene3D.ar"], "permissions": ["camera"], "source": ["pickPhoto|takePhoto"]}},
         {"id": "b", "prompt": "", "expect": {"props": ["Scene3D.controls"], "permissions": ["health"], "source": ["useDeviceMotion"]}}]
        """.utf8))
        #expect(await prompts[0].failures(session, outcome: .finished) == [])
        #expect(await prompts[1].failures(session, outcome: .finished) == [
            "no Scene3D with controls on screen", "the manifest doesn't ask for the health permission", "the source doesn't use useDeviceMotion",
        ])
    }

    /// The code in the reference and the topic pages compiles and type-checks
    /// (so the agent isn't taught APIs that don't exist).
    @Test func theDocsExamplesTypeCheck() async throws {
        let pages = ["reference": Docs.reference].merging(Docs.topics) { a, _ in a }
        #expect(pages.count >= 10)
        let session = await session()
        defer { session.close() }
        for (name, page) in pages.sorted(by: { $0.key < $1.key }) {
            // A ```json block before an example is its manifest's "data" and "lexicons".
            var manifest: [String: Any] = [:]
            for block in page.matches(of: /```(tsx|json)\n([\s\S]*?)```/) {
                let code = String(block.output.2)
                if block.output.1 == "json" {
                    manifest = (try? JSONSerialization.jsonObject(with: Data(code.utf8))) as? [String: Any] ?? [:]
                    continue
                }
                guard code.contains("export default function App") else { continue }
                let data = (manifest["data"] as? [String: Any] ?? [:]).mapValues { JSONValue(any: $0) }
                let lexicons = (manifest["lexicons"] as? [String: String] ?? [:]).compactMapValues(LexiconAccess.init(rawValue:))
                manifest = [:]
                let report = await session.apply([.write("App.tsx", code), .manifest { $0.data = data; $0.lexicons = lexicons }])
                await session.settle()
                #expect(report.errors.isEmpty, "\(name): \(report.summary)")
                #expect(session.problems.isEmpty, "\(name): \(session.problems)")
            }
        }
    }

    @Test func writesAWidgetAndLooksAtIt() async throws {
        let session = await session()
        defer { session.close() }
        // The docs' widget example, as the agent would write it.
        let page = try #require(Docs.topics["widgets"])
        let widgetsFile = try #require(page.firstMatch(of: /```tsx\n([\s\S]*?)```/)).output.1
        let app = """
        import { VStack, Text, Button, useCollection } from "swiftjsx";
        import { addGlass, dayId } from "./Widgets";
        export { widgets } from "./Widgets";
        export default function App() {
          const glasses = useCollection("day").get(dayId(new Date()))?.value.glasses ?? 0;
          return <VStack><Text>{`${glasses} glasses`}</Text><Button title="Add" onPress={addGlass} /></VStack>;
        }
        """
        let day: JSON = ["type": "object", "required": ["glasses"], "properties": ["glasses": ["type": "integer", "minimum": 0]]]
        let provider = ScriptedProvider([
            calls([("set_manifest", ["widgets": [["id": "today", "title": "Water today", "families": ["small", "medium"]]], "data": ["day": day]]),
                   ("write_file", ["path": "Widgets.tsx", "content": .string(String(widgetsFile))]),
                   ("write_file", ["path": "App.tsx", "content": .string(app)])]),
            { request in
                #expect(request.messages.last?.text.contains("no errors") == true, "\(request.messages.last?.text ?? "")")
                return try calls([("render_widget", ["id": "today"]), ("render_widget", ["id": "nope"])])(request)
            },
            { request in
                let results = request.messages.suffix(2).map(\.text)
                #expect(results[0].contains("2 entries, small"), "\(results[0])")
                #expect(results[0].contains("of 8 glasses") && results[0].contains("Button"), "\(results[0])")
                #expect(results[1].contains("no widget \"nope\""), "\(results[1])")
                return try done("A water tracker with a widget.")(request)
            },
        ])
        let agent = Agent(session: session, model: testModel, provider: provider)
        #expect(await agent.send("water tracker with a widget") == .finished)
        #expect(session.app.manifest.widgets.map(\.families) == [["small", "medium"]])
        #expect(provider.requests.first?.tools.map(\.name).contains("render_widget") == true)

        // The eval's widget grading: renders every family and runs the button's action.
        let prompts = try JSONDecoder().decode([EvalPrompt].self, from: Data("""
        [{"id": "w", "prompt": "", "expect": {"widget": {"anyText": ["glasses"], "button": true}}},
         {"id": "x", "prompt": "", "expect": {"widget": {"anyText": ["nowhere"]}}}]
        """.utf8))
        #expect(await prompts[0].failures(session, outcome: .finished) == [])
        #expect(await prompts[1].failures(session, outcome: .finished) == ["none of [\"nowhere\"] in the widget"])
    }

    @Test func writesAShortcutsActionAndRunsIt() async throws {
        let session = await session()
        defer { session.close() }
        let app = """
        import { Text, defineActions } from "swiftjsx";
        const count = () => Number(localStorage.getItem("count") ?? "0");
        export const actions = defineActions({
          bump: (by: number) => { localStorage.setItem("count", String(count() + by)); return `Now ${count()}.`; },
        });
        export default function App() { return <Text>{`Count ${count()}`}</Text>; }
        """
        let provider = ScriptedProvider([
            calls([("set_manifest", ["actions": [["id": "bump", "title": "Bump", "input_title": "By", "input_type": "number"]]]),
                   ("write_file", ["path": "App.tsx", "content": .string(app)])]),
            calls([("run_action", ["id": "bump", "input": "2"]), ("run_action", ["id": "nope"])]),
            { request in
                let results = request.messages.suffix(2).map(\.text)
                #expect(results[0] == "It said: Now 2.", "\(results[0])")
                #expect(results[1].contains("no action \"nope\""), "\(results[1])")
                return try done("Done.")(request)
            },
        ])
        let agent = Agent(session: session, model: testModel, provider: provider)
        #expect(await agent.send("a counter siri can bump") == .finished)
        #expect(session.app.manifest.actions == [ActionDeclaration(id: "bump", title: "Bump", input: .init(title: "By", type: "number"))])
        // The preview restarted with the new data.
        let runtime = try #require(session.runtime)
        #expect(await eventually { runtime.texts().contains("Count 2") }, "\(runtime.texts())")
    }

    @Test func docsLookup() {
        #expect(Docs.lookup("canvas").contains("<Canvas"))
        #expect(Docs.lookup("Sheet").contains("Sheet"))
        #expect(Docs.lookup("useNavigation").contains("useNavigation"))
        #expect(Docs.lookup("Gauge").contains("Nothing called"))
        #expect(Docs.exportNames.contains("VStack"))
    }

    // MARK: The text tool protocol

    @Test func parsesTextToolCalls() {
        let tools = [
            ToolSpec(name: "write_file", description: "", parameters: ["type": "object", "properties": ["path": ["type": "string"], "content": ["type": "string"]], "required": ["path", "content"]]),
            ToolSpec(name: "set_manifest", description: "", parameters: ["type": "object", "properties": ["name": ["type": "string"]], "required": []]),
            ToolSpec(name: "read_file", description: "", parameters: ["type": "object", "properties": ["path": ["type": "string"]], "required": ["path"]]),
        ]
        let text = """
        Writing two files.
        <tool name="write_file" path="App.tsx">
        ```tsx
        export default function App() { return null; }
        ```
        </tool>
        <tool name="set_manifest">{"name": "Tips", "network": ["api.example.com"]}</tool>
        <tool name="read_file" path="a.ts"></tool>
        All done.
        """
        let (shown, calls) = TextToolProvider.parse(text, tools: tools)
        #expect(calls.map(\.name) == ["write_file", "set_manifest", "read_file"])
        #expect(calls[0].parsedArguments?["path"]?.string == "App.tsx")
        #expect(calls[0].parsedArguments?["content"]?.string == "export default function App() { return null; }\n")
        #expect(calls[1].parsedArguments?["network"]?[0]?.string == "api.example.com")
        #expect(calls[2].parsedArguments?["path"]?.string == "a.ts")
        #expect(shown.contains("Writing two files.") && shown.contains("All done.") && !shown.contains("<tool"))
    }

    /// A reply streaming in shows only what will stay: at every point, the start of what's
    /// shown when it's done, so its bubble only grows (no code in it that then goes).
    @Test func aReplyBeingWrittenShowsWhatItWillEndUpAs() {
        let text = """

        Writing it now.
        <tool name="write_file" path="App.tsx">
        export default function App() { return <Text>hi</Text>; }
        </tool>
        <tool name="set_manifest">{"name": "Tips"}</tool>
        Done: <b>tips</b> and a <toolbar>.


        """
        let final = TextToolProvider.parse(text, tools: []).text
        #expect(final.hasPrefix("Writing it now.") && final.hasSuffix("a <toolbar>."), "\(final)")
        var lastShown = ""
        for end in text.indices + [text.endIndex] {
            let shown = TextToolProvider.visibleWhileWriting(String(text[..<end]))
            #expect(final.hasPrefix(shown), "\(String(text[..<end]).debugDescription) showed \(shown.debugDescription)")
            #expect(shown.count >= lastShown.count)
            lastShown = shown
        }
        #expect(lastShown == final)
    }
}
