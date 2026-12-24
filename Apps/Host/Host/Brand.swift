import SwiftUI
import UIKit

// gadg.at's look, from the site (site/public/index.html): a cream page with a dot grid
// (plum at night), ink outlines, "stickers" with hard offset shadows that press into
// their shadow, the pink sparkle, and rounded display type.

enum Brand {
    static let pink = Color(hex: 0xFF5C8A)
    static let orange = Color(hex: 0xFF9F1C)
    static let yellow = Color(hex: 0xFFD23F)
    static let teal = Color(hex: 0x2EC4B6)
    static let blue = Color(hex: 0x4C8DFF)
    static let purple = Color(hex: 0xA78BFA)
    static let lime = Color(hex: 0xB8E24A)

    /// Links, switches and selections on the page and on cards: the pink, deep enough to read
    /// as text by day, lighter at night.
    static let accent = Color(light: 0xCF2A63, dark: 0xFF85A8)

    /// The page (`--bg`).
    static let background = Color(light: 0xFDF6E9, dark: 0x1E1A2A)
    /// A sticker's face (`--card`).
    static let card = Color(light: 0xFFFFFF, dark: 0x2C2740)
    /// Outlines and text (`--line`, `--ink`): ink by day, cream at night.
    static let ink = Color(light: 0x17141F, dark: 0xF6EEDD)
    /// Stickers' hard shadows (`--shadow`).
    static let shadow = Color(light: 0x17141F, dark: 0x000000)
    /// A sticker that wants attention: the site's yellow, softened (deeper at night).
    static let butter = Color(light: 0xFFEDB0, dark: 0x463A2A)
    /// Secondary text (`--muted`).
    static let muted = Color(light: 0x5F596B, dark: 0xB5AEC4)
    /// The page's dots (`--dot`).
    static let dot = Color(UIColor { $0.userInterfaceStyle == .dark
        ? UIColor(red: 246 / 255, green: 238 / 255, blue: 221 / 255, alpha: 0.08)
        : UIColor(red: 23 / 255, green: 20 / 255, blue: 31 / 255, alpha: 0.09) })
    /// Ink that stays ink (text on a colored sticker, in either mode: `--on`).
    static let onColor = Color(hex: 0x17141F)
}

extension Color {
    init(hex: UInt32) {
        self = Color(red: Double(hex >> 16 & 0xff) / 255, green: Double(hex >> 8 & 0xff) / 255, blue: Double(hex & 0xff) / 255)
    }

    init(light: UInt32, dark: UInt32) {
        func ui(_ hex: UInt32) -> UIColor {
            UIColor(red: CGFloat(hex >> 16 & 0xff) / 255, green: CGFloat(hex >> 8 & 0xff) / 255, blue: CGFloat(hex & 0xff) / 255, alpha: 1)
        }
        self = Color(UIColor { $0.userInterfaceStyle == .dark ? ui(dark) : ui(light) })
    }

    /// How light the color is (0...1, relative luminance), as drawn in light mode.
    var luminance: Double {
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        UIColor(self).resolvedColor(with: UITraitCollection(userInterfaceStyle: .light)).getRed(&r, green: &g, blue: &b, alpha: &a)
        func linear(_ c: CGFloat) -> Double { c <= 0.03928 ? c / 12.92 : pow((c + 0.055) / 1.055, 2.4) }
        return 0.2126 * linear(r) + 0.7152 * linear(g) + 0.0722 * linear(b)
    }

    /// White on dark colors, ink on light ones (yellow, lime): what a glyph on it is drawn in.
    var glyph: Color { luminance > 0.42 ? Brand.onColor : .white }
}

extension Color {
    /// A manifest color: a color name or "#rrggbb". The names the site uses come in
    /// gadg.at's own shades.
    init(manifest name: String) {
        let named: [String: Color] = [
            "red": .red, "orange": Brand.orange, "yellow": Brand.yellow, "green": .green, "mint": .mint, "teal": Brand.teal,
            "cyan": .cyan, "blue": Brand.blue, "indigo": .indigo, "purple": Brand.purple, "pink": Brand.pink, "brown": .brown,
            "gray": .gray, "black": .black, "lime": Brand.lime,
        ]
        if let color = named[name.lowercased()] {
            self = color
        } else if name.hasPrefix("#"), name.count == 7, let value = UInt32(name.dropFirst(), radix: 16) {
            self = Color(hex: value)
        } else {
            self = Brand.blue
        }
    }
}

/// Reporting a shared gadget: an email to support@gadg.at with its link (gadg.at's
/// takedown list is how a report becomes a takedown, site/README.md).
enum Report {
    static let address = "support@gadg.at"

    static func mail(name: String, url: URL) -> URL {
        var parts = URLComponents()
        parts.scheme = "mailto"
        parts.path = address
        parts.queryItems = [
            URLQueryItem(name: "subject", value: "Report: \(name)"),
            URLQueryItem(name: "body", value: "Gadget: \(url.absoluteString)\n\nWhat's wrong with it:\n"),
        ]
        return parts.url ?? URL(string: "mailto:\(address)")!
    }
}

// MARK: The sparkle

/// The sparkle from the site's favicon and the mark's gadget being made (`M32 12c2 12 8 18 20 20…` in a 64 box).
struct Sparkle: Shape {
    func path(in rect: CGRect) -> Path {
        let s = min(rect.width, rect.height) / 40
        let origin = CGPoint(x: rect.midX - 20 * s, y: rect.midY - 20 * s)
        func pt(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: origin.x + (x - 12) * s, y: origin.y + (y - 12) * s) }
        var path = Path()
        var cur = (x: CGFloat(32), y: CGFloat(12))
        path.move(to: pt(cur.x, cur.y))
        let curves: [(CGFloat, CGFloat, CGFloat, CGFloat, CGFloat, CGFloat)] = [
            (2, 12, 8, 18, 20, 20), (-12, 2, -18, 8, -20, 20), (-2, -12, -8, -18, -20, -20), (12, -2, 18, -8, 20, -20),
        ]
        for c in curves {
            path.addCurve(to: pt(cur.x + c.4, cur.y + c.5), control1: pt(cur.x + c.0, cur.y + c.1), control2: pt(cur.x + c.2, cur.y + c.3))
            cur = (cur.x + c.4, cur.y + c.5)
        }
        path.closeSubpath()
        return path
    }
}

/// gadg.at's mark, the app icon's (brand/out/logo-mark.svg, in its 1024 box): three gadgets
/// on hard shadows and a fourth being made (dotted, with the sparkle), on pink, here in a
/// rounded square outlined in ink.
struct BrandMark: View {
    var body: some View {
        GeometryReader { geo in
            let side = min(geo.size.width, geo.size.height)
            let s = side / 1024
            let shape = RoundedRectangle(cornerRadius: side * 16 / 58, style: .continuous)
            let tile = RoundedRectangle(cornerRadius: 75.4 * s, style: .continuous)
            ZStack(alignment: .topLeading) {
                shape.fill(Brand.pink)
                gadget(Brand.teal, x: 181, y: 181, s: s)
                gadget(Brand.yellow, x: 535, y: 181, s: s)
                gadget(Brand.purple, x: 181, y: 535, s: s)
                // The one being made.
                tile.fill(.white.opacity(0.18))
                    .overlay(tile.stroke(Brand.onColor, style: StrokeStyle(lineWidth: 26 * s, lineCap: .round, dash: [2 * s, 52 * s])))
                    .frame(width: 290 * s, height: 290 * s)
                    .offset(x: 535 * s, y: 535 * s)
                Sparkle().fill(Brand.yellow)
                    .overlay(Sparkle().stroke(Brand.onColor, style: StrokeStyle(lineWidth: 22 * s, lineJoin: .round)))
                    .frame(width: 184 * s, height: 184 * s)
                    .offset(x: 588 * s, y: 588 * s)
                // Like a sticker's: ink by day, cream at night (ink would vanish into the plum).
                shape.strokeBorder(Brand.ink, lineWidth: max(1.5, side * 4 / 58))
            }
            .frame(width: side, height: side)
        }
        .aspectRatio(1, contentMode: .fit)
        .accessibilityHidden(true)
    }

    /// A finished gadget: a tile on its hard shadow, outlined in ink.
    private func gadget(_ color: Color, x: CGFloat, y: CGFloat, s: CGFloat) -> some View {
        let tile = RoundedRectangle(cornerRadius: 75.4 * s, style: .continuous)
        return ZStack(alignment: .topLeading) {
            tile.fill(Brand.onColor).frame(width: 290 * s, height: 290 * s).offset(x: 18 * s, y: 18 * s)
            tile.fill(color).overlay(tile.stroke(Brand.onColor, lineWidth: 26 * s)).frame(width: 290 * s, height: 290 * s)
        }
        .offset(x: x * s, y: y * s)
    }
}

/// The mark and "gadg.at", as on the site's header.
struct Wordmark: View {
    var size: CGFloat = 34

    var body: some View {
        HStack(spacing: size * 0.28) {
            BrandMark().frame(width: size * 1.12, height: size * 1.12)
            Text("gadg.at")
                .font(.system(size: size, weight: .bold, design: .rounded))
                .tracking(-size * 0.02)
                .foregroundStyle(Brand.ink)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("gadg.at")
        .accessibilityAddTraits(.isHeader)
    }
}

// MARK: Stickers

extension EnvironmentValues {
    /// Whether the button a sticker is in is held down (it sinks into its shadow).
    @Entry var stickerPressed = false
}

/// A sticker: a face outlined in ink, on a hard shadow down and to the right. Pressed
/// (in a `StickerButtonStyle`), it sinks into its shadow.
struct Sticker<S: InsettableShape>: ViewModifier {
    let shape: S
    var fill: Color = Brand.card
    var lift: CGFloat = 4
    var line: CGFloat = 2.5
    @Environment(\.stickerPressed) private var pressed

    func body(content: Content) -> some View {
        let sink = pressed ? lift * 0.75 : 0
        content
            .background(fill)
            .clipShape(shape)
            .overlay(shape.strokeBorder(Brand.ink, lineWidth: line))
            .offset(x: sink, y: sink)
            .background(shape.fill(Brand.shadow).offset(x: lift, y: lift))
            .padding(.trailing, lift).padding(.bottom, lift)
    }
}

extension View {
    func sticker(cornerRadius: CGFloat = 22, fill: Color = Brand.card, lift: CGFloat = 4, line: CGFloat = 2.5) -> some View {
        modifier(Sticker(shape: RoundedRectangle(cornerRadius: cornerRadius, style: .continuous), fill: fill, lift: lift, line: line))
    }
}

/// A button whose stickers sink into their shadows while held, with a light tap you feel.
struct StickerButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .environment(\.stickerPressed, configuration.isPressed)
            .animation(.snappy(duration: 0.14), value: configuration.isPressed)
            .contentShape(Rectangle())
            .hoverEffect(.lift)
            .sensoryFeedback(.impact(weight: .light, intensity: 0.7), trigger: configuration.isPressed) { _, pressed in pressed }
    }
}

extension ButtonStyle where Self == StickerButtonStyle {
    static var sticker: StickerButtonStyle { StickerButtonStyle() }
}

/// A big call to action: a colored sticker pill with rounded type.
struct PillLabel: View {
    let title: String
    var systemImage: String?
    var color: Color = Brand.pink
    /// The image after the title (an arrow onward) instead of before it.
    var trailing = false

    var body: some View {
        HStack(spacing: 8) {
            if !trailing, let systemImage { Image(systemName: systemImage) }
            Text(title)
            if trailing, let systemImage { Image(systemName: systemImage) }
        }
        .font(.system(.headline, design: .rounded, weight: .bold))
        // Ink on every color, as on the site (white on the pink is hard to read).
        .foregroundStyle(color == Brand.card ? Brand.ink : Brand.onColor)
        .multilineTextAlignment(.center)
        .padding(.horizontal, 22).padding(.vertical, 14)
        .frame(maxWidth: .infinity)
        .sticker(cornerRadius: 999, fill: color, lift: 4)
    }
}

// MARK: The page

/// The site's background: cream (plum at night) under a grid of faint dots.
struct DotGrid: View {
    var spacing: CGFloat = 22
    var radius: CGFloat = 1.5
    var color = Brand.background

    var body: some View {
        color
            .overlay {
                Canvas { context, size in
                    var dots = Path()
                    var y: CGFloat = spacing / 2
                    while y < size.height {
                        var x: CGFloat = spacing / 2
                        while x < size.width {
                            dots.addEllipse(in: CGRect(x: x - radius, y: y - radius, width: radius * 2, height: radius * 2))
                            x += spacing
                        }
                        y += spacing
                    }
                    context.fill(dots, with: .color(Brand.dot))
                }
            }
            .ignoresSafeArea()
            .accessibilityHidden(true)
    }
}

extension View {
    /// A system form or list on gadg.at's page: its cards on the dots, rounded type, pink controls.
    func brandForm() -> some View {
        scrollContentBackground(.hidden)
            .background { DotGrid() }
            .fontDesign(.rounded)
            .tint(Brand.accent)
    }
}

/// Content centered in the space it has, that scrolls when it doesn't fit (large text, small phones).
struct CenteredScroll<Content: View>: View {
    @ViewBuilder var content: Content

    var body: some View {
        GeometryReader { area in
            ScrollView {
                content
                    .frame(maxWidth: .infinity, minHeight: area.size.height)
            }
            .scrollBounceBehavior(.basedOnSize)
            .scrollIndicators(.hidden)
        }
    }
}

/// A section's title in the library: rounded, bold, ink, with something on its right.
struct SectionTitle<Trailing: View>: View {
    let title: String
    @ViewBuilder var trailing: Trailing

    var body: some View {
        HStack(alignment: .firstTextBaseline) {
            Text(title)
                .font(.system(.title2, design: .rounded, weight: .bold))
                .foregroundStyle(Brand.ink)
                .accessibilityAddTraits(.isHeader)
            Spacer(minLength: 8)
            trailing
        }
    }
}

extension SectionTitle where Trailing == EmptyView {
    init(_ title: String) {
        self.title = title
        trailing = EmptyView()
    }
}

extension SectionTitle {
    init(_ title: String, @ViewBuilder trailing: () -> Trailing) {
        self.title = title
        self.trailing = trailing()
    }
}

/// An error in words for people: the system's own for its (offline, timed out), ours as they describe themselves.
func readable(_ error: Error) -> String {
    error is URLError || (error as NSError).domain == NSURLErrorDomain ? error.localizedDescription : "\(error)"
}
