import Foundation
import Observation
import SwiftJSXHost

/// The agent that builds an app: our own tool loop over any model, with the
/// app open in an `EditSession`. The feedback (build, type and runtime
/// errors after every edit; the view tree; screenshots) does the heavy
/// lifting, so a cheaper model needs more turns rather than more intelligence.
@MainActor @Observable
public final class Agent {
    /// Guardrails for one request (one message from the person).
    public struct Limits: Sendable {
        /// Model calls per request.
        public var maxSteps = 30
        /// Tokens per request, cached input included.
        public var maxTokens = 2_000_000
        /// Stop when the same problem comes back this many times in a row.
        public var maxRepeatedProblem = 3
        /// Retries of a failed model call (rate limits, overload, a dropped connection).
        public var maxRetries = 3
        public var retryDelays: [Duration] = [.seconds(2), .seconds(8), .seconds(20)]
        /// Summarize the conversation before a request when it's grown past
        /// this many tokens (nil: half the context, at most 120k, since every
        /// call resends it).
        public var compactAt: Int?

        public init() {}
    }

    /// What the chat shows.
    public struct Entry: Identifiable, Sendable, Hashable, Codable {
        public enum Kind: Sendable, Hashable, Codable {
            case person(String)
            /// The agent's words (streamed in as they're written).
            case reply(String)
            /// A tool it used, in a few words ("Wrote App.tsx").
            case activity(String, isError: Bool)
            /// The build result after its edits.
            case status(String, isError: Bool)
            /// A guardrail stopped it, an API failed, or the person undid a turn.
            case notice(String)
        }
        public let id: Int
        public var kind: Kind
    }

    /// One request and what it cost, with the app as it was before (undo).
    public struct Turn: Sendable, Codable {
        public let prompt: String
        public let before: MiniApp
        public var usage = Usage()
        public var cost: Double?
        public var steps = 0
        public var outcome: Outcome = .finished
        /// Its entries in the transcript (nil in conversations saved before they were kept).
        public var entries: Range<Int>?
    }

    public enum Outcome: Sendable, Hashable, Codable {
        case finished
        case tooManySteps
        case tokenBudget
        case repeatedProblem(String)
        case refused(String?)
        case failed(String)
        case cancelled
    }

    public let session: EditSession
    public private(set) var model: ModelPreset
    public var limits = Limits()
    public private(set) var transcript: [Entry] = []
    /// The conversation as the model sees it.
    public private(set) var history: [ChatMessage] = []
    public private(set) var turns: [Turn] = []
    public private(set) var isRunning = false
    /// The request's model call now (from 1; 0 before the first), and when it began.
    @ObservationIgnored public private(set) var step = 0
    @ObservationIgnored private var stepBegan = ContinuousClock.now
    /// A question from `ask_user`, waiting for `answer(_:)`.
    public private(set) var question: (text: String, choices: [String])?
    /// Everything this agent has used, and what it cost.
    public private(set) var usage = Usage()
    public private(set) var cost: Double = 0

    @ObservationIgnored private var provider: ModelProvider
    @ObservationIgnored private let toolbox: Toolbox
    @ObservationIgnored private var nextID = 0
    /// Replies being written, as the model sends them (the transcript has what shows of them).
    @ObservationIgnored private var writing: [Int: String] = [:]
    @ObservationIgnored private var pendingNote: String?
    @ObservationIgnored private var answerContinuation: CheckedContinuation<String, Never>?
    @ObservationIgnored private var task: Task<Outcome, Never>?
    /// The request being worked on, so a conversation saved mid-request can undo it.
    @ObservationIgnored private var inProgress: Turn?

    public init(session: EditSession, model: ModelPreset, provider: ModelProvider) {
        self.session = session
        self.model = model
        self.provider = model.nativeTools ? provider : TextToolProvider(wrapping: provider)
        toolbox = Toolbox(session: session, model: model)
        toolbox.askUser = { [weak self] question, choices in
            await self?.ask(question, choices) ?? "(no answer)"
        }
    }

    /// The provider for a preset and its key.
    nonisolated public static func provider(for model: ModelPreset, key: String?, session: URLSession = .shared) -> ModelProvider {
        switch model.provider.kind {
        case .anthropic: AnthropicProvider(config: model.provider, key: key, session: session)
        case .openAICompatible: OpenAICompatibleProvider(config: model.provider, key: key, session: session)
        case .gemini: GeminiProvider(config: model.provider, key: key, session: session)
        case .onDevice: OnDeviceProvider()
        }
    }

    /// Switches model (the conversation carries over).
    public func use(_ model: ModelPreset, provider: ModelProvider) {
        self.model = model
        self.provider = model.nativeTools ? provider : TextToolProvider(wrapping: provider)
        toolbox.model = model
    }

    // MARK: Saving

    /// The conversation, to keep across launches: what the chat shows, what
    /// the model has seen, the turns (for undo) and what it all cost.
    public struct Saved: Codable, Sendable {
        public var transcript: [Entry]
        public var history: [ChatMessage]
        public var turns: [Turn]
        public var usage: Usage
        public var cost: Double
        public var note: String?
    }

    /// The conversation as it stands. Screenshots are left out (they're
    /// large, and the model can take a new one). Saved mid-request, it's as if the request
    /// had been stopped there: it can be undone, and the next one goes on from it.
    public var saved: Saved {
        var history = history
        var transcript = transcript
        var turns = turns
        var note = pendingNote
        if var turn = inProgress {
            // Calls whose results hadn't come back can't be sent again without them.
            if history.last?.role == .assistant, !(history.last?.toolCalls.isEmpty ?? true) { history.removeLast() }
            let notice = Entry(id: nextID + 1, kind: .notice("Stopped when the app closed."))
            transcript.append(notice)
            turn.outcome = .cancelled
            turn.entries = turn.entries.map { $0.lowerBound..<(notice.id + 1) }
            turns.append(turn)
            note = (note.map { $0 + "\n" } ?? "")
                + "(Your work on “\(turn.prompt)” was interrupted when the app closed: the files are as you left them.)"
        }
        history = history.map { message in
            guard !message.images.isEmpty else { return message }
            var message = message
            message.images = []
            message.text += message.text.isEmpty ? "(screenshot not kept)" : "\n(screenshot not kept)"
            return message
        }
        return Saved(transcript: transcript, history: history, turns: turns, usage: usage, cost: cost, note: note)
    }

    /// Picks up a saved conversation (before the first request).
    public func restore(_ saved: Saved) {
        guard !isRunning else { return }
        transcript = saved.transcript
        history = saved.history
        turns = saved.turns
        usage = saved.usage
        cost = saved.cost
        pendingNote = saved.note
        nextID = (transcript.map(\.id).max() ?? -1) + 1
    }

    // MARK: Requests

    /// Sends the person's message and works until the app does what they
    /// asked, a guardrail stops it, or it's cancelled.
    @discardableResult
    public func send(_ text: String) async -> Outcome {
        guard !isRunning else { return .failed("Already working") }
        isRunning = true
        let task = Task { await self.work(text) }
        self.task = task
        let outcome = await task.value
        self.task = nil
        isRunning = false
        return outcome
    }

    /// Stops the current request (after the model call or tool in flight).
    public func cancel() {
        task?.cancel()
        if let answerContinuation {
            self.answerContinuation = nil
            question = nil
            answerContinuation.resume(returning: "(The person didn't answer and stopped you.)")
        }
    }

    /// Answers the question from `ask_user`.
    public func answer(_ text: String) {
        guard let answerContinuation else { return }
        self.answerContinuation = nil
        question = nil
        add(.person(text))
        answerContinuation.resume(returning: text)
    }

    /// Context for the model that goes with the person's next message (who an app is for,
    /// say), without showing in the conversation.
    public func addNote(_ text: String) {
        pendingNote = (pendingNote.map { $0 + "\n" } ?? "") + text
    }

    /// Puts the app back to how it was before the last request.
    @discardableResult
    public func undo() async -> Bool {
        guard !isRunning, let turn = turns.popLast() else { return false }
        await session.restore(turn.before)
        add(.notice("Undid “\(turn.prompt)”"))
        pendingNote = (pendingNote.map { $0 + "\n" } ?? "")
            + "(The person undid your changes for “\(turn.prompt)”: the files are back to how they were before it.)"
        return true
    }

    private func work(_ text: String) async -> Outcome {
        var turn = Turn(prompt: text, before: session.app)
        step = 0
        stepBegan = .now
        let firstEntry = add(.person(text))
        turn.entries = firstEntry..<(firstEntry + 1)
        inProgress = turn
        defer { inProgress = nil }
        if let summaryCost = await compactIfNeeded() {
            turn.usage = turn.usage + summaryCost.usage
            turn.cost = summaryCost.cost
        }
        var message = text
        if let pendingNote { message = pendingNote + "\n\n" + message }
        pendingNote = nil
        history.append(.user(message + "\n\n" + appState()))

        var repeated = 0
        var lastProblem: String?
        var outcome = Outcome.finished
        toolbox.beginRequest()
        // The step its edits first left no errors (reset when errors come back).
        var cleanSince: Int?
        loop: while true {
            if turn.steps >= limits.maxSteps { outcome = .tooManySteps; break }
            if turn.usage.total >= limits.maxTokens { outcome = .tokenBudget; break }
            if Task.isCancelled { outcome = .cancelled; break }
            turn.steps += 1
            step = turn.steps
            stepBegan = .now
            let reply: ModelReply
            do {
                reply = try await call()
            } catch is CancellationError {
                outcome = .cancelled; break
            } catch let error as URLError where error.code == .cancelled {
                outcome = .cancelled; break
            } catch {
                outcome = .failed("\(error)"); break
            }
            turn.usage = turn.usage + reply.usage
            usage = usage + reply.usage
            let replyCost = reply.usage.cost(model.prices)
            if let replyCost {
                turn.cost = (turn.cost ?? 0) + replyCost
                cost += replyCost
            }
            history.append(reply.message)
            if case .refusal(let why) = reply.stop {
                outcome = .refused(why); break
            }
            let calls = reply.message.toolCalls
            if calls.isEmpty { outcome = .finished; break }
            if Task.isCancelled {
                history += calls.map { .toolResult($0, "(Cancelled by the person.)", isError: true) }
                outcome = .cancelled; break
            }
            var results = await toolbox.run(calls)
            if reply.stop == .maxTokens {
                // A reply cut off mid-call: say why its arguments didn't parse.
                results = results.map { r in
                    guard r.isError else { return r }
                    var r = r
                    r.text += " Your reply hit the output limit: write smaller files, one per reply."
                    return r
                }
            }
            history += results
            for (call, result) in zip(calls, results) { add(.activity(Self.describe(call, result), isError: result.isError)) }
            if calls.contains(where: { Toolbox.editTools.contains($0.name) }) {
                let failing = toolbox.lastProblem != nil
                add(.status(session.lastBuild == nil ? "Not built" : (failing ? "Problem: " + ((toolbox.lastProblem ?? "").split(separator: "\n").first ?? "") : "Built, no errors"), isError: failing))
                let editedFiles = Set(calls.compactMap { $0.parsedArguments?["path"]?.string.map(Toolbox.normalize) })
                if let problem = toolbox.lastProblem, problem == lastProblem,
                   Self.file(of: problem).map({ editedFiles.contains($0) }) ?? true {
                    // It tried to fix it and couldn't. (A problem left alone in a file it
                    // didn't touch isn't a failed fix: the result keeps showing it.)
                    repeated += 1
                    if repeated + 1 >= limits.maxRepeatedProblem { outcome = .repeatedProblem(problem); break loop }
                } else if toolbox.lastProblem != lastProblem {
                    repeated = 0
                }
                lastProblem = toolbox.lastProblem
                if toolbox.lastProblem == nil { cleanSince = cleanSince ?? turn.steps } else { cleanSince = nil }
            }
            // Cheap models keep polishing a working app until they run out of
            // steps: say when it's time to stop, on the last result.
            if let note = Self.stopNote(step: turn.steps, maxSteps: limits.maxSteps, cleanSince: cleanSince), let last = history.indices.last {
                history[last].text += "\n\n" + note
            }
        }
        turn.outcome = outcome
        if let notice = Self.notice(outcome) { add(.notice(notice)) }
        turn.entries = firstEntry..<(nextID + 1)
        turns.append(turn)
        return outcome
    }

    /// What a step counts for in `progress`.
    public nonisolated static let unitsPerStep: Int64 = 10_000

    /// How far along the request is, out of `limits.maxSteps` steps of `unitsPerStep`.
    public var progress: Int64 { Self.progress(step: step, seconds: (ContinuousClock.now - stepBegan) / .seconds(1)) }

    /// It only goes up, and moves every second of a step, however long the model thinks or
    /// writes a file without a word in the chat: iOS ends a background task that looks
    /// stalled. A step nears its end without reaching it (half of it in the first minute);
    /// one that really hangs ends with its request's timeout.
    public nonisolated static func progress(step: Int, seconds: Double) -> Int64 {
        let seconds = max(0, seconds)
        return Int64(max(0, step - 1)) * unitsPerStep + Int64(Double(unitsPerStep - 1) * seconds / (seconds + 60))
    }

    /// Whether a model call failed because the connection went away, not because of what was
    /// asked: no signal for a moment, or iOS suspended the app and closed its connections
    /// (which it hears about when it's opened again).
    nonisolated static func isDropped(_ error: any Error) -> Bool {
        guard let code = (error as? URLError)?.code else { return false }
        return [.networkConnectionLost, .notConnectedToInternet, .timedOut].contains(code)
    }

    /// One model call, streamed into the transcript, retried when the API is busy or the
    /// connection dropped.
    private func call() async throws -> ModelReply {
        let request = ModelRequest(system: systemPrompt(), messages: contextWindow(), tools: toolbox.specs, model: model)
        var attempt = 0
        while true {
            let replyID = add(.reply(""))
            let (stream, continuation) = AsyncStream<StreamEvent>.makeStream()
            let pump = Task { @MainActor [weak self] in
                for await event in stream {
                    if case .text(let piece) = event { self?.append(piece, to: replyID) }
                }
            }
            do {
                let reply = try await provider.send(request) { continuation.yield($0) }
                continuation.finish()
                await pump.value
                // The reply as the model wrote it (text protocol tool blocks are hidden in the UI).
                let shown = model.nativeTools ? reply.message.text : TextToolProvider.parse(reply.message.text, tools: request.tools).text
                setReply(shown, id: replyID)
                return reply
            } catch {
                continuation.finish()
                await pump.value
                remove(replyID)
                let dropped = Self.isDropped(error)
                if dropped || (error as? ProviderError)?.isTransient == true, attempt < limits.maxRetries, !Task.isCancelled {
                    let delay = limits.retryDelays[min(attempt, limits.retryDelays.count - 1)]
                    attempt += 1
                    add(.notice("\(dropped ? "The connection dropped" : "The model's API is busy"); trying again in \(Int(delay / .seconds(1))) s…"))
                    try await Task.sleep(for: delay)
                    continue
                }
                throw error
            }
        }
    }

    /// Roughly how many tokens messages take.
    static func estimate(_ messages: [ChatMessage]) -> Int {
        messages.reduce(0) { $0 + ($1.text.utf8.count + $1.toolCalls.reduce(0) { $0 + $1.arguments.utf8.count }) / 3 + $1.images.count * 1_600 }
    }

    /// Between requests, a long conversation is replaced by the model's own
    /// summary of it: the files are the real state, and they're in every
    /// request's app state. The summary call shares the cached prefix, so
    /// it's cheap. If it fails, old output is elided instead (`contextWindow`).
    private func compactIfNeeded() async -> (usage: Usage, cost: Double?)? {
        let threshold = limits.compactAt ?? min(model.contextTokens / 2, 120_000)
        guard Self.estimate(history) > threshold else { return nil }
        let ask = ChatMessage.user("""
        (The conversation is getting long, so it will be replaced by your summary. Don't call any tools: reply with         a summary for yourself, under 400 words, of what the person asked for over the whole conversation, what         you decided and built (files and what each exports), what they said they liked or didn't, and anything         left to do. The files themselves will be in the next message, so don't copy code.)
        """)
        let request = ModelRequest(system: systemPrompt(), messages: contextWindow() + [ask], tools: toolbox.specs, model: model)
        guard let reply = try? await provider.send(request, onEvent: { _ in }) else { return nil }
        let replyCost = reply.usage.cost(model.prices)
        usage = usage + reply.usage
        if let replyCost { cost += replyCost }
        let summary = (model.nativeTools ? reply.message.text : TextToolProvider.parse(reply.message.text, tools: request.tools).text)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard !summary.isEmpty else { return (reply.usage, replyCost) }
        history = []
        pendingNote = "(A summary of the conversation so far, written by you:\n\(summary))" + (pendingNote.map { "\n" + $0 } ?? "")
        add(.notice("Summarized the earlier conversation to keep requests small"))
        return (reply.usage, replyCost)
    }

    /// The history to send: all of it, unless it's getting too big for the
    /// model's context, when old tool output (file contents, trees,
    /// screenshots) is elided first.
    private func contextWindow() -> [ChatMessage] {
        let budget = Int(Double(model.contextTokens) * 0.6)
        var messages = history
        guard Self.estimate(messages) > budget else { return messages }
        let keep = 6
        for i in messages.indices.dropLast(keep) where messages[i].role == .tool {
            messages[i].text = "(Old output elided to save space: call the tool again if you need it.)"
            messages[i].images = []
        }
        for i in messages.indices.dropLast(keep) where messages[i].role == .assistant {
            for j in messages[i].toolCalls.indices where messages[i].toolCalls[j].arguments.count > 400 {
                messages[i].toolCalls[j].arguments = "{\"note\":\"elided\"}"
            }
            messages[i].native = nil
        }
        return messages
    }

    /// The file a problem is in ("src/Home.tsx:4:23: error: …" → "src/Home.tsx").
    static func file(of problem: String) -> String? {
        guard let match = problem.firstMatch(of: /^([^\s:]+\.tsx?):\d+/) else { return nil }
        return String(match.output.1)
    }

    /// A nudge to finish, when it's time.
    public static func stopNote(step: Int, maxSteps: Int, cleanSince: Int?) -> String? {
        let left = maxSteps - step
        if left <= 2 { return "(You have \(left) model call\(left == 1 ? "" : "s") left for this request: finish now with a short summary of what works.)" }
        if let clean = cleanSince, step - clean >= 4 {
            return "(It has built and run with no errors for \(step - clean) steps. If it does what the person asked, stop now and reply with a short summary; don't add more to it.)"
        }
        return nil
    }

    // MARK: Prompt

    public func systemPrompt() -> String {
        Self.instructions + "\n\n# SwiftJSX reference\n\n" + Docs.reference
    }

    /// Where things stand, sent with each of the person's messages.
    func appState() -> String {
        let m = session.app.manifest
        var lines = ["<app_state>", "Name: \(m.name). Main file: \(m.main). Permissions: [\(m.permissions.map(\.rawValue).joined(separator: ", "))]. Network: [\(m.network.joined(separator: ", "))].", "Files:"]
        for path in session.app.sources.keys.sorted() {
            lines.append("- \(path) (\(session.app.sources[path]!.split(separator: "\n", omittingEmptySubsequences: false).count) lines)")
        }
        let errors = session.errors
        lines.append(errors.isEmpty ? "It builds and runs with no errors." : "Current errors:\n" + errors.prefix(3).joined(separator: "\n\n"))
        lines.append("</app_state>")
        return lines.joined(separator: "\n")
    }

    static let instructions = """
    You are the builder inside SwiftJSX, an iPhone app where people describe a small app and you make it. You write it in TypeScript and React (TSX) with SwiftJSX components, which render as native SwiftUI. The person watches a live preview that updates after each of your edits. They aren't a developer: never show them code, and keep your replies short (a sentence or two on what you made or changed, and what to try). Talk about the app, not your work on it: no "build", "type errors", "view tree", "screenshot", "manifest" or "atproto", and don't list what you couldn't check (say what to try on the phone instead).

    # How to work

    1. For a new app, start from the closest template (use_template) unless it's tiny, and give it a name, an icon and its data types (set_manifest). Decide how it looks first: an app about one thing (a counter, a habit, a timer, a mood) gets a designed, full-bleed screen (`Stage`, docs "design"; the daily-goal template shows it), not a plain list.
    2. Before the first edit, plan in a sentence or two: which files, and what each one exports. Look up only what you're unsure of (a few docs topics at most), then write all the files of a change in one reply (several write_file calls), so every import has its file.
    3. Write whole files with write_file. Keep each file under 250 lines: put screens, components and logic in their own files.
    4. After your edits you get the build, type and runtime results with the last of them, so don't call check too. Fix every error before you finish, all of a file's in one write.
    5. Look at it once with a screenshot when you can (otherwise view_tree), not after every small change: is it readable, and something the person would show a friend? Try what you built with use_preview (tap through it, type in its fields) the way the person will.
    6. A new app that keeps something worth a glance (what's due, a count or goal, a streak, a mood or a log, what they're in the middle of, what's next) isn't finished without its Home Screen widget: once the app works, read docs "widgets" and make one in small and medium, with their data drawn (a ring, bars, a week of squares) and a button for what they do most. Not for a game or a one-off tool, and not for later changes unless they ask.
    7. When it builds with no errors and does what the person asked, stop: reply with a short summary and no tool calls. Don't add other features beyond the request, and don't ask for confirmation of things you can decide.
    8. When something doesn't work for the person, reproduce it first with use_preview, find the cause, then fix it. Never rewrite App.tsx or add test screens, timers or console probes to try things, and never write test records into their data: what's in the app is real. If you add something while trying it, take it out before you finish.

    # Rules

    - The main file (App.tsx) must `export default function App()`.
    - Imports: "react", "swiftjsx", and only these preinstalled libraries: zustand (and zustand/middleware), @tanstack/react-query, date-fns, valibot, immer, nanoid, jotai. Your own files by relative path ("./store"). Nothing else is installed.
    - There is no DOM or HTML: no div, span, document, window or CSS. Lay out with VStack, HStack, ZStack, Form, List and ScrollView, and style with props.
    - The app's data (what the person makes or logs) goes in useCollection, over record types you declare with set_manifest (data). It syncs to the person's atproto account and can be shared (docs "data"). For data other atproto apps already define (Bluesky posts, calendar events), use their lexicon (find_lexicons, set_manifest lexicons). usePersistentState is only for small settings this phone alone needs.
    - fetch only reaches hosts listed in the manifest's network (set_manifest). Prefer apps that work offline; use only free APIs that need no key.
    - The `native` APIs aren't available to apps.
    - Home Screen widgets: declare them with set_manifest (widgets), export them from App.tsx, and check each with render_widget (docs "widgets"). They aren't on the Home Screen until the person adds one: say "tap ⋯ at the top of the gadget, then Add Widget".
    - Shortcuts and Siri actions: declare them with set_manifest (actions), export them from App.tsx, and try each with run_action (docs "actions").
    - "Make it shine", or a look the person picks: restyle the whole app and its widgets as docs "design" says, with every feature, word and record kept.
    - Sharing it with people, using it together, its icon on the Home Screen: gadg.at does these. Say how, in docs "gadgat"'s words; don't build them or guess.
    - Use ask_user only when a choice really matters to the person.
    - Unless the person asks for a look, or it's an app about one thing (docs "design"), keep it calm and bright: the system background, one accent color, no moving backdrop. Text on a colored fill (a dark button) sets its own foregroundStyle.
    """

    // MARK: Transcript

    @discardableResult
    private func add(_ kind: Entry.Kind) -> Int {
        nextID += 1
        transcript.append(Entry(id: nextID, kind: kind))
        return nextID
    }

    /// A reply as it streams in, shown as it will be when it's done: without the blank lines
    /// before a tool call, or the text protocol's tool blocks (a file's code), which `setReply`
    /// takes out at the end. Shown as they came, the bubble grew tall and then shrank.
    private func append(_ piece: String, to id: Int) {
        guard let i = transcript.lastIndex(where: { $0.id == id }), case .reply(let shown) = transcript[i].kind else { return }
        let text = writing[id, default: ""] + piece
        writing[id] = text
        let now = model.nativeTools ? text.trimmingCharacters(in: .whitespacesAndNewlines) : TextToolProvider.visibleWhileWriting(text)
        if now != shown { transcript[i].kind = .reply(now) }
    }

    private func setReply(_ text: String, id: Int) {
        writing[id] = nil
        guard let i = transcript.lastIndex(where: { $0.id == id }) else { return }
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty { transcript.remove(at: i) } else { transcript[i].kind = .reply(trimmed) }
    }

    private func remove(_ id: Int) {
        writing[id] = nil
        transcript.removeAll { $0.id == id }
    }

    private func ask(_ text: String, _ choices: [String]) async -> String {
        add(.reply(text + (choices.isEmpty ? "" : "\n" + choices.map { "• \($0)" }.joined(separator: "\n"))))
        return await withCheckedContinuation { continuation in
            answerContinuation = continuation
            question = (text, choices)
        }
    }

    static func describe(_ call: ToolCall, _ result: ChatMessage) -> String {
        let args = call.parsedArguments
        let path = args?["path"]?.string ?? ""
        let failed = result.isError ? " (failed)" : ""
        switch call.name {
        case "write_file": return "Wrote \(path)\(failed)"
        case "read_file": return "Read \(path)\(failed)"
        case "delete_file": return "Deleted \(path)\(failed)"
        case "set_manifest": return "Changed the app's settings\(failed)"
        case "use_template": return "Started from the \(args?["name"]?.string ?? "") template\(failed)"
        case "list_files": return "Looked at the files"
        case "check": return "Checked for problems"
        case "view_tree": return "Looked at the preview"
        case "use_preview":
            switch args?["action"]?.string {
            case "type": return "Typed in the preview\(failed)"
            case "set": return "Changed a setting in the preview\(failed)"
            case "close": return "Closed a sheet in the preview\(failed)"
            case "back": return "Went back in the preview\(failed)"
            default: return "Tapped in the preview\(failed)"
            }
        case "run_action": return "Ran the \(args?["id"]?.string ?? "") action\(failed)"
        case "render_widget": return "Looked at the \(args?["id"]?.string ?? "") widget\(failed)"
        case "screenshot": return "Took a screenshot\(failed)"
        case "logs": return "Read the console"
        case "docs": return "Read the docs on \(args?["topic"]?.string ?? "")"
        case "ask_user": return "Asked you a question"
        default: return "\(call.name)\(failed)"
        }
    }

    static func notice(_ outcome: Outcome) -> String? {
        switch outcome {
        case .finished: nil
        case .tooManySteps: "Stopped: that took too many steps. Say “keep going” to continue, or describe what to change."
        case .tokenBudget: "Stopped: this request used its token budget. Say “keep going” to continue."
        case .repeatedProblem(let problem): "Stopped: the same problem came back three times. " + problem.split(separator: "\n").prefix(2).joined(separator: " ")
        case .refused(let why): "The model declined" + (why.map { ": \($0)" } ?? ".")
        case .failed(let message): message
        case .cancelled: "Stopped."
        }
    }
}
