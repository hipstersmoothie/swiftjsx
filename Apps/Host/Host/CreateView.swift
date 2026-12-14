import SwiftJSX
import SwiftJSXCompiler
import SwiftJSXHost
import SwiftUI

/// The create screen's state: an `EditSession` and the conversation. Until
/// the agent exists (M3) the person's turns come from a script.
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
    private(set) var messages: [Message] = []
    private(set) var script: [ScriptStep]
    private(set) var stepsDone = 0
    private(set) var isPlaying = false
    @ObservationIgnored private weak var library: Library?

    nonisolated let id = UUID()
    var nextStep: ScriptStep? { stepsDone < script.count ? script[stepsDone] : nil }

    init(app: MiniApp, library: Library, script: [ScriptStep]) {
        session = EditSession(app: app, storage: library.storage)
        self.library = library
        self.script = script
        messages = [Message(role: .agent, text: script.isEmpty
            ? "Editing \(app.manifest.name). The agent arrives in M3; for now this app has no scripted edits."
            : "What would you like to make? (The agent arrives in M3: these turns are scripted.)")]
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
            library?.reload()
            close()
        } catch {
            library?.alert = "Couldn't save \(session.app.manifest.name): \(error)"
        }
    }

    func close() {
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
            .navigationTitle(session.app.manifest.name)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Close") { editor.close() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") { editor.save() }
                        .disabled(session.running == nil)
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

    private func captureTree() {
        tree = session.runtime?.viewTree().outline() ?? ""
    }

    // MARK: Composer

    private var composer: some View {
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
