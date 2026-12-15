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

/// A Control Center toggle for one of a gadget's on/off states, chosen when
/// it's added. Its state is what the app last read (WidgetPublisher).
struct GadgetToggleControl: ControlWidget {
    var body: some ControlWidgetConfiguration {
        AppIntentControlConfiguration(kind: "GadgetToggle", provider: Provider()) { value in
            ControlWidgetToggle(value.title, isOn: value.isOn, action: SetGadgetToggleIntent(toggleID: value.id)) { isOn in
                Label(isOn ? "On" : "Off", systemImage: value.symbol)
            }
        }
        .promptsForUserConfiguration()
        .displayName("Gadget Toggle")
        .description("Turns something in one of your gadgets on or off.")
    }

    struct Value {
        var id: String
        var title: String
        var symbol: String
        var isOn: Bool
    }

    struct Provider: AppIntentControlValueProvider {
        func previewValue(configuration: SelectGadgetToggle) -> Value {
            Value(id: configuration.toggle?.id ?? "", title: configuration.toggle?.title ?? "Choose a Toggle",
                  symbol: configuration.toggle?.symbol ?? "switch.2", isOn: false)
        }

        func currentValue(configuration: SelectGadgetToggle) async throws -> Value {
            let item = controlShelf?.toggles().first { $0.id == configuration.toggle?.id }
            return Value(id: item?.id ?? "", title: item?.title ?? configuration.toggle?.title ?? "Choose a Toggle",
                         symbol: item?.symbol ?? "switch.2", isOn: item?.isOn ?? false)
        }
    }
}
