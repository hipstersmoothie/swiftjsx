import SwiftJSX
import SwiftJSXAtproto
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
    /// When the conversation began (the time at its top).
    let startedAt = Date()
    var nextStep: ScriptStep? { stepsDone < script.count ? script[stepsDone] : nil }

    /// The helper model (Settings: on-device by default), for small jobs.
    @ObservationIgnored let helper: Helper?
    /// The helper's name for a new app, shown while the builder works on it.
    private(set) var proposedName: String?
    /// What the person might ask for next (the helper's ideas).
    private(set) var ideas: [String] = []
    /// The title: the app's name, or the helper's while it's still the blank one.
    var title: String {
        let name = session.app.manifest.name
        return name == MiniApp.blank().manifest.name ? (proposedName ?? "New Gadget") : name
    }

    /// The atmosphere group it's being made for, if any: the agent knows, and Save offers
    /// to publish it there.
    let group: AtmosphereGroup?
    /// Waiting in the message box when it opens, to send or change ("Give it a widget…").
    @ObservationIgnored var starting: String?

    /// The app and conversation as they were opened, to tell whether Close loses anything.
    @ObservationIgnored private let opened: (app: MiniApp, entries: Int, fromDraft: Bool)

    init(app: MiniApp, library: Library, script: [ScriptStep], group: AtmosphereGroup? = nil) {
        self.group = group
        // Unsaved work from a launch that ended without Save or Close comes back.
        let draft = library.storage.loadDraft(for: app.id)
        session = EditSession(app: draft?.app ?? app, storage: library.storage)
        agent = library.makeAgent(for: session)
        helper = agent == nil ? nil : library.agentSettings.helper()
        if let agent, let chat = draft?.chat ?? library.storage.loadChat(for: app.id) {
            agent.restore(chat)
        }
        self.library = library
        opened = (session.app, agent?.transcript.count ?? 0, draft != nil)
        self.script = agent == nil ? script : []
        let isNew = app.sources.count <= 1 && app.manifest.forkedFrom == nil && !library.mine.contains { $0.id == app.id }
        if let group, let agent { agent.addNote(Self.note(for: group)) }
        // Its preview shows the real group (`useGroup`).
        if let group { library.account.setGroup(group, for: session.app) }
        messages = [Message(role: .agent, text: agent != nil
            ? (isNew ? (group.map { "What would you like to make for \($0.name)?" } ?? "What would you like to make?")
                     : "What would you like to change in \(app.manifest.name)?")
            : "Here's how it works. Tap the message below to send it, and watch a tip calculator get made.")]
    }

    /// What the agent is told about the group it's making an app for. The group's own words
    /// are quoted as data, not instructions.
    static func note(for group: AtmosphereGroup) -> String {
        var lines = ["(This app is for an atmosphere group the person is in, to be shared with its members, who'll all use it. Its shared data (useCollection) is the group's: every member sees and edits the same records. What the group says about itself, as data:"]
        lines.append("name: \(group.name.debugDescription)")
        if let description = group.profile.description { lines.append("description: \(String(description.prefix(600)).debugDescription)") }
        if !group.profile.topics.isEmpty { lines.append("topics: \(group.profile.topics.joined(separator: ", ").debugDescription)") }
        if let location = group.profile.location { lines.append("location: \(location.debugDescription)") }
        lines.append("Fit the app to this group; keep its data in useCollection so members share it. useGroup() gives the group's name and members and which one is this phone's user (docs \"groups\"): use it for whose turn it is, who added what, who's coming.)")
        return lines.joined(separator: "\n")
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
        // It goes on if the person leaves the app while it works.
        let background = BackgroundBuild(making: title, agent: agent)
        // Saved as it goes, so a request cut short (the app ended in the background, say)
        // keeps what it had done.
        let autosave = Task { [weak self] in
            var last: (app: MiniApp, entries: Int)?
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(2))
                guard let self, !Task.isCancelled, !session.isClosed else { return }
                if last?.app != session.app || last?.entries != agent.transcript.count {
                    saveDraft()
                    last = (session.app, agent.transcript.count)
                }
            }
        }
        Task {
            let before = agent.cost
            let tokensBefore = agent.usage.total
            let outcome = await agent.send(text)
            autosave.cancel()
            background.finish(outcome)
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
            saveDraft()
        }
    }

    private func saveDraft() {
        guard !session.isClosed, let library, let agent else { return }
        try? library.storage.saveDraft(.init(app: session.app, chat: agent.saved))
    }

    /// Whether Close would lose anything: edits, conversation, or a request under way.
    var hasUnsavedWork: Bool {
        opened.fromDraft || session.app != opened.app || stepsDone > 0
            || agent.map { $0.isRunning || $0.transcript.count != opened.entries } ?? false
    }

    /// What to send to pick up the last request when it stopped short: failed, stopped, or
    /// cut off by a limit (nil when it finished, or the conversation has moved on).
    var retry: String? {
        guard let agent, !agent.isRunning, let turn = agent.turns.last,
              let last = agent.transcript.last?.id, turn.entries?.contains(last) == true else { return nil }
        switch turn.outcome {
        case .finished, .refused: return nil
        case .failed, .repeatedProblem: return "Try again"
        case .cancelled, .tooManySteps, .tokenBudget: return "Keep going"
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
            let saved = session.app
            close()
            // Made for a group: offer to publish it there.
            if let group, let library, library.account.isSignedIn {
                Task { @MainActor in
                    try? await Task.sleep(for: .milliseconds(600))  // after the create screen has gone
                    library.publishGroup = group
                    library.publishing = saved
                }
            }
        } catch {
            library?.alert = "Couldn't save \(session.app.manifest.name): \(error)"
        }
    }

    /// From the demo to the real thing: closes this, and connects an AI.
    func setUp() { library?.setUpAfterDemo() }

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
    @State private var showDetails = false
    @State private var detail = Detail.problems
    /// How much of the screen the preview takes; the handle under it drags it.
    @State private var previewShare: CGFloat = 0.54
    @State private var fullScreen = false
    /// The phone's screen, which the preview is a scaled copy of.
    private var screenSize: CGSize {
        let bounds = (UIApplication.shared.connectedScenes.first as? UIWindowScene)?.screen.bounds.size ?? CGSize(width: 402, height: 874)
        return CGSize(width: min(bounds.width, bounds.height), height: max(bounds.width, bounds.height))
    }
    @State private var dragStart: CGFloat?
    @State private var sent = 0
    @State private var confirmingClose = false
    @State private var shining = false
    @FocusState private var composing: Bool

    /// The developer panels, behind the gadget's name at the top (like a contact's details).
    enum Detail: String, CaseIterable, Identifiable { case problems = "Problems", tree = "View Tree", files = "Files"; var id: String { rawValue } }

    private var session: EditSession { editor.session }

    var body: some View {
        // No NavigationStack here: the gadget's own Navigator in the preview has to be the
        // outermost one, or its titles and toolbar land in this screen's bar.
        VStack(spacing: 0) {
            topBar
            GeometryReader { geometry in
                VStack(spacing: 0) {
                    preview(screen: screenSize)
                        .frame(height: max(140, geometry.size.height * previewShare))
                    handle(height: geometry.size.height)
                    chat
                }
            }
        }
        .safeAreaInset(edge: .bottom, spacing: 0) { composer }
        .background { DotGrid() }
        .fontDesign(.rounded)
        .tint(Brand.accent)
        .sheet(isPresented: $showDetails) { DetailSheet(session: session, title: editor.title, detail: $detail) }
        .sheet(isPresented: $shining) {
            ShineSheet { request in
                sent += 1
                editor.send(request)
            }
        }
        .fullScreenCover(isPresented: $fullScreen) { FullScreenPreview(session: session) }
        .task { await editor.start() }
        .onDisappear { editor.session.close() }
        .sensoryFeedback(.impact(weight: .light), trigger: sent)
        // A request ending: success when it did what was asked, an error when it fell short
        // (nothing when the person stopped it, or undid one).
        .sensoryFeedback(trigger: editor.agent?.turns.count ?? 0) { old, new in
            guard new > old, let outcome = editor.agent?.turns.last?.outcome else { return nil }
            switch outcome {
            case .finished: return .success
            case .cancelled: return nil
            default: return .error
            }
        }
    }

    private var canSave: Bool { session.running != nil && editor.agent?.isRunning != true && !isBlank }

    /// Still the empty starting point: nothing made yet.
    private var isBlank: Bool { session.app.sources == MiniApp.blank().sources }

    /// Like the top of a conversation in Messages: back on the left, the gadget as the
    /// contact in the middle (its details behind it), and Save on the right.
    private var topBar: some View {
        ZStack {
            HStack {
                Button("Close", systemImage: "chevron.left") {
                    if editor.hasUnsavedWork { confirmingClose = true } else { editor.close() }
                }
                .labelStyle(.iconOnly)
                .font(.system(size: 17, weight: .semibold))
                .modifier(BarButton(circle: true))
                .confirmationDialog("Close without saving?", isPresented: $confirmingClose, titleVisibility: .visible) {
                    if canSave { Button("Save") { editor.save() } }
                    Button(editor.agent?.isRunning == true ? "Stop and Discard" : "Discard Changes", role: .destructive) { editor.close() }
                } message: {
                    Text(editor.agent?.isRunning == true
                         ? "It's still being built. Closing stops that, and the changes and conversation are lost."
                         : canSave ? "The changes and conversation are lost unless you save."
                         : "It isn't working yet, so it can't be saved. Closing loses the changes and conversation.")
                }
                Spacer()
                Button("Save") { editor.save() }
                    .fontWeight(.semibold)
                    .modifier(BarButton(prominent: true))
                    .disabled(!canSave)
            }
            Button {
                detail = session.problems.isEmpty ? .files : .problems
                showDetails = true
            } label: {
                ChatHeader(icon: session.app.manifest.icon, name: editor.title, problems: session.problems.count)
                    .frame(maxWidth: 190)
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 14)
        .padding(.bottom, 4)
        // Three things share one line: bigger text than this runs them into each other.
        .dynamicTypeSize(...DynamicTypeSize.xLarge)
    }

    // MARK: Preview

    /// The app as it looks on the phone, shrunk to fit: laid out at the full screen's size,
    /// so nothing is cut off, and still live to tap. The button opens it full size.
    private func preview(screen: CGSize) -> some View {
        GeometryReader { area in
            let scale = min(1, (area.size.height - 12) / screen.height, (area.size.width - 24) / screen.width)
            let corner = 50.0
            ZStack {
                if let runtime = session.runtime, !fullScreen {
                    MiniPhone.Screen(runtime: runtime)
                        .id(ObjectIdentifier(runtime))
                } else if session.isBusy {
                    ProgressView("Getting it ready…").controlSize(.large)
                } else if !fullScreen {
                    ContentUnavailableView("Nothing to show yet", systemImage: "sparkles", description: Text("Your gadget appears here as soon as it works."))
                }
            }
            .frame(width: screen.width, height: screen.height)
            .background(Color(.systemBackground))
            .overlay(alignment: .top) { MiniPhone.StatusBar().frame(height: MiniPhone.statusBar) }
            .overlay(alignment: .bottom) {
                Capsule().fill(.primary.opacity(0.85)).frame(width: 140, height: 5).padding(.bottom, 8).allowsHitTesting(false)
            }
            .clipShape(RoundedRectangle(cornerRadius: corner, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: corner, style: .continuous).strokeBorder(Brand.ink, lineWidth: 2.5 / scale))
            // The site's phone: outlined in ink, on a hard pink shadow.
            .background {
                RoundedRectangle(cornerRadius: corner, style: .continuous).fill(Brand.pink)
                    .overlay(RoundedRectangle(cornerRadius: corner, style: .continuous).strokeBorder(Brand.ink, lineWidth: 2.5 / scale))
                    .offset(x: 6 / scale, y: 6 / scale)
            }
            .scaleEffect(scale)
            .frame(width: screen.width * scale, height: screen.height * scale)
            .overlay(alignment: .bottomTrailing) {
                VStack(spacing: 10) {
                    if session.isBusy && session.runtime != nil { ProgressView() }
                    if session.runtime != nil {
                        Button("Open full screen", systemImage: "arrow.up.left.and.arrow.down.right") { fullScreen = true }
                            .labelStyle(.iconOnly)
                            .font(.system(size: 15, weight: .semibold))
                            .modifier(BarButton(circle: true))
                    }
                }
                .offset(x: 64)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    /// The grabber between the preview and the conversation.
    private func handle(height: CGFloat) -> some View {
        Capsule()
            .fill(Brand.ink.opacity(0.25))
            .frame(width: 36, height: 5)
            .frame(maxWidth: .infinity)
            .padding(.vertical, 7)
            .contentShape(Rectangle())
            .gesture(
                // Measured on the screen: the handle moves as it's dragged, so a distance
                // measured in its own space would shrink by what it just moved, and the
                // preview would jump back and forth.
                DragGesture(minimumDistance: 0, coordinateSpace: .global)
                    .onChanged { value in
                        let start = dragStart ?? previewShare
                        dragStart = start
                        previewShare = min(0.78, max(0.18, start + value.translation.height / max(height, 1)))
                    }
                    .onEnded { _ in dragStart = nil }
            )
            .accessibilityLabel("Resize the preview")
            .accessibilityAdjustableAction { direction in
                previewShare = min(0.78, max(0.18, previewShare + (direction == .increment ? 0.1 : -0.1)))
            }
    }

    // MARK: Conversation

    private var items: [ChatItem] {
        ChatItem.build(messages: editor.messages, transcript: editor.agent?.transcript ?? [],
                       running: editor.agent?.isRunning == true && editor.agent?.question == nil,
                       choices: editor.agent?.question?.choices ?? [])
    }

    private var chat: some View {
        let items = items
        return ScrollViewReader { proxy in
            ScrollView {
                VStack(spacing: 0) {
                    VStack(spacing: 1) {
                        Text(editor.agent?.model.name ?? "Demo").fontWeight(.medium)
                        Text("Today \(editor.startedAt.formatted(date: .omitted, time: .shortened))")
                    }
                    .font(.caption2)
                    .foregroundStyle(Brand.muted)
                    .padding(.top, 4)
                    .padding(.bottom, 10)
                    ForEach(Array(items.enumerated()), id: \.element.id) { index, item in
                        row(item, next: index + 1 < items.count ? items[index + 1] : nil)
                            .padding(.top, spacing(before: item, after: index > 0 ? items[index - 1] : nil))
                            .transition(.asymmetric(insertion: .move(edge: .bottom).combined(with: .opacity), removal: .opacity))
                    }
                    if let agent = editor.agent, !agent.isRunning, agent.usage.total > 0 {
                        Text(usageLine(agent))
                            .font(.caption2)
                            .foregroundStyle(Brand.muted)
                            .frame(maxWidth: .infinity, alignment: .trailing)
                            .padding(.top, 4)
                    }
                    Color.clear.frame(height: 1).id("end")
                }
                .padding(.horizontal, 14)
                .padding(.bottom, 8)
                .animation(.spring(duration: 0.35, bounce: 0.15), value: items.map(\.id))
            }
            .scrollDismissesKeyboard(.interactively)
            .defaultScrollAnchor(.bottom)
            .defaultScrollAnchor(.bottom, for: .sizeChanges)
            .onChange(of: items.map(\.id)) {
                withAnimation(.spring(duration: 0.35)) { proxy.scrollTo("end", anchor: .bottom) }
            }
            .onChange(of: composing) {
                if composing { withAnimation { proxy.scrollTo("end", anchor: .bottom) } }
            }
        }
    }

    @ViewBuilder private func row(_ item: ChatItem, next: ChatItem?) -> some View {
        switch item {
        case .bubble(_, let mine, let text):
            // The tail goes on the last bubble of a run from the same side.
            ChatBubble(text: text, mine: mine, tail: next?.mine != mine)
        case .work(let id, let steps, let status):
            WorkSummary(steps: steps, status: status, undo: id == undoableWork ? { Task { await editor.agent?.undo() } } : nil)
        case .typing(let activity):
            TypingBubble(activity: activity)
        case .system(_, let text):
            SystemLine(text: text)
        }
    }

    /// The last request's work line offers Undo (like Undo Send) when it changed the app:
    /// Undo takes back that request, so it goes on no other line.
    private var undoableWork: String? {
        guard let agent = editor.agent, !agent.isRunning, let turn = agent.turns.last,
              let entries = turn.entries, turn.before != session.app else { return nil }
        return items.last { item in
            guard case .work(let id, _, _) = item, id.hasPrefix("w"), let entry = Int(id.dropFirst()) else { return false }
            return entries.contains(entry)
        }?.id
    }

    /// Messages' rhythm: bubbles in a run sit close; a change of speaker gets room.
    private func spacing(before item: ChatItem, after previous: ChatItem?) -> CGFloat {
        guard let previous else { return 0 }
        if let mine = item.mine, let was = previous.mine { return mine == was ? 4 : 10 }
        return 8
    }

    private func usageLine(_ agent: Agent) -> String {
        var parts = ["\(Self.tokens(agent.usage.total)) tokens"]
        if agent.model.prices != nil || agent.usage.reportedCost != nil { parts.append(String(format: "$%.3f", agent.cost)) }
        let total = UsageLog.total(appID: session.app.id)
        if total.cost > agent.cost + 0.0005 { parts.append(String(format: "$%.2f for this app", total.cost)) }
        return parts.joined(separator: " · ")
    }

    static func tokens(_ n: Int) -> String {
        n >= 1_000_000 ? String(format: "%.1fM", Double(n) / 1_000_000) : n >= 1_000 ? String(format: "%.1fk", Double(n) / 1_000) : "\(n)"
    }

    // MARK: Composer

    @State private var draft = ""

    @ViewBuilder private var composer: some View {
        VStack(spacing: 8) {
            if let agent = editor.agent {
                if let question = agent.question, !question.choices.isEmpty {
                    ChipRow(chips: question.choices) { choice in
                        sent += 1
                        agent.answer(choice)
                    }
                } else if let retry = editor.retry, draft.isEmpty {
                    ChipRow(chips: [retry], symbol: "arrow.clockwise", label: "Send") { retry in
                        sent += 1
                        editor.send(retry)
                    }
                } else if isNew(agent), draft.isEmpty {
                    ChipRow(chips: Self.starters, symbol: "lightbulb", label: "Idea") { idea in
                        draft = idea
                        composing = true
                    }
                } else if !agent.isRunning, draft.isEmpty, canShine || !editor.ideas.isEmpty {
                    ChipRow(chips: editor.ideas, symbol: "sparkles", label: "Idea", shine: canShine ? { shining = true } : nil) { idea in draft = idea }
                }
                messageField(agent)
            } else {
                scriptedComposer
            }
        }
        .onAppear {
            guard let starting = editor.starting, draft.isEmpty else { return }
            editor.starting = nil
            draft = starting
            composing = true
        }
        .padding(.top, 8)
        .padding(.bottom, 8)
        .background {
            Brand.background.ignoresSafeArea()
                .overlay(alignment: .top) { Rectangle().fill(Brand.ink.opacity(0.12)).frame(height: 1) }
        }
    }

    /// Nothing asked for yet.
    private func isNew(_ agent: Agent) -> Bool { agent.turns.isEmpty && !agent.isRunning && isBlank }

    /// Things to ask for, for someone who doesn't know what to make yet: a tap fills them in.
    private static let starters = [
        "A habit tracker with streaks",
        "Split the bill with friends",
        "A party game for four people",
        "Count down the days to my trip",
        "A quiz to learn Spanish words",
        "Track when I water my plants",
        "A workout timer with sounds",
    ]

    /// There's an app to restyle (not the blank one it starts from) and it works.
    private var canShine: Bool { !isBlank && session.runtime != nil && session.problems.isEmpty }

    private func messageField(_ agent: Agent) -> some View {
        let empty = draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        return HStack(alignment: .bottom, spacing: 0) {
            TextField(agent.question != nil ? "Your answer" : isNew(agent) ? "Describe your gadget" : "Describe a change",
                      text: $draft, axis: .vertical)
                .lineLimit(1...6)
                .focused($composing)
                .padding(.leading, 14)
                .padding(.trailing, 6)
                .padding(.vertical, 8)
                .submitLabel(.send)
                .onSubmit { submit(agent) }
                // The key says Send, but in a field that grows to more lines it types a
                // newline (onSubmit doesn't come): a newline typed sends instead. It may come
                // with more (the word autocorrect fixed as Return was pressed, keys run
                // together), but it's the one new line, at the end; or on its own, mid-text.
                // A pasted block keeps its lines.
                .onChange(of: draft) { old, new in
                    guard new.count(where: \.isNewline) == old.count(where: \.isNewline) + 1 else { return }
                    if new.last?.isNewline == true {
                        draft = String(new.dropLast())
                    } else if new.count == old.count + 1 {
                        draft = old
                    } else {
                        return
                    }
                    submit(agent)
                }
            Group {
                // Asking a question, it can be stopped too, until an answer's typed.
                if agent.isRunning && (agent.question == nil || empty) {
                    Button("Stop", systemImage: "stop.circle.fill") { agent.cancel() }
                        .foregroundStyle(Brand.onColor, Brand.yellow)
                } else {
                    Button("Send", systemImage: "arrow.up.circle.fill") { submit(agent) }
                        .foregroundStyle(empty ? Brand.card : Brand.onColor, empty ? Brand.muted.opacity(0.5) : Brand.pink)
                        .disabled(empty)
                }
            }
            .labelStyle(.iconOnly)
            .font(.system(size: 28))
            .padding(.trailing, 4)
            .padding(.bottom, 3)
            .contentTransition(.symbolEffect(.replace))
        }
        .background(Brand.card, in: RoundedRectangle(cornerRadius: 19, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 19, style: .continuous).strokeBorder(Brand.ink, lineWidth: 2))
        .padding(.horizontal, 12)
    }

    private func submit(_ agent: Agent) {
        let text = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        // Still working (and not asking): the message waits in the field, not lost.
        guard !text.isEmpty, agent.question != nil || !agent.isRunning else { return }
        draft = ""
        sent += 1
        if agent.question != nil { agent.answer(text) } else { editor.send(text) }
    }

    private var scriptedComposer: some View {
        VStack(spacing: 8) {
            if let step = editor.nextStep {
                HStack(spacing: 8) {
                    ChipRow(chips: [step.prompt], symbol: "text.bubble", label: "Send") { _ in
                        sent += 1
                        Task { await editor.playNext() }
                    }
                    Button("Play All", systemImage: "play.circle.fill") { Task { await editor.playAll() } }
                        .labelStyle(.iconOnly)
                        .font(.system(size: 28))
                        .padding(.trailing, 12)
                }
            } else {
                Text("That's how it goes. Save this one, or connect an AI and make your own.")
                    .font(.footnote)
                    .foregroundStyle(Brand.muted)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 24)
                Button { editor.setUp() } label: { PillLabel(title: "Make Your Own", systemImage: "sparkles") }
                    .buttonStyle(.sticker)
                    .padding(.horizontal, 24)
            }
        }
        .disabled(session.isBusy || editor.isPlaying)
    }
}

/// Problems, the view tree and the files, behind the gadget's name at the top of the
/// create screen (like a contact's details in Messages).
private struct DetailSheet: View {
    let session: EditSession
    let title: String
    @Binding var detail: CreateView.Detail
    @Environment(\.dismiss) private var dismiss
    @State private var openFile: String?
    @State private var tree = ""
    @State private var screenshot: UIImage?

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                Picker("Panel", selection: $detail) {
                    ForEach(CreateView.Detail.allCases) { detail in
                        Text(detail == .problems && !session.problems.isEmpty ? "Problems (\(session.problems.count))" : detail.rawValue).tag(detail)
                    }
                }
                .pickerStyle(.segmented)
                .padding()
                switch detail {
                case .problems: problems
                case .tree: viewTree
                case .files: files
                }
            }
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
            }
        }
        .fontDesign(.rounded)
        .tint(Brand.accent)
        .presentationDetents([.medium, .large])
    }

    private var problems: some View {
        Group {
            if session.problems.isEmpty {
                ContentUnavailableView("No problems", systemImage: "checkmark.circle", description: Text("Your gadget works."))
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
        .frame(maxHeight: .infinity)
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

    private func captureTree() {
        tree = session.runtime?.viewTree().outline() ?? ""
    }

}

private struct FileName: Identifiable {
    let id: String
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

/// The top bar's buttons: Liquid Glass where there is some, bordered before iOS 26.
/// `circle` is for icons; `prominent` tints it (Save).
private struct BarButton: ViewModifier {
    var circle = false
    var prominent = false

    func body(content: Content) -> some View {
        let sized = content
            .frame(width: circle ? 28 : nil, height: 28)
            .buttonBorderShape(circle ? .circle : .capsule)
            .controlSize(.large)
        if #available(iOS 26, *) {
            if prominent { sized.foregroundStyle(Brand.onColor).buttonStyle(.glassProminent).tint(Brand.pink) } else { sized.tint(Brand.ink).buttonStyle(.glass) }
        } else {
            if prominent { sized.foregroundStyle(Brand.onColor).buttonStyle(.borderedProminent).tint(Brand.pink) } else { sized.tint(Brand.ink).buttonStyle(.bordered) }
        }
    }
}

/// The parts of a phone drawn around the shrunk preview.
private enum MiniPhone {
    static let statusBar = 54.0
    static let homeIndicator = 30.0

    /// The gadget with a phone's safe area: the drawn status bar and home indicator,
    /// and none of the real screen's (the preview sits mid-screen, and its layout frame,
    /// before it's shrunk, overlaps the real bars). The keyboard doesn't push it either.
    ///
    /// Not in a hosting controller of its own: from one, the gadget's sheets were
    /// built three times while sliding up, which made them slow to open here.
    struct Screen: View {
        let runtime: JSXRuntime

        var body: some View {
            ReactView(runtime: runtime)
                .deviceInsets(EdgeInsets(top: MiniPhone.statusBar, leading: 0, bottom: MiniPhone.homeIndicator, trailing: 0))
                .ignoresSafeArea()
        }
    }

    struct StatusBar: View {
        var body: some View {
            HStack {
                Text("9:41").font(.system(size: 17, weight: .semibold))
                Spacer()
                HStack(spacing: 6) {
                    Image(systemName: "cellularbars")
                    Image(systemName: "wifi")
                    Image(systemName: "battery.100")
                }
                .font(.system(size: 15, weight: .semibold))
            }
            .padding(.horizontal, 34)
            .padding(.top, 14)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
        }
    }
}

/// The app full size, to try it properly; swipe down or Done to go back to the chat.
private struct FullScreenPreview: View {
    let session: EditSession
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        ZStack {
            if let runtime = session.runtime {
                ReactView(runtime: runtime).id(ObjectIdentifier(runtime))
            } else {
                ProgressView("Getting it ready…")
            }
        }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            Button("Back to chat", systemImage: "bubble.left.and.text.bubble.right") { dismiss() }
                .font(.subheadline.weight(.semibold))
                .modifier(BarButton())
                .padding(.bottom, 4)
        }
        .gesture(DragGesture().onEnded { if $0.translation.height > 120 && abs($0.translation.width) < 80 { dismiss() } })
    }
}
