import Foundation
import Testing
@testable import SwiftJSX
@testable import SwiftJSXHost
import SwiftJSXAtproto

/// Gadget data on atproto, against the local dev network (GADGAT_DEV_NETWORK):
/// local-first data moving into a space on sign-in, two devices, a group sharing
/// one gadget's data, and public records.
@Suite(.serialized, .enabled(if: DevNetwork.url != nil)) struct GadgetDataNetworkTests {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent("SwiftJSXDataNet-\(UUID().uuidString)")

    func store(_ device: String, gadget: String) -> GadgetDataStore {
        let store = GadgetDataStore.at(root.appendingPathComponent(device).appendingPathComponent(gadget))
        store.reset()
        store.configure(MiniAppManifest(id: gadget, name: "Data", data: ["todo": GadgetDataTests.todoType],
                                        lexicons: ["community.lexicon.calendar.event": .write]))
        return store
    }

    func titles(_ store: GadgetDataStore) -> [String] {
        store.items("todo").compactMap { item -> String? in
            if case .object(let value) = item.value, case .string(let title) = value["title"] ?? .null { return title }
            return nil
        }.sorted()
    }

    @Test func dataMadeSignedOutMovesIntoASpaceAndAnotherDeviceSeesIt() async throws {
        let network = try await DevNetwork.load()
        let alice = network.accounts[0]
        let gadget = "local.sync\(UUID().uuidString.prefix(6).lowercased())"
        let phone = store("phone", gadget: gadget)
        try phone.put("todo", value: ["title": "Made offline", "done": false])
        try phone.put("community.lexicon.calendar.event", value: ["$type": "community.lexicon.calendar.event", "name": "Party",
                                                                  "createdAt": GadgetDataStore.timestamp()])
        #expect(phone.pendingWrites().count == 2)

        let session = try await network.login(alice)
        let sync = DataSync(resolver: network.resolver)
        sync.setAccount(session, did: alice.did, handle: alice.handle)
        try await sync.sync(phone)
        #expect(phone.pendingWrites().isEmpty)
        let space = SpaceRef(authority: alice.did, type: DataSync.spaceType, skey: gadget)
        #expect(phone.syncTarget.space == space.description)
        let spaces = Spaces(account: session, resolver: network.resolver)
        let records = try await spaces.records(space, repo: alice.did, collection: DataSync.recordCollection)
        #expect(records.count == 1 && records[0].rkey.hasPrefix("todo:"))
        #expect(try await spaces.records(space, repo: alice.did, collection: "community.lexicon.calendar.event").count == 1)
        // Not public: nothing in her repo outside the space.
        let listed = try await sync.publicRecords(collection: DataSync.recordCollection, repo: alice.did, limit: 10, cursor: nil)
        #expect(listed.records.isEmpty)

        // Her iPad (the same gadget) pulls it, edits it, and the phone gets the edit.
        let pad = store("pad", gadget: gadget)
        try await sync.sync(pad)
        #expect(titles(pad) == ["Made offline"])
        #expect(pad.items("community.lexicon.calendar.event").count == 1)
        let id = try #require(pad.items("todo").first?.id)
        try pad.put("todo", id: id, value: ["title": "Edited on the iPad", "done": true])
        try pad.put("todo", value: ["title": "Second", "done": false])
        try await sync.sync(pad)
        try await sync.sync(phone)
        #expect(titles(phone) == ["Edited on the iPad", "Second"])
        // A delete on the phone reaches the iPad.
        try phone.remove("todo", id: id)
        try await sync.sync(phone)
        try await sync.sync(pad)
        #expect(titles(pad) == ["Second"])
        try await spaces.delete(space)
    }

    /// Deleting a gadget deletes its data space from the PDS too (privacy policy, App Review).
    @Test func deletingAGadgetDeletesItsSpace() async throws {
        let network = try await DevNetwork.load()
        let alice = network.accounts[0]
        let gadget = "local.del\(UUID().uuidString.prefix(6).lowercased())"
        let phone = store("phone", gadget: gadget)
        try phone.put("todo", value: ["title": "Secret", "done": false])
        let session = try await network.login(alice)
        let sync = DataSync(resolver: network.resolver)
        sync.setAccount(session, did: alice.did, handle: alice.handle)
        try await sync.sync(phone)
        let space = SpaceRef(authority: alice.did, type: DataSync.spaceType, skey: gadget)
        let spaces = Spaces(account: session, resolver: network.resolver)
        #expect(try await spaces.list(type: DataSync.spaceType).contains(space))
        try await sync.deleteRemoteData(phone)
        #expect(try await !spaces.list(type: DataSync.spaceType).contains(space))
        // Again (already gone): not an error.
        try await sync.deleteRemoteData(phone)
    }

    @Test func aGroupSharesAGadgetsDataAndEveryoneEditsIt() async throws {
        let network = try await DevNetwork.load()
        let (alice, bob, carol) = (network.accounts[0], network.accounts[1], network.accounts[2])
        let gadget = "local.shop\(UUID().uuidString.prefix(6).lowercased())"
        let aliceSync = DataSync(resolver: network.resolver)
        let aliceSession = try await network.login(alice)
        aliceSync.setAccount(aliceSession, did: alice.did, handle: alice.handle)
        let bobSync = DataSync(resolver: network.resolver)
        let bobSession = try await network.login(bob)
        bobSync.setAccount(bobSession, did: bob.did, handle: bob.handle)

        let aliceStore = store("alice", gadget: gadget)
        let milk = try aliceStore.put("todo", value: ["title": "Milk", "done": false])
        try await aliceSync.sync(aliceStore)
        let space = try await aliceSync.share(aliceStore, key: "friends.\(gadget)", with: [bob.did])
        #expect(space.authority == alice.did)

        // Bob installs it: his copy follows the group space.
        let bobStore = store("bob", gadget: "gadg.installed.\(gadget)")
        try await bobSync.join(bobStore, space: space)
        #expect(titles(bobStore) == ["Milk"])
        #expect(bobStore.items("todo").first?.author == alice.did)
        // He ticks off her item (his version of it) and adds his own.
        try bobStore.put("todo", id: milk.id, value: ["title": "Milk", "done": true])
        try bobStore.put("todo", value: ["title": "Bread", "done": false])
        try await bobSync.sync(bobStore)

        try await aliceSync.sync(aliceStore)
        #expect(titles(aliceStore) == ["Bread", "Milk"])
        let merged = try #require(aliceStore.items("todo").first { $0.id == milk.id })
        #expect(merged.author == bob.did)
        if case .object(let value) = merged.value { #expect(value["done"] == .bool(true)) }
        // Alice removes Bob's item; on his side it's gone too.
        let bread = try #require(aliceStore.items("todo").first { $0.id != milk.id })
        try aliceStore.remove("todo", id: bread.id)
        try await aliceSync.sync(aliceStore)
        try await bobSync.sync(bobStore)
        #expect(titles(bobStore) == ["Milk"])

        // Carol isn't a member: she can't read it.
        let carolSync = DataSync(resolver: network.resolver)
        carolSync.setAccount(try await network.login(carol), did: carol.did, handle: carol.handle)
        let carolStore = store("carol", gadget: "gadg.snoop.\(gadget)")
        await #expect(throws: (any Error).self) { try await carolSync.join(carolStore, space: space) }
        #expect(carolStore.items("todo").isEmpty)

        // Removed from the group, Bob can't sync any more.
        try await aliceSync.setMembers(space, remove: [bob.did])
        let freshBob = DataSync(resolver: network.resolver)
        freshBob.setAccount(bobSession, did: bob.did, handle: bob.handle)
        await #expect(throws: (any Error).self) { try await freshBob.sync(bobStore) }
        try await Spaces(account: aliceSession, resolver: network.resolver).delete(space)
    }

    @Test func publicRecordsAndPublishingWithAStepUp() async throws {
        let network = try await DevNetwork.load()
        let (alice, bob) = (network.accounts[0], network.accounts[1])
        let gadget = "local.poster"
        let poster = GadgetDataStore.at(root.appendingPathComponent("poster").appendingPathComponent(gadget))
        poster.configure(MiniAppManifest(id: gadget, name: "Poster", lexicons: ["app.bsky.feed.post": .publish]))
        let post: [String: Any] = ["$type": "app.bsky.feed.post", "text": "Hello from a gadget", "createdAt": GadgetDataStore.timestamp()]

        // Signed in with the base scopes only: publishing needs a step-up, even when granted.
        let sync = DataSync(resolver: network.resolver)
        sync.publishGrant = { id, collection in id == gadget && collection == "app.bsky.feed.post" }
        sync.setAccount(try await network.login(alice), did: alice.did, handle: alice.handle)
        await #expect(throws: DataSync.PublishError.self) { try await sync.publish(collection: "app.bsky.feed.post", record: post, store: poster) }

        // The step-up: the base scopes plus the post scope (the consent page shows it).
        let client = OAuthClient.loopback(scope: OAuthClient.gadgatScope(publishing: ["app.bsky.feed.post"]), resolver: network.resolver)
        let pending = try await client.start(alice.handle)
        let session = try await client.finish(pending, callback: try await network.authorize(pending.authorizationURL, as: alice))
        #expect(DataSync.scope(await session.state.scope, allowsPublishing: "app.bsky.feed.post"))
        #expect(!DataSync.scope(await session.state.scope, allowsPublishing: "app.bsky.graph.follow"))
        sync.setAccount(session, did: alice.did, handle: alice.handle)
        let written = try await sync.publish(collection: "app.bsky.feed.post", record: post, store: poster)
        #expect(written.uri.hasPrefix("at://\(alice.did)/app.bsky.feed.post/"))

        // Anyone reads it, by handle, signed in or not.
        let reader = DataSync(resolver: network.resolver)
        let page = try await reader.publicRecords(collection: "app.bsky.feed.post", repo: alice.handle, limit: 5, cursor: nil)
        #expect(page.records.contains { ($0["value"] as? [String: Any])?["text"] as? String == "Hello from a gadget" })
        // The same data-space scopes still work after the step-up.
        let notes = store("poster-data", gadget: "local.poster2")
        try notes.put("todo", value: ["title": "after step-up", "done": false])
        try await sync.sync(notes)
        #expect(notes.pendingWrites().isEmpty)
        // A gadget not granted can't publish, and can't delete others' records.
        let other = GadgetDataStore.at(root.appendingPathComponent("other").appendingPathComponent("local.other"))
        await #expect(throws: DataSync.PublishError.self) { try await sync.publish(collection: "app.bsky.feed.post", record: post, store: other) }
        try await sync.unpublish(uri: written.uri, store: poster)
        _ = bob
    }

    /// A gadget shared with its data: the record carries its types, lexicons and data space,
    /// and an installed copy joins that space.
    @Test func aPublishedGadgetCarriesItsDataSpace() async throws {
        let network = try await DevNetwork.load()
        let (alice, bob) = (network.accounts[0], network.accounts[1])
        let aliceSession = try await network.login(alice)
        let aliceSync = DataSync(resolver: network.resolver)
        aliceSync.setAccount(aliceSession, did: alice.did, handle: alice.handle)
        let gadgets = Gadgets(account: aliceSession, resolver: network.resolver)
        let audience = try await gadgets.createAudience("Shop \(UUID().uuidString.prefix(4))")
        let manifest = MiniAppManifest(id: "com.example.shop", name: "Shop", data: ["todo": GadgetDataTests.todoType],
                                       lexicons: ["community.lexicon.calendar.event": .write])
        let app = MiniApp(manifest: manifest, sources: ["App.tsx": "export default function App() { return null }"])
        let aliceStore = store("alice-shop", gadget: app.id)
        try aliceStore.put("todo", value: ["title": "Eggs", "done": false])
        let dataSpace = try await aliceSync.share(aliceStore, key: "\(audience.skey).\(app.id)", with: [bob.did])
        let (link, _) = try await gadgets.publish(app, to: audience, dataSpace: dataSpace)
        try await gadgets.share(audience, with: [bob.did], gadget: link)

        let bobSession = try await network.login(bob)
        let remote = try await Gadgets(account: bobSession, resolver: network.resolver).fetch(link)
        #expect(remote.dataSpace == dataSpace)
        #expect(remote.manifest.data["todo"] == GadgetDataTests.todoType)
        #expect(remote.manifest.lexicons == ["community.lexicon.calendar.event": .write])
        let bobSync = DataSync(resolver: network.resolver)
        bobSync.setAccount(bobSession, did: bob.did, handle: bob.handle)
        let bobStore = store("bob-shop", gadget: remote.installID)
        try await bobSync.join(bobStore, space: try #require(remote.dataSpace))
        #expect(titles(bobStore) == ["Eggs"])
        try await gadgets.unpublish(link)
        try await Spaces(account: aliceSession, resolver: network.resolver).delete(dataSpace)
    }

    @Test(.enabled(if: ProcessInfo.processInfo.environment["GADGAT_INTERNET"] != nil))
    func lexiconsResolveThroughDNS() async throws {
        let data = try await LexiconLibrary.resolveThroughDNS("community.lexicon.calendar.rsvp", identity: IdentityResolver())
        let doc = try LexiconDoc(json: data)
        #expect(doc.id == "community.lexicon.calendar.rsvp" && doc.recordObject != nil)
        let found = try await LexiconLibrary.search("calendar event")
        #expect(found.contains { $0.nsid == "community.lexicon.calendar.event" && $0.kind == "record" })
    }
}
