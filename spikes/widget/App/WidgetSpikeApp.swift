import SwiftUI
import WidgetKit

/// Runs the widget memory measurement in the app (prints WIDGETSPIKE lines
/// for `devicectl … --console`) and asks the widget to refresh.
@main
struct WidgetSpikeApp: App {
    @State private var lines: [String] = []

    var body: some Scene {
        WindowGroup {
            ScrollView {
                Text(lines.joined(separator: "\n"))
                    .font(.system(size: 11, design: .monospaced))
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding()
            }
            .task {
                await WidgetMeasure.run { line in
                    print("WIDGETSPIKE \(line)")
                    lines.append(line)
                }
                print("WIDGETSPIKE done")
                WidgetCenter.shared.reloadAllTimelines()
            }
        }
    }
}
