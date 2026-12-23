import Foundation
import SwiftJSX
import SwiftJSXCompiler
import SwiftJSXHost
import SwiftUI

/// The agent's tools, all local, over the app open in an `EditSession`.
///
/// Edits made in one reply (write_file, delete_file, set_manifest,
/// use_template) are applied together, then the app is rebuilt, hot-updated
/// and type-checked once; the result goes back with the last of them. So a
/// reply that writes three files that import each other is checked as a
/// whole, not file by file.
@MainActor
public final class Toolbox {
    public let session: EditSession
    public var model: ModelPreset
    /// Asks the person a question (with optional choices) and returns their answer.
    public var askUser: (@MainActor (String, [String]) async -> String)?
    /// The first problem after the last build (for the repeated-error guardrail).
    public private(set) var lastProblem: String?
    /// Files are kept small, so weak models can write them whole.
    public static let softLineLimit = 250
    /// Screenshots per request: cheap models otherwise loop on them, polishing.
    nonisolated public static let screenshotLimit = 3
    public private(set) var screenshotsThisRequest = 0
    /// Docs lookups before the first edit of a request: cheap models
    /// otherwise read the whole SDK before writing a line.
    nonisolated public static let docsBeforeEditing = 8
    public private(set) var docsThisRequest = 0
    private var editedThisRequest = false
    /// Whether set_manifest has said that an app with data gets a widget (once is enough).
    private var suggestedWidget = false

    /// Called when the person sends a message.
    public func beginRequest() {
        screenshotsThisRequest = 0
        docsThisRequest = 0
        editedThisRequest = false
    }

    public init(session: EditSession, model: ModelPreset) {
        self.session = session
        self.model = model
    }

    public static let editTools: Set<String> = ["write_file", "delete_file", "set_manifest", "use_template"]

    public var specs: [ToolSpec] {
        var tools: [ToolSpec] = [
            ToolSpec(name: "list_files", description: "The app's manifest and its files with their line counts.",
                     parameters: ["type": "object", "properties": [:], "required": []]),
            ToolSpec(name: "read_file", description: "A file of the app, in full.",
                     parameters: ["type": "object", "properties": ["path": ["type": "string", "description": "Like \"App.tsx\" or \"screens/Home.tsx\""]], "required": ["path"]]),
            ToolSpec(name: "write_file",
                     description: "Creates or replaces a file with its whole new content (.tsx or .ts). Keep files under \(Self.softLineLimit) lines: split bigger ones. After your edits the app rebuilds and you get the build, type and runtime errors.",
                     parameters: ["type": "object", "properties": [
                        "path": ["type": "string", "description": "Relative to the app, like \"App.tsx\" or \"components/Row.tsx\""],
                        "content": ["type": "string", "description": "The whole file"],
                     ], "required": ["path", "content"]]),
            ToolSpec(name: "delete_file", description: "Deletes a file.",
                     parameters: ["type": "object", "properties": ["path": ["type": "string"]], "required": ["path"]]),
            ToolSpec(name: "set_manifest",
                     description: "Changes the app's name, description, icon, permissions, network hosts, data types, lexicons, Home Screen widgets, Shortcuts actions, Live Activities, share target, Control Center toggles, background work or whether it opens full screen. Only the fields you pass change.",
                     parameters: ["type": "object", "properties": [
                        "name": ["type": "string", "description": "Short, like a home screen name"],
                        "description": ["type": "string"],
                        "icon_symbol": ["type": "string", "description": "An SF Symbol name, like \"checklist\" or \"cup.and.saucer.fill\""],
                        "icon_color": ["type": "string", "description": "red, orange, yellow, green, mint, teal, cyan, blue, indigo, purple, pink, brown, gray or #rrggbb"],
                        "permissions": ["type": "array", "items": ["type": "string", "enum": ["notifications", "location", "clipboard", "camera", "photos", "contacts", "calendar", "health", "microphone", "speech", "multiplayer"]],
                                        "description": "The whole list of device features it needs"],
                        "network": ["type": "array", "items": ["type": "string"],
                                    "description": "The whole list of hosts it fetches from (images too), like \"api.example.com\" or \"*.example.com\". Others are blocked."],
                        "data": ["type": "object",
                                 "description": "Record types the app keeps with useCollection (docs \"data\"), by name (\"todo\") → a lexicon object schema: {\"type\":\"object\",\"required\":[…],\"properties\":{\"title\":{\"type\":\"string\",\"maxLength\":300},\"done\":{\"type\":\"boolean\"},\"due\":{\"type\":\"string\",\"format\":\"datetime\"}}}. Property types: string (format datetime/uri), integer (no floats: store cents or tenths), boolean, array (items), object, ref. Adds or replaces the types you pass; null removes one."],
                        "lexicons": ["type": "object",
                                     "description": "Existing atproto lexicons the app uses, by NSID → \"read\" (public records, like someone's Bluesky posts), \"write\" (keep them privately with useCollection) or \"publish\" (post them publicly as the user, who must allow it). Find them with find_lexicons. Adds or replaces; null removes one."],
                        "widgets": ["type": "array", "items": ["type": "object", "properties": [
                            "id": ["type": "string", "description": "Its key in the `widgets` export of App.tsx"],
                            "title": ["type": "string", "description": "What the widget gallery calls it"],
                            "families": ["type": "array", "items": ["type": "string", "enum": ["small", "medium", "large"]]],
                        ], "required": ["id", "title", "families"]],
                                    "description": "The whole list of Home Screen widgets (docs \"widgets\")"],
                        "actions": ["type": "array", "items": ["type": "object", "properties": [
                            "id": ["type": "string", "description": "Its key in the `actions` export of App.tsx"],
                            "title": ["type": "string", "description": "What Shortcuts and Siri call it, like \"Add a Todo\""],
                            "input_title": ["type": "string", "description": "If it takes an input: its name, like \"Title\""],
                            "input_type": ["type": "string", "enum": ["text", "number"]],
                        ], "required": ["id", "title"]],
                                    "description": "The whole list of Shortcuts and Siri actions (docs \"actions\")"],
                        "live_activities": ["type": "array", "items": ["type": "object", "properties": [
                            "id": ["type": "string", "description": "Its key in the `liveActivities` export of App.tsx"],
                            "title": ["type": "string", "description": "What it is, like \"Cooking Timer\""],
                        ], "required": ["id", "title"]],
                                            "description": "The whole list of Live Activities, for the Lock Screen and Dynamic Island (docs \"activities\")"],
                        "share_target": ["type": "object", "properties": [
                            "title": ["type": "string", "description": "What the share sheet's list says, like \"Add to Todos\""],
                            "accepts": ["type": "array", "items": ["type": "string", "enum": ["text", "url"]]],
                        ], "description": "What the app takes from the share sheet (docs \"share\"); {} removes it"],
                        "full_screen": ["type": "boolean", "description": "Opens full screen, with no bar above it and no status bar: games, video players, cameras. For full screen only sometimes (while a video plays), leave this off and use useFullScreen() (docs \"layout\")."],
                        "background_minutes": ["type": "integer", "description": "Run the `background` export of App.tsx at most this often (15–1440 minutes; docs \"background\"); 0 removes it"],
                        "toggles": ["type": "array", "items": ["type": "object", "properties": [
                            "id": ["type": "string", "description": "Its key in the `toggles` export of App.tsx"],
                            "title": ["type": "string", "description": "What the control says, like \"Drank Water Today\""],
                            "symbol": ["type": "string", "description": "An SF Symbol (default: the app's icon)"],
                        ], "required": ["id", "title"]],
                                    "description": "The whole list of Control Center toggles (docs \"toggles\")"],
                     ], "required": []]),
            ToolSpec(name: "use_template",
                     description: "Replaces the app's files with a starter template to fill in: \(Templates.all.map { "\($0.name) (\($0.summary))" }.joined(separator: "; ")).",
                     parameters: ["type": "object", "properties": ["name": ["type": "string", "enum": .array(Templates.all.map { .string($0.name) })]], "required": ["name"]]),
            ToolSpec(name: "check", description: "Every current problem: build errors, all type errors, the runtime error, and warnings from the app's console. (Your edits already report this: no need after them.)",
                     parameters: ["type": "object", "properties": [:], "required": []]),
            ToolSpec(name: "view_tree",
                     description: "What the preview shows now, as an outline of views with their text, props and frames.",
                     parameters: ["type": "object", "properties": [:], "required": []]),
            ToolSpec(name: "use_preview",
                     description: "Uses the preview the way the person would, to try a flow or reproduce what they reported, then returns the view tree: tap a view (a Button, a row, anything with onPress or onTapGesture, or a Text inside one), type into a TextField (replaces its text), set a Toggle, Slider, Stepper or Picker, close a Sheet, or go back a screen. Say which view with label (the words on it) or id (its # in view_tree): don't guess ids. Use it instead of writing test code. It changes the person's real data, as tapping would: take out what you add while trying.",
                     parameters: ["type": "object", "properties": [
                        "action": ["type": "string", "enum": ["tap", "type", "set", "close", "back"]],
                        "label": ["type": "string", "description": "The words on the view: a button's title, a row's text, a field's placeholder or label (a symbol's name if it has no words)"],
                        "id": ["type": "integer", "description": "Or the view's # from view_tree, when two say the same (back and close need neither)"],
                        "text": ["type": "string", "description": "For type: the field's new text"],
                        "value": ["type": "string", "description": "For set: \"true\"/\"false\" for a Toggle, a number for a Slider or Stepper, a Picker's value"],
                     ], "required": ["action"]]),
            ToolSpec(name: "render_widget",
                     description: "Renders one of the app's Home Screen widgets as the phone will draw it (with the preview's data): an outline of each timeline entry\(model.vision ? ", and an image of the first" : "").",
                     parameters: ["type": "object", "properties": [
                        "id": ["type": "string"],
                        "family": ["type": "string", "enum": ["small", "medium", "large"]],
                     ], "required": ["id"]]),
            ToolSpec(name: "run_action",
                     description: "Runs one of the app's Shortcuts actions as Siri would (with the preview's data, which it changes) and returns what it said. The preview restarts after.",
                     parameters: ["type": "object", "properties": [
                        "id": ["type": "string"],
                        "input": ["type": "string", "description": "For actions that take an input"],
                     ], "required": ["id"]]),
            ToolSpec(name: "find_lexicons",
                     description: "Searches published atproto lexicons (record schemas other apps use, like calendar events or Bluesky posts) by keywords. Use one instead of inventing a type when the data is the kind other apps share.",
                     parameters: ["type": "object", "properties": ["query": ["type": "string", "description": "Like \"calendar event\" or \"book review\""]], "required": ["query"]]),
            ToolSpec(name: "resolve_lexicon",
                     description: "A lexicon's record type as TypeScript (what useCollection, usePublicRecords and publishRecord give and take), by NSID.",
                     parameters: ["type": "object", "properties": ["nsid": ["type": "string", "description": "Like \"community.lexicon.calendar.event\""]], "required": ["nsid"]]),
            ToolSpec(name: "logs", description: "The app's recent console output.",
                     parameters: ["type": "object", "properties": [:], "required": []]),
            ToolSpec(name: "docs",
                     description: "SwiftJSX documentation: a topic (\(Docs.topicNames.joined(separator: ", "))) or the declaration of a component, hook or function by name (\"Sheet\", \"useNavigation\").",
                     parameters: ["type": "object", "properties": ["topic": ["type": "string"]], "required": ["topic"]]),
            ToolSpec(name: "ask_user",
                     description: "Asks the person something you can't decide yourself, with a few choices when you can offer them. Use it rarely.",
                     parameters: ["type": "object", "properties": [
                        "question": ["type": "string"],
                        "choices": ["type": "array", "items": ["type": "string"]],
                     ], "required": ["question"]]),
        ]
        if model.vision {
            tools.insert(ToolSpec(name: "screenshot", description: "An image of the preview as it is now.",
                                  parameters: ["type": "object", "properties": [:], "required": []]), at: 8)
        }
        return tools
    }

    /// Runs one reply's tool calls in order, returning one result message per call.
    public func run(_ calls: [ToolCall]) async -> [ChatMessage] {
        var results: [ChatMessage?] = Array(repeating: nil, count: calls.count)
        var pending: [(index: Int, call: ToolCall, edits: [Edit], note: String)] = []
        // Edits just reported on, with nothing done since: a check would say it all again.
        var justReported = false

        func flush() async {
            guard !pending.isEmpty else { return }
            let edits = pending.flatMap(\.edits)
            var report = await session.apply(edits)
            let (fixed, added) = await addMissingImports(report)
            if let fixed { report = fixed }
            await session.settle()
            let summary = (added.map { $0 + "\n\n" } ?? "") + self.describe(report)
            for (n, item) in pending.enumerated() {
                let isLast = n == pending.count - 1
                results[item.index] = .toolResult(item.call, isLast ? item.note + "\n\n" + summary : item.note + " (results below, with your last edit)")
            }
            pending = []
            justReported = true
        }

        for (index, call) in calls.enumerated() {
            guard let args = call.parsedArguments?.object else {
                await flush()
                results[index] = .toolResult(call, "The arguments aren't valid JSON (\(call.arguments.prefix(80))…). Call \(call.name) again with a JSON object.", isError: true)
                continue
            }
            if Self.editTools.contains(call.name) {
                switch edits(for: call.name, args) {
                case .success(let (edits, note)):
                    pending.append((index, call, edits, note))
                    editedThisRequest = true
                case .failure(let message):
                    await flush()
                    results[index] = .toolResult(call, message.text, isError: true)
                }
                continue
            }
            await flush()
            if call.name == "check", justReported {
                results[index] = .toolResult(call, "Your edits' result above is the check: it has every problem there is now.")
                continue
            }
            justReported = justReported && call.name == "docs"
            results[index] = await perform(call, args)
        }
        await flush()
        return results.enumerated().map { $1 ?? .toolResult(calls[$0], "(not run)", isError: true) }
    }

    struct Message: Error { let text: String }

    nonisolated static func jsonValue(_ json: JSON) -> JSONValue {
        let data = (try? JSONEncoder().encode(json)) ?? Data("null".utf8)
        return JSONValue(any: try? JSONSerialization.jsonObject(with: data, options: .fragmentsAllowed))
    }

    private func edits(for name: String, _ args: [String: JSON]) -> Result<([Edit], String), Message> {
        switch name {
        case "write_file":
            guard let path = args["path"]?.string.map(Self.normalize), let content = args["content"]?.string else {
                return .failure(Message(text: "write_file needs \"path\" and \"content\"."))
            }
            if let problem = Self.pathProblem(path) { return .failure(Message(text: problem)) }
            let lines = content.split(separator: "\n", omittingEmptySubsequences: false).count
            let note = "Wrote \(path) (\(lines) lines)." + (lines > Self.softLineLimit ? " It's long: split it into smaller files next time you change it." : "")
            return .success(([.write(path, content)], note))
        case "delete_file":
            guard let path = args["path"]?.string.map(Self.normalize) else { return .failure(Message(text: "delete_file needs \"path\".")) }
            guard session.app.sources[path] != nil else { return .failure(Message(text: "There's no \(path). Files: \(fileList)")) }
            return .success(([.delete(path)], "Deleted \(path)."))
        case "set_manifest":
            var changes: [String] = []
            let edit = Edit.manifest { manifest in
                if let name = args["name"]?.string { manifest.name = name }
                if let description = args["description"]?.string { manifest.description = description }
                if let symbol = args["icon_symbol"]?.string { manifest.icon.symbol = symbol; manifest.icon.image = nil }
                if let color = args["icon_color"]?.string { manifest.icon.color = color }
                if let permissions = args["permissions"]?.array?.compactMap(\.string) {
                    manifest.permissions = permissions.compactMap(GuestCapability.init(rawValue:))
                }
                if let network = args["network"]?.array?.compactMap(\.string) { manifest.network = network }
                for (name, schema) in args["data"]?.object ?? [:] {
                    if case .null = schema { manifest.data[name] = nil } else { manifest.data[name] = Self.jsonValue(schema) }
                }
                for (nsid, access) in args["lexicons"]?.object ?? [:] {
                    manifest.lexicons[nsid] = access.string.flatMap(LexiconAccess.init(rawValue:))
                }
                if let actions = args["actions"]?.array {
                    manifest.actions = actions.compactMap { item in
                        guard let o = item.object, let id = o["id"]?.string else { return nil }
                        let input = o["input_title"]?.string.map { ActionDeclaration.Input(title: $0, type: o["input_type"]?.string ?? "text") }
                        return ActionDeclaration(id: id, title: o["title"]?.string ?? id, input: input)
                    }
                }
                if let activities = args["live_activities"]?.array {
                    manifest.liveActivities = activities.compactMap { item in
                        guard let id = item.object?["id"]?.string else { return nil }
                        return LiveActivityDeclaration(id: id, title: item.object?["title"]?.string ?? id)
                    }
                }
                if let share = args["share_target"] {
                    let accepts = share.object?["accepts"]?.array?.compactMap(\.string) ?? []
                    let title = share.object?["title"]?.string ?? ""
                    manifest.shareTarget = accepts.isEmpty && title.isEmpty ? nil : ShareDeclaration(title: title, accepts: accepts)
                }
                if let fullScreen = args["full_screen"]?.bool { manifest.fullScreen = fullScreen }
                if let minutes = args["background_minutes"]?.number {
                    manifest.background = minutes <= 0 ? nil : BackgroundDeclaration(minutes: Int(minutes))
                }
                if let toggles = args["toggles"]?.array {
                    manifest.toggles = toggles.compactMap { item in
                        guard let id = item.object?["id"]?.string else { return nil }
                        return ToggleDeclaration(id: id, title: item.object?["title"]?.string ?? id, symbol: item.object?["symbol"]?.string)
                    }
                }
                if let widgets = args["widgets"]?.array {
                    manifest.widgets = widgets.compactMap { item in
                        guard let id = item.object?["id"]?.string else { return nil }
                        return WidgetDeclaration(id: id, title: item.object?["title"]?.string ?? id,
                                                 families: item.object?["families"]?.array?.compactMap(\.string) ?? ["small"])
                    }
                }
            }
            for key in ["name", "description", "icon_symbol", "icon_color", "permissions", "network", "data", "lexicons", "widgets", "actions", "live_activities", "share_target", "toggles", "full_screen", "background_minutes"] where args[key] != nil { changes.append(key) }
            if args["data"] != nil, args["data"]?.object == nil { return .failure(Message(text: "\"data\" must be an object: type name → object schema.")) }
            if args["lexicons"] != nil, args["lexicons"]?.object == nil { return .failure(Message(text: "\"lexicons\" must be an object: NSID → \"read\", \"write\" or \"publish\".")) }
            if let bad = args["lexicons"]?.object?.filter({ $0.value != .null && $0.value.string.flatMap(LexiconAccess.init(rawValue:)) == nil }), !bad.isEmpty {
                return .failure(Message(text: "lexicons: \(bad.keys.sorted().joined(separator: ", ")) must be \"read\", \"write\" or \"publish\"."))
            }
            if let unknown = args["permissions"]?.array?.compactMap(\.string).filter({ GuestCapability(rawValue: $0) == nil }), !unknown.isEmpty {
                return .failure(Message(text: "Unknown permissions: \(unknown.joined(separator: ", ")). Use notifications, location or clipboard."))
            }
            var next = ""
            // Said where the data is decided: in the instructions alone, small models forget it.
            if !suggestedWidget, args["data"]?.object?.isEmpty == false, args["widgets"] == nil, session.app.manifest.widgets.isEmpty {
                suggestedWidget = true
                next = " If this is a new app: it keeps data, so once it works, give it a Home Screen widget too (docs \"widgets\": their data drawn, and a button for what they do most)."
            }
            return .success(([edit], changes.isEmpty ? "Nothing to change." : "Changed the manifest (\(changes.joined(separator: ", "))).\(next)"))
        case "use_template":
            guard let name = args["name"]?.string, let template = Templates.named(name) else {
                return .failure(Message(text: "No such template. Templates: \(Templates.all.map(\.name).joined(separator: ", "))"))
            }
            var edits: [Edit] = session.app.sources.keys.filter { template.files[$0] == nil }.map { .delete($0) }
            edits += template.files.map { .write($0.key, $0.value) }
            edits.append(.manifest { template.apply(to: &$0) })
            let data = template.data
            var types = data.isEmpty ? "" : " Its data types (manifest \"data\"): \(data.keys.sorted().joined(separator: ", ")); change them with set_manifest(data) to fit the app."
            let declared = (template.parts.widgets ?? []).map { "widget \"\($0.id)\"" } + (template.parts.actions ?? []).map { "action \"\($0.id)\"" }
                + (template.parts.liveActivities ?? []).map { "Live Activity \"\($0.id)\"" } + (template.parts.toggles ?? []).map { "toggle \"\($0.id)\"" }
            if !declared.isEmpty { types += " The manifest declares its \(declared.joined(separator: ", ")): retitle them with set_manifest to fit, and take out what the app doesn't need." }
            return .success((edits, "Started from the \(name) template: \(template.files.keys.sorted().joined(separator: ", ")).\(types) Read the files, then change them into the app the person asked for."))
        default:
            return .failure(Message(text: "Unknown edit tool \(name)."))
        }
    }

    private func perform(_ call: ToolCall, _ args: [String: JSON]) async -> ChatMessage {
        switch call.name {
        case "list_files":
            let m = session.app.manifest
            var lines = ["Manifest: name \"\(m.name)\", main \(m.main), icon \(m.icon.symbol ?? "-") on \(m.icon.color ?? "-"), permissions [\(m.permissions.map(\.rawValue).joined(separator: ", "))], network [\(m.network.joined(separator: ", "))], data [\(m.data.keys.sorted().joined(separator: ", "))], lexicons [\(m.lexicons.sorted { $0.key < $1.key }.map { "\($0.key): \($0.value.rawValue)" }.joined(separator: ", "))], widgets [\(m.widgets.map { "\($0.id) (\($0.families.joined(separator: "/")))" }.joined(separator: ", "))], actions [\(m.actions.map { $0.id + ($0.input.map { "(\($0.type))" } ?? "") }.joined(separator: ", "))], live activities [\(m.liveActivities.map(\.id).joined(separator: ", "))], share target \(m.shareTarget.map { "\"\($0.title)\" (\($0.accepts.joined(separator: "/")))" } ?? "none"), toggles [\(m.toggles.map(\.id).joined(separator: ", "))], background \(m.background.map { "every \($0.minutes) min" } ?? "none")", "Files:"]
            for path in session.app.sources.keys.sorted() {
                lines.append("- \(path) (\(session.app.sources[path]!.split(separator: "\n", omittingEmptySubsequences: false).count) lines)")
            }
            return .toolResult(call, lines.joined(separator: "\n"))
        case "read_file":
            guard let path = args["path"]?.string.map(Self.normalize) else { return .toolResult(call, "read_file needs \"path\".", isError: true) }
            guard let text = session.app.sources[path] else {
                return .toolResult(call, "There's no \(path). Files: \(fileList)", isError: true)
            }
            return .toolResult(call, text)
        case "check":
            await session.settle()
            var lines = [session.lastBuild.map { _ in "Build and type check:" } ?? "Not built yet."]
            let problems = session.problems
            lines.append(problems.isEmpty ? "No problems." : problems.joined(separator: "\n\n"))
            let warnings = (session.runtime?.logs ?? []).filter { $0.level == "warn" || $0.level == "error" }.suffix(10)
            if !warnings.isEmpty { lines.append("Console warnings and errors:\n" + warnings.map { "[\($0.level)] \($0.message)" }.joined(separator: "\n")) }
            return .toolResult(call, lines.joined(separator: "\n\n"))
        case "view_tree":
            guard let runtime = session.runtime else { return .toolResult(call, "The app isn't running (it hasn't built yet).", isError: true) }
            await session.settle()
            var outline = runtime.viewTree().outline()
            if outline.count > 12_000 { outline = String(outline.prefix(12_000)) + "\n… (cut: the tree is long)" }
            return .toolResult(call, outline.isEmpty ? "(nothing rendered)" : outline + contrastNote())
        case "use_preview":
            guard let runtime = session.runtime else { return .toolResult(call, "The app isn't running (it hasn't built yet).", isError: true) }
            await session.settle()
            let before = runtime.lastCommit
            switch PreviewUse.perform(args, on: runtime) {
            case .failure(let message):
                return .toolResult(call, message.text, isError: true)
            case .success(let did):
                // The event reaches React on the JS thread: wait for what it renders.
                let deadline = ContinuousClock.now + .seconds(1)
                while runtime.lastCommit == before, runtime.error == nil, ContinuousClock.now < deadline {
                    try? await Task.sleep(for: .milliseconds(10))
                }
                await session.settle()
                if let error = runtime.error { return .toolResult(call, "\(did) The app crashed:\n\(error)", isError: true) }
                var outline = runtime.viewTree().outline()
                if outline.count > 12_000 { outline = String(outline.prefix(12_000)) + "\n… (cut: the tree is long)" }
                let warnings = runtime.logs.suffix(5).filter { $0.level == "warn" || $0.level == "error" }
                let console = warnings.isEmpty ? "" : "\n\nConsole:\n" + warnings.map { "[\($0.level)] \($0.message)" }.joined(separator: "\n")
                return .toolResult(call, "\(did) Now:\n\(outline)\(console)")
            }
        case "screenshot":
            guard let runtime = session.runtime else { return .toolResult(call, "The app isn't running.", isError: true) }
            guard screenshotsThisRequest < Self.screenshotLimit else {
                return .toolResult(call, "That's this request's \(Self.screenshotLimit) screenshots (you get more with the person's next message). Use view_tree to see it now. If it builds with no errors and does what the person asked, finish with a short summary.", isError: true)
            }
            screenshotsThisRequest += 1
            await session.settle()
            if let png = runtime.screenshot(scale: 1) { return .toolResult(call, "The preview:", images: [png]) }
            // No window (the Mac eval): drawn offscreen, with 3D scenes as stills.
            let stills = await runtime.prepareStillScenes(fallback: CGSize(width: 393, height: 400))
            let png = runtime.renderImage(size: CGSize(width: 393, height: 852), scale: 1).flatMap(Self.png)
            runtime.dropStillScenes()
            guard let png else { return .toolResult(call, "Couldn't take a screenshot; use view_tree.", isError: true) }
            let note = stills == 0 ? "" : " (3D scenes are a still picture here: physics, animation and ref calls like applyImpulse don't run in this preview; they do on the phone)"
            return .toolResult(call, "The preview\(note):", images: [png])
        case "render_widget":
            guard let id = args["id"]?.string else { return .toolResult(call, "render_widget needs \"id\".", isError: true) }
            let declared = session.app.manifest.widgets
            guard let widget = declared.first(where: { $0.id == id }) else {
                return .toolResult(call, "The manifest has no widget \"\(id)\"" + (declared.isEmpty ? ": declare it with set_manifest(widgets) first." : ". Widgets: \(declared.map(\.id).joined(separator: ", ")).") , isError: true)
            }
            let family = args["family"]?.string ?? widget.families.first ?? "small"
            do {
                let timeline = try await session.renderWidget(id, family: family)
                guard !timeline.entries.isEmpty else { return .toolResult(call, "It rendered nothing.", isError: true) }
                let size = WidgetDeclaration.size(family: family, screenWidth: 402)
                var lines = ["\(timeline.entries.count) entr\(timeline.entries.count == 1 ? "y" : "ies"), \(family) (\(Int(size.width))×\(Int(size.height)) pt):"]
                for entry in timeline.entries.prefix(4) {
                    lines.append("From \(entry.date.formatted(date: .abbreviated, time: .shortened)):\n" + entry.tree.outline())
                }
                if timeline.entries.count > 4 { lines.append("… and \(timeline.entries.count - 4) more") }
                var images: [Data] = []
                if model.vision, screenshotsThisRequest < Self.screenshotLimit, let entry = timeline.entries.first,
                   let png = Self.widgetImage(entry, images: timeline.images, width: size.width, height: size.height) {
                    screenshotsThisRequest += 1
                    images.append(png)
                }
                return .toolResult(call, lines.joined(separator: "\n\n"), images: images)
            } catch {
                return .toolResult(call, "The widget failed: \(error)", isError: true)
            }
        case "run_action":
            guard let id = args["id"]?.string else { return .toolResult(call, "run_action needs \"id\".", isError: true) }
            let declared = session.app.manifest.actions
            guard let action = declared.first(where: { $0.id == id }) else {
                return .toolResult(call, "The manifest has no action \"\(id)\"" + (declared.isEmpty ? ": declare it with set_manifest(actions) first." : ". Actions: \(declared.map(\.id).joined(separator: ", ")).") , isError: true)
            }
            let raw = args["input"]?.string
            let input: Any? = action.input?.type == "number" ? raw.flatMap { Double($0) } : raw
            do {
                let said = try await session.runAction(id, input: input)
                _ = await session.restart()
                var reply = said.isEmpty ? "It ran and returned nothing (Siri says \"Done\")." : "It said: \(said)"
                if raw != nil && action.input == nil {
                    reply += "\n\nBut the manifest declares no input for \"\(id)\", so Siri and Shortcuts won't ask for one and it gets nothing: add input_title (and input_type) to it with set_manifest(actions)."
                }
                return .toolResult(call, reply)
            } catch {
                return .toolResult(call, "The action failed: \(error)", isError: true)
            }
        case "find_lexicons":
            guard let query = args["query"]?.string, !query.isEmpty else { return .toolResult(call, "find_lexicons needs \"query\".", isError: true) }
            do {
                let found = try await LexiconLibrary.search(query)
                guard !found.isEmpty else { return .toolResult(call, "No lexicons match \"\(query)\". Try other words, or define a type of your own in the manifest's data.") }
                // Third-party text: quoted as data.
                let lines = found.map { "- \($0.nsid) (\($0.kind)): \($0.summary.prefix(200))" }
                return .toolResult(call, "Lexicons (descriptions are their authors' words):\n" + lines.joined(separator: "\n") + "\n\nresolve_lexicon gives one's type.")
            } catch {
                return .toolResult(call, "The lexicon search didn't answer (\(error)). Bundled ones you can use: \(LexiconLibrary.shared.bundled.joined(separator: ", ")).", isError: true)
            }
        case "resolve_lexicon":
            guard let nsid = args["nsid"]?.string else { return .toolResult(call, "resolve_lexicon needs \"nsid\".", isError: true) }
            do {
                let docs = try await LexiconLibrary.shared.resolveAll([nsid])
                let lexicon = Lexicon(docs)
                guard let main = lexicon.docs[nsid]?.defs["main"] else { return .toolResult(call, "\(nsid) has no main definition.", isError: true) }
                var text = lexicon.typeScript(reachableFrom: [(nsid, "main")])
                if text.count > 8000 { text = String(text.prefix(8000)) + "\n…(cut)" }
                let isRecord = main["type"] as? String == "record"
                let use = isRecord
                    ? "Declare it with set_manifest(lexicons: {\"\(nsid)\": \"read\" | \"write\" | \"publish\"}); then usePublicRecords(\"\(nsid)\", { repo }) reads anyone's public ones, useCollection(\"\(nsid)\") keeps the app's own (write), publishRecord(\"\(nsid)\", value) posts publicly (publish). Those infer the type; to name it, `import type { \(Lexicon.typeName(nsid)) } from \"./gadget-data\"`."
                    : "It isn't a record type (\(main["type"] as? String ?? "?")): the app can't store it directly."
                return .toolResult(call, "\(nsid)\((lexicon.docs[nsid]?.description).map { ": " + $0 } ?? "")\n\n```ts\n\(text)\n```\n\n\(use)")
            } catch {
                return .toolResult(call, "Couldn't resolve \(nsid): \(error)", isError: true)
            }
        case "logs":
            let logs = (session.runtime?.logs ?? []).suffix(50)
            return .toolResult(call, logs.isEmpty ? "(no console output)" : logs.map { "[\($0.level)] \($0.message)" }.joined(separator: "\n"))
        case "docs":
            let topic = args["topic"]?.string ?? ""
            if !editedThisRequest {
                guard docsThisRequest < Self.docsBeforeEditing else {
                    return .toolResult(call, "That's enough reading: write the code now with what you know. The build and type checker will point at anything you got wrong, and you can look things up then.", isError: true)
                }
                docsThisRequest += 1
            }
            return .toolResult(call, Docs.lookup(topic))
        case "ask_user":
            guard let question = args["question"]?.string else { return .toolResult(call, "ask_user needs \"question\".", isError: true) }
            let choices = args["choices"]?.array?.compactMap(\.string) ?? []
            guard let askUser else { return .toolResult(call, "The person isn't available: decide yourself and say what you chose.") }
            let answer = await askUser(question, choices)
            return .toolResult(call, "They answered: \(answer)")
        default:
            return .toolResult(call, "There's no tool called \(call.name). Tools: \(specs.map(\.name).joined(separator: ", "))", isError: true)
        }
    }

    /// The build/type/runtime result after edits: one problem at a time,
    /// with a hint when there's an obvious fix.
    func describe(_ report: EditReport) -> String {
        var problems: [String] = report.errors.map { d in
            let hint = (exportsHint(d) ?? Self.hint(for: d.message)).map { "\nHint: \($0)" } ?? ""
            return d.description + hint
        }
        if let error = session.runtime?.error { problems.append("Runtime error (the app crashed):\n\(error)") }
        lastProblem = problems.first.map { String($0.prefix(300)) }
        let status = report.statusLine
        guard let first = problems.first else {
            return "\(status). The preview is updated." + contrastNote()
        }
        if problems.count == 1 { return "\(status):\n\n\(first)" }
        // The first in full, and the rest in a line each: a file's are fixed in one write. (A
        // broken import makes dozens: past a few, the first ones are what matters.)
        let rest = problems.dropFirst().prefix(5).map { "- " + ($0.split(separator: "\n").first.map(String.init) ?? "") }
        let left = problems.count - 1 - rest.count
        return "\(status). The first:\n\n\(first)\n\nAnd:\n\(rest.joined(separator: "\n"))" + (left > 0 ? "\n…and \(left) more" : "")
    }

    /// Text that's hard to read in the preview, if any.
    func contrastNote() -> String {
        guard let runtime = session.runtime else { return "" }
        let found = Contrast.problems(in: runtime.viewTree())
        guard !found.isEmpty else { return "" }
        return "\n\nHard to read (fix before you finish: give the text a foregroundStyle that stands out from what's behind it):\n"
            + found.map { "- " + $0 }.joined(separator: "\n")
    }

    /// Adds imports of SwiftJSX and React names a file uses without importing (a
    /// step saved each time), and rebuilds. Returns the new report and what it added.
    func addMissingImports(_ report: EditReport) async -> (EditReport?, String?) {
        let missing = Autofix.missingImports(report.errors)
        guard !missing.isEmpty else { return (nil, nil) }
        var edits: [Edit] = []
        var notes: [String] = []
        for (file, names) in missing.sorted(by: { $0.key < $1.key }) {
            guard var source = session.app.sources[file] else { continue }
            for module in ["react", "swiftjsx"] {
                let these = names.filter { $0.module == module }.map(\.name)
                guard !these.isEmpty else { continue }
                source = Autofix.addImports(these, from: module, to: source)
                notes.append("\(these.joined(separator: ", ")) from \"\(module)\" in \(file)")
            }
            edits.append(.write(file, source))
        }
        guard !edits.isEmpty else { return (nil, nil) }
        return (await session.apply(edits), "(Added the missing imports: \(notes.joined(separator: "; ")).)")
    }

    /// The fix for errors weak models make over and over.
    /// For "Module './x' has no exported member 'Y'" in the app's own files:
    /// what that file does export (cheap models lose track across files).
    func exportsHint(_ d: Diagnostic) -> String? {
        guard d.message.contains("has no exported member"),
              let match = d.message.firstMatch(of: /Module '"(\.{1,2}\/[^"]+)"'/) else { return nil }
        let base = (d.file as NSString).deletingLastPathComponent
        let target = Self.normalize(((base as NSString).appendingPathComponent(String(match.output.1)) as NSString).standardizingPath)
        guard let (path, source) = ["", ".ts", ".tsx", "/index.ts", "/index.tsx"].lazy
            .compactMap({ ext in self.session.app.sources[target + ext].map { (target + ext, $0) } }).first else { return nil }
        let names = Self.exports(of: source)
        return names.isEmpty
            ? "\(path) exports nothing: add `export` to what other files use."
            : "\(path) exports: \(names.joined(separator: ", ")). Import one of those, or export what you need from \(path) (write both files in one reply)."
    }

    /// Exported names in a file (default export as "default").
    static func exports(of source: String) -> [String] {
        var names: [String] = []
        for match in source.matches(of: /export\s+(?:declare\s+)?(?:async\s+)?(?:const|let|var|function\*?|class|type|interface|enum)\s+([A-Za-z_$][\w$]*)/) {
            names.append(String(match.output.1))
        }
        for match in source.matches(of: /export\s*\{([^}]*)\}/) {
            for part in match.output.1.split(separator: ",") {
                let name = part.split(separator: " ").last.map(String.init) ?? ""
                if !name.isEmpty { names.append(name) }
            }
        }
        if source.contains("export default") { names.append("default") }
        return names
    }

    static func hint(for message: String) -> String? {
        let m = message.lowercased()
        if message.firstMatch(of: /^Type 'string' is not assignable to type '(?:Fill|ColorValue|Color|CanvasStyle)\b/) != nil {
            return "A color kept in an array, an object or a variable is a plain string unless you say otherwise: type it where it's declared, `const COLORS: ColorValue[] = […]` or `{ color: ColorValue }` (import { type ColorValue } from \"swiftjsx\")."
        }
        if m.contains("cannot find module") || m.contains("can't resolve") || m.contains("could not resolve") {
            return "Apps can import react, swiftjsx, the preinstalled libraries (zustand, @tanstack/react-query, date-fns, valibot, immer, nanoid, jotai) and their own files by relative path (\"./store\"). Nothing else is installed."
        }
        if m.contains("has no exported member") && m.contains("swiftjsx") {
            return "That isn't part of SwiftJSX. Call docs with what you need (\"lists\", \"navigation\", \"controls\") to see what is."
        }
        if m.contains("document") && m.contains("cannot find name") || m.contains("'window'") {
            return "There's no DOM: no document, div or CSS. Use SwiftJSX views (VStack, Text, Button…)."
        }
        if m.contains("jsx element type") && (m.contains("div") || m.contains("span")) || m.contains("property 'div'") {
            return "There are no HTML elements. Use VStack/HStack for layout and Text for text."
        }
        if m.contains("must export the app's root component") {
            return "The main file needs `export default function App() { … }`."
        }
        return nil
    }

    private var fileList: String { session.app.sources.keys.sorted().joined(separator: ", ") }

    static func normalize(_ path: String) -> String {
        var p = path.trimmingCharacters(in: .whitespaces)
        while p.hasPrefix("./") || p.hasPrefix("/") { p = String(p.drop { $0 == "." || $0 == "/" }) }
        if p.hasPrefix("source/") { p = String(p.dropFirst("source/".count)) }
        return p
    }

    static func pathProblem(_ path: String) -> String? {
        if path.isEmpty { return "The path is empty." }
        if path.contains("..") { return "Paths stay inside the app (no \"..\")." }
        if !(path.hasSuffix(".tsx") || path.hasSuffix(".ts")) { return "Only .tsx and .ts files: \(path) isn't one. (Data goes in a .ts file as an exported constant.)" }
        if path == MiniApp.entryFile { return "\(path) is made by the host; use another name." }
        return nil
    }

    /// A widget's entry drawn like the extension draws it, on a rounded tile.
    static func widgetImage(_ entry: WidgetTimeline.Entry, images: [String: String]?, width: Double, height: Double, scale: CGFloat = 1) -> Data? {
        let view = StaticTreeView(entry.tree, images: images)
            .padding(entry.margins == false ? 0 : WidgetTimeline.margin)
            .frame(width: width, height: height)
            .background {
                if let background = entry.background { StaticTreeView(background, images: images) } else { Color.white }
            }
            .clipShape(RoundedRectangle(cornerRadius: 22))
            .padding(12)
            .background(Color(white: 0.85))
            .environment(\.colorScheme, .light)
        let renderer = ImageRenderer(content: view)
        renderer.scale = scale
        return renderer.cgImage.flatMap(png)
    }

    static func png(_ image: CGImage) -> Data? {
        #if canImport(UIKit)
        UIImage(cgImage: image).pngData()
        #else
        let rep = NSBitmapImageRep(cgImage: image)
        return rep.representation(using: .png, properties: [:])
        #endif
    }
}

#if canImport(UIKit)
import UIKit
#else
import AppKit
#endif
