import CryptoKit
import Foundation
import SwiftJSX

// Leaving gadg.at: a gadget as an Xcode project of its own. The project has the gadget's
// source, a few lines of Swift around it, and the engine (this package, from GitHub) as a
// dependency, so it builds with nothing of gadg.at's. What the gadget declares becomes real:
// each widget a WidgetKit widget of the app's, each action an App Intent with its own phrase.
//
//     Water/
//       README.md, AGENTS.md         how to run it, and how to change it
//       App.xcconfig                 its bundle ID and version
//       Water.xcodeproj/
//       App/                         the app: GadgetApp.swift, Actions.swift, its icon
//       Widgets/, Shared/            the widget extension, if it has something to show
//       Support/                     Info.plists and entitlements
//       Gadget/                      the gadget: manifest.json, source/
//       MyData/, Records.json        what the person kept in it, if they asked for it

/// Writes a gadget as an Xcode project that runs it as an app of its own.
public struct StandaloneExport: Sendable {
    /// Where the project gets the engine from.
    public enum Engine: Sendable, Hashable {
        public static let repository = "https://github.com/hipstersmoothie/swiftjsx"
        /// The commit this build of gadg.at was made from: what the gadget was tried on.
        case revision(String)
        case branch(String)
        /// A checkout on this Mac (tests).
        case local(String)

        /// `revision`, or `main` for a build that doesn't know its own (Debug builds).
        public init(revision: String?) {
            if let revision, revision.count == 40, revision.allSatisfy(\.isHexDigit) { self = .revision(revision) } else { self = .branch("main") }
        }

        /// What the engine's files are under on GitHub.
        var tree: String {
            switch self {
            case .revision(let sha): "\(Self.repository)/tree/\(sha)"
            case .branch(let name): "\(Self.repository)/tree/\(name)"
            case .local: "\(Self.repository)/tree/main"
            }
        }
    }

    /// How the app looks before the gadget draws: the host resolves the manifest's colors
    /// and draws the icon, since only it knows its palette.
    public struct Look: Sendable {
        /// 1024×1024, square corners, no alpha (the App Store refuses it).
        public var iconPNG: Data
        /// "#rrggbb": behind the symbol while the app starts.
        public var color: String
        public var symbolColor: String

        public init(iconPNG: Data, color: String, symbolColor: String = "#FFFFFF") {
            self.iconPNG = iconPNG
            self.color = color
            self.symbolColor = symbolColor
        }
    }

    public var app: MiniApp
    public var look: Look
    public var engine: Engine
    /// The gadget's data folder, to bring along what's in it.
    public var data: URL?

    public init(app: MiniApp, look: Look, engine: Engine, data: URL? = nil) {
        self.app = app
        self.look = look
        self.engine = engine
        self.data = data
    }

    // MARK: What it's called

    /// The gadget's name as a file and product name: "Water", "Mia-s-Quiz"; "Gadget" when
    /// there's nothing left of it.
    public var projectName: String {
        let folded = app.manifest.name.folding(options: [.diacriticInsensitive, .widthInsensitive], locale: Locale(identifier: "en_US"))
        let parts = folded.unicodeScalars.split { !($0.isASCII && CharacterSet.alphanumerics.contains($0)) }.map(String.init)
        let name = String(parts.joined(separator: "-").prefix(40)).trimmingCharacters(in: CharacterSet(charactersIn: "-"))
        return name.isEmpty ? "Gadget" : name
    }

    /// The same each time this gadget is exported, so a later export updates the app instead of
    /// adding another; and nobody else's, since Apple gives a bundle ID to one team only.
    public var bundleID: String {
        let hash = SHA256.hash(data: Data(app.id.utf8)).prefix(4).map { String(format: "%02x", $0) }.joined()
        // A part of a bundle ID can't start with a digit everywhere it's used.
        return "my.\(projectName.lowercased()).app-\(hash)"
    }

    /// The manifest's version as Apple takes it: up to three numbers.
    var version: String {
        let numbers = app.manifest.version.split(separator: ".").prefix(3).map { Int($0) }
        return numbers.isEmpty || numbers.contains(nil) ? "1.0.0" : numbers.map { String($0!) }.joined(separator: ".")
    }

    // MARK: What doesn't come along

    public struct Note: Sendable, Hashable {
        public var title: String
        public var text: String
    }

    /// What this gadget does in gadg.at that it can't on its own, for its person to know first.
    public static func leavesBehind(_ app: MiniApp) -> [Note] {
        let manifest = app.manifest
        var notes: [Note] = []
        if manifest.permissions.contains(.multiplayer) {
            notes.append(Note(title: "Playing together", text: "Rooms between phones need gadg.at's multiplayer, which isn't in the exported app."))
        }
        if !manifest.lexicons.isEmpty {
            notes.append(Note(title: "Bluesky and other atproto records", text: "Reading and posting them goes through your sign-in in gadg.at, which the exported app doesn't have."))
        }
        if manifest.shareTarget != nil {
            notes.append(Note(title: "The share sheet", text: "Sending things to it from other apps needs a share extension, which isn't in the project."))
        }
        if app.sources.values.contains(where: { $0.range(of: #"\buseGroup\b"#, options: .regularExpression) != nil }) {
            notes.append(Note(title: "Its group", text: "Who's in the group comes from gadg.at, so the exported app has no group."))
        }
        if !manifest.data.isEmpty {
            notes.append(Note(title: "Syncing", text: "What you keep in it stays on the phone it's on. It doesn't sync with gadg.at or your other devices."))
        }
        return notes
    }

    // MARK: What it has

    /// Actions that need no input: also buttons in Control Center.
    private var controls: [ActionDeclaration] { app.manifest.actions.filter { $0.input == nil } }

    var hasExtension: Bool {
        let m = app.manifest
        return !m.widgets.isEmpty || !m.toggles.isEmpty || !m.liveActivities.isEmpty || !controls.isEmpty
    }

    /// Whether iOS wakes the app in the background: to do the gadget's work, or draw its widgets.
    private var refreshes: Bool { app.manifest.background != nil || !app.manifest.widgets.isEmpty }

    /// Sound that goes on with the phone locked (`background: true`). Only then does the app ask
    /// for it: App Review turns down apps that ask and have no such sound.
    var playsInBackground: Bool {
        app.sources.values.contains { $0.range(of: #"\bbackground\s*:\s*true\b"#, options: .regularExpression) != nil }
    }

    // MARK: Writing it

    /// Writes the project's folder into `parent` (replacing one there) and returns it.
    @discardableResult
    public func write(into parent: URL) throws -> URL {
        let fm = FileManager.default
        let root = parent.appendingPathComponent(projectName, isDirectory: true)
        try? fm.removeItem(at: root)
        try fm.createDirectory(at: root, withIntermediateDirectories: true)
        for (path, contents) in try files() {
            let url = root.appendingPathComponent(path)
            try fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try contents.write(to: url)
        }
        try app.save(to: root.appendingPathComponent("Gadget"))
        if let data { try bringData(from: data, to: root) }
        return root
    }

    /// Writes the project and zips it, for the share sheet. Returns `<parent>/<name>.zip`.
    public func zip(into parent: URL) throws -> URL {
        let fm = FileManager.default
        let root = try write(into: parent)
        defer { try? fm.removeItem(at: root) }
        let target = parent.appendingPathComponent("\(projectName).zip")
        try? fm.removeItem(at: target)
        var coordination: NSError?
        var copied: Result<Void, Error> = .success(())
        // Reading a folder "for uploading" is how Foundation zips one; the zip is gone after.
        NSFileCoordinator().coordinate(readingItemAt: root, options: .forUploading, error: &coordination) { zip in
            copied = Result { try fm.copyItem(at: zip, to: target) }
        }
        if let coordination { throw coordination }
        try copied.get()
        return target
    }

    /// `MyData/`, the gadget's folder as it is on this phone, and `Records.json`, its records
    /// for people (and spreadsheets) to read.
    private func bringData(from folder: URL, to root: URL) throws {
        let fm = FileManager.default
        app.manifest.basePolicy(storageDirectory: folder).flushStorage()
        guard fm.fileExists(atPath: folder.path) else { return }
        let target = root.appendingPathComponent("MyData")
        try? fm.removeItem(at: target)
        try fm.copyItem(at: folder, to: target)
        let store = GadgetDataStore.at(folder)
        let collections = store.collections.filter { !store.items($0).isEmpty }
        guard !collections.isEmpty else {
            try? fm.removeItem(at: target.appendingPathComponent("gadget-data.json"))
            return
        }
        try store.portableJSON().write(to: target.appendingPathComponent("gadget-data.json"))
        let records = Dictionary(uniqueKeysWithValues: collections.map { name in
            (name, store.items(name).map { ["id": $0.id, "updatedAt": $0.updatedAt, "value": $0.value.any] })
        })
        try JSONSerialization.data(withJSONObject: records, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes])
            .write(to: root.appendingPathComponent("Records.json"))
    }

    /// Every file but the gadget's own and its data.
    func files() throws -> [String: Data] {
        var out: [String: Data] = [
            "App/Assets.xcassets/AppIcon.appiconset/icon.png": look.iconPNG,
        ]
        func add(_ path: String, _ text: String) { out[path] = Data(text.utf8) }

        add("README.md", try template("README.md"))
        add("AGENTS.md", try template("AGENTS.md"))
        add(".gitignore", "xcuserdata/\n.DS_Store\n# What you kept in it, not part of the app.\nMyData/\nRecords.json\n")
        add("App.xcconfig", xcconfig)
        add("\(projectName).xcodeproj/project.pbxproj", XcodeProject(export: self, hasData: data != nil).text)
        add("\(projectName).xcodeproj/xcshareddata/xcschemes/\(projectName).xcscheme", XcodeProject.scheme(name: projectName))

        add("App/GadgetApp.swift", appSwift)
        if !app.manifest.actions.isEmpty { add("App/Actions.swift", actionsSwift) }
        add("App/PrivacyInfo.xcprivacy", try template("PrivacyInfo.xcprivacy"))
        let info = #""info" : { "author" : "xcode", "version" : 1 }"#
        add("App/Assets.xcassets/Contents.json", "{ \(info) }\n")
        add("App/Assets.xcassets/AppIcon.appiconset/Contents.json",
            #"{ "images" : [ { "filename" : "icon.png", "idiom" : "universal", "platform" : "ios", "size" : "1024x1024" } ], \#(info) }"# + "\n")
        for (name, hex) in [("LaunchColor", look.color), ("LaunchSymbol", look.symbolColor)] {
            let c = Self.components(hex)
            add("App/Assets.xcassets/\(name).colorset/Contents.json",
                #"{ "colors" : [ { "idiom" : "universal", "color" : { "color-space" : "srgb", "components" : { "alpha" : "1.000", "red" : "\#(c[0])", "green" : "\#(c[1])", "blue" : "\#(c[2])" } } } ], \#(info) }"# + "\n")
        }
        out["Support/App-Info.plist"] = try Self.plist(appInfo)
        if let entitlements = appEntitlements { out["Support/App.entitlements"] = try Self.plist(entitlements) }
        if hasExtension {
            add("Shared/Intents.swift", intentsSwift)
            add("Widgets/Widgets.swift", widgetsSwift)
            add("Widgets/PrivacyInfo.xcprivacy", try template("PrivacyInfo.xcprivacy"))
            out["Support/Widgets-Info.plist"] = try Self.plist([
                "CFBundleDisplayName": app.manifest.name,
                "GadgetAppGroup": Self.appGroup,
                "NSExtension": ["NSExtensionPointIdentifier": "com.apple.widgetkit-extension"],
            ])
            out["Support/Widgets.entitlements"] = try Self.plist([Self.groupsKey: [Self.appGroup]])
        }
        return out
    }

    private func template(_ name: String) throws -> String {
        let url = Bundle.module.resourceURL!.appendingPathComponent("standalone").appendingPathComponent(name)
        var text = try String(contentsOf: url, encoding: .utf8)
        let behind = Self.leavesBehind(app)
        let values = [
            "__NAME__": app.manifest.name,
            "__PROJECT__": projectName,
            "__MAIN__": app.manifest.main,
            "__ENGINE__": engine.tree,
            "__SIGN__": hasExtension ? "Under **Targets**, choose **App**, then **Signing & Capabilities**, and pick your name under **Team**. Do the same for the **Widgets** target."
                : "Under **Targets**, choose **App**, then **Signing & Capabilities**, and pick your name under **Team**.",
            "__BEHIND__": behind.isEmpty ? "Nothing: everything it does in gadg.at, it does here."
                : behind.map { "- **\($0.title).** \($0.text)" }.joined(separator: "\n"),
            "__DATA__": data == nil ? "This export doesn't have what you kept in the gadget. To bring it, export again with **Include My Data** on."
                : "`MyData/` is what you kept in the gadget. The app starts with it the first time you run it from Xcode. It's left out of Release builds (what you'd send to TestFlight or the App Store), so nobody else gets it. If the gadget kept records, `Records.json` has them in a form that's easy to read or import somewhere else.",
        ]
        for (key, value) in values { text = text.replacingOccurrences(of: key, with: value) }
        return text
    }

    // MARK: Settings

    static let groupsKey = "com.apple.security.application-groups"
    static let appGroup = "group.$(APP_ID)"

    private var xcconfig: String {
        """
        // The app's own ID. Everything that's built from it (the widgets' ID, the App Group they
        // share) follows, so change it here and not in Xcode's Signing & Capabilities.
        APP_ID = \(bundleID)

        // What people see (1.0.0), and the build number: a new one for each upload to Apple.
        MARKETING_VERSION = \(version)
        CURRENT_PROJECT_VERSION = 1

        """
    }

    private var appInfo: [String: Any] {
        let name = app.manifest.name
        var info: [String: Any] = [
            "CFBundleDisplayName": name,
            "UILaunchScreen": ["UIColorName": "LaunchColor"],
            // HTTPS only, which is exempt.
            "ITSAppUsesNonExemptEncryption": false,
        ]
        if hasExtension { info["GadgetAppGroup"] = Self.appGroup }
        if !app.manifest.liveActivities.isEmpty { info["NSSupportsLiveActivities"] = true }
        var modes: [String] = []
        if refreshes {
            modes.append("fetch")
            info["BGTaskSchedulerPermittedIdentifiers"] = ["$(PRODUCT_BUNDLE_IDENTIFIER).refresh"]
        }
        if playsInBackground { modes.append("audio") }
        if !modes.isEmpty { info["UIBackgroundModes"] = modes }
        // The engine can do all of these, so Apple wants a reason for each, asked for or not.
        for purpose in Self.purposes {
            info[purpose.key] = purpose.capability.map(app.manifest.permissions.contains) ?? true
                ? "\(name) \(purpose.does)." : "\(name) doesn't use this."
        }
        return info
    }

    private struct Purpose {
        var key: String
        /// Nil: free for any gadget.
        var capability: GuestCapability?
        var does: String
    }

    private static let purposes = [
        Purpose(key: "NSLocationWhenInUseUsageDescription", capability: .location, does: "uses your location while you have it open"),
        Purpose(key: "NSCameraUsageDescription", capability: .camera, does: "uses the camera to take photos and show them live"),
        Purpose(key: "NSPhotoLibraryAddUsageDescription", capability: .photos, does: "saves pictures to your photo library"),
        Purpose(key: "NSContactsUsageDescription", capability: .contacts, does: "shows your contacts while you use it"),
        Purpose(key: "NSCalendarsFullAccessUsageDescription", capability: .calendar, does: "shows events from your calendar"),
        Purpose(key: "NSHealthShareUsageDescription", capability: .health, does: "shows your Health data while you use it"),
        Purpose(key: "NSHealthUpdateUsageDescription", capability: .health, does: "saves what you log to Health"),
        Purpose(key: "NSMicrophoneUsageDescription", capability: .microphone, does: "listens through the microphone while you use it"),
        Purpose(key: "NSSpeechRecognitionUsageDescription", capability: .speech, does: "turns what you say into text"),
        Purpose(key: "NSMotionUsageDescription", capability: nil, does: "moves with your phone's motion"),
    ]

    private var appEntitlements: [String: Any]? {
        var out: [String: Any] = [:]
        if hasExtension { out[Self.groupsKey] = [Self.appGroup] }
        if app.manifest.permissions.contains(.health) {
            out["com.apple.developer.healthkit"] = true
            out["com.apple.developer.healthkit.access"] = [String]()
        }
        return out.isEmpty ? nil : out
    }
    var hasAppEntitlements: Bool { appEntitlements != nil }

    private static func plist(_ value: [String: Any]) throws -> Data {
        try PropertyListSerialization.data(fromPropertyList: value, format: .xml, options: 0)
    }

    /// "#rrggbb" as an asset catalog's three components (blue for anything else).
    static func components(_ hex: String) -> [String] {
        let value = hex.count == 7 && hex.hasPrefix("#") ? UInt32(hex.dropFirst(), radix: 16) ?? 0x4C8DFF : 0x4C8DFF
        return [16, 8, 0].map { String(format: "0x%02X", (value >> $0) & 0xFF) }
    }

    // MARK: Swift

    /// A string as a Swift literal: names and titles are people's, and may have quotes in them.
    static func literal(_ text: String) -> String { String(reflecting: text) }

    private var appSwift: String {
        var connections = ""
        if hasExtension {
            connections = """

                init() {
                    // Taps in the widgets and Control Center run here, in the app.
                    WidgetButtonIntent.handler = { widget, action, args in
                        try await StandaloneGadget.shared.perform(widget: widget, action: action, argsJSON: args)
                    }
                    SetToggleIntent.handler = { toggle, on in
                        try await StandaloneGadget.shared.set(toggle: toggle, on: on)
                    }
                    RunActionIntent.handler = { action in
                        _ = try await StandaloneGadget.shared.run(action: action)
                    }
                }

            """
        }
        return """
        import SwiftJSXStandalone
        import SwiftUI

        /// Runs what's in Gadget/, edge to edge. Change the app there: Gadget/source/\(app.manifest.main).
        @main
        struct GadgetApp: App {\(connections)
            var body: some Scene {
                StandaloneScene()
            }
        }

        """
    }

    private var actionsSwift: String {
        let actions = app.manifest.actions
        let intents = actions.map { action -> String in
            let number = action.input?.type == "number"
            let parameter = action.input.map { "\n    @Parameter(title: \(Self.literal($0.title))) var input: \(number ? "Double" : "String")\n" } ?? ""
            let description = action.description.map { "\n    static let description = IntentDescription(\(Self.literal($0)))" } ?? ""
            return """
            struct Action_\(action.id): AppIntent {
                static let title: LocalizedStringResource = \(Self.literal(action.title))\(description)
            \(parameter)
                @MainActor
                func perform() async throws -> some IntentResult & ReturnsValue<String> & ProvidesDialog {
                    let said = try await StandaloneGadget.shared.run(action: \(Self.literal(action.id))\(action.input == nil ? "" : ", input: input"))
                    return .result(value: said, dialog: IntentDialog(stringLiteral: said.isEmpty ? "Done." : said))
                }
            }
            """
        }
        let symbol = Self.literal(app.manifest.icon.symbol ?? "app")
        // iOS takes ten App Shortcuts from an app; the rest are still in Shortcuts.
        let shortcuts = actions.prefix(10).map { action in
            // The phrase is the title and the app's name: "Add a Glass in Water".
            let phrase = "\(Self.literal(action.title).dropLast()) in \\(.applicationName)\""
            return """
                    AppShortcut(intent: Action_\(action.id)(), phrases: [\(phrase)],
                                shortTitle: \(Self.literal(action.title)), systemImageName: \(symbol))
            """
        }
        return """
        import AppIntents
        import SwiftJSXStandalone

        // The gadget's actions, for Siri and Shortcuts. Each runs the action of the same name in
        // Gadget/source/\(app.manifest.main) (`export const actions`) without opening the app.

        \(intents.joined(separator: "\n\n"))

        struct GadgetShortcuts: AppShortcutsProvider {
            static var appShortcuts: [AppShortcut] {
        \(shortcuts.joined(separator: "\n"))
            }
        }

        """
    }

    /// In both targets: the extension draws the buttons, and as `LiveActivityIntent`s they run in the app.
    private var intentsSwift: String {
        """
        import AppIntents

        // Buttons in the widgets and Control Center. This file is in both targets: the widgets
        // draw the buttons, and iOS runs them in the app, which sets the handlers (GadgetApp.swift).

        struct WidgetButtonIntent: LiveActivityIntent {
            static let title: LocalizedStringResource = "Widget Button"
            static let isDiscoverable = false
            @MainActor static var handler: ((_ widget: String, _ action: String, _ argsJSON: String) async throws -> Void)?

            @Parameter(title: "Widget") var widget: String
            @Parameter(title: "Action") var action: String
            @Parameter(title: "Arguments") var argsJSON: String

            init() {}
            init(widget: String, action: String, argsJSON: String) {
                self.widget = widget
                self.action = action
                self.argsJSON = argsJSON
            }

            @MainActor
            func perform() async throws -> some IntentResult {
                try await Self.handler?(widget, action, argsJSON)
                return .result()
            }
        }

        struct SetToggleIntent: SetValueIntent, LiveActivityIntent {
            static let title: LocalizedStringResource = "Set Toggle"
            static let isDiscoverable = false
            @MainActor static var handler: ((_ toggle: String, _ on: Bool) async throws -> Void)?

            @Parameter(title: "Toggle") var toggle: String
            @Parameter(title: "On") var value: Bool

            init() {}
            init(toggle: String) { self.toggle = toggle }

            @MainActor
            func perform() async throws -> some IntentResult {
                try await Self.handler?(toggle, value)
                return .result()
            }
        }

        struct RunActionIntent: LiveActivityIntent {
            static let title: LocalizedStringResource = "Run Action"
            static let isDiscoverable = false
            @MainActor static var handler: ((_ action: String) async throws -> Void)?

            @Parameter(title: "Action") var action: String

            init() {}
            init(action: String) { self.action = action }

            @MainActor
            func perform() async throws -> some IntentResult {
                try await Self.handler?(action)
                return .result()
            }
        }

        """
    }

    private var widgetsSwift: String {
        let manifest = app.manifest
        let symbol = manifest.icon.symbol ?? "app"
        var types: [String] = [], names: [String] = []
        for widget in manifest.widgets {
            names.append("Widget_\(widget.id)")
            let families = widget.families.map { ".system\($0.capitalized)" }.joined(separator: ", ")
            types.append("""
            struct Widget_\(widget.id): Widget {
                var body: some WidgetConfiguration {
                    StaticConfiguration(kind: StandaloneShelf.kind("widget.\(widget.id)"), provider: StandaloneProvider(widget: "\(widget.id)")) { entry in
                        StandaloneWidgetView(entry: entry) { action, args, label in
                            AnyView(Button(intent: WidgetButtonIntent(widget: "\(widget.id)", action: action, argsJSON: args)) { label })
                        }
                    }
                    .configurationDisplayName(\(Self.literal(widget.title)))
                    .description(\(Self.literal(widget.description ?? manifest.description ?? manifest.name)))
                    .supportedFamilies([\(families)])
                    .contentMarginsDisabled()
                }
            }
            """)
        }
        for toggle in manifest.toggles {
            names.append("Toggle_\(toggle.id)")
            types.append("""
            struct Toggle_\(toggle.id): ControlWidget {
                struct Provider: ControlValueProvider {
                    let previewValue = false
                    func currentValue() async throws -> Bool { StandaloneShelf.isOn("\(toggle.id)") }
                }

                var body: some ControlWidgetConfiguration {
                    StaticControlConfiguration(kind: StandaloneShelf.kind("toggle.\(toggle.id)"), provider: Provider()) { isOn in
                        ControlWidgetToggle(\(Self.literal(toggle.title)), isOn: isOn, action: SetToggleIntent(toggle: "\(toggle.id)")) { isOn in
                            Label(isOn ? "On" : "Off", systemImage: \(Self.literal(toggle.symbol ?? symbol)))
                        }
                    }
                    .displayName(\(Self.literal(toggle.title)))
                }
            }
            """)
        }
        for action in controls {
            names.append("Control_\(action.id)")
            types.append("""
            struct Control_\(action.id): ControlWidget {
                var body: some ControlWidgetConfiguration {
                    StaticControlConfiguration(kind: StandaloneShelf.kind("action.\(action.id)")) {
                        ControlWidgetButton(action: RunActionIntent(action: "\(action.id)")) {
                            Label(\(Self.literal(action.title)), systemImage: \(Self.literal(symbol)))
                        }
                    }
                    .displayName(\(Self.literal(action.title)))
                }
            }
            """)
        }
        if !manifest.liveActivities.isEmpty { names.append("StandaloneLiveActivity") }

        // A bundle's body takes ten at most, so more than that go in bundles of their own.
        let chunks = stride(from: 0, to: names.count, by: 8).map { Array(names[$0..<min($0 + 8, names.count)]) }
        func body(_ lines: [String]) -> String { lines.map { "        \($0)" }.joined(separator: "\n") }
        var bundles = ""
        if chunks.count > 1 {
            for (i, chunk) in chunks.enumerated() {
                bundles += "struct Bundle\(i + 1): WidgetBundle {\n    var body: some Widget {\n\(body(chunk.map { "\($0)()" }))\n    }\n}\n\n"
            }
        }
        let main = chunks.count > 1 ? chunks.indices.map { "Bundle\($0 + 1)().body" } : names.map { "\($0)()" }
        return """
        import AppIntents
        import SwiftJSXStandaloneWidgets
        import SwiftUI
        import WidgetKit

        // The gadget's widgets, Control Center buttons and Live Activities, from Gadget/manifest.json.
        // How they look is in Gadget/source: the app draws them ahead of time, and this shows them.

        \(types.joined(separator: "\n\n"))

        \(bundles)@main
        struct GadgetWidgets: WidgetBundle {
            var body: some Widget {
        \(body(main))
            }
        }

        """
    }
}
