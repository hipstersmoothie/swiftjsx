import AppIntents
import Foundation
import SwiftJSX

// Control Center: a control runs one of a gadget's Shortcuts actions (one that
// needs no input). Compiled into the app and the widget extension: the
// extension lists the actions from the App Group (written by the app's
// WidgetPublisher) and draws the control; the action runs in the app's
// process (a LiveActivityIntent), which runs it in the gadget's sandbox.

let controlShelf = WidgetShelf(appGroup: "group.at.gadg.app")

struct ControlActionEntity: AppEntity {
    static let typeDisplayRepresentation: TypeDisplayRepresentation = "Gadget Action"
    static let defaultQuery = ControlActionQuery()

    /// "<gadget id>/<action id>".
    var id: String
    var title: String
    var appName: String
    var symbol: String

    var displayRepresentation: DisplayRepresentation {
        DisplayRepresentation(title: "\(title)", subtitle: "\(appName)", image: .init(systemName: symbol))
    }

    init(_ item: WidgetShelf.ActionItem) {
        id = item.id
        title = item.title
        appName = item.appName
        symbol = item.symbol ?? "app"
    }
}

struct ControlActionQuery: EntityQuery {
    func entities(for identifiers: [String]) async throws -> [ControlActionEntity] {
        (controlShelf?.actions() ?? []).filter { identifiers.contains($0.id) }.map(ControlActionEntity.init)
    }

    func suggestedEntities() async throws -> [ControlActionEntity] {
        (controlShelf?.actions() ?? []).map(ControlActionEntity.init)
    }
}

/// What a control does: set when it's added to Control Center.
struct SelectControlAction: ControlConfigurationIntent {
    static let title: LocalizedStringResource = "Gadget Action"
    static let description = IntentDescription("Run an action of one of your gadgets.")

    @Parameter(title: "Action") var action: ControlActionEntity?

    init() {}
}

/// A control's button: runs the action in the app.
struct RunControlActionIntent: LiveActivityIntent {
    static let title: LocalizedStringResource = "Run Gadget Action from Control Center"
    static let isDiscoverable = false

    @Parameter(title: "Action") var actionID: String

    init() {}

    init(actionID: String) {
        self.actionID = actionID
    }

    /// Set by the app at launch; nil in the extension.
    @MainActor static var handler: ((_ appID: String, _ action: String) async throws -> Void)?

    @MainActor
    func perform() async throws -> some IntentResult {
        let parts = actionID.split(separator: "/", maxSplits: 1).map(String.init)
        if parts.count == 2 { try await Self.handler?(parts[0], parts[1]) }
        return .result()
    }
}
