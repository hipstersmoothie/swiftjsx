import ActivityKit
import SwiftJSX
import SwiftUI
import WidgetKit

/// Draws gadgets' Live Activities from the trees the app rendered (see
/// LiveActivityController); like widgets, no JavaScript runs here.
struct GadgetLiveActivity: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: GadgetActivityAttributes.self) { context in
            let content = try? LiveActivityContent(packed: context.state.packed)
            Group {
                if let content {
                    StaticTreeView(content.lockScreen)
                } else {
                    Label(context.attributes.appName, systemImage: context.attributes.symbol)
                }
            }
            .padding(16)
            .widgetURL(URL(string: "at.gadg:/open/\(context.attributes.appID)"))
        } dynamicIsland: { context in
            let content = try? LiveActivityContent(packed: context.state.packed)
            let icon = Image(systemName: context.attributes.symbol).foregroundStyle(.tint)
            return DynamicIsland {
                DynamicIslandExpandedRegion(.leading) {
                    if let tree = content?.compactLeading { StaticTreeView(tree) } else { icon }
                }
                DynamicIslandExpandedRegion(.trailing) {
                    if let tree = content?.compactTrailing { StaticTreeView(tree) }
                }
                DynamicIslandExpandedRegion(.bottom) {
                    if let tree = content?.lockScreen { StaticTreeView(tree) }
                }
            } compactLeading: {
                if let tree = content?.compactLeading { StaticTreeView(tree) } else { icon }
            } compactTrailing: {
                if let tree = content?.compactTrailing { StaticTreeView(tree) }
            } minimal: {
                if let tree = content?.minimal { StaticTreeView(tree) } else { icon }
            }
            .widgetURL(URL(string: "at.gadg:/open/\(context.attributes.appID)"))
        }
    }
}
