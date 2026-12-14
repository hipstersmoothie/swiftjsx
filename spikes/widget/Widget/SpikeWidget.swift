import SwiftUI
import WidgetKit

/// Measures, inside the widget extension, what JSC + the SwiftJSX runtime
/// cost, and shows the numbers on the widget (the large size has room).
struct Entry: TimelineEntry {
    let date: Date
    let lines: [String]
}

struct Provider: TimelineProvider {
    func placeholder(in context: Context) -> Entry { Entry(date: .now, lines: ["measuring…"]) }

    func getSnapshot(in context: Context, completion: @escaping @Sendable (Entry) -> Void) {
        Task { @MainActor in completion(await measure()) }
    }

    func getTimeline(in context: Context, completion: @escaping @Sendable (Timeline<Entry>) -> Void) {
        Task { @MainActor in completion(Timeline(entries: [await measure()], policy: .never)) }
    }

    @MainActor private func measure() async -> Entry {
        var lines: [String] = []
        await WidgetMeasure.run { line in
            print("WIDGETSPIKE(ext) \(line)")
            lines.append(line)
        }
        return Entry(date: .now, lines: lines)
    }
}

struct SpikeWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "SwiftJSXMemorySpike", provider: Provider()) { entry in
            VStack(alignment: .leading, spacing: 2) {
                Text("SwiftJSX in a widget").font(.caption.bold())
                ForEach(entry.lines, id: \.self) { Text($0).font(.system(size: 8, design: .monospaced)) }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .containerBackground(.background, for: .widget)
        }
        .configurationDisplayName("SwiftJSX memory spike")
        .description("Measures JavaScriptCore + the SwiftJSX runtime inside a widget.")
        .supportedFamilies([.systemLarge])
    }
}

@main
struct SpikeWidgets: WidgetBundle {
    var body: some Widget { SpikeWidget() }
}
