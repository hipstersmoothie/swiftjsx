import SwiftJSXAgent
import SwiftJSXHost
import SwiftUI

// The create screen's conversation, laid out like Messages in gadg.at's look: pink bubbles
// for the person, cards for the agent, outlined in ink, tails on the last bubble of a run, a typing indicator while it
// works, and its tool use folded into one quiet line per turn.

/// One thing in the conversation, made from the editor's messages and the agent's transcript.
enum ChatItem: Identifiable, Equatable {
    case bubble(id: String, mine: Bool, text: String)
    /// What the agent did between two of its messages: its tools, and the build after.
    case work(id: String, steps: [ChatStep], status: ChatStep?)
    case typing(activity: String?)
    case system(id: String, text: String)

    var id: String {
        switch self {
        case .bubble(let id, _, _), .work(let id, _, _), .system(let id, _): id
        case .typing: "typing"
        }
    }

    var mine: Bool? {
        switch self {
        case .bubble(_, let mine, _): mine
        case .typing: false
        default: nil
        }
    }

    /// The conversation so far. `choices`: the question waiting for an answer, whose
    /// choices show as buttons, so they come out of its bubble.
    static func build(messages: [Editor.Message], transcript: [Agent.Entry], running: Bool,
                      choices: [String]) -> [ChatItem] {
        var items: [ChatItem] = []
        for message in messages {
            if let status = message.status, message.role == .agent, message.id != messages.first?.id {
                items.append(.work(id: "s\(message.id)", steps: [], status: ChatStep(text: status, isError: status.contains("Problem"))))
            }
            items.append(.bubble(id: "m\(message.id)", mine: message.role == .person, text: message.text))
        }
        var steps: [ChatStep] = []
        var status: ChatStep?
        var workID: Int?
        func flush() {
            if let workID, !steps.isEmpty || status != nil { items.append(.work(id: "w\(workID)", steps: steps, status: status)) }
            steps = []; status = nil; workID = nil
        }
        for entry in transcript {
            switch entry.kind {
            case .person(let text):
                flush()
                items.append(.bubble(id: "e\(entry.id)", mine: true, text: text))
            case .reply(let text):
                guard !text.isEmpty else { continue }
                flush()
                let last = entry.id == transcript.last(where: { if case .reply = $0.kind { true } else { false } })?.id
                items.append(.bubble(id: "e\(entry.id)", mine: false, text: last ? withoutChoices(text, choices) : text))
            case .activity(let text, let isError):
                workID = workID ?? entry.id
                steps.append(ChatStep(text: text, isError: isError))
            case .status(let text, let isError):
                workID = workID ?? entry.id
                status = ChatStep(text: text, isError: isError)
            case .notice(let text):
                flush()
                items.append(.system(id: "e\(entry.id)", text: text))
            }
        }
        if running {
            // While it works, the typing indicator says what it's doing.
            let streaming = transcript.last.map { if case .reply(let text) = $0.kind { !text.isEmpty } else { false } } ?? false
            if !streaming { items.append(.typing(activity: status.map { $0.isError ? "Fixing a problem…" : "Checking…" } ?? steps.last.map { WorkSummary.doing($0.text) })) }
        } else {
            flush()
        }
        return items
    }

    /// A question's text without its "• choice" lines (they're buttons).
    static func withoutChoices(_ text: String, _ choices: [String]) -> String {
        guard !choices.isEmpty else { return text }
        let lines = text.components(separatedBy: "\n").filter { line in
            !(line.hasPrefix("• ") && choices.contains(String(line.dropFirst(2))))
        }
        return lines.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

struct ChatStep: Hashable {
    let text: String
    let isError: Bool
}

/// A Messages bubble: rounded, with a tail at the bottom corner on the last one of a run.
struct BubbleShape: Shape {
    var tail: Bool

    func path(in rect: CGRect) -> Path {
        var path = Path(roundedRect: rect, cornerRadius: 18, style: .continuous)
        guard tail else { return path }
        let w = rect.width, h = rect.height
        var hook = Path()
        hook.move(to: CGPoint(x: w - 9, y: h - 17))
        hook.addCurve(to: CGPoint(x: w + 5, y: h), control1: CGPoint(x: w - 8, y: h - 6), control2: CGPoint(x: w - 1, y: h - 1))
        hook.addCurve(to: CGPoint(x: w - 17, y: h - 4), control1: CGPoint(x: w - 5, y: h + 1), control2: CGPoint(x: w - 11, y: h - 1))
        hook.closeSubpath()
        // One outline around both, so it can be drawn in ink.
        return path.union(hook)
    }
}

extension View {
    /// A bubble behind the content: the tail on the right for the person, mirrored for the
    /// agent (flipping the drawing, not the path, keeps the tail filled).
    func bubble(_ style: some ShapeStyle, mine: Bool, tail: Bool) -> some View {
        background {
            BubbleShape(tail: tail)
                .fill(style)
                .stroke(Brand.ink, style: StrokeStyle(lineWidth: 2, lineJoin: .round))
                .scaleEffect(x: mine ? 1 : -1, y: 1)
        }
    }
}

struct ChatBubble: View {
    let text: String
    let mine: Bool
    let tail: Bool

    var body: some View {
        HStack(spacing: 0) {
            if mine { Spacer(minLength: 64) }
            if Self.isJustEmoji(text) {
                Text(text).font(.system(size: 52)).padding(.vertical, 2)
            } else {
                Text(Self.markdown(text))
                    .font(.body)
                    .foregroundStyle(mine ? Brand.onColor : Brand.ink)
                    .tint(mine ? Brand.onColor : Brand.accent)
                    .padding(.horizontal, 13)
                    .padding(.vertical, 8)
                    .bubble(mine ? Brand.pink : Brand.card, mine: mine, tail: tail)
                    .contentShape(.contextMenuPreview, RoundedRectangle(cornerRadius: 18, style: .continuous))
                    .contextMenu {
                        Button("Copy", systemImage: "doc.on.doc") { UIPasteboard.general.string = text }
                    }
            }
            if !mine { Spacer(minLength: 64) }
        }
    }

    static func markdown(_ text: String) -> AttributedString {
        (try? AttributedString(markdown: text, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace))) ?? AttributedString(text)
    }

    /// One to three emoji and nothing else: shown big, without a bubble, as Messages does.
    static func isJustEmoji(_ text: String) -> Bool {
        let trimmed = text.trimmingCharacters(in: .whitespaces)
        return (1...3).contains(trimmed.count) && trimmed.allSatisfy { character in
            character.unicodeScalars.contains { $0.properties.isEmojiPresentation }
                || (character.unicodeScalars.count > 1 && character.unicodeScalars.first?.properties.isEmoji == true)
        }
    }
}

/// The agent is working: three dots in a bubble, and what it's doing under it.
struct TypingBubble: View {
    let activity: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            TimelineView(.animation(minimumInterval: 1 / 30)) { context in
                let t = context.date.timeIntervalSinceReferenceDate
                HStack(spacing: 5) {
                    ForEach(0..<3) { i in
                        let phase = (sin((t * 2 * .pi / 1.2) - Double(i) * 0.9) + 1) / 2
                        Circle()
                            .fill(Brand.muted)
                            .frame(width: 9, height: 9)
                            .opacity(0.35 + 0.65 * phase)
                            .offset(y: -2 * phase)
                    }
                }
                .padding(.horizontal, 15)
                .padding(.vertical, 13)
                .bubble(Brand.card, mine: false, tail: true)
            }
            if let activity {
                Text(activity)
                    .font(.caption)
                    .foregroundStyle(Brand.muted)
                    .padding(.leading, 6)
                    .id(activity)
                    .transition(.opacity)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .animation(.easeInOut(duration: 0.2), value: activity)
        .accessibilityElement(children: .combine)
        .accessibilityLabel("The agent is working" + (activity.map { ": \($0)" } ?? ""))
    }
}

/// What the agent did in a turn, in one line anyone can read ("Made changes · Works"); tap
/// for the steps, file by file.
struct WorkSummary: View {
    let steps: [ChatStep]
    let status: ChatStep?
    /// Undoes this turn (only the last turn has it, like Undo Send).
    var undo: (() -> Void)?
    @State private var expanded = false
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        VStack(spacing: 6) {
            Button {
                withAnimation(.snappy) { expanded.toggle() }
            } label: {
                HStack(spacing: 5) {
                    if status == nil || !steps.isEmpty && !typeSize.isAccessibilitySize { Text(Self.summary(steps)) }
                    if let status {
                        if !steps.isEmpty, !typeSize.isAccessibilitySize { Text("·") }
                        Label(status.isError ? "Not working yet" : "Works",
                              systemImage: status.isError ? "exclamationmark.triangle.fill" : "checkmark.circle.fill")
                            .labelStyle(.titleAndIcon)
                            .foregroundStyle(status.isError ? AnyShapeStyle(.orange) : AnyShapeStyle(Self.works))
                    }
                    if !steps.isEmpty || status?.isError == true {
                        Image(systemName: "chevron.right")
                            .font(.system(size: 9, weight: .bold))
                            .rotationEffect(.degrees(expanded ? 90 : 0))
                    }
                }
                .font(.caption.weight(.medium))
                .foregroundStyle(Brand.muted)
                .lineLimit(1)
                .frame(minHeight: 28)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .allowsHitTesting(!steps.isEmpty || status?.isError == true)
            // Room for Undo at its right, however big the text.
            .padding(.trailing, undo != nil && typeSize.isAccessibilitySize ? 84 : 0)
            .frame(maxWidth: .infinity)
            // Like Undo Send: the last turn can be taken back right where it happened.
            .overlay(alignment: .trailing) {
                if let undo {
                    Button("Undo", action: undo)
                        .font(.caption.weight(.bold))
                        .buttonStyle(.borderless)
                        .tint(Brand.accent)
                        .frame(minWidth: 44, minHeight: 28)
                        .contentShape(Rectangle())
                        .transition(.opacity)
                }
            }
            if expanded {
                VStack(alignment: .leading, spacing: 4) {
                    ForEach(Array(steps.enumerated()), id: \.offset) { _, step in
                        Label(step.text, systemImage: step.isError ? "exclamationmark.triangle" : "checkmark")
                            .foregroundStyle(step.isError ? AnyShapeStyle(.orange) : AnyShapeStyle(.secondary))
                    }
                    if let status {
                        Label(status.text, systemImage: status.isError ? "xmark.octagon" : "hammer")
                            .foregroundStyle(status.isError ? AnyShapeStyle(.red) : AnyShapeStyle(.secondary))
                    }
                }
                .font(.caption)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(10)
                .background(Brand.card, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(Brand.ink.opacity(0.25), lineWidth: 1))
                .transition(.opacity.combined(with: .scale(scale: 0.97, anchor: .top)))
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 2)
    }

    /// A green that reads as small text by day.
    private static let works = Color(light: 0x1B7F3B, dark: 0x5FD483)

    /// The steps in a few plain words. File names are for the expanded list.
    static func summary(_ steps: [ChatStep]) -> String {
        if steps.isEmpty { return "Updated" }
        if steps.contains(where: { step in ["Wrote ", "Deleted ", "Changed the app's settings"].contains { step.text.hasPrefix($0) } }) {
            return "Made changes"
        }
        return "Had a look"
    }

    /// What it's doing now, from the last step it finished.
    static func doing(_ step: String) -> String {
        let doing: [(String, String)] = [
            ("Wrote ", "Writing your gadget…"), ("Changed the app's settings", "Setting it up…"), ("Read the docs", "Looking something up…"),
            ("Took a screenshot", "Checking how it looks…"), ("Read ", "Reading what's there…"), ("Deleted ", "Tidying up…"),
        ]
        return doing.first { step.hasPrefix($0.0) }?.1 ?? "Trying it out…"
    }
}

/// A notice from the agent (it stopped, an API is busy, an undo): centered gray text.
struct SystemLine: View {
    let text: String

    var body: some View {
        Text(text)
            .font(.caption)
            .foregroundStyle(Brand.muted)
            .multilineTextAlignment(.center)
            .frame(maxWidth: .infinity)
            .padding(.horizontal, 24)
            .padding(.vertical, 4)
    }
}

/// Quick replies over the composer: the helper's ideas, or a question's choices.
struct ChipRow: View {
    let chips: [String]
    var symbol: String?
    /// Read before each chip by VoiceOver ("Send: …").
    var label: String?
    /// "Make it shine", before the others (it opens the looks).
    var shine: (() -> Void)?
    /// Onto more lines, instead of scrolling sideways (beside the gadget, maybe with a mouse).
    var wraps = false
    let action: (String) -> Void

    var body: some View {
        if wraps {
            Flow { buttons }
                .padding(.horizontal, 14)
        } else {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) { buttons }
                    .padding(.horizontal, 16)
            }
            .scrollClipDisabled()
        }
    }

    @ViewBuilder private var buttons: some View {
        if let shine {
            Button(action: shine) {
                Label("Make it shine", systemImage: "wand.and.stars")
                    .font(.subheadline.weight(.semibold))
                    .padding(.horizontal, 13)
                    .padding(.vertical, 7)
                    .foregroundStyle(.white)
                    .background(Look.all[0].gradient, in: Capsule())
                    .overlay(Capsule().strokeBorder(Brand.ink, lineWidth: 1.5))
                    .contentShape(Capsule())
            }
            .buttonStyle(.plain)
        }
        ForEach(chips, id: \.self) { chip in
            Button { action(chip) } label: {
                HStack(spacing: 5) {
                    if let symbol { Image(systemName: symbol).font(.caption) }
                    Text(chip).lineLimit(wraps ? 3 : 1).multilineTextAlignment(.leading)
                }
                .font(.subheadline)
                .padding(.horizontal, 13)
                .padding(.vertical, 7)
                .fontWeight(.medium)
                .foregroundStyle(Brand.ink)
                .background(Brand.card, in: Capsule())
                .overlay(Capsule().strokeBorder(Brand.ink, lineWidth: 1.5))
                .contentShape(Capsule())
            }
            .buttonStyle(.plain)
            .accessibilityLabel((label.map { "\($0): " } ?? "") + chip)
        }
    }
}

/// The gadget as a contact: its icon and its name, like the top of a conversation in Messages.
struct ChatHeader: View {
    let icon: MiniAppManifest.Icon
    let name: String
    let problems: Int

    var body: some View {
        VStack(spacing: -6) {
            AppIcon(icon: icon)
                .frame(width: 46, height: 46)
                .overlay(alignment: .topTrailing) {
                    if problems > 0 {
                        Text("\(problems)")
                            .font(.system(size: 11, weight: .bold))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 4)
                            .frame(minWidth: 18, minHeight: 18)
                            .background(Color.red, in: Capsule())
                            .offset(x: 4, y: -2)
                    }
                }
                .zIndex(0)
            HStack(spacing: 3) {
                Text(name).font(.caption).fontWeight(.semibold).lineLimit(1)
                Image(systemName: "chevron.right").font(.system(size: 8, weight: .bold)).foregroundStyle(.secondary)
            }
            .foregroundStyle(.primary)
            .padding(.horizontal, 10)
            .padding(.vertical, 5)
            .modifier(NamePill())
            .zIndex(1)
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel(name + (problems > 0 ? ", \(problems) problems" : ""))
        .accessibilityHint("Shows its problems and its code")
    }
}

/// The name under the avatar sits on glass, like Messages on iOS 26.
private struct NamePill: ViewModifier {
    func body(content: Content) -> some View {
        if #available(iOS 26, *) {
            content.glassEffect(.regular, in: Capsule())
        } else {
            content.background(.regularMaterial, in: Capsule())
        }
    }
}
