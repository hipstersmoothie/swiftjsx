import Foundation
import Testing
@testable import SwiftJSX
@testable import SwiftJSXHost
@testable import SwiftJSXAtproto

/// Atmosphere groups against the local dev network (GADGAT_DEV_NETWORK). The local PDS
/// isn't a group host (it doesn't know `org.atgrp.policy`), so carol's account stands in
/// for a group: it makes the group's spaces with the baseline member policy and writes
/// what a group host would. Alice and Bob are members; they find the group, read its
/// profile and roster, publish a gadget for it and share that gadget's data.
@Suite(.serialized, .enabled(if: DevNetwork.url != nil)) struct GroupNetworkTests {
    static let skey = "self"

    /// Carol's account set up as a group with Alice and Bob in it.
    func makeGroup(_ network: DevNetwork) async throws -> (group: String, avatar: Data) {
        let (carol, alice, bob) = (network.accounts[2], network.accounts[0], network.accounts[1])
        let group = Spaces(account: try await network.password(carol), resolver: network.resolver)
        let meta = try await group.create(type: "org.atgrp.meta", skey: "self", policy: Spaces.memberPolicy())
        let members = try await group.create(type: "org.atgrp.members", skey: "self", policy: Spaces.memberPolicy())
        let gadgets = try await group.create(type: Gadgat.audienceType, skey: "self", policy: Spaces.memberPolicy())
        try await group.putMembers(meta, [alice.did, bob.did])
        try await group.putMembers(members, [alice.did, bob.did], write: true)
        try await group.putMembers(gadgets, [alice.did, bob.did], write: true)

        let avatar = Data("not really a png, but a blob".utf8)
        let blob = try await group.uploadBlob(avatar, mimeType: "image/png")
        try await group.putRecord(meta, collection: "org.atgrp.about", rkey: "self", record: [
            "$type": "org.atgrp.about", "displayName": "Tuesday Book Club",
            "description": "We read one novel a month.", "avatar": blob, "website": "https://example.com/club",
        ])
        try await group.putRecord(meta, collection: "org.atgrp.config", rkey: "self", record: ["$type": "org.atgrp.config", "joinPolicy": "invite"])
        try await group.putRecord(members, collection: "org.atgrp.membership", rkey: alice.did, record: [
            "$type": "org.atgrp.membership", "roles": ["member"], "createdAt": GadgetDataStore.timestamp(),
        ])
        try await group.putRecord(members, collection: "org.atgrp.membership", rkey: bob.did, record: [
            "$type": "org.atgrp.membership", "roles": ["admin", "member"], "createdAt": GadgetDataStore.timestamp(),
        ])
        // Each member's side: a confirmation in the members space, from their own PDS.
        for member in [alice, bob] {
            let spaces = Spaces(account: try await network.password(member), resolver: network.resolver)
            try await spaces.putRecord(members, collection: "org.atgrp.confirmation", rkey: "self",
                                       record: ["$type": "org.atgrp.confirmation", "createdAt": GadgetDataStore.timestamp()])
        }
        return (await group.account.did, avatar)
    }

    @Test func membersFindTheGroupAndItsProfileAndRoster() async throws {
        let network = try await DevNetwork.load()
        let (groupDID, avatar) = try await makeGroup(network)
        let (alice, bob) = (network.accounts[0], network.accounts[1])

        // A group Alice wrote into but isn't in (the reference host's namespace): listed by
        // her PDS, but reading its members space is refused, so it isn't one of hers.
        let carol = Spaces(account: try await network.password(network.accounts[2]), resolver: network.resolver)
        let closed = try await carol.create(type: "fyi.opensocial.members", skey: "self", policy: Spaces.memberPolicy())
        let aliceSpaces = Spaces(account: try await network.login(alice), resolver: network.resolver)
        try await Spaces(account: try await network.password(alice), resolver: network.resolver)
            .putRecord(closed, collection: "fyi.opensocial.acceptance", rkey: "self", record: ["$type": "fyi.opensocial.acceptance", "createdAt": GadgetDataStore.timestamp()])

        let groups = AtmosphereGroups(spaces: aliceSpaces)
        let mine = try await groups.mine()
        // Carol's group is hers; the one she only wrote into isn't (other groups on this
        // network, like demo-groups.mjs's, may be hers too).
        #expect(mine.filter { $0.did == groupDID }.count == 1)
        #expect(!mine.contains { $0.did == closed.authority && $0.namespace == .opensocial })
        let group = try #require(mine.first { $0.did == groupDID })
        #expect(group.namespace == .atgrp)
        #expect(group.name == "Tuesday Book Club")
        #expect(group.profile.description == "We read one novel a month.")
        #expect(group.profile.website == "https://example.com/club")
        #expect(group.profile.joinPolicy == "invite")
        let cid = try #require(group.profile.avatar)
        #expect(try await groups.image(group, cid: cid) == avatar)

        let roster = try await groups.members(group)
        #expect(Set(roster.map(\.did)) == [alice.did, bob.did])
        #expect(roster.first { $0.did == bob.did }?.isAdmin == true)
        #expect(roster.first { $0.did == alice.did }?.isAdmin == false)
        #expect(await groups.hasGadgetSpace(group))
    }

    @Test func aGadgetPublishedForTheGroupIsInstalledByAnotherMemberAndSharesItsData() async throws {
        let network = try await DevNetwork.load()
        let (groupDID, _) = try await makeGroup(network)
        let (alice, bob) = (network.accounts[0], network.accounts[1])
        let aliceSession = try await network.login(alice)
        let bobSession = try await network.login(bob)
        let aliceGroups = AtmosphereGroups(spaces: Spaces(account: aliceSession, resolver: network.resolver))
        let bobGroups = AtmosphereGroups(spaces: Spaces(account: bobSession, resolver: network.resolver))
        let group = try await aliceGroups.group(groupDID)

        // Alice makes a reading tracker for the club and publishes it with its data shared.
        let app = MiniApp(manifest: MiniAppManifest(id: "local.club", name: "Club Reads", data: ["todo": GadgetDataTests.todoType]),
                          sources: ["App.tsx": "export default function App() { return <Text>Reads</Text> }"])
        let published = try await aliceGroups.publish(app, to: group, shareData: true)
        #expect(published.link.did == groupDID && published.link.author == alice.did)
        #expect(published.link.url.absoluteString.hasSuffix("?by=\(alice.did)"))
        #expect(GadgetLink(url: published.link.url) == published.link)

        // Bob sees it in the group, by Alice, and downloads it.
        let found = try await bobGroups.gadgets(in: group)
        let gadget = try #require(found.first { $0.link.rkey == published.link.rkey })
        #expect(gadget.link.repo == alice.did)
        #expect(gadget.manifest.name == "Club Reads")
        #expect(gadget.dataTarget == published.dataTarget)
        let gadgets = Gadgets(spaces: Spaces(account: bobSession, resolver: network.resolver))
        let downloaded = try await gadgets.download(try await gadgets.fetch(published.link))
        #expect(downloaded.app.sources["App.tsx"]?.contains("Reads") == true)

        // The data: Alice's copy and Bob's sync through the gadget's part of the group's space.
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("GroupNet-\(UUID().uuidString)")
        func store(_ device: String) -> GadgetDataStore {
            let store = GadgetDataStore.at(root.appendingPathComponent(device).appendingPathComponent(gadget.installID))
            store.reset()
            store.configure(MiniAppManifest(id: gadget.installID, name: "Club Reads", data: ["todo": GadgetDataTests.todoType]))
            return store
        }
        let target = DataSync.Target(try #require(published.dataTarget))
        let aliceSync = DataSync(resolver: network.resolver)
        aliceSync.setAccount(aliceSession, did: alice.did, handle: alice.handle)
        let bobSync = DataSync(resolver: network.resolver)
        bobSync.setAccount(bobSession, did: bob.did, handle: bob.handle)
        let alicePhone = store("alice")
        try alicePhone.put("todo", value: ["title": "Piranesi", "done": false])
        try await aliceSync.join(alicePhone, target: target)
        let bobPhone = store("bob")
        try await bobSync.join(bobPhone, target: target)
        #expect(bobPhone.items("todo").count == 1)
        let id = try #require(bobPhone.items("todo").first?.id)
        try bobPhone.put("todo", id: id, value: ["title": "Piranesi", "done": true])
        try await bobSync.sync(bobPhone)
        try await aliceSync.sync(alicePhone)
        if case .object(let value) = try #require(alicePhone.items("todo").first?.value) { #expect(value["done"] == .bool(true)) }

        // Another gadget in the same group space doesn't see this one's data.
        let other = DataSync.Target(space: group.gadgets, partition: "someone.else")
        let otherPhone = store("other")
        try await bobSync.join(otherPhone, target: other)
        #expect(otherPhone.items("todo").isEmpty)

        // A record can't point members at another gadget's part of the space.
        let spaces = Spaces(account: aliceSession, resolver: network.resolver)
        let records = try await spaces.records(group.gadgets, repo: alice.did, collection: Gadgat.gadgetCollection)
        let record = try #require(records.first { $0.rkey == published.link.rkey })
        var object = try #require(try JSONSerialization.jsonObject(with: record.value) as? [String: Any])
        object["dataSpace"] = other.description
        let forged = SpaceRecord(collection: record.collection, rkey: record.rkey, cid: record.cid, value: try JSONSerialization.data(withJSONObject: object))
        #expect(try RemoteGadget(link: published.link, record: forged).dataTarget == nil)

        try await aliceGroups.unpublish(published.link)
        #expect(try await bobGroups.gadgets(in: group).contains { $0.link.rkey == published.link.rkey } == false)
    }

    /// Members' names and pictures with no AppView (the dev network has none): each one's
    /// own public profile record and its blob, from their PDS, checked against its CID.
    @Test func membersProfilesAndPicturesComeFromTheirOwnPDS() async throws {
        let network = try await DevNetwork.load()
        let (alice, bob) = (network.accounts[0], network.accounts[1])
        let session = try await network.password(alice)
        let png = ProfilePictureTests.png(400, 300)
        let blob = try await Spaces(account: session, resolver: network.resolver).uploadBlob(png, mimeType: "image/png")
        _ = try XRPC.check(try await session.send(try XRPC.procedure("com.atproto.repo.putRecord", json: [
            "repo": alice.did, "collection": "app.bsky.actor.profile", "rkey": "self", "validate": false,
            "record": ["$type": "app.bsky.actor.profile", "displayName": "Alice Liddell", "avatar": blob],
        ], at: await session.pds)), "putRecord")
        // Bob has no profile.
        let bobSession = try await network.password(bob)
        _ = try? await bobSession.send(try XRPC.procedure("com.atproto.repo.deleteRecord", json: [
            "repo": bob.did, "collection": "app.bsky.actor.profile", "rkey": "self",
        ], at: await bobSession.pds))

        let profiles = Profiles(appView: nil, resolver: network.resolver)
        let found = await profiles.of([alice.did, bob.did, "not a did"])
        let profile = try #require(found[alice.did])
        #expect(profile.displayName == "Alice Liddell")
        #expect(found[bob.did] == nil)
        let picture = try #require(profile.avatar)
        #expect(try await profiles.picture(picture) == png)
        let jpeg = try #require(ProfilePicture.thumbnail(try await profiles.picture(picture)))
        #expect(ProfilePictureTests.size(jpeg).0 == ProfilePicture.side)

        // A picture that isn't what its CID says is refused.
        var wrong = picture
        wrong.cid = CID.rawSHA256(Data("something else".utf8))
        await #expect(throws: SpaceError.self) { try await profiles.picture(wrong) }
    }
}
