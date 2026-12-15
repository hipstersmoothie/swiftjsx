import SwiftJSX
import SwiftJSXAgent
import SwiftJSXCompiler
import SwiftJSXHost
import SwiftUI

/// The create screen's state: an `EditSession` and the conversation, with
/// the agent when one is set up (Settings), or a script without one.
@MainActor @Observable
final class Editor: Identifiable {
    struct Message: Identifiable {
        enum Role { case person, agent }
        let id = UUID()
        let role: Role
        let text: String
        var status: String?
    }

    let session: EditSession
    /// The agent, when a model and key are set up.
    let agent: Agent?
    private(set) var messages: [Message] = []
    private(set) var script: [ScriptStep]
    private(set) var stepsDone = 0
    private(set) var isPlaying = false
    @ObservationIgnored private weak var library: Library?

    nonisolated let id = UUID()
    var nextStep: ScriptStep? { stepsDone < script.count ? script[stepsDone] : nil }

    /// The helper model (Settings: on-device by default), for small jobs.
    @ObservationIgnored let helper: Helper?
    /// The helper's name for a new app, shown while the builder works on it.
    private(set) var proposedName: String?
    /// What the person might ask for next (the helper's ideas).
    private(set) var ideas: [String] = []
    /// The title: the app's name, or the helper's while it's still "New App".
    var title: String {
        let name = session.app.manifest.name
        return name == MiniApp.blank().manifest.name ? (proposedName ?? name) : name
    }

    init(app: MiniApp, library: Library, script: [ScriptStep]) {
        // Unsaved work from a launch that ended without Save or Close comes back.
        let draft = library.storage.loadDraft(for: app.id)
        session = EditSession(app: draft?.app ?? app, storage: library.storage)
        agent = library.makeAgent(for: session)
        helper = agent == nil ? nil : library.agentSettings.helper()
        if let agent, let chat = draft?.chat ?? library.storage.loadChat(for: app.id) {
            agent.restore(chat)
        }
        self.library = library
        self.script = agent == nil ? script : []
        let isNew = app.sources.count <= 1 && app.manifest.forkedFrom == nil && !library.mine.contains { $0.id == app.id }
        messages = [Message(role: .agent, text: agent != nil
            ? (isNew ? "What would you like to make?" : "What would you like to change in \(app.manifest.name)?")
            : script.isEmpty
                ? "Set up the agent (the gear in the library) to make changes. Without it there are no edits for this app."
                : "Set up the agent (the gear in the library) to describe your own app. Until then, these turns are scripted.")]
    }

    /// Sends the person's message to the agent.
    func send(_ text: String) {
        guard let agent, !agent.isRunning else { return }
        ideas = []
        // A new app gets a name, icon and description from the helper while the builder
        // works; it's applied when the request ends, unless the builder named it first.
        let blankName = MiniApp.blank().manifest.name
        let naming: Task<(AppIdentity, Usage)?, Never>? = helper.flatMap { helper in
            guard session.app.manifest.name == blankName, agent.turns.isEmpty else { return nil }
            return Task { [weak self] in
                guard let named = try? await helper.nameApp(for: text, isSymbol: { UIImage(systemName: $0) != nil }) else { return nil }
                self?.proposedName = named.0.name
                return named
            }
        }
        Task {
            let before = agent.cost
            let tokensBefore = agent.usage.total
            await agent.send(text)
            UsageLog.add(appID: session.app.id, cost: agent.cost - before, tokens: agent.usage.total - tokensBefore)
            if let (identity, usage) = await naming?.value {
                UsageLog.add(appID: session.app.id, cost: usage.cost(helper?.model.prices) ?? 0, tokens: usage.total)
                if !session.isClosed, session.app.manifest.name == blankName {
                    await session.apply([.manifest { manifest in
                        manifest.name = identity.name
                        manifest.icon = .init(symbol: identity.symbol, color: identity.color)
                        if !identity.description.isEmpty { manifest.description = identity.description }
                    }])
                }
            }
            proposedName = nil
            suggestNext(after: text)
            guard !session.isClosed, let library else { return }
            try? library.storage.saveDraft(.init(app: session.app, chat: agent.saved))
        }
    }

    /// Asks the helper what to ask for next (shown under the composer).
    private func suggestNext(after request: String) {
        guard let helper, let agent, !session.isClosed else { return }
        let lastReply = agent.transcript.reversed().lazy.compactMap { entry -> String? in
            if case .reply(let text) = entry.kind { text } else { nil }
        }.first
        let manifest = session.app.manifest
        Task { [weak self] in
            guard let (ideas, usage) = try? await helper.suggestions(app: manifest.name, description: manifest.description,
                                                                    lastRequest: request, lastReply: lastReply) else { return }
            UsageLog.add(appID: manifest.id, cost: usage.cost(helper.model.prices) ?? 0, tokens: usage.total)
            guard let self, !agent.isRunning else { return }
            self.ideas = ideas
        }
    }

    func start() async {
        let report = await session.start()
        messages[0].status = "Started: " + report.statusLine
    }

    /// Plays the next scripted turn: the person's message, the edits, the reply.
    @discardableResult
    func playNext() async -> EditReport? {
        guard let step = nextStep, !session.isClosed else { return nil }
        stepsDone += 1
        messages.append(Message(role: .person, text: step.prompt))
        let report = await session.apply(step.edits)
        messages.append(Message(role: .agent, text: step.reply, status: report.statusLine))
        return report
    }

    func playAll(pause: Duration = .seconds(1.5)) async {
        isPlaying = true
        defer { isPlaying = false }
        while nextStep != nil, !session.isClosed {
            await playNext()
            try? await Task.sleep(for: pause)
        }
    }

    func save() {
        do {
            try session.save()
            if let library {
                if let agent { try? library.storage.saveChat(agent.saved, for: session.app.id) }
                library.storage.removeDraft(for: session.app.id)
            }
            library?.reload()
            if let library { library.widgets.refresh(apps: library.allApps, only: [session.app.id]) }
            close()
        } catch {
            library?.alert = "Couldn't save \(session.app.manifest.name): \(error)"
        }
    }

    /// Closes without saving: the unsaved edits and conversation go.
    func close() {
        agent?.cancel()
        library?.storage.removeDraft(for: session.app.id)
        session.close()
        library?.editor = nil
    }
}

struct CreateView: View {
    let editor: Editor
    @State private var tab = Tab.chat
    @State private var openFile: String?
    @State private var tree = ""
    @State private var screenshot: UIImage?

    enum Tab: String, CaseIterable { case chat = "Chat", problems = "Problems", tree = "View Tree", files = "Files" }

    private var session: EditSession { editor.session }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                preview
                    .frame(maxHeight: .infinity)
                Picker("Panel", selection: $tab) {
                    ForEach(Tab.allCases, id: \.self) { tab in
                        Text(tab == .problems && !session.problems.isEmpty ? "Problems (\(session.problems.count))" : tab.rawValue)
                    }
                }
                .pickerStyle(.segmented)
                .padding(.horizontal)
                .padding(.vertical, 8)
                panel
                    .frame(height: 260)
                composer
            }
            .navigationTitle(editor.title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Close") { editor.close() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") { editor.save() }
                        .disabled(session.running == nil || editor.agent?.isRunning == true)
                }
                if let agent = editor.agent {
                    ToolbarItem(placement: .topBarTrailing) {
                        Button("Undo", systemImage: "arrow.uturn.backward") { Task { await agent.undo() } }
                            .disabled(agent.turns.isEmpty || agent.isRunning)
                    }
                }
            }
        }
        .task { await editor.start() }
        .onDisappear { editor.session.close() }
    }

    // MARK: Preview

    private var preview: some View {
        ZStack {
            if let runtime = session.runtime {
                ReactView(runtime: runtime)
                    .id(ObjectIdentifier(runtime))
            } else if session.isBusy {
                ProgressView("Building…")
            } else {
                ContentUnavailableView("Nothing to show yet", systemImage: "hammer", description: Text("The app appears here once it builds."))
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 20, style: .continuous).strokeBorder(.separator))
        .overlay(alignment: .topTrailing) {
            if session.isBusy && session.runtime != nil {
                ProgressView().padding(10)
            }
        }
        .padding(.horizontal, 12)
        .padding(.top, 8)
    }

    // MARK: Panels

    @ViewBuilder private var panel: some View {
        switch tab {
        case .chat: chat
        case .problems: problems
        case .tree: viewTree
        case .files: files
        }
    }

    private var chat: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 10) {
                ForEach(editor.messages) { message in
                    MessageBubble(message: message)
                }
                if let agent = editor.agent {
                    ForEach(agent.transcript) { entry in
                        EntryRow(entry: entry)
                    }
                    if agent.isRunning && agent.question == nil {
                        ProgressView().frame(maxWidth: .infinity, alignment: .leading)
                    }
                    if !agent.turns.isEmpty || agent.isRunning {
                        Text(usageLine(agent))
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                            .frame(maxWidth: .infinity, alignment: .center)
                    }
                }
            }
            .padding(.horizontal)
            .padding(.bottom, 8)
        }
        // Follows the conversation as it grows.
        .defaultScrollAnchor(.bottom)
        .defaultScrollAnchor(.bottom, for: .sizeChanges)
    }

    private var problems: some View {
        Group {
            if session.problems.isEmpty {
                ContentUnavailableView("No problems", systemImage: "checkmark.circle", description: Text("It builds, type-checks and runs."))
            } else {
                ScrollView {
                    VStack(alignment: .leading, spacing: 12) {
                        ForEach(Array(session.problems.enumerated()), id: \.offset) { _, problem in
                            Text(problem)
                                .font(.system(size: 11, design: .monospaced))
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .padding(8)
                                .background(.red.opacity(0.08), in: RoundedRectangle(cornerRadius: 8))
                        }
                    }
                    .padding(.horizontal)
                }
            }
        }
    }

    /// What the agent's tools will see: the view tree as text, and a screenshot.
    private var viewTree: some View {
        VStack(spacing: 6) {
            HStack {
                Button("Refresh", systemImage: "arrow.clockwise") { captureTree() }
                Spacer()
                Button("Screenshot", systemImage: "camera") { screenshot = session.runtime?.screenshot().flatMap(UIImage.init(data:)) }
            }
            .font(.footnote)
            .padding(.horizontal)
            ScrollView([.vertical, .horizontal]) {
                Text(tree.isEmpty ? "Tap Refresh." : tree)
                    .font(.system(size: 10, design: .monospaced))
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal)
            }
        }
        .onAppear { captureTree() }
        .sheet(isPresented: Binding { screenshot != nil } set: { if !$0 { screenshot = nil } }) {
            if let screenshot {
                Image(uiImage: screenshot).resizable().scaledToFit().padding().presentationDetents([.large])
            }
        }
    }

    private var files: some View {
        List(session.app.sources.keys.sorted(), id: \.self) { path in
            Button {
                openFile = path
            } label: {
                LabeledContent(path, value: "\(session.app.sources[path]!.split(separator: "\n", omittingEmptySubsequences: false).count) lines")
            }
        }
        .listStyle(.plain)
        .sheet(item: Binding { openFile.map(FileName.init) } set: { openFile = $0?.id }) { file in
            NavigationStack {
                ScrollView([.vertical, .horizontal]) {
                    Text(session.app.sources[file.id] ?? "")
                        .font(.system(size: 11, design: .monospaced))
                        .textSelection(.enabled)
                        .padding()
                }
                .navigationTitle(file.id)
                .navigationBarTitleDisplayMode(.inline)
            }
        }
    }

    private func usageLine(_ agent: Agent) -> String {
        var parts = ["\(agent.model.name)", "\(Self.tokens(agent.usage.total)) tokens"]
        if agent.model.prices != nil || agent.usage.reportedCost != nil { parts.append(String(format: "$%.3f", agent.cost)) }
        let total = UsageLog.total(appID: session.app.id)
        if total.cost > agent.cost + 0.0005 { parts.append(String(format: "$%.2f for this app", total.cost)) }
        return parts.joined(separator: " · ")
    }

    static func tokens(_ n: Int) -> String {
        n >= 1_000_000 ? String(format: "%.1fM", Double(n) / 1_000_000) : n >= 1_000 ? String(format: "%.1fk", Double(n) / 1_000) : "\(n)"
    }

    private func captureTree() {
        tree = session.runtime?.viewTree().outline() ?? ""
    }

    // MARK: Composer

    @State private var draft = ""

    @ViewBuilder private var composer: some View {
        if let agent = editor.agent {
            agentComposer(agent)
        } else {
            scriptedComposer
        }
    }

    private func agentComposer(_ agent: Agent) -> some View {
        VStack(spacing: 8) {
            if let question = agent.question, !question.choices.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack {
                        ForEach(question.choices, id: \.self) { choice in
                            Button(choice) { agent.answer(choice) }
                                .buttonStyle(.bordered)
                        }
                    }
                }
            }
            if agent.question == nil, !agent.isRunning, draft.isEmpty, !editor.ideas.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack {
                        ForEach(editor.ideas, id: \.self) { idea in
                            Button(idea, systemImage: "sparkles") { draft = idea }
                                .buttonStyle(.bordered)
                                .font(.callout)
                        }
                    }
                }
                .accessibilityLabel("Ideas")
            }
            HStack(spacing: 10) {
                TextField(agent.question != nil ? "Your answer" : "Describe what you want", text: $draft, axis: .vertical)
                    .lineLimit(1...4)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 10)
                    .background(.fill.tertiary, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
                    .onSubmit { submit(agent) }
                if agent.isRunning && agent.question == nil {
                    Button("Stop", systemImage: "stop.circle.fill") { agent.cancel() }
                        .labelStyle(.iconOnly)
                        .font(.title2)
                } else {
                    Button("Send", systemImage: "arrow.up.circle.fill") { submit(agent) }
                        .labelStyle(.iconOnly)
                        .font(.title2)
                        .disabled(draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
        }
        .padding(.horizontal)
        .padding(.vertical, 10)
        .background(.bar)
    }

    private func submit(_ agent: Agent) {
        let text = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        draft = ""
        if agent.question != nil { agent.answer(text) } else { editor.send(text) }
    }

    private var scriptedComposer: some View {
        HStack(spacing: 10) {
            if let step = editor.nextStep {
                Button {
                    Task { await editor.playNext() }
                } label: {
                    Text(step.prompt)
                        .lineLimit(1)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 10)
                        .background(.fill.tertiary, in: Capsule())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Send: \(step.prompt)")
                Button("Play All", systemImage: "play.fill") { Task { await editor.playAll() } }
                    .labelStyle(.iconOnly)
            } else {
                Text(editor.script.isEmpty ? "No scripted edits for this app." : "That's the whole script. Save the app to add it to your library.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .disabled(session.isBusy || editor.isPlaying)
        .padding(.horizontal)
        .padding(.vertical, 10)
        .background(.bar)
    }
}

private struct FileName: Identifiable {
    let id: String
}

/// One entry of the agent's transcript.
private struct EntryRow: View {
    let entry: Agent.Entry

    var body: some View {
        switch entry.kind {
        case .person(let text):
            MessageBubble(message: .init(role: .person, text: text))
        case .reply(let text):
            if !text.isEmpty { MessageBubble(message: .init(role: .agent, text: text)) }
        case .activity(let text, let isError):
            Label(text, systemImage: isError ? "exclamationmark.triangle" : "wrench.and.screwdriver")
                .font(.caption)
                .foregroundStyle(isError ? AnyShapeStyle(.orange) : AnyShapeStyle(.secondary))
        case .status(let text, let isError):
            Label(text, systemImage: isError ? "xmark.octagon" : "checkmark.circle")
                .font(.caption)
                .lineLimit(2)
                .foregroundStyle(isError ? AnyShapeStyle(.red) : AnyShapeStyle(.green))
        case .notice(let text):
            Text(text)
                .font(.footnote)
                .padding(8)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(.yellow.opacity(0.15), in: RoundedRectangle(cornerRadius: 10))
        }
    }
}

/// What the agent has cost, per app (kept on this phone).
enum UsageLog {
    private static let key = "agentUsage"

    static func add(appID: String, cost: Double, tokens: Int) {
        var all = UserDefaults.standard.dictionary(forKey: key) as? [String: [String: Double]] ?? [:]
        var entry = all[appID] ?? [:]
        entry["cost", default: 0] += cost
        entry["tokens", default: 0] += Double(tokens)
        all[appID] = entry
        UserDefaults.standard.set(all, forKey: key)
    }

    /// Every app's totals, most expensive first.
    static func all() -> [(appID: String, cost: Double, tokens: Int)] {
        let all = UserDefaults.standard.dictionary(forKey: key) as? [String: [String: Double]] ?? [:]
        return all.map { ($0.key, $0.value["cost"] ?? 0, Int($0.value["tokens"] ?? 0)) }.sorted { $0.cost > $1.cost }
    }

    static func total(appID: String) -> (cost: Double, tokens: Int) {
        let entry = (UserDefaults.standard.dictionary(forKey: key) as? [String: [String: Double]])?[appID] ?? [:]
        return (entry["cost"] ?? 0, Int(entry["tokens"] ?? 0))
    }
}

private struct MessageBubble: View {
    let message: Editor.Message

    var body: some View {
        let isPerson = message.role == .person
        VStack(alignment: isPerson ? .trailing : .leading, spacing: 3) {
            Text(message.text)
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
                .background(isPerson ? AnyShapeStyle(.tint) : AnyShapeStyle(.fill.secondary), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                .foregroundStyle(isPerson ? .white : .primary)
            if let status = message.status {
                Text(status).font(.caption2).foregroundStyle(.secondary)
            }
        }
        .frame(maxWidth: .infinity, alignment: isPerson ? .trailing : .leading)
    }
}
