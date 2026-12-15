import AppIntents
import CoreSpotlight
import SwiftJSXCompiler
import SwiftJSXHost

// Shortcuts and Siri: open a gadget, or run one of the actions gadgets declare
// (manifest.json → actions), in the background with the gadget's own data.
// The entities come from the library, so new and installed gadgets show up
// in Shortcuts (Library calls GadgetShortcuts.updateAppShortcutParameters()).

struct GadgetEntity: AppEntity, IndexedEntity {
    static let typeDisplayRepresentation: TypeDisplayRepresentation = "Gadget"
    static let defaultQuery = GadgetQuery()

    var id: String
    var name: String
    var symbol: String

    var displayRepresentation: DisplayRepresentation {
        DisplayRepresentation(title: "\(name)", image: .init(systemName: symbol))
    }

    var summary: String?

    init(_ app: MiniApp) {
        id = app.id
        name = app.manifest.name
        symbol = app.manifest.icon.symbol ?? "app"
        summary = app.manifest.description
    }

    /// Spotlight: found by name and description; opening it opens the gadget.
    var attributeSet: CSSearchableItemAttributeSet {
        let attributes = CSSearchableItemAttributeSet(contentType: .item)
        attributes.displayName = name
        attributes.contentDescription = summary
        attributes.keywords = ["gadget", name]
        return attributes
    }
}

/// Spotlight indexes every gadget in the library (after it changes), so
/// searching for one offers it; tapping it runs OpenGadgetIntent.
enum GadgetSpotlight {
    @MainActor static func index(_ apps: [MiniApp]) {
        let entities = apps.map(GadgetEntity.init)
        Task.detached {
            let index = CSSearchableIndex.default()
            try? await index.deleteAppEntities(ofType: GadgetEntity.self)
            try? await index.indexAppEntities(entities)
        }
    }
}

struct GadgetQuery: EntityStringQuery {
    @MainActor func entities(for identifiers: [String]) async throws -> [GadgetEntity] {
        Library.shared.allApps.filter { identifiers.contains($0.id) }.map(GadgetEntity.init)
    }

    @MainActor func entities(matching string: String) async throws -> [GadgetEntity] {
        Library.shared.allApps.filter { $0.manifest.name.localizedCaseInsensitiveContains(string) }.map(GadgetEntity.init)
    }

    @MainActor func suggestedEntities() async throws -> [GadgetEntity] {
        Library.shared.allApps.map(GadgetEntity.init)
    }
}

/// One action of one gadget ("Todos: Add a Todo").
struct GadgetActionEntity: AppEntity {
    static let typeDisplayRepresentation: TypeDisplayRepresentation = "Gadget Action"
    static let defaultQuery = GadgetActionQuery()

    /// "<gadget id>/<action id>".
    var id: String
    var gadget: String
    var title: String
    var symbol: String
    var inputTitle: String?

    var displayRepresentation: DisplayRepresentation {
        DisplayRepresentation(title: "\(title)", subtitle: "\(gadget)", image: .init(systemName: symbol))
    }

    static func all(in apps: [MiniApp]) -> [GadgetActionEntity] {
        apps.flatMap { app in
            app.manifest.actions.map { action in
                GadgetActionEntity(id: "\(app.id)/\(action.id)", gadget: app.manifest.name, title: action.title,
                                   symbol: app.manifest.icon.symbol ?? "app", inputTitle: action.input?.title)
            }
        }
    }
}

struct GadgetActionQuery: EntityStringQuery {
    @MainActor func entities(for identifiers: [String]) async throws -> [GadgetActionEntity] {
        GadgetActionEntity.all(in: Library.shared.allApps).filter { identifiers.contains($0.id) }
    }

    @MainActor func entities(matching string: String) async throws -> [GadgetActionEntity] {
        GadgetActionEntity.all(in: Library.shared.allApps).filter {
            $0.title.localizedCaseInsensitiveContains(string) || $0.gadget.localizedCaseInsensitiveContains(string)
        }
    }

    @MainActor func suggestedEntities() async throws -> [GadgetActionEntity] {
        GadgetActionEntity.all(in: Library.shared.allApps)
    }
}

struct OpenGadgetIntent: OpenIntent {
    static let title: LocalizedStringResource = "Open Gadget"
    static let description = IntentDescription("Opens one of your gadgets.")
    static let openAppWhenRun = true

    @Parameter(title: "Gadget") var target: GadgetEntity

    static var parameterSummary: some ParameterSummary { Summary("Open \(\.$target)") }

    @MainActor
    func perform() async throws -> some IntentResult {
        if let url = URL(string: "at.gadg:/open/\(target.id)") { Library.shared.openLink(url) }
        return .result()
    }
}

struct RunGadgetActionIntent: AppIntent {
    static let title: LocalizedStringResource = "Run Gadget Action"
    static let description = IntentDescription("Runs an action of one of your gadgets, without opening it, and gives back what it says.")

    @Parameter(title: "Action") var action: GadgetActionEntity
    @Parameter(title: "Input", description: "For actions that take one, like the title of a todo.") var input: String?

    static var parameterSummary: some ParameterSummary { Summary("Run \(\.$action) with \(\.$input)") }

    @MainActor
    func perform() async throws -> some IntentResult & ReturnsValue<String> & ProvidesDialog {
        let parts = action.id.split(separator: "/", maxSplits: 1).map(String.init)
        guard parts.count == 2 else { throw GadgetActionFailure("That action isn't there any more.") }
        var value = input
        if value == nil, let title = action.inputTitle {
            value = try await $input.requestValue(IntentDialog("\(title)?"))
        }
        let result = try await Library.shared.runAction(appID: parts[0], action: parts[1], input: value)
        let said = result.isEmpty ? "Done." : result
        return .result(value: result, dialog: IntentDialog(stringLiteral: said))
    }
}

struct GadgetActionFailure: Error, CustomLocalizedStringResourceConvertible {
    let message: String
    init(_ message: String) { self.message = message }
    var localizedStringResource: LocalizedStringResource { "\(message)" }
}

struct GadgetShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(intent: RunGadgetActionIntent(), phrases: [
            "Run \(\.$action) in \(.applicationName)",
            "\(\.$action) with \(.applicationName)",
        ], shortTitle: "Run a Gadget Action", systemImageName: "square.grid.2x2")
        AppShortcut(intent: OpenGadgetIntent(), phrases: [
            "Open \(\.$target) in \(.applicationName)",
        ], shortTitle: "Open a Gadget", systemImageName: "app")
    }
}
