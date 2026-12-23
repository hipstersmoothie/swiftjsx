import Foundation
import SwiftJSXCompiler
import SwiftJSXHost

/// What the agent knows about SwiftJSX: the core reference in its system
/// prompt, topic pages and declarations on demand (the `docs` tool).
public enum Docs {
    /// The compact core reference (a few thousand tokens).
    public static let reference: String = resource("reference.md") ?? ""

    public static let topics: [String: String] = {
        guard let folder = Bundle.module.url(forResource: "docs", withExtension: nil, subdirectory: "agent"),
              let names = try? FileManager.default.contentsOfDirectory(atPath: folder.path) else { return [:] }
        var topics: [String: String] = [:]
        for name in names where name.hasSuffix(".md") {
            topics[String(name.dropLast(3))] = try? String(contentsOf: folder.appendingPathComponent(name), encoding: .utf8)
        }
        return topics
    }()

    public static var topicNames: [String] { topics.keys.sorted() }

    /// A topic page, or the declaration (with its doc comment) of an export.
    public static func lookup(_ query: String) -> String {
        let q = query.trimmingCharacters(in: .whitespaces)
        if let page = topics[q.lowercased()] { return page }
        let declarations = declaration(of: q)
        if !declarations.isEmpty { return declarations.joined(separator: "\n\n") }
        // What it's called elsewhere ("useLocation", "vibration"), close topic names, then
        // exports sharing a word with it.
        let words = Self.words(q)
        for word in words { if let topic = aliases[word], let page = topics[topic] { return page } }
        let near = topics.keys.sorted().filter { topic in words.contains { $0 == topic || $0 + "s" == topic || $0 == topic + "s" } }
        if let topic = near.first { return topics[topic]! }
        let similar = exportNames.filter { name in
            name.lowercased().contains(q.lowercased()) || words.contains { $0.count > 3 && name.lowercased().contains($0) }
        }.prefix(20)
        return "Nothing called \"\(q)\". Topics: \(topicNames.joined(separator: ", "))."
            + (similar.isEmpty ? "" : " Exports with that in the name: \(similar.joined(separator: ", ")).")
    }

    /// Words for what a topic is about that aren't its name or an export's.
    static let aliases: [String: String] = [
        "geolocation": "location", "gps": "location", "coordinates": "location", "sunset": "location",
        "photo": "device", "photos": "device", "camera": "device", "contacts": "device", "health": "device",
        "sound": "audio", "sounds": "audio", "music": "audio", "microphone": "audio", "speech": "audio", "beep": "audio",
        "haptic": "notifications", "haptics": "notifications", "vibration": "notifications", "reminder": "notifications", "reminders": "notifications",
        "timer": "time", "timers": "time", "date": "time", "dates": "time",
        "lockscreen": "activities", "island": "activities", "siri": "actions", "shortcuts": "actions",
        "sharing": "gadgat", "homescreen": "gadgat", "invite": "gadgat", "family": "gadgat",
        "sheet": "presentation", "sheets": "presentation", "alert": "presentation", "form": "design", "theme": "design", "themes": "design", "colors": "layout",
        "database": "data", "sync": "data", "particles": "motion", "confetti": "motion", "fetch": "network", "api": "network",
    ]

    /// The words in a query: "useLocation" and "lock screen" → ["location"], ["lock", "screen", "lockscreen"].
    static func words(_ query: String) -> [String] {
        var words: [String] = []
        for c in query {
            if !c.isLetter && !c.isNumber { words.append("") }
            else if c.isUppercase, words.last?.last?.isUppercase != true { words.append(String(c)) }
            else if words.isEmpty { words.append(String(c)) }
            else { words[words.count - 1].append(c) }
        }
        let lower = words.map { $0.lowercased() }.filter { !$0.isEmpty && $0 != "use" }
        return lower + (lower.count > 1 ? [lower.joined()] : [])
    }

    /// Every name SwiftJSX exports (components, hooks, functions, types).
    public static let exportNames: [String] = {
        var names = Set<String>()
        let pattern = try! Regex(#"export (?:declare )?(?:const|function|type|interface|class|let) ([A-Za-z_$][\w$]*)"#)
        for (_, text) in GuestTypes.swiftJSX {
            for match in text.matches(of: pattern) { names.insert(String(match.output[1].substring ?? "")) }
        }
        return names.sorted()
    }()

    /// The names SwiftJSX exports as values (components, hooks, functions), not types.
    public static let valueExports: Set<String> = {
        var names = Set<String>()
        let pattern = try! Regex(#"export (?:declare )?(?:const|function|class|let) ([A-Za-z_$][\w$]*)"#)
        for (_, text) in GuestTypes.swiftJSX {
            for match in text.matches(of: pattern) { names.insert(String(match.output[1].substring ?? "")) }
        }
        return names
    }()

    /// The declaration of `name` in SwiftJSX's .d.ts files, with the doc comment before it.
    static func declaration(of name: String) -> [String] {
        guard !name.isEmpty, name.allSatisfy({ $0.isLetter || $0.isNumber || $0 == "_" }) else { return [] }
        var out: [String] = []
        let start = try! Regex("^export (?:declare )?(?:const|function|type|interface|class|let) \(name)\\b")
        for path in GuestTypes.swiftJSX.keys.sorted() {
            let lines = GuestTypes.swiftJSX[path]!.split(separator: "\n", omittingEmptySubsequences: false)
            for (i, line) in lines.enumerated() where line.firstMatch(of: start) != nil {
                // The doc comment above it.
                var first = i
                if i > 0, lines[i - 1].trimmingCharacters(in: .whitespaces).hasSuffix("*/") {
                    first = i - 1
                    while first > 0, !lines[first].trimmingCharacters(in: .whitespaces).hasPrefix("/**") { first -= 1 }
                }
                // To the end of the declaration: brackets balanced and a ; or } at the end.
                var depth = 0, last = i
                for j in i..<min(lines.count, i + 80) {
                    var previous: Character = " "
                    for c in lines[j] {
                        // `=>` isn't a closing bracket.
                        if "({[<".contains(c) { depth += 1 } else if ")}]".contains(c) || c == ">" && previous != "=" { depth -= 1 }
                        previous = c
                    }
                    last = j
                    let trimmed = lines[j].trimmingCharacters(in: .whitespaces)
                    if depth <= 0, trimmed.hasSuffix(";") || trimmed.hasSuffix("}") { break }
                }
                out.append(lines[first...last].joined(separator: "\n"))
            }
        }
        return out
    }

    static func resource(_ name: String) -> String? {
        Bundle.module.url(forResource: name, withExtension: nil, subdirectory: "agent")
            .flatMap { try? String(contentsOf: $0, encoding: .utf8) }
    }
}

/// Starting points the agent fills in instead of starting from nothing.
public struct Template: Sendable {
    public let name: String
    public let summary: String
    public let main: String
    /// Path → source.
    public let files: [String: String]
    /// Record types for manifest.json's "data" (useCollection).
    public var data: [String: JSON] = [:]
    /// What else its files export and the manifest declares (template.json's keys, written as in manifest.json).
    public var parts = Parts()

    public struct Parts: Decodable, Sendable {
        public var widgets: [WidgetDeclaration]?
        public var actions: [ActionDeclaration]?
        public var liveActivities: [LiveActivityDeclaration]?
        public var toggles: [ToggleDeclaration]?
        public var fullScreen: Bool?

        public init() {}
    }

    /// Makes `manifest` declare what the template's files have, and nothing of the app before it.
    public func apply(to manifest: inout MiniAppManifest) {
        manifest.main = main
        manifest.data = data.mapValues(Toolbox.jsonValue)
        manifest.widgets = parts.widgets ?? []
        manifest.actions = parts.actions ?? []
        manifest.liveActivities = parts.liveActivities ?? []
        manifest.toggles = parts.toggles ?? []
        manifest.fullScreen = parts.fullScreen ?? false
        manifest.shareTarget = nil
        manifest.background = nil
    }
}

public enum Templates {
    public static let all: [Template] = {
        guard let folder = Bundle.module.url(forResource: "templates", withExtension: nil, subdirectory: "agent"),
              let names = try? FileManager.default.contentsOfDirectory(atPath: folder.path) else { return [] }
        return names.sorted().compactMap { name -> Template? in
            let dir = folder.appendingPathComponent(name)
            guard let json = try? Data(contentsOf: dir.appendingPathComponent("template.json")), let meta = JSON.parse(json) else { return nil }
            var files: [String: String] = [:]
            let enumerator = FileManager.default.enumerator(at: dir, includingPropertiesForKeys: nil)
            while let url = enumerator?.nextObject() as? URL {
                guard ["ts", "tsx"].contains(url.pathExtension) else { continue }
                let path = String(url.standardizedFileURL.path.dropFirst(dir.standardizedFileURL.path.count + 1))
                files[path] = try? String(contentsOf: url, encoding: .utf8)
            }
            return Template(name: name, summary: meta["summary"]?.string ?? "", main: meta["main"]?.string ?? "App.tsx", files: files,
                            data: meta["data"]?.object ?? [:],
                            parts: (try? JSONDecoder().decode(Template.Parts.self, from: json)) ?? Template.Parts())
        }
    }()

    public static func named(_ name: String) -> Template? {
        all.first { $0.name == name.lowercased() }
    }
}
