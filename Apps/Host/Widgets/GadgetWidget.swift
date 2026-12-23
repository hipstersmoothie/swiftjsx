import AppIntents
import SwiftJSX
import SwiftUI
import WidgetKit

// The widget extension: one configurable widget ("Any Gadget") that shows any
// gadget's widget, or its icon if it has none. It never runs JavaScript: the host app renders timelines
// ahead of time into the App Group (WidgetPublisher) and this draws the trees
// with the engine's StaticTreeView. That keeps it well inside a widget
// extension's memory limit, whatever JavaScriptCore would cost.

let appGroup = "group.gadgat.app"
let shelf = WidgetShelf(appGroup: appGroup)

struct GadgetWidgetEntity: AppEntity {
    static let typeDisplayRepresentation: TypeDisplayRepresentation = "Gadget"
    static let defaultQuery = GadgetWidgetQuery()
    let id: String
    let title: String
    /// Which of its widgets, and the sizes it comes in.
    let detail: String
    let symbol: String
    var displayRepresentation: DisplayRepresentation {
        DisplayRepresentation(title: "\(title)", subtitle: "\(detail)", image: .init(systemName: symbol))
    }

    init(_ item: WidgetShelf.Item) {
        id = item.id
        title = item.appName
        let sizes = item.families.count == 3 ? "Every size" : item.families.map(\.capitalized).joined(separator: ", ")
        detail = item.isTile ? "Its icon · \(sizes)" : item.title == item.appName ? sizes : "\(item.title) · \(sizes)"
        symbol = item.symbol ?? "app"
    }

    /// One whose gadget is gone.
    init(goneID: String) {
        id = goneID
        title = "Gone"
        detail = "Deleted from gadg.at"
        symbol = "questionmark.square.dashed"
    }
}

struct GadgetWidgetQuery: EntityStringQuery {
    func entities(for identifiers: [String]) async throws -> [GadgetWidgetEntity] {
        // Every one asked for, found or not: one left out would leave its widget with nothing
        // chosen, and it has to keep knowing which gadget it's for.
        identifiers.map { id in
            guard case .item(let item) = shelf?.choice(id) else { return GadgetWidgetEntity(goneID: id) }
            return GadgetWidgetEntity(item)
        }
    }

    /// The person's gadgets, then the examples.
    func suggestedEntities() async throws -> IntentItemCollection<GadgetWidgetEntity> { sections(shelf?.items() ?? []) }

    func entities(matching string: String) async throws -> IntentItemCollection<GadgetWidgetEntity> {
        sections((shelf?.items() ?? []).filter {
            $0.appName.localizedStandardContains(string) || $0.title.localizedStandardContains(string)
        })
    }

    /// None: iOS asks which as it's added (`promptsForUserConfiguration`). A default here (the
    /// first gadget, or the one its Add Widget was opened from) isn't always kept in the widget:
    /// iOS asks for it again later, and the widget would change gadgets as the answer does.
    func defaultResult() async -> GadgetWidgetEntity? { nil }

    private func sections(_ items: [WidgetShelf.Item]) -> IntentItemCollection<GadgetWidgetEntity> {
        var groups: [(title: String, items: [WidgetShelf.Item])] = []
        for item in items {
            let title = item.group ?? "My Gadgets"
            if let i = groups.firstIndex(where: { $0.title == title }) { groups[i].items.append(item) } else { groups.append((title, [item])) }
        }
        return IntentItemCollection(sections: groups.map { group in
            IntentItemSection("\(group.title)", items: group.items.map { IntentItem(GadgetWidgetEntity($0)) })
        })
    }
}

struct SelectGadgetWidget: WidgetConfigurationIntent {
    static let title: LocalizedStringResource = "Gadget"
    static let description = IntentDescription("Choose which of your gadgets it shows.")

    @Parameter(title: "Gadget")
    var widget: GadgetWidgetEntity?
}

struct GadgetEntry: TimelineEntry {
    var date: Date
    var tree: ViewTreeNode?
    /// Behind it, edge to edge (nil: the system's background).
    var background: ViewTreeNode?
    /// Whether the contents stay inside iOS's margins.
    var margins = true
    /// The pictures both name.
    var images: [String: String]?
    var appID: String?
    /// Its icon instead, for a gadget with no widget of its own (in this size).
    var tile: WidgetShelf.Item?
    var family = "small"
    /// Which of the gadget's widgets (for its buttons' intents).
    var widget: String?
    var message = ""
    /// Drawn from the bundled sample, with the extension's memory on it (no App Group).
    var isSample = false
}

/// The Todos widget's tree, bundled: what the extension draws, with its own
/// memory use in a corner, when it has no App Group (device builds before the
/// App ID has the capability), so the memory can still be read off the screen.
let sampleTree: ViewTreeNode? = Bundle.main.url(forResource: "sample-timeline", withExtension: "json")
    .flatMap { try? Data(contentsOf: $0) }
    .flatMap { try? JSONDecoder().decode(WidgetTimeline.self, from: $0) }?.entries.first?.tree

struct Provider: AppIntentTimelineProvider {
    func placeholder(in context: Context) -> GadgetEntry {
        GadgetEntry(date: Date(), message: "gadg.at")
    }

    func snapshot(for configuration: SelectGadgetWidget, in context: Context) async -> GadgetEntry {
        entries(for: configuration, in: context).first { $0.date <= Date() } ?? entries(for: configuration, in: context)[0]
    }

    func timeline(for configuration: SelectGadgetWidget, in context: Context) async -> Timeline<GadgetEntry> {
        let entries = entries(for: configuration, in: context)
        ExtensionReport.write(event: "timeline", entries: entries.count)
        // The host reloads timelines when a gadget's data may have changed.
        return Timeline(entries: entries, policy: .never)
    }

    private func entries(for configuration: SelectGadgetWidget, in context: Context) -> [GadgetEntry] {
        guard let shelf else { return [GadgetEntry(date: Date(), tree: sampleTree, message: "No App Group in this build.", isSample: true)] }
        let family = Self.familyName(context.family)
        let chosen: WidgetShelf.Item
        switch shelf.choice(configuration.widget?.id) {
        case .item(let item):
            chosen = item
        case .notChosen:
            let items = shelf.items()
            if items.isEmpty { return [GadgetEntry(date: Date(), message: "Make a gadget in gadg.at, then choose it here.")] }
            // In the widget gallery, one of them as an example (a designed one, if there is one);
            // on the Home Screen, only what's chosen.
            guard context.isPreview, let example = Self.shown(inGallery: items, family: family) else {
                return [GadgetEntry(date: Date(), message: "Touch and hold, then Edit Widget to choose a gadget.")]
            }
            chosen = example
        case .gone:
            return [GadgetEntry(date: Date(), message: "This widget's gadget is gone. Touch and hold, then Edit Widget to choose another.")]
        }
        let item = shelf.fitting(chosen, family: family)
        // Its icon, too, while a widget hasn't been drawn yet.
        guard !item.isTile, let timeline = shelf.timeline(appID: item.appID, widget: item.widget, family: family), !timeline.entries.isEmpty else {
            return [GadgetEntry(date: Date(), appID: item.appID, tile: item, family: family)]
        }
        // The first entry from now on (an earlier one shows until the next).
        let now = Date()
        var list = timeline.entries.map { 
            GadgetEntry(date: $0.date, tree: $0.tree, background: $0.background, margins: $0.margins ?? true, images: timeline.images,
                        appID: item.appID, widget: item.widget)
        }
        if let current = list.lastIndex(where: { $0.date <= now }) {
            list[current].date = now
            list.removeFirst(current)
        }
        return list
    }

    /// The person's own designed widget if they have one, or else one of ours: a different one
    /// in each size, so paging through the gallery shows what widgets can be.
    static func shown(inGallery items: [WidgetShelf.Item], family: String) -> WidgetShelf.Item? {
        let designed = items.filter { !$0.isTile && $0.families.contains(family) }
        let ours = ["small": "dev.swiftjsx.fitness", "medium": "dev.swiftjsx.habits", "large": "dev.swiftjsx.weather"][family]
        return designed.first { $0.group == nil } ?? designed.first { $0.appID == ours } ?? designed.first ?? items.first
    }

    static func familyName(_ family: WidgetFamily) -> String {
        switch family {
        case .systemMedium: "medium"
        case .systemLarge, .systemExtraLarge: "large"
        default: "small"
        }
    }
}

struct GadgetWidgetView: View {
    let entry: GadgetEntry
    /// The widget turns iOS's margins off (`contentMarginsDisabled`) and puts them back here,
    /// unless the gadget's widget draws to the edges.
    @Environment(\.widgetContentMargins) private var margins

    /// `<WidgetButton intent={{ action, args }}>`: a button that runs the
    /// action in the app (see WidgetButtonIntent).
    private var intentButton: IntentButtonBuilder? {
        guard let appID = entry.appID, let widget = entry.widget else { return nil }
        return { intent, label in
            let action = intent["action"] as? String ?? ""
            let args = (intent["args"] as? [String: Any])
                .flatMap { try? JSONSerialization.data(withJSONObject: $0) }
                .map { String(decoding: $0, as: UTF8.self) } ?? "{}"
            return AnyView(Button(intent: WidgetButtonIntent(appID: appID, widget: widget, action: action, argsJSON: args)) { label })
        }
    }

    var body: some View {
        Group {
            if let tree = entry.tree {
                StaticTreeView(tree, images: entry.images, intentButton: intentButton)
                    .onAppear { ExtensionReport.write(event: "drew") }
                    .overlay(alignment: .bottomTrailing) {
                        if entry.isSample { Text(ExtensionReport.summary()).font(.system(size: 9).monospacedDigit()).foregroundStyle(.red) }
                    }
            } else if let tile = entry.tile {
                GadgetTile(name: tile.appName, symbol: tile.symbol, color: tile.color, family: entry.family)
            } else {
                VStack(spacing: 6) {
                    Image(systemName: "square.grid.2x2.fill").font(.title2).foregroundStyle(.tint)
                    Text(entry.message).font(.caption).multilineTextAlignment(.center).foregroundStyle(.secondary)
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding(entry.margins ? margins : EdgeInsets())
        .containerBackground(for: .widget) {
            if let background = entry.background {
                StaticTreeView(background, images: entry.images)
            } else if let tile = entry.tile {
                Rectangle().fill(Color(manifest: tile.color ?? "blue"))
            } else {
                Rectangle().fill(.background)
            }
        }
        .widgetURL(entry.appID.flatMap { URL(string: "at.gadg:/open/\($0)") })
    }
}

struct GadgetWidget: Widget {
    var body: some WidgetConfiguration {
        AppIntentConfiguration(kind: "GadgetWidget", intent: SelectGadgetWidget.self, provider: Provider()) { entry in
            GadgetWidgetView(entry: entry)
        }
        // iOS lists one entry per kind of widget, not one per gadget: it asks which when it's added.
        .promptsForUserConfiguration()
        .configurationDisplayName("Any Gadget")
        .description("Shows the gadget you choose. Add one for each gadget you want.")
        .supportedFamilies([.systemSmall, .systemMedium, .systemLarge])
        .contentMarginsDisabled()
    }
}

@main
struct GadgetWidgets: WidgetBundle {
    var body: some Widget {
        GadgetWidget()
        GadgetControl()
        GadgetToggleControl()
        GadgetLiveActivity()
    }
}

/// What the extension measured about itself, for the host to read
/// (`widgets/extension.json` in the App Group): its memory now and at peak.
enum ExtensionReport {
    /// This process's memory (what the system holds against the limit) now and at its peak.
    static func memory() -> task_vm_info_data_t? {
        var info = task_vm_info_data_t()
        var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<natural_t>.size)
        let result = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count) }
        }
        return result == KERN_SUCCESS ? info : nil
    }

    /// "29.1 MB (peak 30.0)", drawn on the sample.
    static func summary() -> String {
        guard let info = memory() else { return "?" }
        return String(format: "%.1f MB (peak %.1f)", Double(info.phys_footprint) / 1_048_576, Double(info.ledger_phys_footprint_peak) / 1_048_576)
    }

    static func write(event: String, entries: Int? = nil) {
        guard let shelf, let info = memory() else { return }
        // One record per event ("timeline": before drawing; "drew": after), so the
        // cost of drawing shows.
        let url = shelf.root.appendingPathComponent("extension.json")
        var report = (try? Data(contentsOf: url)).flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] } ?? [:]
        var record: [String: Any] = [
            "at": ISO8601DateFormatter().string(from: Date()),
            "footprintMB": (Double(info.phys_footprint) / 1_048_576 * 10).rounded() / 10,
            "peakMB": (Double(info.ledger_phys_footprint_peak) / 1_048_576 * 10).rounded() / 10,
            "pid": Int(ProcessInfo.processInfo.processIdentifier),
        ]
        if let entries { record["entries"] = entries }
        report[event] = record
        try? FileManager.default.createDirectory(at: shelf.root, withIntermediateDirectories: true)
        if let data = try? JSONSerialization.data(withJSONObject: report, options: [.sortedKeys]) {
            try? data.write(to: url, options: .atomic)
        }
    }
}
