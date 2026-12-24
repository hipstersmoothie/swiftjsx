import SwiftJSX
import SwiftJSXHost
import SwiftUI

/// How to put a gadget's widget on the Home Screen (only the person can: iOS has no way for an
/// app to), with the widget as it'll look. For one of the person's with no widget of its own,
/// the AI can design one.
struct AddWidgetSheet: View {
    @Bindable var library: Library
    let app: MiniApp
    @Environment(\.dismiss) private var dismiss

    private struct Look: Identifiable {
        var item: WidgetShelf.Item
        var family: String
        var entry: WidgetTimeline.Entry?
        var images: [String: String]?
        var id: String { "\(item.id).\(family)" }
    }
    @State private var looks: [Look] = []
    @State private var shown: String?

    private var hasOwn: Bool { !app.manifest.widgets.isEmpty }
    private var isMine: Bool { library.mine.contains { $0.id == app.id } }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 22) {
                    previews
                    VStack(spacing: 8) {
                        Text("\(app.manifest.name) as a widget")
                            .font(.system(.title2, design: .rounded, weight: .bold))
                            .multilineTextAlignment(.center)
                        Text(hasOwn ? "Tap it to open the gadget. You can add as many widgets as you like, for any of your gadgets."
                                    : "It doesn't have a widget of its own yet, so its widget is its icon. Tap it to open the gadget.")
                            .foregroundStyle(.secondary)
                            .multilineTextAlignment(.center)
                    }
                    VStack(alignment: .leading, spacing: 12) {
                        if Device.isMac {
                            Step(number: 1, text: "Control-click your desktop and choose **Edit Widgets**.")
                            Step(number: 2, text: "Find **gadg.at** and drag a size to the desktop.")
                            Step(number: 3, text: "Control-click the widget, choose **Edit**, then pick **\(app.manifest.name)**.")
                        } else {
                        Step(number: 1, text: "On your Home Screen, hold an empty spot, then tap **Edit** and **Add Widget**.")
                        Step(number: 2, text: "Find **gadg.at**, swipe to a size and tap **Add Widget**.")
                        Step(number: 3, text: "It asks which gadget to show. Tap **Choose**, then **\(app.manifest.name)**.")
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    if !hasOwn, isMine {
                        Button {
                            dismiss()
                            Task { @MainActor in
                                try? await Task.sleep(for: .milliseconds(450))  // after this sheet has gone
                                library.edit(app, asking: "Give it a Home Screen widget that shows what matters most at a glance")
                            }
                        } label: {
                            PillLabel(title: "Design One with AI", systemImage: "wand.and.stars")
                        }
                        .buttonStyle(.sticker)
                        .accessibilityIdentifier("designWidget")
                    }
                }
                .padding(.horizontal, 22)
                .padding(.vertical, 12)
            }
            .background { DotGrid() }
            .fontDesign(.rounded)
            .navigationTitle("Add Widget")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        }
        .presentationDetents([.large])
        .task { load() }
    }

    private func load() {
        guard let shelf = library.widgets.shelf else { return }
        let items = shelf.items().filter { $0.appID == app.id }
        let own = items.isEmpty ? [.tile(appID: app.id, appName: app.manifest.name, symbol: app.manifest.icon.symbol, color: app.manifest.icon.color)] : items
        looks = own.flatMap { item in
            item.families.map { family in
                let timeline = item.isTile ? nil : shelf.timeline(appID: item.appID, widget: item.widget, family: family)
                let entry = timeline?.entries.last { $0.date <= Date() } ?? timeline?.entries.first
                return Look(item: item, family: family, entry: entry, images: timeline?.images)
            }
        }
        shown = looks.first?.id
    }

    /// Its widgets, a size to a page, on a bit of Home Screen.
    private var previews: some View {
        VStack(spacing: 14) {
            ScrollView(.horizontal) {
                HStack(spacing: 0) {
                    ForEach(looks) { look in
                        VStack(spacing: 10) {
                            widget(look)
                            Text(look.item.isTile || looks.allSatisfy { $0.item.id == look.item.id }
                                ? look.family.capitalized : "\(look.item.title) · \(look.family.capitalized)")
                                .font(.system(.footnote, design: .rounded, weight: .semibold))
                                .foregroundStyle(.white.opacity(0.85))
                        }
                        .containerRelativeFrame(.horizontal)
                    }
                }
                .scrollTargetLayout()
            }
            .scrollTargetBehavior(.paging)
            .scrollPosition(id: $shown)
            .scrollIndicators(.hidden)
            if looks.count > 1 {
                HStack(spacing: 7) {
                    ForEach(looks) { look in
                        Circle().fill(.white.opacity(look.id == shown ? 1 : 0.35)).frame(width: 7, height: 7)
                    }
                }
                .accessibilityHidden(true)
            }
        }
        .padding(.vertical, 22)
        .frame(maxWidth: .infinity, minHeight: 260)
        .background(Color(hex: 0x3B2F6B), in: RoundedRectangle(cornerRadius: 26, style: .continuous))
        .clipShape(RoundedRectangle(cornerRadius: 26, style: .continuous))
    }

    /// Drawn at its real size, then scaled to fit the page.
    private func widget(_ look: Look) -> some View {
        let real = WidgetDeclaration.size(family: look.family, screenWidth: 402)
        let scale = min(1, 190 / real.height, 290 / real.width)
        return ZStack {
            if let entry = look.entry {
                if let background = entry.background { StaticTreeView(background, images: look.images) } else { Color(.systemBackground) }
                StaticTreeView(entry.tree, images: look.images).padding(entry.margins == false ? 0 : 16)
            } else {
                Color(manifest: look.item.color ?? "blue")
                GadgetTile(name: look.item.appName, symbol: look.item.symbol, color: look.item.color, family: look.family).padding(16)
            }
        }
        .fontDesign(.default)
        .frame(width: real.width, height: real.height)
        .clipShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
        .allowsHitTesting(false)
        .scaleEffect(scale)
        .frame(width: real.width * scale, height: real.height * scale)
        .shadow(color: .black.opacity(0.18), radius: 8, y: 4)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(look.item.title), \(look.family) widget")
    }
}
