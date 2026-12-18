import AppIntents
import SwiftJSX
import SwiftUI
import WidgetKit

// The widget extension: one configurable widget ("Gadget") that shows any
// gadget's widget. It never runs JavaScript: the host app renders timelines
// ahead of time into the App Group (WidgetPublisher) and this draws the trees
// with the engine's StaticTreeView. That keeps it well inside a widget
// extension's memory limit, whatever JavaScriptCore would cost.

let appGroup = "group.gadgat.app"
let shelf = WidgetShelf(appGroup: appGroup)

struct GadgetWidgetEntity: AppEntity {
    static let typeDisplayRepresentation: TypeDisplayRepresentation = "Gadget Widget"
    static let defaultQuery = GadgetWidgetQuery()
    let id: String
    let title: String
    var displayRepresentation: DisplayRepresentation { DisplayRepresentation(title: "\(title)") }

    init(_ item: WidgetShelf.Item) {
        id = item.id
        title = "\(item.appName): \(item.title)"
    }

    /// One whose gadget is gone.
    init(goneID: String) {
        id = goneID
        title = "Gone"
    }
}

struct GadgetWidgetQuery: EntityQuery {
    func entities(for identifiers: [String]) async throws -> [GadgetWidgetEntity] {
        // Every one asked for, found or not: one left out would leave its widget with nothing
        // chosen, and it has to keep knowing which gadget it's for.
        let found = Dictionary(all().map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        return identifiers.map { found[$0] ?? GadgetWidgetEntity(goneID: $0) }
    }

    func suggestedEntities() async throws -> [GadgetWidgetEntity] { all() }

    /// What a widget starts with. iOS keeps it in the widget when it's added, so it doesn't
    /// change as gadgets come and go.
    func defaultResult() async -> GadgetWidgetEntity? { all().first }

    private func all() -> [GadgetWidgetEntity] {
        (shelf?.items() ?? []).map(GadgetWidgetEntity.init)
    }
}

struct SelectGadgetWidget: WidgetConfigurationIntent {
    static let title: LocalizedStringResource = "Gadget"
    static let description = IntentDescription("Show a widget from one of your gadgets.")

    @Parameter(title: "Widget")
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
        let item: WidgetShelf.Item
        switch shelf.choice(configuration.widget?.id) {
        case .item(let chosen):
            item = chosen
        case .notChosen:
            let items = shelf.items()
            if items.isEmpty { return [GadgetEntry(date: Date(), message: "None of your gadgets has a widget yet.")] }
            // In the widget gallery, one of them as an example; on the Home Screen, only what's chosen.
            guard context.isPreview, let example = items.first(where: { $0.families.contains(Self.familyName(context.family)) }) else {
                return [GadgetEntry(date: Date(), message: "Touch and hold, then Edit Widget to choose a gadget.")]
            }
            item = example
        case .gone:
            return [GadgetEntry(date: Date(), message: "This widget's gadget is gone. Touch and hold, then Edit Widget to choose another.")]
        }
        let family = Self.familyName(context.family)
        guard item.families.contains(family) else {
            return [GadgetEntry(date: Date(), appID: item.appID, message: "\(item.appName): \(item.title) doesn't come in this size.")]
        }
        guard let timeline = shelf.timeline(appID: item.appID, widget: item.widget, family: family), !timeline.entries.isEmpty else {
            return [GadgetEntry(date: Date(), appID: item.appID, message: "Open \(item.appName) once to draw this widget.")]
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
        .configurationDisplayName("Gadget")
        .description("A widget from one of your gadgets.")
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
