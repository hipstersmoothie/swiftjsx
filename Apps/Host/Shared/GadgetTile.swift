import SwiftUI

/// A gadget's icon as a Home Screen widget, for one that hasn't designed a widget: its glyph
/// and name on its color. Drawn by the widget extension, and by the app where it shows what
/// a widget will look like.
struct GadgetTile: View {
    let name: String
    let symbol: String?
    /// "small", "medium" or "large".
    let family: String
    let color: Color

    init(name: String, symbol: String?, color: String?, family: String) {
        self.name = name
        self.symbol = symbol
        self.color = Color(manifest: color ?? "blue")
        self.family = family
    }

    var body: some View {
        let layout = family == "medium"
            ? AnyLayout(HStackLayout(alignment: .center, spacing: 18))
            : AnyLayout(VStackLayout(alignment: .leading, spacing: 8))
        layout {
            Image(systemName: symbol ?? "app")
                .font(.system(size: family == "large" ? 120 : family == "medium" ? 64 : 46, weight: .semibold))
                .frame(maxWidth: family == "large" ? .infinity : nil, maxHeight: .infinity, alignment: family == "large" ? .center : .leading)
            Text(name)
                .font(.system(family == "small" ? .headline : family == "medium" ? .title2 : .title, design: .rounded, weight: .bold))
                .lineLimit(2)
                .minimumScaleFactor(0.75)
        }
        .foregroundStyle(color.glyph)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(name)
    }
}
