import AppIntents
import SwiftUI
import WidgetKit

/// A Control Center (and Lock Screen, Action button) control that runs one of
/// a gadget's actions, chosen when it's added.
struct GadgetControl: ControlWidget {
    var body: some ControlWidgetConfiguration {
        AppIntentControlConfiguration(kind: "GadgetControl", provider: Provider()) { action in
            // No action chosen yet: a button that does nothing, asking for one.
            ControlWidgetButton(action: RunControlActionIntent(actionID: action?.id ?? "")) {
                Label(action?.title ?? "Choose an Action", systemImage: action?.symbol ?? "square.grid.2x2")
            }
        }
        .promptsForUserConfiguration()
        .displayName("Gadget Action")
        .description("Runs an action of one of your gadgets.")
    }

    struct Provider: AppIntentControlValueProvider {
        func previewValue(configuration: SelectControlAction) -> ControlActionEntity? {
            configuration.action
        }

        func currentValue(configuration: SelectControlAction) async throws -> ControlActionEntity? {
            configuration.action
        }
    }
}
