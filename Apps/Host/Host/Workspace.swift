import SwiftJSXHost
import SwiftUI

// The create screen with room (an iPad, a Mac): one bar across the top, and panes under it
// with ink between them. The conversation is on the page's cream, the gadget on a dotted
// canvas a shade deeper, the code on a card. These are the parts; CreateView puts them together.

extension Brand {
    /// What the gadget is shown on, a shade deeper than the page.
    static let canvas = Color(light: 0xF8EDD8, dark: 0x15121E)
}

/// How wide the panes are, from what the person dragged them to and the room there is.
struct Panes {
    /// The bar's height, without the line under it.
    static let bar: CGFloat = 56
    static let narrowestCode: CGFloat = 320
    static let narrowestCanvas: CGFloat = 300

    let wide: Bool
    /// Room for the code beside the other two; else it's a sheet.
    let fitsCode: Bool
    let chat: CGFloat
    /// The code's width (0 when it's closed).
    let code: CGFloat
    let canvas: CGFloat

    init(width: CGFloat, chat wantedChat: CGFloat, code wantedCode: CGFloat, showsCode: Bool) {
        wide = width >= CreateLayout.widthForTwo
        fitsCode = width >= 1100
        if fitsCode && showsCode {
            let chat = CreateLayout.chatWidth(wantedChat, in: width - Self.narrowestCode)
            code = max(Self.narrowestCode, min(wantedCode, width - chat - Self.narrowestCanvas))
        } else {
            code = 0
        }
        chat = CreateLayout.chatWidth(wantedChat, in: width - code)
        canvas = max(0, width - code - chat)
    }
}

/// The line between two panes, with a grip: drag it to resize the pane on one side.
struct PaneHandle: View {
    let label: String
    let width: CGFloat
    /// The pane is on the right of the line, so it grows as the line goes left.
    var paneIsTrailing = false
    let resize: (CGFloat) -> Void
    @State private var start: CGFloat?
    @State private var hovering = false

    /// Wide enough to grab; the panes meet at its middle.
    static let grab: CGFloat = 16

    var body: some View {
        let active = hovering || start != nil
        ZStack {
            Rectangle().fill(Brand.ink).frame(width: 2).ignoresSafeArea()
            Capsule()
                .fill(active ? Brand.pink : Brand.card)
                .overlay(Capsule().strokeBorder(Brand.ink, lineWidth: 2))
                .frame(width: 10, height: 44)
        }
        .frame(width: Self.grab)
        .frame(maxHeight: .infinity)
        .contentShape(Rectangle())
        .onHover { hovering = $0 }
        .gesture(
            // Measured on the screen: the line moves as it's dragged.
            DragGesture(minimumDistance: 0, coordinateSpace: .global)
                .onChanged { value in
                    let from = start ?? width
                    start = from
                    resize(from + value.translation.width * (paneIsTrailing ? -1 : 1))
                }
                .onEnded { _ in start = nil }
        )
        .accessibilityElement()
        .accessibilityLabel(label)
        .accessibilityAdjustableAction { resize(width + ($0 == .increment ? 60 : -60)) }
    }
}

// MARK: The bar

/// The bar's buttons, all one size: plain until pointed at, butter while what they show is open.
struct ToolButtonStyle: ButtonStyle {
    var on = false

    func makeBody(configuration: Configuration) -> some View { Face(configuration: configuration, on: on) }

    private struct Face: View {
        let configuration: Configuration
        let on: Bool
        @State private var hovering = false
        @Environment(\.isEnabled) private var enabled

        var body: some View {
            let shape = RoundedRectangle(cornerRadius: 10, style: .continuous)
            configuration.label
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(Brand.ink)
                .frame(minWidth: 36, minHeight: 36)
                .background(on ? Brand.butter : Brand.ink.opacity(!enabled ? 0 : configuration.isPressed ? 0.16 : hovering ? 0.08 : 0), in: shape)
                .overlay { if on { shape.strokeBorder(Brand.ink, lineWidth: 1.5) } }
                .opacity(enabled ? 1 : 0.35)
                // A finger gets more than what's drawn.
                .contentShape(Rectangle().inset(by: -4))
                .onHover { hovering = $0 }
        }
    }
}

/// Save: the one pink thing in the bar, an outline until there's something to save.
struct SaveButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View { Face(configuration: configuration) }

    private struct Face: View {
        let configuration: Configuration
        @Environment(\.isEnabled) private var enabled

        var body: some View {
            let shape = RoundedRectangle(cornerRadius: 10, style: .continuous)
            let sink: CGFloat = configuration.isPressed ? 2 : 0
            configuration.label
                .font(.system(size: 15, weight: .bold, design: .rounded))
                .foregroundStyle(enabled ? Brand.onColor : Brand.muted)
                .padding(.horizontal, 16)
                .frame(minHeight: 34)
                .background(enabled ? Brand.pink : .clear, in: shape)
                .overlay(shape.strokeBorder(Brand.ink.opacity(enabled ? 1 : 0.25), lineWidth: enabled ? 2 : 1.5))
                .offset(x: sink, y: sink)
                .background { if enabled { shape.fill(Brand.shadow).offset(x: 2.5, y: 2.5) } }
                .contentShape(Rectangle().inset(by: -5))
        }
    }
}

/// One of a few, side by side, in gadg.at's look (a system segmented control is gray in a
/// Mac window that isn't in front, and has a size of its own).
struct Segments<Value: Hashable>: View {
    struct Option {
        let value: Value
        let title: String
        var symbol: String?
        /// Drawn after the title, in red ("2" problems).
        var badge = 0
    }

    let options: [Option]
    @Binding var selection: Value
    /// Only the symbols, where it's tight.
    var compact = false

    var body: some View {
        HStack(spacing: 2) {
            ForEach(options, id: \.value) { option in
                let on = option.value == selection
                let shape = RoundedRectangle(cornerRadius: 8, style: .continuous)
                Button { selection = option.value } label: {
                    HStack(spacing: 5) {
                        if let symbol = option.symbol { Image(systemName: symbol) }
                        if !compact || option.symbol == nil { Text(option.title).lineLimit(1).fixedSize() }
                        if option.badge > 0 { CountBadge(count: option.badge) }
                    }
                    .font(.system(size: 13, weight: .semibold, design: .rounded))
                    .foregroundStyle(on ? Brand.ink : Brand.muted)
                    .padding(.horizontal, 11)
                    .frame(height: 30)
                    .background { if on { shape.fill(Brand.card).strokeBorder(Brand.ink, lineWidth: 1.5) } }
                    .contentShape(Rectangle().inset(by: -3))
                }
                .buttonStyle(.plain)
                .accessibilityLabel(option.title + (option.badge > 0 ? ", \(option.badge)" : ""))
                .accessibilityAddTraits(on ? .isSelected : [])
            }
        }
        .padding(3)
        .background(Brand.ink.opacity(0.08), in: RoundedRectangle(cornerRadius: 11, style: .continuous))
    }
}

struct CountBadge: View {
    let count: Int

    var body: some View {
        Text("\(count)")
            .font(.system(size: 11, weight: .bold, design: .rounded))
            .foregroundStyle(.white)
            .padding(.horizontal, 5)
            .frame(minWidth: 18, minHeight: 18)
            .background(Color(hex: 0xD0312D), in: Capsule())
    }
}

// MARK: Nothing said yet

/// Something to ask for, for someone who doesn't know what to say yet.
struct Starter: Identifiable {
    let text: String
    let symbol: String
    let color: Color
    var id: String { text }

    static let new = [
        Starter(text: "A habit tracker with streaks", symbol: "flame.fill", color: Brand.orange),
        Starter(text: "Split the bill with friends", symbol: "fork.knife", color: Brand.teal),
        Starter(text: "A party game for four people", symbol: "party.popper.fill", color: Brand.purple),
        Starter(text: "Count down the days to my trip", symbol: "airplane", color: Brand.blue),
        Starter(text: "A quiz to learn Spanish words", symbol: "character.book.closed.fill", color: Brand.yellow),
        Starter(text: "Track when I water my plants", symbol: "leaf.fill", color: Brand.lime),
        Starter(text: "A workout timer with sounds", symbol: "timer", color: Brand.pink),
    ]

    /// For a gadget that's already something.
    static func change(_ app: MiniApp) -> [Starter] {
        (app.manifest.widgets.isEmpty ? [Starter(text: "Give it a widget", symbol: "square.grid.2x2.fill", color: Brand.teal)] : []) + [
            Starter(text: "Change its colors", symbol: "paintpalette.fill", color: Brand.orange),
            Starter(text: "Make the text bigger", symbol: "textformat.size", color: Brand.blue),
        ]
    }
}

/// The conversation's pane before anything is said: the question, big, and ideas to pick from.
struct StartPanel: View {
    /// The gadget being changed (nil: a new one).
    var icon: MiniAppManifest.Icon?
    let title: String
    let starters: [Starter]
    /// Opens the looks, for a gadget there is something to restyle in.
    var shine: (() -> Void)?
    let pick: (String) -> Void

    var body: some View {
        CenteredScroll {
            VStack(alignment: .leading, spacing: 0) {
                Group {
                    if let icon { AppIcon(icon: icon, flat: true) } else { BrandMark() }
                }
                .frame(width: 52, height: 52)
                Text(title)
                    .font(.system(.title, design: .rounded, weight: .bold))
                    .foregroundStyle(Brand.ink)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityAddTraits(.isHeader)
                    .padding(.top, 16)
                Text("Say it in your own words, or start from one of these.")
                    .font(.callout)
                    .foregroundStyle(Brand.muted)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.top, 6)
                VStack(spacing: 8) {
                    ForEach(starters) { starter in
                        Button { pick(starter.text) } label: { row(starter.text, symbol: starter.symbol, color: starter.color) }
                            .buttonStyle(.sticker)
                            .accessibilityLabel("Idea: \(starter.text)")
                    }
                    // Last: it comes once the gadget is running, and mustn't move the others.
                    if let shine {
                        Button(action: shine) { row("Make it shine", symbol: "wand.and.stars", color: Brand.pink) }
                            .buttonStyle(.sticker)
                    }
                }
                .padding(.top, 20)
            }
            .frame(maxWidth: 440)
            .padding(.horizontal, 22)
            .padding(.vertical, 24)
        }
    }

    private func row(_ text: String, symbol: String, color: Color) -> some View {
        HStack(spacing: 11) {
            Image(systemName: symbol)
                .font(.system(size: 14, weight: .bold))
                .foregroundStyle(Brand.onColor)
                .frame(width: 30, height: 30)
                .background(color, in: RoundedRectangle(cornerRadius: 9, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous).strokeBorder(Brand.onColor, lineWidth: 1.5))
            Text(text)
                .font(.system(.callout, design: .rounded, weight: .semibold))
                .foregroundStyle(Brand.ink)
                .multilineTextAlignment(.leading)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .sticker(cornerRadius: 15, lift: 2.5, line: 1.5)
    }
}

/// Views one after another, onto the next line when one is full (chips, with a mouse: there's
/// no flicking a row sideways).
struct Flow: Layout {
    var spacing: CGFloat = 8

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let frames = frames(in: proposal.width ?? .infinity, subviews)
        return CGSize(width: proposal.width ?? frames.map(\.maxX).max() ?? 0, height: frames.map(\.maxY).max() ?? 0)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        for (subview, frame) in zip(subviews, frames(in: bounds.width, subviews)) {
            subview.place(at: CGPoint(x: bounds.minX + frame.minX, y: bounds.minY + frame.minY), proposal: ProposedViewSize(frame.size))
        }
    }

    private func frames(in width: CGFloat, _ subviews: Subviews) -> [CGRect] {
        var x: CGFloat = 0, y: CGFloat = 0, line: CGFloat = 0
        return subviews.map { subview in
            let size = subview.sizeThatFits(ProposedViewSize(width: width, height: nil))
            if x > 0, x + size.width > width { x = 0; y += line + spacing; line = 0 }
            defer { x += size.width + spacing; line = max(line, size.height) }
            return CGRect(origin: CGPoint(x: x, y: y), size: size)
        }
    }
}
