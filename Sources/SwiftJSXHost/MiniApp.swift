import Foundation
import SwiftJSX

/// `manifest.json`: what a mini-app is and what it may do. The host turns it
/// into the `GuestPolicy` its runtime enforces.
///
/// ```json
/// { "id": "dev.swiftjsx.recipes", "name": "Recipes", "version": "1.0.0",
///   "description": "…", "sdkVersion": 1,
///   "icon": { "symbol": "fork.knife", "color": "green" },
///   "main": "App.tsx", "permissions": ["notifications"],
///   "network": ["www.themealdb.com"] }
/// ```
public struct MiniAppManifest: Codable, Sendable, Hashable {
    /// The SDK version this host runs (`sdkVersion`).
    public static let currentSDKVersion = 1

    public struct Icon: Codable, Sendable, Hashable {
        /// An SF Symbol name…
        public var symbol: String?
        /// …on this color (a SwiftJSX color: "orange", "#ff9500").
        public var color: String?
        /// Or an image in the package (instead of the symbol).
        public var image: String?

        public init(symbol: String? = nil, color: String? = nil, image: String? = nil) {
            self.symbol = symbol
            self.color = color
            self.image = image
        }
    }

    /// Reverse-DNS, unique per app ("dev.swiftjsx.recipes"); names its storage.
    public var id: String
    public var name: String
    public var version: String
    public var description: String?
    /// The SwiftJSX SDK the app was written against.
    public var sdkVersion: Int
    public var icon: Icon
    /// The file in `source/` whose default export is the app's root component.
    public var main: String
    /// Capabilities it asks for: "notifications", "location", "clipboard".
    public var permissions: [GuestCapability]
    /// Hosts it may reach (fetch, WebSocket, images, video): "api.example.com", "*.cdn.example".
    public var network: [String]
    /// What it may open with `openURL`: "web" (default), "any" or "none".
    public var openURL: String?
    /// The app this one was remixed from (an at:// URI, later).
    public var forkedFrom: String?
    /// Home Screen widgets it offers (each one also exported from `main`: `export const widgets`).
    public var widgets: [WidgetDeclaration]
    /// Actions it offers to Shortcuts and Siri (each one also exported from `main`: `export const actions`).
    public var actions: [ActionDeclaration]
    /// Live Activities it can start (each one also exported from `main`: `export const liveActivities`).
    public var liveActivities: [LiveActivityDeclaration]
    /// On/off states it offers to Control Center (each one also exported from `main`: `export const toggles`).
    public var toggles: [ToggleDeclaration]
    /// What it takes from the share sheet, if anything (its `shareTarget` export handles it).
    public var shareTarget: ShareDeclaration?
    /// How often its `background` export runs while gadg.at isn't open, if at all.
    public var background: BackgroundDeclaration?
    /// Its own record types (`useCollection("todo")`): name → a lexicon object def
    /// (`{ "type": "object", "required": [...], "properties": {...} }`).
    public var data: [String: JSONValue]
    /// Existing lexicons it uses, NSID → "read" (public records, anyone's),
    /// "write" (private records in its data space) or "publish" (public records
    /// in the user's repo, like posting to Bluesky; the user grants it).
    public var lexicons: [String: LexiconAccess]
    /// Opens full screen, with no bar of gadg.at's above it and no status bar: games,
    /// players, cameras. The person can still leave full screen (and come back) from the
    /// host's control; a gadget that goes full screen only sometimes uses `useFullScreen()`.
    public var fullScreen: Bool

    public init(id: String, name: String, version: String = "1.0.0", description: String? = nil,
                sdkVersion: Int = MiniAppManifest.currentSDKVersion, icon: Icon = Icon(symbol: "app", color: "blue"),
                main: String = "App.tsx", permissions: [GuestCapability] = [], network: [String] = [],
                openURL: String? = nil, forkedFrom: String? = nil, widgets: [WidgetDeclaration] = [],
                actions: [ActionDeclaration] = [], liveActivities: [LiveActivityDeclaration] = [], shareTarget: ShareDeclaration? = nil, toggles: [ToggleDeclaration] = [], background: BackgroundDeclaration? = nil,
                data: [String: JSONValue] = [:], lexicons: [String: LexiconAccess] = [:], fullScreen: Bool = false) {
        self.id = id
        self.name = name
        self.version = version
        self.description = description
        self.sdkVersion = sdkVersion
        self.icon = icon
        self.main = main
        self.permissions = permissions
        self.network = network
        self.openURL = openURL
        self.forkedFrom = forkedFrom
        self.widgets = widgets
        self.actions = actions
        self.liveActivities = liveActivities
        self.shareTarget = shareTarget
        self.toggles = toggles
        self.background = background
        self.data = data
        self.lexicons = lexicons
        self.fullScreen = fullScreen
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        name = try c.decode(String.self, forKey: .name)
        version = try c.decodeIfPresent(String.self, forKey: .version) ?? "1.0.0"
        description = try c.decodeIfPresent(String.self, forKey: .description)
        sdkVersion = try c.decodeIfPresent(Int.self, forKey: .sdkVersion) ?? Self.currentSDKVersion
        icon = try c.decodeIfPresent(Icon.self, forKey: .icon) ?? Icon(symbol: "app", color: "blue")
        main = try c.decodeIfPresent(String.self, forKey: .main) ?? "App.tsx"
        // Unknown permissions are reported by problems(), not a decoding error.
        let names = try c.decodeIfPresent([String].self, forKey: .permissions) ?? []
        permissions = names.compactMap(GuestCapability.init(rawValue:))
        unknownPermissions = names.filter { GuestCapability(rawValue: $0) == nil }
        network = try c.decodeIfPresent([String].self, forKey: .network) ?? []
        openURL = try c.decodeIfPresent(String.self, forKey: .openURL)
        forkedFrom = try c.decodeIfPresent(String.self, forKey: .forkedFrom)
        widgets = try c.decodeIfPresent([WidgetDeclaration].self, forKey: .widgets) ?? []
        actions = try c.decodeIfPresent([ActionDeclaration].self, forKey: .actions) ?? []
        liveActivities = try c.decodeIfPresent([LiveActivityDeclaration].self, forKey: .liveActivities) ?? []
        shareTarget = try c.decodeIfPresent(ShareDeclaration.self, forKey: .shareTarget)
        toggles = try c.decodeIfPresent([ToggleDeclaration].self, forKey: .toggles) ?? []
        background = try c.decodeIfPresent(BackgroundDeclaration.self, forKey: .background)
        data = try c.decodeIfPresent([String: JSONValue].self, forKey: .data) ?? [:]
        let access = try c.decodeIfPresent([String: String].self, forKey: .lexicons) ?? [:]
        lexicons = access.compactMapValues(LexiconAccess.init(rawValue:))
        unknownLexiconAccess = access.filter { LexiconAccess(rawValue: $0.value) == nil }
        fullScreen = try c.decodeIfPresent(Bool.self, forKey: .fullScreen) ?? false
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(id, forKey: .id)
        try c.encode(name, forKey: .name)
        try c.encode(version, forKey: .version)
        try c.encodeIfPresent(description, forKey: .description)
        try c.encode(sdkVersion, forKey: .sdkVersion)
        try c.encode(icon, forKey: .icon)
        try c.encode(main, forKey: .main)
        try c.encode(permissions, forKey: .permissions)
        try c.encode(network, forKey: .network)
        try c.encodeIfPresent(openURL, forKey: .openURL)
        try c.encodeIfPresent(forkedFrom, forKey: .forkedFrom)
        if !widgets.isEmpty { try c.encode(widgets, forKey: .widgets) }
        if !actions.isEmpty { try c.encode(actions, forKey: .actions) }
        if !liveActivities.isEmpty { try c.encode(liveActivities, forKey: .liveActivities) }
        try c.encodeIfPresent(shareTarget, forKey: .shareTarget)
        if !toggles.isEmpty { try c.encode(toggles, forKey: .toggles) }
        try c.encodeIfPresent(background, forKey: .background)
        if !data.isEmpty { try c.encode(data, forKey: .data) }
        if !lexicons.isEmpty { try c.encode(lexicons.mapValues(\.rawValue), forKey: .lexicons) }
        if fullScreen { try c.encode(true, forKey: .fullScreen) }
    }

    private enum CodingKeys: String, CodingKey {
        case id, name, version, description, sdkVersion, icon, main, permissions, network, openURL, forkedFrom, widgets, actions, liveActivities, shareTarget, toggles, background, data, lexicons, fullScreen
    }

    private var unknownPermissions: [String] = []
    private var unknownLexiconAccess: [String: String] = [:]

    /// What's wrong with it, in words for the agent ("permissions: \"camera\" isn't one of …").
    public func problems() -> [String] {
        var out: [String] = []
        if !GuestPolicy.isValidAppID(id) { out.append("id: \"\(id)\" must be letters, digits, \".\", \"-\" or \"_\" (like \"com.example.todos\")") }
        if name.trimmingCharacters(in: .whitespaces).isEmpty { out.append("name: can't be empty") }
        if sdkVersion > Self.currentSDKVersion { out.append("sdkVersion: \(sdkVersion) is newer than this host's (\(Self.currentSDKVersion)); update the app") }
        if !main.hasSuffix(".tsx") && !main.hasSuffix(".ts") { out.append("main: \"\(main)\" must be a .tsx or .ts file") }
        for name in unknownPermissions {
            out.append("permissions: \"\(name)\" isn't one of \(GuestCapability.allCases.map { "\"\($0.rawValue)\"" }.joined(separator: ", "))")
        }
        for host in network where !Self.isHostPattern(host) {
            out.append("network: \"\(host)\" must be a host name like \"api.example.com\" or \"*.example.com\" (no scheme or path)")
        }
        if let openURL, !["web", "any", "none"].contains(openURL) { out.append("openURL: \"\(openURL)\" must be \"web\", \"any\" or \"none\"") }
        if icon.symbol == nil && icon.image == nil { out.append("icon: needs a \"symbol\" or an \"image\"") }
        out += WidgetDeclaration.problems(widgets)
        out += ActionDeclaration.problems(actions)
        out += LiveActivityDeclaration.problems(liveActivities)
        out += ShareDeclaration.problems(shareTarget)
        out += ToggleDeclaration.problems(toggles)
        out += BackgroundDeclaration.problems(background)
        for (name, value) in unknownLexiconAccess.sorted(by: { $0.key < $1.key }) {
            out.append("lexicons.\(name): \"\(value)\" must be \"read\", \"write\" or \"publish\"")
        }
        for (nsid, access) in lexicons.sorted(by: { $0.key < $1.key }) where access == .publish && !LexiconAccess.publishable.contains(nsid) {
            out.append("lexicons.\(nsid): only \(LexiconAccess.publishable.joined(separator: ", ")) can be published; use \"read\" or \"write\"")
        }
        for nsid in lexicons.keys.sorted() where !Lexicon.isNSID(nsid) {
            out.append("lexicons: \"\(nsid)\" isn't an NSID (like \"app.bsky.feed.post\")")
        }
        out += DataSchema.problems(data)
        return out
    }

    /// The policy its runtime enforces, with its storage in `storageDirectory`.
    /// Its data store (`useCollection`) is the one for `storageDirectory`, set to
    /// this manifest's record types.
    public func policy(storageDirectory: URL) -> GuestPolicy {
        let store = GadgetDataStore.at(storageDirectory)
        store.configure(self)
        var policy = basePolicy(storageDirectory: storageDirectory)
        policy.bridge = GuestBridgeRef(store)
        return policy
    }

    /// The policy without its data store (to compare two manifests without touching it).
    public func basePolicy(storageDirectory: URL) -> GuestPolicy {
        GuestPolicy(
            appID: id,
            storageDirectory: storageDirectory,
            capabilities: Set(permissions),
            network: .hosts(network),
            openURL: openURL == "any" ? .any : openURL == "none" ? .none : .web
        )
    }

    /// The generated `gadget-data.d.ts` for the checker (nil: the app declares no data or lexicons).
    public static let dataTypesFile = "gadget-data.d.ts"


    static func isHostPattern(_ host: String) -> Bool {
        let name = host.hasPrefix("*.") ? String(host.dropFirst(2)) : host
        return !name.isEmpty && name.unicodeScalars.allSatisfy { CharacterSet.alphanumerics.contains($0) && $0.isASCII || "-.".unicodeScalars.contains($0) }
            && !name.hasPrefix(".") && !name.hasSuffix(".")
    }
}

/// How a gadget uses an existing lexicon (manifest.json's `lexicons`).
public enum LexiconAccess: String, Codable, Sendable, Hashable, CaseIterable {
    /// Read public records of it (anyone's, like "my latest Bluesky posts"), and its records in the gadget's space.
    case read
    /// Read, and write private records of it into the gadget's data space.
    case write
    /// Read, and write public records into the user's repo (posting to Bluesky). The user grants it.
    case publish

    /// The lexicons a gadget may publish: gadg.at's sign-in can ask for these scopes
    /// (its client metadata lists them; a PDS grants nothing else).
    public static let publishable = ["app.bsky.feed.like", "app.bsky.feed.post", "app.bsky.graph.follow"]
}

/// A mini-app package: `manifest.json` plus its TypeScript in `source/`.
public struct MiniApp: Sendable, Identifiable, Hashable, Codable {
    public var manifest: MiniAppManifest
    /// Paths relative to `source/` ("App.tsx", "screens/Home.tsx") → source.
    public var sources: [String: String]

    public var id: String { manifest.id }

    public init(manifest: MiniAppManifest, sources: [String: String]) {
        self.manifest = manifest
        self.sources = sources
    }

    /// The file the host adds to render the app (not part of the package).
    public static let entryFile = "__main.tsx"

    /// `sources` plus the entry that renders `main`'s default export: what
    /// `GuestCompiler.build(files:entry: MiniApp.entryFile)` takes.
    public var buildFiles: [String: String] {
        var files = sources
        let main = "./" + manifest.main.replacingOccurrences(of: #"\.tsx?$"#, with: "", options: .regularExpression)
        files[Self.entryFile] = """
        import { render } from "swiftjsx";
        import * as main from \(String(reflecting: main));
        const App = (main as any).default ?? (main as any).App;
        if (typeof App !== "function") {
          throw new Error(\(String(reflecting: "\(manifest.main) must export the app's root component: export default function App() { … }")));
        }
        render(<App />);
        """
        return files
    }

    /// Reads a package folder (`manifest.json`, `source/**/*.ts(x)`).
    public static func load(from folder: URL) throws -> MiniApp {
        let data = try Data(contentsOf: folder.appendingPathComponent("manifest.json"))
        let manifest = try JSONDecoder().decode(MiniAppManifest.self, from: data)
        let source = folder.appendingPathComponent("source").standardizedFileURL
        var sources: [String: String] = [:]
        let files = FileManager.default.enumerator(at: source, includingPropertiesForKeys: [.isRegularFileKey])
        while let url = files?.nextObject() as? URL {
            guard ["ts", "tsx"].contains(url.pathExtension) else { continue }
            let path = String(url.standardizedFileURL.path.dropFirst(source.path.count + 1))
            sources[path] = try String(contentsOf: url, encoding: .utf8)
        }
        return MiniApp(manifest: manifest, sources: sources)
    }

    /// Writes the package to `folder` (replacing what's there).
    public func save(to folder: URL) throws {
        let fm = FileManager.default
        let source = folder.appendingPathComponent("source")
        try? fm.removeItem(at: source)
        try fm.createDirectory(at: source, withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        try encoder.encode(manifest).write(to: folder.appendingPathComponent("manifest.json"), options: .atomic)
        for (path, text) in sources {
            let url = source.appendingPathComponent(path)
            try fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try text.write(to: url, atomically: true, encoding: .utf8)
        }
    }
}
