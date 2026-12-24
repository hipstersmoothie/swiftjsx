import CoreSpotlight
import Darwin
import SwiftJSX
import SwiftJSXAgent
import SwiftJSXAtproto
import SwiftJSXHost
import SwiftUI

/// Runs that measure the host on a device without anyone tapping. Each
/// writes Documents/host.log (and prints HOST lines) plus screenshots:
///
/// - `--open <name> [<name>…]`: opens each example twice (the second time
///   from the build cache), with launch times, memory and a screenshot.
/// - `--create-demo`: plays the scripted tip splitter in the create screen,
///   a screenshot and timings per step, then saves it to the library.
/// - `--cycle <n>`: opens and closes examples n times; memory before/after.
/// - `--agent-demo`: the same script, played as a model through the real
///   agent loop and chat (no network, no cost).
/// - `--agent <prompt>`: the configured agent (Settings) builds an app from
///   the prompt: outcome, steps, tokens, cost, problems and screenshots.
///   `--agent-model anthropic:<preset id>` or `openrouter:<id>` with the key
///   in the SWIFTJSX_AGENT_KEY environment variable sets the agent up first
///   (the key goes in the Keychain, as Settings does).
/// - `--agent-eval [id…]`: the eval set (evals/agent/prompts.json, bundled)
///   on the phone with the configured agent: pass/fail, calls, time, cost
///   and memory per app, with the agent, compiler and checker open.
/// - `--settings`: opens the agent settings at the end.
///
/// gadg.at, with the account signed in (Account screen), or against
/// `spikes/atproto/dev-network.mjs` (Debug builds, simulator):
/// - `--atproto-dev <url>` uses that dev network, and `--atproto-login <handle> <password>`
///   signs in through its stand-in browser.
/// - `--publish <example> <group> [<handle>…]` publishes a copy of an example to a group
///   and adds the people.
/// - `--request-access <link>` asks for access to a gadget link.
/// - `--approve-requests` lets in everyone who asked.
/// - `--install-shared` installs everything shared with the user and opens the first.
/// - `--publish-public <example>` publishes a copy of an example for everyone (signing in
///   again for the scope), then reads it back as anyone would, with no account.
/// - `--share-gadget <example>` opens the share sheet on a copy of an example (UI tests drive it).
/// - `--open-link <url>` opens a gadget link (the install sheet); `--install-link <url>`
///   installs it. Without `--atproto-login` these run signed out (public gadgets).
/// - `--account` opens the account screen at the end.
@MainActor
enum Automation {
    /// `--reset-app <id>…`: deletes those gadgets' data before anything runs
    /// (the widget button UI test starts from the seed). Called from Library.init.
    static func resetIfRequested(_ storage: HostStorage) {
        let args = ProcessInfo.processInfo.arguments
        guard let i = args.firstIndex(of: "--reset-app") else { return }
        for id in args[(i + 1)...].prefix(while: { !$0.hasPrefix("--") }) {
            try? FileManager.default.removeItem(at: storage.root.appendingPathComponent("data").appendingPathComponent(id))
        }
    }

    /// The titles of this app's Spotlight items whose name contains `words`.
    static func spotlight(_ words: String) async -> [String] {
        let escaped = words.replacingOccurrences(of: "\"", with: "")
        let context = CSSearchQueryContext()
        context.fetchAttributes = ["displayName"]
        let query = CSSearchQuery(queryString: "displayName == \"*\(escaped)*\"cd", queryContext: context)
        var titles: [String] = []
        do {
            for try await result in query.results {
                titles.append(result.item.attributeSet.displayName ?? result.item.uniqueIdentifier)
            }
        } catch {
            titles.append("error: \(error)")
        }
        return titles
    }

    static func runIfRequested(_ library: Library) async {
        let args = ProcessInfo.processInfo.arguments
        // The sign-in UI test: the local PDS, signed in through the browser sheet.
        if let i = args.firstIndex(of: "--atproto-browser"), i + 1 < args.count, let url = URL(string: args[i + 1]) {
            // Start signed out (Library skips its restore): a session from an earlier run (the
            // Keychain outlives the app) may name a dev network that's gone.
            await library.account.logout()
            do { try await library.account.useDevNetwork(url, browser: true) } catch { log("gadgat: dev network: \(error)") }
            return
        }
        func values(after flag: String) -> [String] {
            guard let i = args.firstIndex(of: flag) else { return [] }
            return Array(args[(i + 1)...].prefix { !$0.hasPrefix("--") })
        }
        guard args.contains(where: { ["--open", "--create-demo", "--new", "--demo", "--setup", "--cycle", "--agent-demo", "--agent", "--agent-eval", "--settings",
                                      "--atproto-dev", "--publish", "--request-access", "--approve-requests", "--install-shared", "--widgets", "--show-groups", "--publish-group",
                                      "--background-refresh", "--run-action", "--spotlight", "--gallery", "--live-activity", "--share", "--share-sheet", "--toggle", "--background", "--example-shots", "--show", "--welcome", "--account",
                                      "--opens-full-screen", "--forget-full-screen", "--demo-agent", "--demo-agent-slow", "--home-screen", "--add-widget", "--export-app", "--edit", "--shots"].contains($0) }) else { return }
        try? FileManager.default.removeItem(at: logURL)
        // A locked phone suspends the app mid-run.
        UIApplication.shared.isIdleTimerDisabled = true
        defer { UIApplication.shared.isIdleTimerDisabled = false }
        try? await Task.sleep(for: .seconds(1))
        log("device: \(UIDevice.current.model) \(UIDevice.current.systemVersion), footprint \(footprint())")
        if args.contains("--widgets") { await widgets(library) }
        // What the background refresh task runs (the simulator can't schedule one).
        // What Shortcuts' "Run Gadget Action" runs: --run-action <gadget id> <action> [input]
        let action = values(after: "--run-action")
        if action.count >= 2 {
            do {
                let result = try await library.runAction(appID: action[0], action: action[1], input: action.count > 2 ? action[2...].joined(separator: " ") : nil)
                log("run-action: \(result)")
            } catch { log("run-action failed: \(error)") }
        }
        // What a gadget's startLiveActivity does: --live-activity <gadget id> <activity> <props JSON>,
        // where "@in:540" in the JSON becomes the time 540 s from now (ms since 1970).
        let activity = values(after: "--live-activity")
        if activity.count >= 2 {
            var props = activity.count > 2 ? activity[2...].joined(separator: " ") : "{}"
            let now = Date().timeIntervalSince1970 * 1000
            while let range = props.range(of: #""@in:(\d+)""#, options: .regularExpression) {
                let seconds = Double(props[range].dropFirst(5).dropLast()) ?? 0
                props.replaceSubrange(range, with: String(Int(now + seconds * 1000)))
            }
            do {
                let object = try JSONSerialization.jsonObject(with: Data(props.utf8))
                let id = try await GadgetSystem.shared.callAsync(appID: activity[0], name: "activity.start",
                                                                  args: ["activity": activity[1], "props": object])
                let listed = (try? GadgetSystem.shared.call(appID: activity[0], name: "activity.list", args: [:])) as? [[String: Any]] ?? []
                if let content = GadgetSystem.shared.lastContent { saveActivityPicture(content) }
                log("live-activity: started \(id) in \(GadgetSystem.shared.lastRender.map { "\($0)" } ?? "?"), \(listed.count) running")
            } catch { log("live-activity failed: \(error)") }
        }
        // What the share extension does, then the app: --share <gadget id> <url or text>
        let shared = values(after: "--share")
        if shared.count >= 2 {
            let value = shared[1...].joined(separator: " ")
            let isURL = value.hasPrefix("http://") || value.hasPrefix("https://")
            do {
                try library.shareShelf?.send(SharedItem(appID: shared[0], text: isURL ? nil : value, url: isURL ? value : nil))
                log("share: sent \(shared[0]) (\(library.shareShelf?.waiting().count ?? 0) waiting)")
            } catch { log("share failed: \(error)") }
            await library.deliverShared()
        }
        // What flipping a Control Center toggle runs: --toggle <gadget id> <toggle> on|off
        let toggle = values(after: "--toggle")
        if toggle.count >= 3 {
            do {
                await library.widgets.finish()
                try await SetGadgetToggleIntent.handler?(toggle[0], toggle[1], toggle[2] == "on")
                let item = library.widgets.shelf?.toggles().first { $0.id == "\(toggle[0])/\(toggle[1])" }
                log("toggle: Control Center now shows \(item.map { "\($0.title) \($0.isOn ? "on" : "off")" } ?? "nothing")")
            } catch { log("toggle failed: \(error)") }
        }
        // A gadget's background handler now, as a background refresh would run it: --background <id>
        if let id = values(after: "--background").first {
            let ran = await library.runBackgroundHandlers(budget: .seconds(20), force: [id])
            log("background: ran \(ran) handler(s)")
        }
        // The system share sheet with a link, for the share extension's UI test: --share-sheet <url>
        if let link = values(after: "--share-sheet").first.flatMap(URL.init(string:)) {
            let scene = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first
            let sheet = UIActivityViewController(activityItems: [link], applicationActivities: nil)
            scene?.keyWindow?.rootViewController?.present(sheet, animated: true)
            log("share-sheet: shown")
        }
        // What Spotlight has of ours for a word: --spotlight <words>
        // A gadget's Home Screen page: how long its icon takes, and how long the link is:
        // --home-screen <gadget id> [open] (open: then opens it, as Continue in Safari does).
        let homeScreen = values(after: "--home-screen")
        if let id = homeScreen.first, let app = library.allApps.first(where: { $0.id == id }) {
            let start = ContinuousClock.now
            let url = HomeScreen.pageURL(for: app)
            log("home screen: \(id)'s page link, \(url?.absoluteString.count ?? 0) characters, made in \(ContinuousClock.now - start)")
            if homeScreen.dropFirst().first == "open", let url { HomeScreen.openInSafari(url) }
        }
        // The Add Widget sheet: --add-widget <gadget id>.
        if let id = values(after: "--add-widget").first, let app = library.allApps.first(where: { $0.id == id }) {
            await library.widgets.finish()
            library.addingWidget = app
        }
        // The Export as an App sheet: --export-app <gadget id>.
        if let id = values(after: "--export-app").first, let app = library.allApps.first(where: { $0.id == id }) {
            library.exporting = app
        }
        // The create screen on a gadget, as Edit (or Remix) opens it: --edit <gadget id>, after --demo-agent.
        if let id = values(after: "--edit").first, let app = library.allApps.first(where: { $0.id == id }) {
            library.demoAgent = library.demoAgent || args.contains("--demo-agent")
            library.edit(app)
        }
        if let words = values(after: "--spotlight").first {
            try? await Task.sleep(for: .seconds(3))  // the library indexes after launch
            let found = await spotlight(words)
            log("spotlight \"\(words)\": \(found.isEmpty ? "nothing" : found.joined(separator: ", "))")
        }
        if args.contains("--gallery") { await gallery(library) }
        if args.contains("--background-refresh") { await library.widgets.finish(); await library.refreshWidgetsInBackground() }
        if args.contains("--prewarm") {
            // What the library does in the background after launch, measured: then --open
            // shows the first opens coming from the cache.
            let result = await BuildPrewarm.run(library.allApps, storage: library.storage, log: { log($0) })
            log("prewarm: built \(result.built.count), \(result.cached) cached, \(result.failed) failed, in \(ms(result.duration)); footprint \(footprint())")
        }
        if args.contains("--open") { await open(values(after: "--open"), library) }
        if args.contains("--example-shots") { await exampleShots(Set(values(after: "--example-shots")), library) }
        if args.contains("--create-demo") { await createDemo(library) }
        if args.contains("--agent-demo") { await agentDemo(library) }
        if let spec = values(after: "--agent-model").first { await setUpAgent(spec, library) }
        if args.contains("--agent") { await agentRun(values(after: "--agent").joined(separator: " "), library) }
        if args.contains("--agent-eval") { await agentEval(Set(values(after: "--agent-eval")), library) }
        if args.contains("--cycle") { await cycle(Int(values(after: "--cycle").first ?? "") ?? 20, library) }
        if args.contains(where: { ["--atproto-dev", "--publish", "--request-access", "--approve-requests", "--install-shared",
                                    "--publish-public", "--share-gadget", "--open-link", "--install-link"].contains($0) }) {
            await gadgat(values(after: "--atproto-dev").first.flatMap(URL.init(string:)), values: values, args: args, library)
        }
        // --opens-full-screen on|off: the setting (gadgets open as a cover, not a sheet).
        // --demo-agent: Create has the scripted demo as its agent, waiting for the person (UI tests).
        if args.contains("--demo-agent") { library.demoAgent = true }
        // --demo-agent-slow: the same, three seconds a reply (time to stop it).
        if args.contains("--demo-agent-slow") { library.demoAgent = true; library.demoPause = .seconds(3) }
        if let value = values(after: "--opens-full-screen").first { library.opensGadgetsFullScreen = value == "on" }
        // --forget-full-screen: no gadget remembers being put in or out of full screen.
        if args.contains("--forget-full-screen") { library.forgetFullScreenChoices() }
        // Last, so it's what's on screen afterwards (for a screenshot).
        // --show <example>: an example open, as you'd see it (the zoom from its card).
        if let name = values(after: "--show").first, let app = library.examples.first(where: { $0.id == "dev.swiftjsx.\(name)" }) {
            try? await Task.sleep(for: .seconds(2.5))  // the library on screen first, to grow out of
            await library.open(app, from: "example:\(app.id)")
            // --full-screen [seconds…]: then in and out of full screen, waiting each time.
            if args.contains("--full-screen") {
                for (index, wait) in values(after: "--full-screen").compactMap(Double.init).enumerated() {
                    try? await Task.sleep(for: .seconds(wait))
                    library.setFullScreen(index % 2 == 0)
                    log("full screen: \(library.fullScreen) (gadget sees \(library.running?.runtime.isFullScreen ?? false))")
                }
            }
        }
        // --new: the create screen, waiting for the person (with --demo-agent). --demo: the scripted demo. --setup: connecting an AI.
        if args.contains("--new") { library.create() }
        if args.contains("--demo") { library.createDemo() }
        if args.contains("--setup") { library.settingUp = .create }
        if args.contains("--welcome") { library.showWelcome = true }
        if args.contains("--settings") { library.showSettings = true }
        if args.contains("--account") { library.showAccount = true }
        // --shots <seconds…>: the window as it looks after each wait, as `SHOT <base64 PNG>` lines
        // on standard output (scripts/mac.sh: the way to see the app on a Mac without Screen Recording).
        for wait in values(after: "--shots").compactMap(Double.init) {
            try? await Task.sleep(for: .seconds(wait))
            guard let png = windowPNG() else { continue }
            FileHandle.standardOutput.write(Data("SHOT \(png.base64EncodedString())\n".utf8))
        }
        log("done")
    }

    /// The pictures of the examples in the library's gallery: each example run fresh (no
    /// data) in a sheet and photographed, written to tmp/example-shots/<id>[-dark].jpg in the
    /// app's container (scripts/example-shots.sh puts them in the asset catalog). Run it in
    /// light and dark appearance. `only`: some examples' folder names, else all of them.
    private static func exampleShots(_ only: Set<String>, _ library: Library) async {
        let dark = UIApplication.shared.connectedScenes.compactMap { ($0 as? UIWindowScene)?.traitCollection.userInterfaceStyle }.first == .dark
        let out = FileManager.default.temporaryDirectory.appendingPathComponent("example-shots")
        try? FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
        var wrote = 0
        for app in library.examples where only.isEmpty || only.contains(String(app.id.split(separator: ".").last ?? "")) {
            let shot = PreviewShot()
            library.shooting = .init(app: app, shot: shot)
            let start = ContinuousClock.now
            while shot.picture == nil, shot.failed == nil, ContinuousClock.now - start < .seconds(30) {
                try? await Task.sleep(for: .milliseconds(100))
            }
            library.shooting = nil
            try? await Task.sleep(for: .milliseconds(900))
            shot.stop()
            try? FileManager.default.removeItem(at: GadgetMeta.previewURL(library.storage, app.id))
            guard let jpeg = shot.picture else {
                log("example-shots: \(app.id): \(shot.failed ?? "timed out")")
                continue
            }
            try? jpeg.write(to: out.appendingPathComponent("\(app.id)\(dark ? "-dark" : "").jpg"))
            wrote += 1
        }
        log("example-shots: wrote \(wrote) (\(dark ? "dark" : "light")) to \(out.path)")
    }

    private static func open(_ names: [String], _ library: Library) async {
        for name in names {
            guard let app = library.examples.first(where: { $0.id == "dev.swiftjsx.\(name)" }) else {
                log("\(name): no such example")
                continue
            }
            for attempt in ["first open", "second open"] {
                let start = ContinuousClock.now
                guard let running = await library.open(app) else { log("\(name): didn't open"); break }
                let built = start.duration(to: .now)
                _ = await until { running.runtime.lastCommit != nil || running.runtime.error != nil }
                let rendered = start.duration(to: .now)
                log("\(name) \(attempt): built in \(ms(built))\(running.build.fromCache ? " (cache)" : " (compiled \(running.build.compiledFiles.count) files)"), first render at \(ms(rendered)), error: \(running.runtime.error ?? "none")")
                try? await Task.sleep(for: .seconds(3))
                log("  footprint with it open: \(footprint())")
                if attempt == "first open" { saveScreenshot("open-\(name).png") }
                library.closeRunning()
                try? await Task.sleep(for: .seconds(1))
            }
        }
        log("footprint after closing: \(footprint())")
        try? await Task.sleep(for: .seconds(10))
        log("  10 s later: \(footprint())")
    }

    /// `--gallery`: opens every mini-app in Documents/gallery/<name>/ (manifest.json,
    /// source/, optional seed.json: localStorage to start from, and seed-data.json: records) with empty storage
    /// and screenshots it to Documents/gallery-shots/<name>.png; with a seed, again
    /// as <name>-seeded.png. For evals/agent/gallery.
    private static func gallery(_ library: Library) async {
        let folder = documents.appendingPathComponent("gallery")
        let out = documents.appendingPathComponent("gallery-shots")
        try? FileManager.default.removeItem(at: out)
        try? FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
        let names = ((try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []).sorted()
        for name in names {
            let dir = folder.appendingPathComponent(name)
            guard let app = try? MiniApp.load(from: dir) else { log("gallery: \(name) didn't load"); continue }
            let data = library.storage.dataDirectory(for: app)
            try? FileManager.default.removeItem(at: data)
            GadgetDataStore.forget(data)
            await galleryShot(app, name, library, to: out)
            let seed = try? Data(contentsOf: dir.appendingPathComponent("seed.json"))
            let records = (try? Data(contentsOf: dir.appendingPathComponent("seed-data.json")))
                .flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: [[String: Any]]] }
            if seed != nil || records != nil {
                library.closeRunning()
                try? FileManager.default.removeItem(at: data)
                GadgetDataStore.forget(data)
                try? FileManager.default.createDirectory(at: data, withIntermediateDirectories: true)
                try? seed?.write(to: data.appendingPathComponent("localStorage.json"))
                // Records (useCollection): { type: [{ id?, value }] }, written as the gadget would.
                let store = GadgetDataStore.at(data)
                store.configure(app.manifest)
                for (type, list) in records ?? [:] {
                    for record in list {
                        do { _ = try store.put(type, id: record["id"] as? String, value: record["value"] ?? NSNull()) } catch {
                            log("gallery: \(name) seed \(type): \(error)")
                        }
                    }
                }
                store.save()
                await galleryShot(app, name + "-seeded", library, to: out)
            }
        }
        log("gallery: done (\(names.count) apps), 3D scenes alive after closing: \(SceneStats.alive), footprint \(footprint())")
    }

    private static func galleryShot(_ app: MiniApp, _ name: String, _ library: Library, to out: URL) async {
        guard let running = await library.open(app) else { log("gallery: \(name) didn't open: \(library.alert ?? "")"); return }
        _ = await until { running.runtime.lastCommit != nil || running.runtime.error != nil }
        // Sheet animation, fonts, images and network (weather).
        try? await Task.sleep(for: .seconds(2))
        // Main-thread frames over the last 2 s (animations, 3D syncs), and memory with it open.
        let meter = FrameMeter()
        try? await Task.sleep(for: .seconds(2))
        let frames = meter.stop()
        if let png = running.runtime.screenshot() {
            try? png.write(to: out.appendingPathComponent("\(name).png"))
        }
        log("gallery: \(name) error: \(running.runtime.error ?? "none")")
        log("gallery: \(name) \(frames), footprint \(footprint())")
        if SceneStats.alive > 0 { log("  3D scenes alive with it open: \(SceneStats.alive)") }
        library.closeRunning()
        try? await Task.sleep(for: .seconds(1.2))
    }

    private static func createDemo(_ library: Library) async {
        let before = footprint()
        library.createDemo()
        guard let editor = library.editor else { return }
        let opened = ContinuousClock.now
        _ = await until(timeout: .seconds(30)) { editor.session.runtime?.lastCommit != nil }
        log("create screen: blank app running \(ms(opened.duration(to: .now))) after opening; footprint \(before) → \(footprint())")
        try? await Task.sleep(for: .seconds(2))
        saveScreenshot("create-0.png")
        var index = 0
        while let step = editor.nextStep {
            index += 1
            let start = ContinuousClock.now
            guard let report = await editor.playNext() else { break }
            log("step \(index) \"\(step.prompt)\": \(ms(start.duration(to: .now))) total; \(report.statusLine)")
            for problem in report.typeDiagnostics { log("  \(problem.file):\(problem.line): \(problem.message)") }
            try? await Task.sleep(for: .seconds(2))
            log("  footprint \(footprint()), app error: \(editor.session.runtime?.error ?? "none")")
            saveScreenshot("create-\(index).png")
        }
        if let tree = editor.session.runtime?.viewTree().outline() {
            try? tree.write(to: documents.appendingPathComponent("create-tree.txt"), atomically: true, encoding: .utf8)
        }
        if let png = editor.session.runtime?.screenshot() {
            try? png.write(to: documents.appendingPathComponent("create-guest.png"))
        }
        editor.save()
        try? await Task.sleep(for: .seconds(2))
        log("saved; library has \(library.mine.map(\.manifest.name)); footprint after closing the editor \(footprint())")
        saveScreenshot("create-library.png")
    }

    private static func agentDemo(_ library: Library) async {
        library.demoAgent = true
        defer { library.demoAgent = false }
        library.create()
        guard let editor = library.editor, let agent = editor.agent else { log("agent demo: no agent"); return }
        _ = await until(timeout: .seconds(30)) { editor.session.runtime?.lastCommit != nil }
        for (index, step) in ScriptStep.tipSplitter.enumerated() {
            let start = ContinuousClock.now
            editor.send(step.prompt)
            _ = await until(timeout: .seconds(60)) { agent.isRunning }
            try? await Task.sleep(for: .milliseconds(450))
            if agent.isRunning { saveScreenshot("agent-demo-\(index + 1)-working.png") }
            _ = await until(timeout: .seconds(60)) { !agent.isRunning }
            log("agent demo step \(index + 1): \(ms(start.duration(to: .now))), \(agent.turns.last?.steps ?? 0) model calls, outcome \(agent.turns.last.map { "\($0.outcome)" } ?? "?"), problems \(editor.session.problems.count)")
            try? await Task.sleep(for: .seconds(1.5))
            if let helper = editor.helper {
                let asked = ContinuousClock.now
                _ = await until(timeout: .seconds(20)) { !editor.ideas.isEmpty }
                log("helper (\(helper.model.name)) ideas after \(ms(asked.duration(to: .now))): \(editor.ideas)")
            }
            saveScreenshot("agent-demo-\(index + 1).png")
        }
        editor.close()
    }

    private static func setUpAgent(_ spec: String, _ library: Library) async {
        let parts = spec.split(separator: ":", maxSplits: 1).map(String.init)
        guard parts.count == 2 else { log("agent setup: use provider:model"); return }
        let model: ModelPreset?
        if parts[0] == "anthropic" || parts[0] == "gemini" {
            model = ModelPreset.known.first { $0.provider.id == parts[0] && $0.id == parts[1] }
        } else {
            model = (try? await OpenRouterCatalog.load())?.first { $0.id == parts[1] }
        }
        guard let model else { log("agent setup: no model \(spec)"); return }
        if let key = ProcessInfo.processInfo.environment["SWIFTJSX_AGENT_KEY"], !key.isEmpty {
            if !APIKeys.set(key, for: model.provider.id) { log("agent setup: the Keychain refused the key (\(APIKeys.lastStatus))") }
        } else {
            log("agent setup: no SWIFTJSX_AGENT_KEY in the environment")
        }
        library.agentSettings.model = model
        log("agent setup: \(model.name), key \(APIKeys.has(model.provider.id) ? "in the Keychain" : "missing")")
    }

    private static func agentRun(_ prompt: String, _ library: Library) async {
        guard library.agentReady != nil else { log("agent: not set up (no model or key)"); return }
        library.create()
        guard let editor = library.editor, let agent = editor.agent else { return }
        _ = await until(timeout: .seconds(30)) { editor.session.runtime?.lastCommit != nil }
        let start = ContinuousClock.now
        let outcome = await agent.send(prompt)
        let turn = agent.turns.last
        log("agent \(agent.model.id): \(outcome) in \(ms(start.duration(to: .now))), \(turn?.steps ?? 0) model calls, \(agent.usage.total) tokens (\(agent.usage.cacheRead) cached), $\(String(format: "%.4f", agent.cost))")
        log("  app \(editor.session.app.manifest.name): \(editor.session.app.sources.keys.sorted()), problems \(editor.session.problems.count), error \(editor.session.runtime?.error ?? "none")")
        for problem in editor.session.problems.prefix(3) { log("  " + problem.prefix(300)) }
        for entry in agent.transcript { log("  · \(entry.kind)") }
        try? await Task.sleep(for: .seconds(2))
        saveScreenshot("agent-run.png")
        if let png = editor.session.runtime?.screenshot() { try? png.write(to: documents.appendingPathComponent("agent-guest.png")) }
    }

    private static func agentEval(_ only: Set<String>, _ library: Library) async {
        guard library.agentReady != nil else { log("eval: agent not set up (no model or key)"); return }
        guard let url = Bundle.main.url(forResource: "prompts", withExtension: "json"),
              let prompts = try? EvalPrompt.load(from: url).filter({ only.isEmpty || only.contains($0.id) }) else {
            log("eval: no prompts.json in the app"); return
        }
        let baseline = footprint()
        var passed = 0, cost = 0.0, peak = 0
        log("eval: \(prompts.count) prompts, footprint \(baseline)")
        for prompt in prompts {
            library.create()
            guard let editor = library.editor, let agent = editor.agent else { return }
            _ = await until(timeout: .seconds(30)) { editor.session.runtime?.lastCommit != nil }
            // Memory while it works: sampled every half second.
            let sampler = Task { @MainActor in
                var top = 0
                while !Task.isCancelled {
                    top = max(top, footprintMB())
                    try? await Task.sleep(for: .milliseconds(500))
                }
                return top
            }
            let start = ContinuousClock.now
            let outcome = await agent.send(prompt.prompt)
            await editor.session.settle(quiet: .milliseconds(500), timeout: .seconds(5))
            let elapsed = start.duration(to: .now)
            sampler.cancel()
            let top = await sampler.value
            peak = max(peak, top)
            let failures = await prompt.failures(editor.session, outcome: outcome)
            if failures.isEmpty { passed += 1 }
            cost += agent.cost
            log("\(failures.isEmpty ? "PASS" : "FAIL") \(prompt.id): \(agent.turns.last?.steps ?? 0) calls, \(ms(elapsed)), \(agent.usage.total) tokens, $\(String(format: "%.4f", agent.cost)), peak \(top) MB, after \(footprint())")
            for failure in failures { log("  " + failure.prefix(300)) }
            saveScreenshot("eval-\(prompt.id).png")
            editor.close()
            try? await Task.sleep(for: .seconds(2))
        }
        log("eval: \(passed)/\(prompts.count) passed, $\(String(format: "%.3f", cost)) total, peak \(peak) MB, footprint \(baseline) → \(footprint())")
    }

    private static func cycle(_ count: Int, _ library: Library) async {
        let names = ["todos", "calculator", "notes", "habits"]
        let apps = names.compactMap { name in library.examples.first { $0.id == "dev.swiftjsx.\(name)" } }
        // Once each first, so the cycles measure open/close, not compiling.
        for app in apps {
            await library.open(app)
            library.closeRunning()
        }
        try? await Task.sleep(for: .seconds(2))
        let baseline = footprint()
        log("  before: \(footprint()), \(heapSummary())")
        let start = ContinuousClock.now
        // Closed runtimes should all go away: a leak keeps some alive.
        final class Weak { weak var runtime: JSXRuntime? }
        var closed: [Weak] = []
        for i in 0..<count {
            let app = apps[i % apps.count]
            guard let running = await library.open(app) else { continue }
            _ = await until { running.runtime.lastCommit != nil }
            try? await Task.sleep(for: .milliseconds(300))
            let ref = Weak()
            ref.runtime = running.runtime
            closed.append(ref)
            library.closeRunning()
            if (i + 1) % (count >= 100 ? 20 : 10) == 0 {
                log("  after \(i + 1) cycles: \(footprint()), \(heapSummary()), runtimes alive \(closed.filter { $0.runtime != nil }.count)")
            }
        }
        let elapsed = start.duration(to: .now)
        try? await Task.sleep(for: .seconds(2))
        log("cycle: \(count) open/close in \(ms(elapsed)), footprint \(baseline) → \(footprint())")
        try? await Task.sleep(for: .seconds(10))
        log("  10 s later: \(footprint()), \(heapSummary()), runtimes alive \(closed.filter { $0.runtime != nil }.count)")
    }

    /// malloc's bytes in use and held (all zones), and the thread count: in-use
    /// that keeps rising is a leak; held well above in-use is the allocator
    /// keeping freed pages.
    static func heapSummary() -> String {
        var stats = malloc_statistics_t()
        malloc_zone_statistics(nil, &stats)
        var threads: thread_act_array_t?
        var threadCount: mach_msg_type_number_t = 0
        if task_threads(mach_task_self_, &threads, &threadCount) == KERN_SUCCESS, let threads {
            for i in 0..<Int(threadCount) { mach_port_deallocate(mach_task_self_, threads[i]) }
            vm_deallocate(mach_task_self_, vm_address_t(UInt(bitPattern: threads)), vm_size_t(Int(threadCount) * MemoryLayout<thread_t>.stride))
        }
        return "malloc in use \(stats.size_in_use >> 20) MB of \(stats.size_allocated >> 20) MB, threads \(threadCount)"
    }

    // MARK: gadg.at

    /// `--open-link` and `--install-link`, signed in or not.
    private static func gadgatLinks(values: (String) -> [String], args: [String], _ library: Library) async throws {
        let account = library.account
        if let text = values("--open-link").first, let url = URL(string: text) {
            library.openLink(url)
            try? await Task.sleep(for: .seconds(4))
            saveScreenshot("gadgat-open-link.png")
            log("gadgat: opened \(text): sheet \(library.gadgetSheet != nil), account \(library.showAccount)")
        }
        if let text = values("--install-link").first, let url = URL(string: text), let link = GadgetLink(url: url) {
            let start = ContinuousClock.now
            guard case .gadget(let remote) = try await account.lookup(link) else { log("gadgat: \(text) needs access"); return }
            let app = try await account.install(remote)
            log("gadgat: installed \(app.manifest.name) (\(app.id)) from \(text) in \(ms(start.duration(to: .now))), signed in: \(account.isSignedIn)")
            library.gadgetSheet = nil
            library.reload()
            if let running = await library.open(app) {
                _ = await until { running.runtime.lastCommit != nil || running.runtime.error != nil }
                try? await Task.sleep(for: .seconds(2))
                log("gadgat: opened \(app.manifest.name), error: \(running.runtime.error ?? "none")")
                saveScreenshot("gadgat-installed-public.png")
            }
        }
    }

    private static func gadgat(_ dev: URL?, values: (String) -> [String], args: [String], _ library: Library) async {
        let account = library.account
        do {
            var start = ContinuousClock.now
            if let dev {
                try await account.useDevNetwork(dev)
                let login = values("--atproto-login")
                if login.isEmpty {
                    // Signed out: what anyone can do (public gadgets). The Keychain outlives the app.
                    await account.logout()
                    log("gadgat: signed out on the dev network")
                    try await gadgatLinks(values: values, args: args, library)
                    return
                }
                guard login.count == 2 else { log("gadgat: --atproto-login <handle> <password>"); return }
                try await account.devLogin(login[0], password: login[1])
            } else {
                // The session from the Keychain (signed in on the Account screen).
                guard await until(timeout: .seconds(20), { account.isSignedIn && !account.refreshing && account.handle != nil }) else {
                    log("gadgat: not signed in (sign in on the Account screen first)")
                    return
                }
            }
            log("gadgat: signed in as @\(account.handle ?? "?") (\(account.did ?? "?")) in \(ms(start.duration(to: .now)))")
            log("gadgat: groups \(account.audiences.map(\.skey)), requests \(account.requests.count), shared with me \(account.shared.map(\.manifest.name)), updates \(account.updates.count)")

            if args.contains("--show-groups") {
                _ = await until(timeout: .seconds(30)) { !account.groups.isEmpty }
                log("gadgat: atmosphere groups \(account.groups.map { "\($0.name) (\($0.namespace.rawValue), gadgets: \(account.groupHasGadgets[$0.did] == true), members: \(account.groupMembers[$0.did]?.count ?? 0))" })")
                let group = account.groups.first { account.groupHasGadgets[$0.did] == true && $0.profile.banner != nil } ?? account.groups.first
                if let name = values("--publish-group").first, let group,
                   let example = library.examples.first(where: { $0.id == "dev.swiftjsx.\(name)" }) {
                    var copy = example
                    copy.manifest.id = "local.\(name)-group"
                    try library.storage.install(copy)
                    library.reload()
                    start = .now
                    let link = try await account.publish(copy, to: group, preview: nil, shareData: GadgetSheet.keepsData(copy.manifest))
                    log("gadgat: published \(copy.manifest.name) for \(group.name) in \(ms(start.duration(to: .now))): \(link.url.absoluteString)")
                    // Open it in the group (useGroup), with a book and a meeting for the club.
                    let store = GadgetDataStore.at(library.storage.dataDirectory(for: copy))
                    if name == "bookclub", store.items("book").isEmpty {
                        let other = account.groupMembers[group.did]?.first { $0.did != account.did }?.did ?? (account.did ?? "me")
                        let book = try store.put("book", value: ["title": "The Left Hand of Darkness", "author": "Ursula K. Le Guin",
                                                                 "pickedBy": other, "startedAt": GadgetDataStore.timestamp(Date().addingTimeInterval(-9 * 86400))])
                        let myKey = account.did.map { String($0.filter { $0.isASCII && ($0.isLetter || $0.isNumber) }.suffix(40)) } ?? "me"
                        _ = try store.put("progress", id: "\(book.id)-\(myKey)",
                                          value: ["bookId": book.id, "percent": 40])
                        let meetingAt = GadgetDataStore.timestamp(Date().addingTimeInterval(5 * 86400))
                        _ = try store.put("meeting", id: "next", value: ["at": meetingAt, "place": "Powell's, the Rose Room"])
                    }
                    log("gadgat: \(copy.manifest.name)'s group: \(store.group?["name"] as? String ?? "none"), members \((store.group?["members"] as? [[String: Any]])?.compactMap { $0["handle"] as? String } ?? [])")
                    if let running = await library.open(copy) {
                        _ = await until { running.runtime.lastCommit != nil || running.runtime.error != nil }
                        try? await Task.sleep(for: .seconds(3))
                        log("gadgat: opened \(copy.manifest.name), error: \(running.runtime.error ?? "none")")
                        saveScreenshot("gadgat-group-gadget.png")
                        library.closeRunning()
                        try? await Task.sleep(for: .seconds(1))
                    }
                }
                try? await Task.sleep(for: .seconds(2))
                saveScreenshot("gadgat-groups.png")
                if let group {
                    library.groupPath = [group]
                    try? await Task.sleep(for: .seconds(3))
                    saveScreenshot("gadgat-group.png")
                }
            }

            let publish = values("--publish")
            if publish.count >= 2, let example = library.examples.first(where: { $0.id == "dev.swiftjsx.\(publish[0])" }) {
                var copy = example
                copy.manifest.id = "local.\(publish[0])-demo"
                try library.storage.install(copy)
                library.reload()
                // The publish sheet takes a fresh picture of it; publish that.
                try? FileManager.default.removeItem(at: GadgetMeta.previewURL(library.storage, copy.id))
                library.publishTakesPicture = true
                library.publishing = copy
                try? await Task.sleep(for: .seconds(2))
                saveScreenshot("gadgat-taking-picture.png")
                _ = await until(timeout: .seconds(20)) { FileManager.default.fileExists(atPath: GadgetMeta.previewURL(library.storage, copy.id).path) }
                try? await Task.sleep(for: .seconds(2))
                saveScreenshot("gadgat-publish-sheet.png")
                library.publishing = nil
                try? await Task.sleep(for: .seconds(1))
                let preview = try? Data(contentsOf: GadgetMeta.previewURL(library.storage, copy.id))
                start = .now
                let (link, undelivered) = try await account.publish(copy, audienceName: publish[1], people: Array(publish.dropFirst(2)), message: "made this for you", preview: preview)
                log("gadgat: preview \(preview.map { "\($0.count / 1024) KB" } ?? "none")")
                log("gadgat: published \(copy.manifest.name) to \(publish[1]) in \(ms(start.duration(to: .now))): \(link.url.absoluteString)\(undelivered.isEmpty ? "" : ", not notified: \(undelivered)")")
                // Blob privacy on this PDS: the public endpoint mustn't serve the source.
                if let gadgets = account.gadgets, let remote = try? await gadgets.fetch(link) {
                    let pds = try await account.resolver.pds(link.repo)
                    var url = URLComponents(url: pds.appendingPathComponent("xrpc/com.atproto.sync.getBlob"), resolvingAgainstBaseURL: false)!
                    url.queryItems = [URLQueryItem(name: "did", value: link.repo), URLQueryItem(name: "cid", value: remote.sourceCID)]
                    let (body, response) = try await URLSession.shared.data(from: url.url!)
                    let status = (response as? HTTPURLResponse)?.statusCode ?? 0
                    log("gadgat: public sync.getBlob for the source on \(pds.host ?? "?"): \(status) \(String(decoding: body.prefix(120), as: UTF8.self))\(status == 200 ? "  PRIVACY FAILURE" : "")")
                }
            }
            if let name = values("--publish-public").first, let example = library.examples.first(where: { $0.id == "dev.swiftjsx.\(name)" }) {
                var copy = example
                copy.manifest.id = "local.\(name)-public"
                try library.storage.install(copy)
                library.reload()
                start = .now
                if await account.publicPublishingNeedsSignIn(), let handle = account.handle {
                    let login = values("--atproto-login")
                    try await account.devLogin(handle, password: login.count == 2 ? login[1] : "")
                    log("gadgat: signed in again for public gadgets in \(ms(start.duration(to: .now)))")
                }
                start = .now
                let link = try await account.publishPublicly(copy, preview: nil)
                log("gadgat: published \(copy.manifest.name) for everyone in \(ms(start.duration(to: .now))): \(link.url.absoluteString)")
                // Again: a new version at the same link.
                let again = try await account.publishPublicly(copy, preview: nil)
                log("gadgat: republished at the same link: \(again == link)")
                // As anyone: no account.
                let anyone = PublicGadgets(resolver: account.resolver)
                let remote = try await anyone.fetch(link)
                let (app, _) = try await anyone.download(remote)
                log("gadgat: read back signed out: \(remote.manifest.name), \(app.sources.count) files, install id \(remote.installID), version \(remote.version.uri)")
                let listed = try await anyone.gadgets(by: link.did)
                log("gadgat: \(listed.count) public gadget(s) by \(account.name(link.did)): \(listed.map(\.manifest.name))")
            }
            if let name = values("--share-gadget").first, let example = library.examples.first(where: { $0.id == "dev.swiftjsx.\(name)" }) {
                var copy = example
                copy.manifest.id = "local.\(name)-share"
                if !library.mine.contains(where: { $0.id == copy.id }) { try library.storage.install(copy) }
                library.reload()
                library.publishing = library.mine.first { $0.id == copy.id } ?? copy
                log("gadgat: share sheet for \(copy.manifest.name)")
            }
            try await gadgatLinks(values: values, args: args, library)
            if let text = values("--request-access").first, let url = URL(string: text) {
                library.openLink(url)
                if case .needsAccess(let link)? = try? await account.lookup(GadgetLink(url: url)!) {
                    try await account.requestAccess(link, message: "may I?")
                    log("gadgat: not a member of \(link.audience); asked \(account.name(link.did)) for access")
                } else {
                    log("gadgat: \(text) is readable already")
                }
                try? await Task.sleep(for: .seconds(2))
                saveScreenshot("gadgat-link.png")
                library.gadgetSheet = nil
            }
            if args.contains("--approve-requests") {
                for request in account.requests {
                    await account.approve(request)
                    log("gadgat: let \(account.name(request.author)) into \(request.space.skey)")
                }
            }
            if args.contains("--install-shared") {
                saveScreenshot("gadgat-shared.png")
                if let first = account.shared.first {
                    library.gadgetSheet = .gadget(first)
                    try? await Task.sleep(for: .seconds(2))
                    saveScreenshot("gadgat-install-sheet.png")
                    library.gadgetSheet = nil
                    try? await Task.sleep(for: .seconds(1))
                }
                for gadget in account.shared {
                    start = .now
                    let app = try await account.install(gadget)
                    log("gadgat: installed \(app.manifest.name) (\(app.id), \(app.sources.count) files, pinned \(gadget.cid.prefix(12))…) in \(ms(start.duration(to: .now)))")
                }
                library.reload()
                if let first = library.installed.first, let running = await library.open(first) {
                    _ = await until { running.runtime.lastCommit != nil || running.runtime.error != nil }
                    log("gadgat: opened \(first.manifest.name), error: \(running.runtime.error ?? "none")")
                    try? await Task.sleep(for: .seconds(2))
                    saveScreenshot("gadgat-installed-open.png")
                    library.closeRunning()
                }
            }
            if let error = account.error { log("gadgat: account error: \(error)") }
        } catch {
            log("gadgat: failed: \(error)")
        }
    }

    // MARK: -

    private static var documents: URL { URL.documentsDirectory }
    private static var logURL: URL { documents.appendingPathComponent("host.log") }

    /// Widget timelines: how long rendering took, and what the widget
    /// extension measured about itself (add the gadg.at widget first).
    private static func widgets(_ library: Library) async {
        guard library.widgets.shelf != nil else { return log("widgets: no App Group in this build (see README)") }
        await library.widgets.finish()
        if let run = library.widgets.lastRun {
            log("widgets: rendered \(run.timelines) timelines for \(run.apps) gadgets in \(String(format: "%.2f", run.seconds)) s, errors: \(run.errors)")
        }
        // The reload makes the extension draw again and report.
        try? await Task.sleep(for: .seconds(10))
        log("widgets: extension \(library.widgets.extensionReport.map { "\($0)" } ?? "hasn't run (no gadg.at widget on the Home Screen?)")")
    }

    /// The activity as the extension draws it (Lock Screen banner, then the
    /// Dynamic Island's compact halves), saved as Documents/live-activity.png.
    @MainActor static func saveActivityPicture(_ content: LiveActivityContent) {
        let picture = VStack(spacing: 24) {
            StaticTreeView(content.lockScreen)
                .padding(16)
                .frame(width: 370)
                .background(Color(white: 0.92), in: RoundedRectangle(cornerRadius: 24))
            HStack {
                if let leading = content.compactLeading { StaticTreeView(leading) }
                Spacer(minLength: 120)
                if let trailing = content.compactTrailing { StaticTreeView(trailing) }
            }
            .padding(.horizontal, 14).frame(width: 250, height: 37)
            .background(.black, in: Capsule())
            .environment(\.colorScheme, .dark)
        }
        .padding(20)
        .background(.white)
        let renderer = ImageRenderer(content: picture)
        renderer.scale = 3
        if let data = renderer.uiImage?.pngData() {
            try? data.write(to: logURL.deletingLastPathComponent().appendingPathComponent("live-activity.png"))
        }
    }

    static func log(_ line: String) {
        print("HOST \(line)")
        let text = ((try? String(contentsOf: logURL, encoding: .utf8)) ?? "") + line + "\n"
        try? text.write(to: logURL, atomically: true, encoding: .utf8)
    }

    private static func until(timeout: Duration = .seconds(15), _ condition: () -> Bool) async -> Bool {
        let deadline = ContinuousClock.now + timeout
        while !condition() {
            if ContinuousClock.now > deadline { return false }
            try? await Task.sleep(for: .milliseconds(10))
        }
        return true
    }

    /// The whole window (host UI and the app in it).
    private static func saveScreenshot(_ name: String) {
        try? windowPNG()?.write(to: documents.appendingPathComponent(name))
    }

    private static func windowPNG() -> Data? {
        guard let window = UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene }).first?.keyWindow else { return nil }
        return UIGraphicsImageRenderer(bounds: window.bounds).image { _ in
            window.drawHierarchy(in: window.bounds, afterScreenUpdates: true)
        }.pngData()
    }

    static func ms(_ d: Duration) -> String { "\(Int((d / .milliseconds(1)).rounded())) ms" }

    static func footprintMB() -> Int {
        var info = task_vm_info_data_t()
        var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<natural_t>.size)
        let result = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count) }
        }
        return result == KERN_SUCCESS ? Int(info.phys_footprint >> 20) : 0
    }

    static func footprint() -> String {
        var info = task_vm_info_data_t()
        var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<natural_t>.size)
        let result = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count) }
        }
        return result == KERN_SUCCESS ? "\(info.phys_footprint >> 20) MB" : "?"
    }
}

/// Counts display frames on the main thread: the frame rate, and hitches
/// (frames that took more than 1.5 refresh intervals).
@MainActor
final class FrameMeter: NSObject {
    private var link: CADisplayLink?
    private var times: [CFTimeInterval] = []

    override init() {
        super.init()
        let link = CADisplayLink(target: self, selector: #selector(tick(_:)))
        link.add(to: .main, forMode: .common)
        self.link = link
    }

    @objc private func tick(_ link: CADisplayLink) { times.append(link.timestamp) }

    func stop() -> String {
        link?.invalidate()
        link = nil
        guard let first = times.first, let last = times.last, times.count > 2 else { return "no frames" }
        let gaps = zip(times.dropFirst(), times).map { $0 - $1 }
        let typical = gaps.sorted()[gaps.count / 2]
        let hitches = gaps.filter { $0 > typical * 1.5 }.count
        return String(format: "%.0f fps, %d hitches", Double(times.count - 1) / (last - first), hitches)
    }
}
