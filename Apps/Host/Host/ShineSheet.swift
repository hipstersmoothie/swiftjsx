import SwiftUI

/// A look the person can give the gadget they're making: what they tap, and what's sent.
/// The themes are the kit's (js/shine.tsx, `themes`): the agent finds them by name in docs "design".
struct Look: Identifiable, Hashable {
    let name: String
    /// What it's like, for the card.
    let blurb: String
    let colors: [UInt32]
    /// Light text on it.
    var dark = true
    var symbol = "circle.fill"
    /// What the person "says" in the chat.
    var request: String

    var id: String { name }
    var gradient: LinearGradient {
        LinearGradient(colors: colors.map(Self.color), startPoint: .top, endPoint: .bottom)
    }

    private static func color(_ hex: UInt32) -> Color {
        Color(red: Double(hex >> 16 & 0xff) / 255, green: Double(hex >> 8 & 0xff) / 255, blue: Double(hex & 0xff) / 255)
    }

    private static func theme(_ name: String, _ blurb: String, _ symbol: String, _ colors: [UInt32], dark: Bool = true) -> Look {
        Look(name: name, blurb: blurb, colors: colors, dark: dark, symbol: symbol, request: "Make it shine with the \(name) look.")
    }

    static let all: [Look] = [
        theme("Ocean", "Deep blue, rolling waves", "water.waves", [0x0A2747, 0x0E4272, 0x14609B]),
        theme("Sunset", "Plum into coral", "sun.horizon.fill", [0x4A1D3F, 0x8A2C4C, 0xB3443B]),
        theme("Midnight", "Stars on deep navy", "moon.stars.fill", [0x090D1C, 0x111832, 0x1D2850]),
        theme("Candy", "Loud, happy pink", "birthday.cake.fill", [0x8F1650, 0xB32365, 0xC23571]),
        theme("Forest", "Quiet greens", "leaf.fill", [0x0D2A22, 0x143F32, 0x1F5C46]),
        theme("Ember", "Warm, dark, glowing", "flame.fill", [0x1F0F0B, 0x4A1A10, 0x86301A]),
        theme("Lavender", "Soft and light", "cloud.fill", [0xF8F6FF, 0xEFEAFF, 0xDFD6FF], dark: false),
        theme("Lemon", "Sunny yellow", "sun.max.fill", [0xFFFBEA, 0xFFF3C4, 0xFFE694], dark: false),
        theme("Mint", "Fresh and pale", "wind", [0xF3FBF8, 0xDEF5EC, 0xC0EAD9], dark: false),
        theme("Mono", "Black, white, one accent", "circle.lefthalf.filled", [0x1F1F22, 0x17171A, 0x0E0E10]),
        Look(name: "8-Bit", blurb: "Pixels and a CRT glow", colors: [0x1D2B53, 0x1D2B53], symbol: "gamecontroller.fill",
             request: "Make it shine with an 8-bit look: pixel art, the pixel font and a CRT screen."),
        Look(name: "Hand-Drawn", blurb: "Ink and pencil on paper", colors: [0xFDF6E3, 0xF7EBD0], dark: false, symbol: "pencil.and.scribble",
             request: "Make it shine with a hand-drawn look: ink lines and pencil on paper."),
    ]

    static let surprise = "Make it shine. Surprise me with a look that fits what it's about."
}

/// Looks to pick from. Picking one sends it as a message: the agent restyles the gadget, and
/// Undo takes it back like any other change.
struct ShineSheet: View {
    let send: (String) -> Void
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 14) {
                    Button { pick(Look.surprise) } label: {
                        PillLabel(title: "Surprise Me", systemImage: "wand.and.stars")
                    }
                    .buttonStyle(.sticker)
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 150), spacing: 12)], spacing: 12) {
                        ForEach(Look.all) { look in
                            Button { pick(look.request) } label: { LookCard(look: look) }
                                .buttonStyle(.sticker)
                        }
                    }
                    Text("It changes how your gadget looks, not what it does. Don't like it? Tap Undo in the chat.")
                        .font(.footnote)
                        .foregroundStyle(Brand.muted)
                        .multilineTextAlignment(.center)
                        .padding(.top, 2)
                }
                .padding(16)
            }
            .background { DotGrid() }
            .navigationTitle("Make It Shine")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } } }
        }
        .fontDesign(.rounded)
        .tint(Brand.accent)
        .presentationDetents([.medium, .large])
    }

    private func pick(_ request: String) {
        dismiss()
        send(request)
    }
}

private struct LookCard: View {
    let look: Look

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Image(systemName: look.symbol).font(.title2)
            Spacer(minLength: 14)
            Text(look.name).font(.system(.headline, design: .rounded, weight: .heavy))
            Text(look.blurb).font(.caption).opacity(0.85).lineLimit(2, reservesSpace: true)
        }
        .foregroundStyle(look.dark ? Color.white : Color(red: 0.12, green: 0.08, blue: 0.2))
        .padding(13)
        .frame(maxWidth: .infinity, minHeight: 112, alignment: .leading)
        .background(look.gradient)
        .sticker(cornerRadius: 20, fill: .clear, lift: 3, line: 2)
        .contentShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
        .accessibilityElement(children: .combine)
    }
}
