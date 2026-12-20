import Foundation
import Testing
@testable import SwiftJSX
import SwiftJSXCompiler
@testable import SwiftJSXHost

/// A gadget's data (`useCollection`): validated, kept on the phone, merged
/// last-writer-wins across writers, typed in the workspace.
@MainActor
@Suite(.serialized) struct GadgetDataTests {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent("SwiftJSXData-\(UUID().uuidString)")

    nonisolated static let todoType: JSONValue = .object([
        "type": .string("object"),
        "required": .array([.string("title"), .string("done")]),
        "properties": .object([
            "title": .object(["type": .string("string"), "maxLength": .number(200)]),
            "done": .object(["type": .string("boolean")]),
            "due": .object(["type": .string("string"), "format": .string("datetime")]),
        ]),
    ])

    func manifest(_ id: String, lexicons: [String: LexiconAccess] = [:]) -> MiniAppManifest {
        MiniAppManifest(id: id, name: "Data", data: ["todo": Self.todoType], lexicons: lexicons)
    }

    @Test func writesAreValidatedAndMergedLastWriterWins() throws {
        let store = GadgetDataStore.at(root.appendingPathComponent("lww"))
        store.reset()
        store.configure(manifest("local.lww"))
        let item = try store.put("todo", value: ["title": "Milk", "done": false])
        #expect(DataIDs.isRecordKey(item.id) && item.id.count == 13)
        #expect(throws: DataError.self) { try store.put("todo", value: ["title": 3, "done": false]) }
        #expect(throws: DataError.self) { try store.put("todo", value: ["done": false]) }
        #expect(throws: DataError.self) { try store.put("todo", value: ["title": "x", "done": false, "due": "tomorrow"]) }
        #expect(throws: DataError.self) { try store.put("note", value: ["text": "undeclared"]) }

        // Bob edits the same item later; his version wins; then a local edit wins again.
        let later = GadgetDataStore.timestamp(Date().addingTimeInterval(60))
        store.replaceWriter("did:plc:bob", records: ["todo": [item.id: .init(value: .object(["title": .string("Oat milk"), "done": .bool(true)]), updatedAt: later)]], isMe: false)
        #expect(store.items("todo").map(\.value) == [.object(["title": .string("Oat milk"), "done": .bool(true)])])
        #expect(store.items("todo").first?.author == "did:plc:bob")
        try store.put("todo", id: item.id, value: ["title": "Milk", "done": false])
        #expect(store.items("todo").first?.author == GadgetDataStore.me, "a local edit is later than what it saw")
        // A delete is a tombstone that beats everyone's versions it saw.
        try store.remove("todo", id: item.id)
        #expect(store.items("todo").isEmpty)
        #expect(store.pendingWrites().contains { $0.id == item.id && $0.version.deleted == true })
    }

    @Test func aGadgetUsesItsCollectionsAndAnotherRuntimeSeesTheChange() async throws {
        let storage = HostStorage(root: root)
        let app = MiniApp(manifest: manifest("local.todos"), sources: ["App.tsx": """
        import { useCollection, Text, Button, VStack } from "swiftjsx";
        export default function App() {
          const todos = useCollection("todo");
          let error = "";
          try { (todos as any).add({ title: 42 }); } catch (e) { error = String((e as Error).message); }
          return (
            <VStack>
              <Text>{"count " + todos.items.length}</Text>
              {todos.items.map((t) => <Text key={t.id}>{t.value.title + (t.value.done ? " ✓" : "")}</Text>)}
              <Text>{error.includes("Invalid todo") ? "rejected" : "accepted?"}</Text>
              <Button title="Add" onPress={() => todos.add({ title: "Milk", done: false })} />
              <Button title="Done" onPress={() => todos.items[0] && todos.update(todos.items[0].id, { done: true })} />
            </VStack>
          );
        }
        """])
        GadgetDataStore.at(storage.dataDirectory(for: app)).reset()
        let compiler = GuestCompiler(mode: .production, cacheDirectory: storage.buildCache)
        defer { compiler.close() }
        let first = try await RunningMiniApp.launch(app, compiler: compiler, storage: storage)
        let second = try await RunningMiniApp.launch(app, compiler: compiler, storage: storage)
        defer { first.close(); second.close() }
        #expect(await eventually { first.runtime.texts().contains("count 0") && first.runtime.texts().contains("rejected") },
                "\(first.runtime.texts()) \(first.runtime.error ?? "")")
        first.runtime.press("Add")
        #expect(await eventually { first.runtime.texts().contains("Milk") })
        #expect(await eventually { second.runtime.texts().contains("Milk") }, "the other runtime hears about it")
        second.runtime.press("Done")
        #expect(await eventually { first.runtime.texts().contains("Milk ✓") })
        // On disk, for the next launch.
        GadgetDataStore.at(storage.dataDirectory(for: app)).save()
        let saved = try String(contentsOf: storage.dataDirectory(for: app).appendingPathComponent("gadget-data.json"), encoding: .utf8)
        #expect(saved.contains("Milk"))
    }

    /// `todos.get(id)` in a component sees a rename. The React Compiler memoizes the call on
    /// the collection object, so the hook must hand out a new one when the items change
    /// (Dinner Party: a renamed dinner kept its old name in its sheet and on the home card).
    @Test func getByIDSeesChangesUnderTheReactCompiler() async throws {
        let storage = HostStorage(root: root)
        let app = MiniApp(manifest: manifest("local.get"), sources: ["App.tsx": """
        import { useCollection, collection, Text, Button, VStack } from "swiftjsx";
        function Title({ id }: { id: string }) {
          const todos = useCollection("todo");
          const todo = todos.get(id);
          return <Text>{"title " + (todo?.value.title ?? "none")}</Text>;
        }
        export default function App() {
          const todos = useCollection("todo");
          const first = todos.items[0];
          return (
            <VStack>
              {first ? <Title id={first.id} /> : <Text>empty</Text>}
              <Button title="Add" onPress={() => collection("todo").add({ title: "Milk", done: false })} />
              <Button title="Rename" onPress={() => first && collection("todo").update(first.id, { title: "Oat milk!" })} />
            </VStack>
          );
        }
        """])
        GadgetDataStore.at(storage.dataDirectory(for: app)).reset()
        let compiler = GuestCompiler(mode: .production, cacheDirectory: storage.buildCache)
        defer { compiler.close() }
        let running = try await RunningMiniApp.launch(app, compiler: compiler, storage: storage)
        defer { running.close() }
        #expect(await eventually { running.runtime.texts().contains("empty") })
        running.runtime.press("Add")
        #expect(await eventually { running.runtime.texts().contains("title Milk") })
        running.runtime.press("Rename")
        #expect(await eventually { running.runtime.texts().contains("title Oat milk!") }, "\(running.runtime.texts())")
    }

    /// `useGroup()`: null until the host says which group, then live (members, who's me),
    /// and kept with the data for the next launch.
    @Test func aGadgetSeesItsGroupLive() async throws {
        let storage = HostStorage(root: root)
        let app = MiniApp(manifest: manifest("local.group"), sources: ["App.tsx": """
        import { useGroup, Text, VStack } from "swiftjsx";
        export default function App() {
          const group = useGroup();
          if (!group) return <Text>no group</Text>;
          return (
            <VStack>
              <Text>{group.name + " · " + group.members.length + " members"}</Text>
              {group.members.map((m) => <Text key={m.did}>{(m.name ?? "@" + m.handle) + (m.isAdmin ? " (admin)" : "") + (m.isMe ? " (me)" : "") + (m.avatar?.startsWith("data:image/jpeg;base64,") ? " (picture)" : "")}</Text>)}
              <Text>{"topics " + group.topics.join(", ")}</Text>
            </VStack>
          );
        }
        """])
        let store = GadgetDataStore.at(storage.dataDirectory(for: app))
        store.reset()
        let compiler = GuestCompiler(mode: .production, cacheDirectory: storage.buildCache)
        defer { compiler.close() }
        let running = try await RunningMiniApp.launch(app, compiler: compiler, storage: storage)
        defer { running.close() }
        #expect(await eventually { running.runtime.texts().contains("no group") }, "\(running.runtime.texts()) \(running.runtime.error ?? "")")

        let picture = ProfilePicture.dataURL(try #require(ProfilePicture.thumbnail(ProfilePictureTests.png(200, 200))))
        func member(_ did: String, _ handle: String, name: String? = nil, admin: Bool = false) -> [String: Any] {
            ["did": did, "handle": handle, "name": name ?? NSNull(), "avatar": name == nil ? NSNull() : picture, "isAdmin": admin]
        }
        store.setGroup(["did": "did:plc:club", "handle": "club.test", "name": "Tuesday Book Club", "description": NSNull(),
                        "topics": ["books", "sci-fi"],
                        "members": [member("did:plc:bob", "bob.test", admin: true), member("did:plc:alice", "alice.test", name: "Alice")]])
        #expect(await eventually { running.runtime.texts().contains("Tuesday Book Club · 2 members") }, "\(running.runtime.texts())")
        #expect(running.runtime.texts().contains("@bob.test (admin)"))
        #expect(running.runtime.texts().contains("Alice (picture)"))
        #expect(running.runtime.texts().contains("topics books, sci-fi"))

        // Someone joins.
        store.setGroup(["did": "did:plc:club", "handle": "club.test", "name": "Tuesday Book Club", "description": NSNull(), "topics": [],
                        "members": [member("did:plc:bob", "bob.test", admin: true), member("did:plc:alice", "alice.test", name: "Alice"),
                                    member("did:plc:carol", "carol.test")]])
        #expect(await eventually { running.runtime.texts().contains("Tuesday Book Club · 3 members") })

        // Kept on disk with the data.
        store.save()
        GadgetDataStore.forget(storage.dataDirectory(for: app))
        let reloaded = GadgetDataStore.at(storage.dataDirectory(for: app))
        #expect(reloaded.group?["name"] as? String == "Tuesday Book Club")
        #expect((reloaded.group?["members"] as? [[String: Any]])?.count == 3)
    }

    @Test func theWorkspaceIsTypedFromTheManifest() async throws {
        let session = EditSession(app: .blank(id: "local.typed"), storage: HostStorage(root: root))
        defer { session.close() }
        await session.start()
        let todo = Self.todoType
        await session.apply([.manifest { $0.data = ["todo": todo]; $0.lexicons = ["community.lexicon.calendar.event": .write] }])
        let good = """
        import { useCollection, Text } from "swiftjsx";
        export default function App() {
          const todos = useCollection("todo");
          const events = useCollection("community.lexicon.calendar.event");
          const add = () => {
            todos.add({ title: "Milk", done: false });
            events.add({ name: "Party", createdAt: new Date().toISOString(), startsAt: new Date().toISOString() });
          };
          return <Text onPress={add}>{todos.items.map((t) => t.value.title).join(", ") + events.items.length}</Text>;
        }
        """
        var report = await session.apply([.write("App.tsx", good)])
        #expect(report.errors.isEmpty, "\(report.summary)")
        let bad = good.replacingOccurrences(of: #"{ title: "Milk", done: false }"#, with: #"{ title: "Milk", finished: false }"#)
        report = await session.apply([.write("App.tsx", bad)])
        #expect(report.errors.contains { $0.message.contains("finished") }, "\(report.summary)")
        // Changing the type in the manifest re-checks files that use it.
        report = await session.apply([.write("App.tsx", good)])
        #expect(report.errors.isEmpty, "\(report.summary)")
        await session.apply([.manifest { m in
            if case .object(var def) = todo, case .object(var properties) = def["properties"] {
                properties["title"] = .object(["type": .string("integer")])
                def["properties"] = .object(properties)
                m.data["todo"] = .object(def)
            }
        }])
        report = await session.apply([])
        #expect(!report.errors.isEmpty, "title is a number now: \(report.summary)")
    }

    @Test func bundledLexiconsValidateAndGenerateTypes() throws {
        let post = try #require(LexiconLibrary.shared.cached("app.bsky.feed.post"))
        var docs = [post]
        for nsid in ["app.bsky.richtext.facet", "app.bsky.embed.images", "com.atproto.repo.strongRef", "com.atproto.label.defs"] {
            docs.append(try #require(LexiconLibrary.shared.cached(nsid)))
        }
        let lexicon = Lexicon(docs)
        #expect(lexicon.validateRecord(["$type": "app.bsky.feed.post", "text": "hi", "createdAt": "2026-12-15T10:00:00.000Z"], nsid: "app.bsky.feed.post").isEmpty)
        let problems = lexicon.validateRecord(["text": String(repeating: "a", count: 400), "createdAt": "now"], nsid: "app.bsky.feed.post")
        #expect(problems.contains { $0.contains("value.text") } && problems.contains { $0.contains("value.createdAt") }, "\(problems)")
        let schema = DataSchema(types: ["todo": Self.todoType], lexicons: ["app.bsky.feed.post": .publish], docs: docs)
        let ts = schema.typeScript()
        #expect(ts.contains("export interface AppBskyFeedPost {"))
        #expect(ts.contains("export interface Todo {"))
        #expect(ts.contains("interface PublishRecords {\n    \"app.bsky.feed.post\": AppBskyFeedPost;"))
        #expect(!ts.contains("AppBskyFeedDefsPostView"), "only what records reach")
    }

    @Test func manifestProblemsNameTheFix() {
        var manifest = MiniAppManifest(id: "local.bad", name: "Bad")
        manifest.data = ["Todo": .object(["type": .string("object"), "properties": .object([:])]),
                         "price": .object(["type": .string("object"), "properties": .object(["amount": .object(["type": .string("number")])])])]
        manifest.lexicons = ["not-an-nsid": .read]
        let problems = manifest.problems()
        #expect(problems.contains { $0.contains("data: \"Todo\"") })
        #expect(problems.contains { $0.contains("use \"integer\"") })
        #expect(problems.contains { $0.contains("isn't an NSID") })
    }

    /// 0 and 1 from JSON are integers, not booleans (NSNumber 0/1 casts to Bool in Swift).
    @Test func zeroAndOneAreIntegers() throws {
        let lexicon = Lexicon()
        let schema: [String: Any] = ["type": "integer", "minimum": 0]
        for json in ["0", "1", "42"] {
            let value = try JSONSerialization.jsonObject(with: Data(json.utf8), options: .fragmentsAllowed)
            #expect(lexicon.validate(value, schema: schema, base: "x").isEmpty, "\(json)")
        }
        for json in ["true", "false", "1.5"] {
            let value = try JSONSerialization.jsonObject(with: Data(json.utf8), options: .fragmentsAllowed)
            #expect(!lexicon.validate(value, schema: schema, base: "x").isEmpty, "\(json)")
        }
        let boolean = try JSONSerialization.jsonObject(with: Data("0".utf8), options: .fragmentsAllowed)
        #expect(!lexicon.validate(boolean, schema: ["type": "boolean"], base: "x").isEmpty)
    }
}
