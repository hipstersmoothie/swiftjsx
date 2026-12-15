import AppIntents
import Foundation

/// A gadget widget's button (`<WidgetButton intent={{ action, args }}>`).
/// Compiled into the app and the widget extension: the extension draws it
/// (`Button(intent:)`), and as a `LiveActivityIntent` it runs in the app's
/// process (launched in the background if needed), which runs the action in
/// the gadget's sandbox, draws its widgets again and reloads them. The
/// extension never runs JavaScript.
struct WidgetButtonIntent: LiveActivityIntent {
    static let title: LocalizedStringResource = "Gadget Widget Button"
    static let isDiscoverable = false

    @Parameter(title: "Gadget") var appID: String
    @Parameter(title: "Widget") var widget: String
    @Parameter(title: "Action") var action: String
    /// The action's arguments, as a JSON object.
    @Parameter(title: "Arguments") var argsJSON: String

    init() {}

    init(appID: String, widget: String, action: String, argsJSON: String) {
        self.appID = appID
        self.widget = widget
        self.action = action
        self.argsJSON = argsJSON
    }

    /// Set by the app at launch; nil in the extension.
    @MainActor static var handler: ((_ appID: String, _ widget: String, _ action: String, _ argsJSON: String) async throws -> Void)?

    @MainActor
    func perform() async throws -> some IntentResult {
        try await Self.handler?(appID, widget, action, argsJSON)
        return .result()
    }
}
