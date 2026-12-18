import Foundation
import SwiftUI
import Testing
@testable import SwiftJSX
@testable import SwiftJSXAgent
import SwiftJSXCompiler
import SwiftJSXHost

/// Widgets rendered ahead of time: the host runs a gadget's widget in its
/// sandbox, writes the trees, and the extension draws them with no JavaScript.
@MainActor
@Suite(.serialized) struct WidgetTests {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent("SwiftJSXWidgets-\(UUID().uuidString)")

    @Test func theTodosWidgetShowsWhatsDueToday() async throws {
        let app = try MiniApp.load(from: MiniAppTests.folder.appendingPathComponent("todos"))
        #expect(app.manifest.widgets.map(\.id) == ["today"])
        let storage = HostStorage(root: root)
        let compiler = GuestCompiler(mode: .production, cacheDirectory: storage.buildCache)
        let start = ContinuousClock.now
        let small = try await WidgetRenderer.render(app, widget: "today", family: "small", compiler: compiler, storage: storage)
        let elapsed = ContinuousClock.now - start
        // Now, and midnight (when what's due changes).
        #expect(small.entries.count == 2)
        #expect(small.entries[1].date == Calendar.current.startOfDay(for: Date().addingTimeInterval(86400)))
        // Tomorrow the sprint demo is due too.
        #expect(small.entries[1].tree.allText.contains("4"), "\(small.entries[1].tree.allText)")
        let text = small.entries[0].tree.allText
        // The seed: two todos due today and one overdue.
        #expect(text.contains("Today") && text.contains("3"), "\(text)")
        #expect(text.contains("1 more"), "\(text)")
        let large = try await WidgetRenderer.render(app, widget: "today", family: "large", compiler: compiler, storage: storage)
        #expect(large.entries[0].tree.allText.contains("Buy groceries"))
        #expect(!large.entries[0].tree.allText.contains("1 more"))
        print("todos widget: first render \(elapsed) (build + run)")
    }

    @Test func aWidgetReadsTheGadgetsOwnStorage() async throws {
        let app = MiniApp(manifest: MiniAppManifest(id: "dev.test.counter", name: "Counter",
                                                    widgets: [WidgetDeclaration(id: "count", title: "Count")]),
                          sources: ["App.tsx": """
                          import { Text } from "swiftjsx";
                          export default function App() {
                            localStorage.setItem("count", "41");
                            return <Text>set</Text>;
                          }
                          export const widgets = {
                            count: ({ family }: { family: string }) => <Text>{`count ${localStorage.getItem("count") ?? "none"} ${family}`}</Text>,
                          };
                          """])
        let storage = HostStorage(root: root)
        let compiler = GuestCompiler(mode: .production)
        let before = try await WidgetRenderer.render(app, widget: "count", family: "small", compiler: compiler, storage: storage)
        #expect(before.entries.first?.tree.allText == ["count none small"])

        let running = try await RunningMiniApp.launch(app, compiler: compiler, storage: storage)
        #expect(await eventually { running.runtime.texts().contains("set") })
        running.close()

        let after = try await WidgetRenderer.render(app, widget: "count", family: "medium", compiler: compiler, storage: storage)
        #expect(after.entries.first?.tree.allText == ["count 41 medium"])
    }

    @Test func aTimelineGivesOneTreePerEntry() async throws {
        let app = MiniApp(manifest: MiniAppManifest(id: "dev.test.clock", name: "Clock",
                                                    widgets: [WidgetDeclaration(id: "hours", title: "Hours", families: ["small", "medium"])]),
                          sources: ["App.tsx": """
                          import { Text, VStack } from "swiftjsx";
                          export default function App() { return <Text>app</Text>; }
                          export const widgets = {
                            hours: {
                              render: ({ label, date }: { label: string; date: Date }) => (
                                <VStack><Text>{label}</Text><Text>{String(date.getTime() % 1000)}</Text></VStack>
                              ),
                              timeline: async ({ now }: { now: Date }) => {
                                await new Promise((resolve) => setTimeout(resolve, 20));
                                const base = Math.floor(now.getTime() / 1000) * 1000;
                                return [2, 0, 1].map((h) => ({ date: base + h * 3600_000, props: { label: `+${h}h` } }));
                              },
                            },
                          };
                          """])
        let timeline = try await WidgetRenderer.render(app, widget: "hours", family: "small", compiler: GuestCompiler(mode: .production),
                                                       storage: HostStorage(root: root))
        #expect(timeline.entries.map { $0.tree.allText.first } == ["+0h", "+1h", "+2h"], "\(timeline.entries.map { $0.tree.outline() })")
        let gaps = zip(timeline.entries.dropFirst(), timeline.entries).map { $0.date.timeIntervalSince($1.date) }
        #expect(gaps == [3600, 3600])
        #expect(timeline.entries.allSatisfy { $0.tree.props["widgetDate"] == nil })
    }

    @Test func aMissingWidgetSaysWhatToExport() async throws {
        let app = MiniApp(manifest: MiniAppManifest(id: "dev.test.nowidget", name: "No widget",
                                                    widgets: [WidgetDeclaration(id: "today", title: "Today")]),
                          sources: ["App.tsx": "export default function App() { return null; }\n"])
        await #expect {
            try await WidgetRenderer.render(app, widget: "today", family: "small", compiler: GuestCompiler(mode: .production), storage: HostStorage(root: root))
        } throws: { error in
            String(describing: error).contains("export const widgets = { today:")
        }
        await #expect(throws: WidgetRenderError.self) {
            try await WidgetRenderer.render(app, widget: "other", family: "small", compiler: GuestCompiler(mode: .production), storage: HostStorage(root: root))
        }
    }

    @Test func widgetDeclarationsAreChecked() throws {
        let json = #"{ "id": "dev.test.w", "name": "W", "widgets": [{ "id": "a b", "title": "", "families": ["huge"] }, { "id": "ok", "title": "OK", "families": ["small"] }, { "id": "ok", "title": "Again", "families": ["large"] }] }"#
        let manifest = try JSONDecoder().decode(MiniAppManifest.self, from: Data(json.utf8))
        let problems = manifest.problems()
        #expect(problems.count == 4, "\(problems)")
        #expect(problems.contains { $0.contains("\"a b\" must be an identifier") })
        #expect(problems.contains { $0.contains("family \"huge\"") })
        #expect(problems.contains { $0.contains("declared twice") })
        // No widgets: the key stays out of manifest.json.
        let plain = try JSONEncoder().encode(MiniAppManifest(id: "dev.test.plain", name: "Plain"))
        #expect(!String(decoding: plain, as: UTF8.self).contains("widgets"))
    }

    @Test func aTreeDrawsTheSameWithoutARuntime() async throws {
        let build = try await GuestCompiler(mode: .production).build(files: ["main.tsx": """
        import { render, VStack, HStack, Text, Image, Spacer } from "swiftjsx";
        render(
          <VStack alignment="leading" spacing={8} padding={12} background="orange">
            <HStack><Image systemName="flame.fill" foregroundStyle="white" /><Text font="headline" bold>Streak {12}</Text><Spacer /></HStack>
            <Text font="caption" foregroundStyle="secondary" lineLimit={1}>days in a row</Text>
          </VStack>
        );
        """], entry: "main.tsx")
        let tree = try await JSXRuntime.renderHeadless(app: try #require(build.bundle))
        // Rebuilt as nodes, it's the same tree.
        #expect(Node.rebuilt(from: tree).snapshot() == tree)
        // Through JSON, as the extension reads it.
        let decoded = try JSONDecoder().decode(ViewTreeNode.self, from: JSONEncoder().encode(tree))
        #expect(decoded == tree)
        let renderer = ImageRenderer(content: StaticTreeView(decoded).frame(width: 170, height: 170))
        let image = try #require(renderer.cgImage)
        #expect(image.width == 170 && image.height == 170)
        #expect(Self.hasOrange(image))
    }

    @Test func aWidgetButtonCompletesATodo() async throws {
        let app = try MiniApp.load(from: MiniAppTests.folder.appendingPathComponent("todos"))
        let storage = HostStorage(root: root)
        let compiler = GuestCompiler(mode: .production, cacheDirectory: storage.buildCache)
        let before = try await WidgetRenderer.render(app, widget: "today", family: "large", compiler: compiler, storage: storage)
        let tree = try #require(before.entries.first?.tree)
        // Each circle is a button naming the action and the todo.
        let buttons = tree.all(where: { $0.type == "Button" })
        #expect(buttons.count == 3)
        guard case .object(let intent) = buttons[0].props["intent"], case .string("complete") = intent["action"],
              case .object(let args) = intent["args"], case .string(let id) = args["id"] else {
            Issue.record("no intent on \(buttons[0].props)"); return
        }
        #expect(tree.allText.contains("3"))

        let start = ContinuousClock.now
        try await WidgetRenderer.perform(app, widget: "today", action: "complete", argsJSON: #"{"id":"\#(id)"}"#,
                                         compiler: compiler, storage: storage)
        print("widget action: \(ContinuousClock.now - start) (build + run)")
        let after = try await WidgetRenderer.render(app, widget: "today", family: "large", compiler: compiler, storage: storage)
        let text = try #require(after.entries.first?.tree.allText)
        #expect(text.contains("2") && !text.contains("3"), "\(text)")
        #expect(after.entries[0].tree.all(where: { $0.type == "Button" }).count == 2)

        // An action the widget doesn't have is an error, not a crash.
        await #expect(throws: WidgetRenderError.self) {
            try await WidgetRenderer.perform(app, widget: "today", action: "nope", compiler: compiler, storage: storage)
        }
    }

    @Test func widgetButtonsDrawThroughTheHostsBuilder() async throws {
        let build = try await GuestCompiler(mode: .production).build(files: ["main.tsx": """
        import { render, WidgetButton, Button, Text } from "swiftjsx";
        render(<>
          <WidgetButton intent={{ action: "bump", args: { by: 2 } }} title="Bump" />
          <Button title="Plain" onPress={() => {}} />
        </>);
        """], entry: "main.tsx")
        let tree = try await JSXRuntime.renderHeadless(app: try #require(build.bundle))
        var seen: [[String: Any]] = []
        let view = StaticTreeView(tree) { intent, label in
            seen.append(intent)
            return AnyView(label)
        }
        _ = ImageRenderer(content: view.frame(width: 170, height: 170)).cgImage
        #expect(seen.count == 1)
        #expect(seen.first?["action"] as? String == "bump")
        #expect((seen.first?["args"] as? [String: Any])?["by"] as? Double == 2)
    }

    // MARK: Shortcuts actions

    @Test func shortcutsActionsRunInTheGadgetsStorage() async throws {
        let app = try MiniApp.load(from: MiniAppTests.folder.appendingPathComponent("todos"))
        #expect(app.manifest.actions.map(\.id) == ["add", "today"])
        #expect(app.manifest.problems().isEmpty)
        let storage = HostStorage(root: root.appendingPathComponent("actions"))
        let compiler = GuestCompiler(mode: .production, cacheDirectory: storage.buildCache)
        let start = ContinuousClock.now
        let today = try await ActionRunner.run(app, action: "today", compiler: compiler, storage: storage)
        print("action: \(ContinuousClock.now - start) (build + run)")
        #expect(today.hasPrefix("3 due today:"), "\(today)")
        let added = try await ActionRunner.run(app, action: "add", input: "Buy milk", compiler: compiler, storage: storage)
        #expect(added == "Added “Buy milk” to the Inbox.")
        // Saved: the app (and its widget) see it.
        let running = try await RunningMiniApp.launch(app, compiler: compiler, storage: storage)
        #expect(await eventually { running.runtime.texts().contains("Inbox") })
        running.close()
        let widget = try await WidgetRenderer.render(app, widget: "today", family: "large", compiler: compiler, storage: storage)
        #expect(!widget.entries[0].tree.allText.contains("Buy milk"), "added to the Inbox with no due date")
        let inbox = try await ActionRunner.run(app, action: "today", compiler: compiler, storage: storage)
        #expect(inbox == today)

        await #expect(throws: ActionError.self) {
            try await ActionRunner.run(app, action: "nope", compiler: compiler, storage: storage)
        }
        var broken = app
        broken.manifest.actions.append(ActionDeclaration(id: "missing", title: "Missing"))
        do {
            _ = try await ActionRunner.run(broken, action: "missing", compiler: compiler, storage: storage)
            Issue.record("expected an error")
        } catch {
            #expect("\(error)".contains("must export the action"), "\(error)")
        }
        #expect(MiniAppManifest(id: "a.b", name: "A", actions: [ActionDeclaration(id: "1x", title: "")]).problems().count == 2)
    }

    @Test func theShelfKeepsTimelinesAndTheIndex() throws {
        let shelf = WidgetShelf(root: root.appendingPathComponent("shelf"))
        let item = WidgetShelf.Item(appID: "dev.test.a", appName: "A", widget: "today", title: "Today", families: ["small"], symbol: "star", color: "blue")
        try shelf.setItems([item])
        #expect(shelf.items() == [item])
        let tree = ViewTreeNode(id: 1, type: "Text", text: "hi", props: [:], frame: nil, children: [])
        try shelf.save(WidgetTimeline(appID: "dev.test.a", widget: "today", family: "small", entries: [.init(date: Date(), tree: tree)]))
        try shelf.save(WidgetTimeline(appID: "dev.test.b", widget: "today", family: "small", entries: [.init(date: Date(), tree: tree)]))
        #expect(shelf.timeline(appID: "dev.test.a", widget: "today", family: "small")?.entries.first?.tree == tree)
        shelf.prune(keeping: ["dev.test.a"])
        #expect(shelf.timeline(appID: "dev.test.b", widget: "today", family: "small") == nil)
        #expect(shelf.timeline(appID: "dev.test.a", widget: "today", family: "small") != nil)
    }

    /// A new gadget goes to the front of the list, and takes over no widget: not one set to
    /// another gadget, not one with nothing chosen, not one whose gadget was deleted.
    @Test func aNewGadgetTakesOverNoWidget() throws {
        let shelf = WidgetShelf(root: root.appendingPathComponent("choices"))
        func item(_ app: String) -> WidgetShelf.Item {
            .init(appID: app, appName: app, widget: "today", title: "Today", families: ["small"], symbol: nil, color: nil)
        }
        try shelf.setItems([item("old")])
        #expect(shelf.choice("old/today") == .item(item("old")))
        #expect(shelf.choice(nil) == .notChosen)
        try shelf.setItems([item("new"), item("old")])
        #expect(shelf.choice("old/today") == .item(item("old")))
        #expect(shelf.choice(nil) == .notChosen)
        try shelf.setItems([item("new")])
        #expect(shelf.choice("old/today") == .gone)
    }

    @Test func theNextRefreshIsWhenATimelineRunsOut() throws {
        let shelf = WidgetShelf(root: root.appendingPathComponent("refresh"))
        let now = Date(timeIntervalSince1970: 1_000_000)
        // Nothing yet: in an hour.
        #expect(shelf.nextRefresh(after: now) == now.addingTimeInterval(3600))
        let tree = ViewTreeNode(id: 1, type: "Text", text: "hi", props: [:], frame: nil, children: [])
        try shelf.setItems([.init(appID: "a", appName: "A", widget: "w", title: "W", families: ["small", "medium"], symbol: "star", color: "blue")])
        func save(_ family: String, _ offsets: [TimeInterval]) throws {
            try shelf.save(WidgetTimeline(appID: "a", widget: "w", family: family,
                                          entries: offsets.map { .init(date: now.addingTimeInterval($0), tree: tree) }))
        }
        try save("small", [0, 1800])
        try save("medium", [0, 2400])
        #expect(shelf.nextRefresh(after: now) == now.addingTimeInterval(1800))
        // Not sooner than 15 minutes, not later than an hour.
        try save("small", [0, 60])
        #expect(shelf.nextRefresh(after: now) == now.addingTimeInterval(900))
        try save("small", [0, 86400])
        try save("medium", [-60])
        #expect(shelf.nextRefresh(after: now) == now.addingTimeInterval(3600))
    }

    // MARK: Expressive widgets

    /// A widget with everything a widget can't draw by itself: a canvas, shader
    /// effects, a photo, and a background to the edges.
    static let poster = MiniApp(
        manifest: MiniAppManifest(id: "dev.test.poster", name: "Poster",
                                  widgets: [WidgetDeclaration(id: "poster", title: "Poster", families: ["small", "medium"])]),
        sources: ["App.tsx": """
        import { VStack, HStack, ZStack, Text, Canvas, Circle, Image, Spacer, WidgetButton, MeshGradient, defineWidgets, type WidgetProps } from "swiftjsx";
        export default function App() { return <Text>app</Text>; }
        function Poster({ step = 0 }: WidgetProps<{ step?: number }>) {
          return (
            <VStack alignment="leading" spacing={6} frame={{ maxWidth: "infinity", maxHeight: "infinity", alignment: "topLeading" }}>
              <Canvas frame={{ height: 40 }} draw={(ctx, size) => {
                ctx.fillStyle = "#ff0000";
                ctx.fillRect(0, 0, size.width / 2, size.height);
                ctx.fillStyle = "#00ff00";
                ctx.fillRect(size.width / 2, 0, size.width / 2, size.height);
              }} />
              <HStack>
                <Circle fill={{ gradient: ["#f472b6", "#818cf8"] }} frame={{ width: 50, height: 50 }} effect={[{ type: "pixelate", size: 8 }, { type: "glow", color: "white", radius: 6 }]} />
                <ZStack effect={{ type: "posterize", levels: 3 }} background="orange">
                  <WidgetButton intent={{ action: "go" }} title="Go" />
                </ZStack>
              </HStack>
              <Text font="headline" foregroundStyle="white">{`Step ${step}`}</Text>
            </VStack>
          );
        }
        export const widgets = defineWidgets({
          poster: {
            render: Poster,
            background: () => <ZStack effect={{ type: "noise", amount: 0.2 }}><MeshGradient colors={["#0000ff", "#2000ff", "#0020ff"]} animated /></ZStack>,
            timeline: ({ now }) => [0, 1, 2].map((step) => ({ date: new Date(now.getTime() + step * 3600_000), props: { step } })),
            actions: { go: () => {} },
          },
        });
        """])

    @Test func aWidgetDrawsCanvasesEffectsAndABackground() async throws {
        let storage = HostStorage(root: root.appendingPathComponent("poster"))
        let compiler = GuestCompiler(mode: .production)
        #expect(Self.poster.manifest.problems().isEmpty)
        let start = ContinuousClock.now
        let timeline = try await WidgetRenderer.render(Self.poster, widget: "poster", family: "small", compiler: compiler, storage: storage)
        print("poster widget: \(ContinuousClock.now - start) (build + run + pictures)")
        #expect(timeline.entries.count == 3)
        // As the extension reads it.
        let data = try JSONEncoder().encode(timeline)
        print("poster timeline: \(data.count / 1024) KB")
        let read = try JSONDecoder().decode(WidgetTimeline.self, from: data)
        let entry = read.entries[1]
        #expect(entry.tree.props["frame"] == nil && entry.tree.props["widgetIndex"] == nil)
        #expect(entry.margins == nil)
        #expect(entry.tree.allText.contains("Step 1"))
        // The circle and the background are pictures; the view with a button isn't.
        func stills(_ tree: ViewTreeNode?) -> [String] { tree?.all(where: { $0.props["effectStill"] != nil }).map(\.type) ?? [] }
        #expect(stills(entry.tree) == ["Circle"])
        #expect(stills(entry.background) == ["ZStack"])
        // The same in every entry: stored once, light and dark.
        #expect((2...4).contains(read.images?.count ?? 0), "\(read.images?.count ?? 0)")

        let picture = try Pixels(entry, read.images, size: 158)
        // Canvas: red on the left, green on the right, inside the margins.
        #expect(picture.at(40, 30).isNear(255, 0, 0), "\(picture.at(40, 30))")
        #expect(picture.at(118, 30).isNear(0, 255, 0), "\(picture.at(118, 30))")
        // The background reaches the edge, and it's grainy.
        #expect(picture.at(79, 3).b > 150 && picture.at(79, 3).r < 110, "\(picture.at(79, 3))")
        let grain = Set((10..<150).map { picture.at($0, 152).b })
        #expect(grain.count > 5, "no noise on the background: \(grain)")
        // The circle is pixelated: its 8-point blocks are one color inside.
        #expect(picture.at(41, 87) == picture.at(43, 87), "\(picture.at(41, 87)) \(picture.at(43, 87))")
    }

    /// The agent copies the docs' example, so it has to check, draw and work.
    @Test func theDocsExampleWidgetWorks() async throws {
        let page = try #require(Docs.topics["widgets"])
        let code = String(try #require(page.firstMatch(of: /```tsx\n([\s\S]*?)```/)?.output.1))
        var manifest = MiniAppManifest(id: "dev.test.water", name: "Water", widgets: [WidgetDeclaration(id: "today", title: "Today", families: ["small", "medium", "large"])])
        manifest.data = ["day": JSONValue(any: ["type": "object", "required": ["glasses"], "properties": ["glasses": ["type": "integer", "minimum": 0]]] as [String: Any])]
        let session = EditSession(app: MiniApp(manifest: manifest, sources: ["App.tsx": "export default function App() { return null; }\n"]),
                                        storage: HostStorage(root: root.appendingPathComponent("docs-edit")))
        defer { session.close() }
        let source = code + "\nexport default function App() { return <Text>app</Text>; }\n"
        _ = await session.start()
        let report = await session.apply([.write("App.tsx", source)])
        #expect(report.errors.isEmpty, "\(report.summary)")

        let app = MiniApp(manifest: manifest, sources: ["App.tsx": source])
        let storage = HostStorage(root: root.appendingPathComponent("docs"))
        let compiler = GuestCompiler(mode: .production)
        for _ in 0..<5 { try await WidgetRenderer.perform(app, widget: "today", action: "add", compiler: compiler, storage: storage) }
        for (family, size) in [("small", CGSize(width: 158, height: 158)), ("medium", CGSize(width: 338, height: 158))] {
            let timeline = try await WidgetRenderer.render(app, widget: "today", family: family, compiler: compiler, storage: storage)
            let entry = try #require(timeline.entries.first)
            #expect(entry.tree.allText.contains("5"), "\(entry.tree.allText)")
            #expect(entry.background?.all(where: { $0.props["recorded"] != nil }).count == 1)
            #expect(entry.background?.all(where: { $0.props["effectStill"] != nil }).count == 1)
            #expect(Toolbox.widgetImage(entry, images: timeline.images, width: size.width, height: size.height, scale: 3) != nil)
        }
    }

    /// In the background iOS doesn't let an app use the GPU: pictures already made are kept,
    /// and what has none draws without its effect (never as nothing, never with a shader).
    @Test func effectPicturesAreKeptInTheBackground() async throws {
        let storage = HostStorage(root: root.appendingPathComponent("background"))
        let compiler = GuestCompiler(mode: .production)
        let first = try await WidgetRenderer.render(Self.poster, widget: "poster", family: "small", compiler: compiler, storage: storage)
        let again = try await WidgetRenderer.render(Self.poster, widget: "poster", family: "small", compiler: compiler, storage: storage,
                                                    previous: first, drawsEffects: false)
        #expect(again.images != nil && again.images == first.images)
        #expect(first.needsPictures == nil && again.needsPictures == nil)
        let without = try await WidgetRenderer.render(Self.poster, widget: "poster", family: "small", compiler: compiler, storage: storage, drawsEffects: false)
        #expect(without.images == nil)
        // The app draws those again when it's opened.
        #expect(without.needsPictures == true)
        let shelf = WidgetShelf(root: root.appendingPathComponent("pictures"))
        try shelf.setItems([.init(appID: "dev.test.poster", appName: "Poster", widget: "poster", title: "Poster", families: ["small"], symbol: nil, color: nil)])
        try shelf.save(without)
        #expect(shelf.needingPictures() == ["dev.test.poster"])
        try shelf.save(again)
        #expect(shelf.needingPictures().isEmpty)
        let picture = try Pixels(without.entries[0], nil, size: 158)
        #expect(picture.at(79, 3).b > 200, "\(picture.at(79, 3))")
    }

    /// A widget's picture, pixel by pixel (points at 1x).
    struct Pixels {
        struct Color: Equatable { var r, g, b: Int
            func isNear(_ r: Int, _ g: Int, _ b: Int) -> Bool { abs(self.r - r) < 45 && abs(self.g - g) < 45 && abs(self.b - b) < 45 }
        }
        let width: Int, height: Int
        var bytes: [UInt8]
        let png: Data?

        @MainActor init(_ entry: WidgetTimeline.Entry, _ images: [String: String]?, size: Double) throws {
            let renderer = ImageRenderer(content: StaticTreeView(entry.tree, images: images)
                .padding(entry.margins == false ? 0 : WidgetTimeline.margin)
                .frame(width: size, height: size)
                .background { if let background = entry.background { StaticTreeView(background, images: images) } else { SwiftUI.Color.white } }
                .clipped())
            let image = try #require(renderer.cgImage)
            (width, height) = (image.width, image.height)
            bytes = [UInt8](repeating: 0, count: width * height * 4)
            let context = CGContext(data: &bytes, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
                                    space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
            context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
            png = NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])
        }

        func at(_ x: Int, _ y: Int) -> Color {
            let i = (y * width + x) * 4
            return Color(r: Int(bytes[i]), g: Int(bytes[i + 1]), b: Int(bytes[i + 2]))
        }
    }

    /// Whether any pixel is clearly orange (the background drew).
    static func hasOrange(_ image: CGImage) -> Bool {
        let width = image.width, height = image.height
        var pixels = [UInt8](repeating: 0, count: width * height * 4)
        let context = CGContext(data: &pixels, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
                                space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        return stride(from: 0, to: pixels.count, by: 4).contains { i in
            pixels[i] > 200 && pixels[i + 1] > 100 && pixels[i + 1] < 190 && pixels[i + 2] < 60
        }
    }
}
