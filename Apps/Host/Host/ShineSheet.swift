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
        LinearGradient(colors: colors.map(Self.color), startPoint: .topLeading, endPoint: .bottomTrailing)
    }

    private static func color(_ hex: UInt32) -> Color {
        Color(red: Double(hex >> 16 & 0xff) / 255, green: Double(hex >> 8 & 0xff) / 255, blue: Double(hex & 0xff) / 255)
    }

    private static func theme(_ name: String, _ blurb: String, _ symbol: String, _ colors: [UInt32], dark: Bool = true) -> Look {
        Look(name: name, blurb: blurb, colors: colors, dark: dark, symbol: symbol, request: "Make it shine with the \(name) look.")
    }

    static let all: [Look] = [
        theme("Ocean", "Deep blue, rolling waves", "water.waves", [0x4338CA, 0x1E3A8A, 0x075985]),
        theme("Sunset", "Purple into burnt orange", "sun.horizon.fill", [0x4C1D95, 0x9D174D, 0xC2410C]),
        theme("Midnight", "Stars on indigo", "moon.stars.fill", [0x0F172A, 0x1E1B4B, 0x3730A3]),
        theme("Candy", "Loud pink and purple", "birthday.cake.fill", [0xBE185D, 0xA21CAF, 0x6D28D9]),
        theme("Forest", "Quiet greens", "leaf.fill", [0x115E59, 0x14532D, 0x052E16]),
        theme("Ember", "Warm, dark, glowing", "flame.fill", [0x1C1917, 0x7F1D1D, 0x9A3412]),
        theme("Lavender", "Soft and light", "cloud.fill", [0xF5F3FF, 0xDDD6FE, 0xC4B5FD], dark: false),
        theme("Lemon", "Sunny yellow", "sun.max.fill", [0xFEFCE8, 0xFEF08A, 0xFCD34D], dark: false),
        theme("Mint", "Fresh and pale", "wind", [0xF0FDFA, 0xA7F3D0, 0x6EE7B7], dark: false),
        theme("Mono", "Black, white, one accent", "circle.lefthalf.filled", [0x27272A, 0x18181B, 0x09090B]),
        Look(name: "8-Bit", blurb: "Pixels and a CRT glow", colors: [0x1D2B53, 0x7E2553, 0x008751], symbol: "gamecontroller.fill",
             request: "Make it shine with an 8-bit look: pixel art, the pixel font and a CRT screen."),
        Look(name: "Hand-Drawn", blurb: "Ink and pencil on paper", colors: [0xFDF6E3, 0xF5E6C8, 0xEAD7B0], dark: false, symbol: "pencil.and.scribble",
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
                        Label("Surprise Me", systemImage: "wand.and.stars")
                            .font(.headline)
                            .frame(maxWidth: .infinity, minHeight: 34)
                    }
                    .buttonStyle(.borderedProminent)
                    .buttonBorderShape(.roundedRectangle(radius: 16))
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 150), spacing: 12)], spacing: 12) {
                        ForEach(Look.all) { look in
                            Button { pick(look.request) } label: { LookCard(look: look) }
                                .buttonStyle(.plain)
                        }
                    }
                    Text("It changes how your gadget looks, not what it does. Don't like it? Tap Undo in the chat.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                        .padding(.top, 2)
                }
                .padding(16)
            }
            .navigationTitle("Make It Shine")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } } }
        }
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
        .background(look.gradient, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 20, style: .continuous).strokeBorder(.primary.opacity(0.08)))
        .contentShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
        .accessibilityElement(children: .combine)
    }
}
