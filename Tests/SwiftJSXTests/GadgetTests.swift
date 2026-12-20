import Foundation
import Testing
import SwiftJSX
import SwiftJSXHost
@testable import SwiftJSXAtproto

@Suite struct GadgetTests {
    @Test func linksRoundTripAndRejectStrangers() throws {
        let link = GadgetLink(did: "did:plc:abc123", audience: "friends", rkey: "3lb2xyz")
        #expect(link.url.absoluteString == "https://gadg.at/did:plc:abc123/friends/3lb2xyz")
        #expect(GadgetLink(url: link.url) == link)
        #expect(link.uri.description == "at:space/did:plc:abc123/at.gadg.space/friends/did:plc:abc123/at.gadg.gadget/3lb2xyz")
        #expect(GadgetVersion(uri: link.uri.description, cid: "bafy").link == link)
        for bad in ["http://gadg.at/did:plc:a/b/c", "https://evil.example/did:plc:a/b/c", "https://gadg.at/alice/b/c",
                    "https://gadg.at/did:plc:a", "https://gadg.at/did:plc:a/b/c/d"] {
            #expect(GadgetLink(url: URL(string: bad)!) == nil, "\(bad)")
        }
        // Two parts are a public gadget now (publicLinksRoundTrip).
        #expect(GadgetLink(url: URL(string: "https://gadg.at/did:plc:a/b")!)?.isPublic == true)
    }

    /// What gadg.at serves must match what the app asks for, or every login fails.
    @Test func publishedClientMetadataMatchesTheApp() throws {
        let site = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("site/public")
        let metadata = try #require(try JSONSerialization.jsonObject(with: Data(contentsOf: site.appendingPathComponent("oauth/client-metadata.json"))) as? [String: Any])
        let client = OAuthClient.gadgat()
        #expect(metadata["client_id"] as? String == client.clientID)
        #expect(metadata["scope"] as? String == OAuthClient.gadgatMetadataScope)
        // Every scope the app asks for, sign-in or step-up, is listed verbatim (the PDS checks that).
        let listed = Set((metadata["scope"] as? String ?? "").split(separator: " ").map(String.init))
        for scope in client.scope.split(separator: " ") { #expect(listed.contains(String(scope)), "\(scope)") }
        let everything = OAuthClient.gadgatScope(publishing: Set(OAuthClient.gadgatPublishScopes.keys).union(["com.example.other"]), publicGadgets: true)
        #expect(everything.contains(OAuthClient.gadgatPublicGadgetScope))
        #expect(!OAuthClient.gadgatBaseScope.contains("repo:at.gadg.gadget"), "signing in never asks to write publicly")
        for scope in everything.split(separator: " ") { #expect(listed.contains(String(scope)), "\(scope)") }
        #expect(metadata["redirect_uris"] as? [String] == [client.redirectURI])
        #expect(metadata["dpop_bound_access_tokens"] as? Bool == true)
        let association = try #require(try JSONSerialization.jsonObject(with: Data(contentsOf: site.appendingPathComponent(".well-known/apple-app-site-association"))) as? [String: Any])
        #expect(String(describing: association).contains("PP9G8NL7E7.at.gadg.app"))
    }

    @Test func publicLinksRoundTrip() throws {
        let link = GadgetLink.public(did: "did:plc:abc123", rkey: "3lb2xyz")
        #expect(link.isPublic && !link.isInGroup)
        #expect(link.url.absoluteString == "https://gadg.at/did:plc:abc123/3lb2xyz")
        #expect(link.recordURI == "at://did:plc:abc123/at.gadg.gadget/3lb2xyz")
        #expect(GadgetLink(url: link.url) == link)
        #expect(GadgetLink(uri: link.recordURI) == link)
        #expect(GadgetVersion(uri: link.recordURI, cid: "bafy").link == link)
        // gadg.at's page hands the app this, since Safari keeps gadg.at links in the browser.
        #expect(GadgetLink(url: URL(string: "at.gadg://gadget/did:plc:abc123/3lb2xyz")!) == link)
        // Shared links still parse as before, and aren't public.
        let shared = try #require(GadgetLink(url: URL(string: "https://gadg.at/did:plc:abc123/friends/3lb2xyz")!))
        #expect(!shared.isPublic && shared.audience == "friends")
        #expect(GadgetLink(uri: shared.recordURI) == shared)
        // Not gadgets: another collection, a handle instead of a DID, bad record keys.
        #expect(GadgetLink(uri: "at://did:plc:abc123/app.bsky.feed.post/3lb2xyz") == nil)
        #expect(GadgetLink(url: URL(string: "https://gadg.at/alice.test/3lb2xyz")!) == nil)
        #expect(GadgetLink(url: URL(string: "https://gadg.at/did:plc:abc123/..")!) == nil)
        #expect(GadgetLink(url: URL(string: "at.gadg://gadget/did:plc:abc123")!) == nil)
    }

    @Test func publicAndSharedInstallIDsNeverMeet() {
        let pub = RemoteGadget.installID(.public(did: "did:plc:abc123", rkey: "3lb2xyz"))
        let shared = RemoteGadget.installID(GadgetLink(did: "did:plc:abc123", audience: "friends", rkey: "3lb2xyz"))
        #expect(pub == "gadg.abc123.3lb2xyz")
        #expect(pub != shared)
        #expect(pub.split(separator: ".").count == 3 && shared.split(separator: ".").count == 4)
    }

    @Test func aPublicGadgetNeverSharesData() throws {
        let link = GadgetLink.public(did: "did:plc:abc123", rkey: "3lb2xyz")
        let record = SpaceRecord(collection: Gadgat.gadgetCollection, rkey: link.rkey, cid: "bafyrecord", value: try JSONSerialization.data(withJSONObject: [
            "$type": "at.gadg.gadget", "id": "x.y", "name": "Pub", "version": "1.0.0", "sdkVersion": 1, "main": "App.tsx",
            "source": ["$type": "blob", "ref": ["$link": "bafysource"], "mimeType": "application/json", "size": 10],
            "dataSpace": "at:space/did:plc:abc123/at.gadg.data/everyone", "createdAt": "2026-12-19T00:00:00Z",
        ]))
        let gadget = try RemoteGadget(link: link, record: record)
        #expect(gadget.dataSpace == nil && gadget.dataTarget == nil)
        #expect(gadget.version.uri == "at://did:plc:abc123/at.gadg.gadget/3lb2xyz")
    }

    @Test func audienceNamesBecomeSpaceKeys() {
        #expect(Gadgets.slug("Friends") == "friends")
        #expect(Gadgets.slug("  Family & Café!! ") == "family-cafe")
        #expect(Gadgets.slug("🎉") == "gadgets")
    }

    @Test func anInstalledGadgetNeverKeepsTheAuthorsID() throws {
        let link = GadgetLink(did: "did:plc:abc123", audience: "friends", rkey: "3lb2xyz")
        let record = SpaceRecord(collection: Gadgat.gadgetCollection, rkey: link.rkey, cid: "bafyrecord", value: try JSONSerialization.data(withJSONObject: [
            "$type": "at.gadg.gadget", "id": "dev.swiftjsx.recipes", "name": "Totally Recipes", "version": "2.0.0",
            "sdkVersion": 1, "main": "App.tsx", "permissions": ["notifications", "teleport"], "network": ["api.example.com"],
            "source": ["$type": "blob", "ref": ["$link": "bafysource"], "mimeType": "application/json", "size": 10],
            "forkedFrom": ["uri": "at:space/did:plc:zzz/at.gadg.space/x/did:plc:zzz/at.gadg.gadget/1", "cid": "bafyold"],
            "createdAt": "2026-12-14T00:00:00Z",
        ]))
        let gadget = try RemoteGadget(link: link, record: record)
        #expect(gadget.manifest.id == "gadg.abc123.friends.3lb2xyz")
        #expect(GuestPolicy.isValidAppID(gadget.manifest.id))
        #expect(gadget.manifest.name == "Totally Recipes" && gadget.manifest.version == "2.0.0")
        #expect(gadget.manifest.permissions == [.notifications])
        #expect(gadget.manifest.problems().contains { $0.contains("teleport") }, "unknown permissions are reported, not granted")
        #expect(gadget.manifest.network == ["api.example.com"])
        #expect(gadget.forkedFrom?.cid == "bafyold")
        #expect(gadget.sourceCID == "bafysource" && gadget.version.cid == "bafyrecord")
        #expect(RemoteGadget.installID(GadgetLink(did: "did:web:example.com", audience: "a b", rkey: "1")) == "gadg.web-example-com.a-b.1")
    }

    @Test func sourcesAreCheckedBeforeInstall() throws {
        func blob(_ files: [String: String]) throws -> Data { try JSONSerialization.data(withJSONObject: ["files": files]) }
        let ok = try Gadgets.sources(try blob(["App.tsx": "x", "ui/Row.tsx": "y", "lib.ts": "z"]), main: "App.tsx")
        #expect(ok.count == 3)
        for bad in ["../App.tsx", "/etc/App.tsx", "a//b.tsx", "./App.tsx", "evil.js", MiniApp.entryFile] {
            #expect(throws: GadgetError.self, "\(bad)") { try Gadgets.sources(try blob(["App.tsx": "x", bad: "y"]), main: "App.tsx") }
        }
        #expect(throws: GadgetError.self) { try Gadgets.sources(try blob(["Other.tsx": "x"]), main: "App.tsx") }
        #expect(throws: GadgetError.self) { try Gadgets.sources(Data("[]".utf8), main: "App.tsx") }
    }
}

extension AtprotoNetworkTests {
    /// Shared with someone before they ever signed in: the notice isn't seen (their inbox
    /// didn't exist), but the link works, the group's new gadgets show up once they've
    /// installed one, and the next notice brings the earlier ones with it. Run on a fresh
    /// dev network: it needs an account that's never created its inbox (the third one).
    @Test(.enabled(if: ProcessInfo.processInfo.environment["GADGAT_FRESH_ACCOUNT"] != nil))
    func sharingWithSomeoneNewToGadgat() async throws {
        let network = try await DevNetwork.load()
        let alice = Gadgets(account: try await network.login(network.accounts[0]), resolver: network.resolver)
        let newcomer = network.accounts[2]
        let audience = try await alice.createAudience("New \(UUID().uuidString.prefix(4))")
        let app = MiniApp(manifest: MiniAppManifest(id: "com.alice.one", name: "One"), sources: ["App.tsx": "export default function App() { return null }"])
        let (first, _) = try await alice.publish(app, to: audience)
        try await alice.share(audience, with: [newcomer.did], gadget: first)

        let carol = Gadgets(account: try await network.login(newcomer), resolver: network.resolver)
        try await carol.ensureInbox()
        #expect(try await carol.notices().isEmpty, "written before the inbox existed: not seen yet")
        let installed = try await carol.fetch(first)

        var two = app
        two.manifest.name = "Two"
        let (second, _) = try await alice.publish(two, to: audience)
        #expect(await carol.sharedWithMe([], known: [installed.link.space]).contains { $0.link == second }, "found through the installed gadget's group")
        try await alice.renotify(second)
        let notices = try await carol.notices()
        #expect(notices.contains { $0.gadget == first } && notices.contains { $0.gadget == second }, "the next notice brings the earlier one")
    }

    /// The whole M4 loop between three people on two PDSes: publish, share, "shared with
    /// you", a link for someone who isn't in, their access request, approval, an update, a remix.
    @Test func publishShareRequestApproveUpdateRemix() async throws {
        let network = try await DevNetwork.load()
        let (aliceAccount, bobAccount, carolAccount) = (network.accounts[0], network.accounts[1], network.accounts[2])
        let alice = Gadgets(account: try await network.login(aliceAccount), resolver: network.resolver)
        let bob = Gadgets(account: try await network.login(bobAccount), resolver: network.resolver)
        let carol = Gadgets(account: try await network.login(carolAccount), resolver: network.resolver)
        for user in [alice, bob, carol] { try await user.ensureInbox() }

        // Alice publishes into a new audience and shares it with Bob.
        let audience = try await alice.createAudience("Friends \(UUID().uuidString.prefix(6))")
        #expect(try await alice.audiences().contains(audience))
        let app = MiniApp(manifest: MiniAppManifest(id: "com.alice.tip", name: "Tip", permissions: [.notifications], network: ["api.example.com"],
                                                    widgets: [WidgetDeclaration(id: "today", title: "Today", families: ["small", "medium"])]),
                          sources: ["App.tsx": "export default function App() { return null }", "ui/Row.tsx": "export const Row = 1"])
        let preview = Data([0x89, 0x50, 0x4e, 0x47] + (0..<64).map { _ in UInt8.random(in: 0...255) })
        let (link, v1) = try await alice.publish(app, to: audience, preview: preview)
        #expect(link.did == aliceAccount.did && link.audience == audience.skey)
        await #expect(throws: GadgetError.self, "Bob isn't a member yet") { _ = try await bob.fetch(link) }

        let undelivered = try await alice.share(audience, with: [bobAccount.did], gadget: link, message: "try this")
        #expect(undelivered.isEmpty)
        #expect(try await alice.members(audience) == [bobAccount.did])

        // Bob: the notice, "Shared with you", the download (source and preview, by CID).
        let bobNotices = try await bob.notices()
        let shared = try #require(bobNotices.first { $0.kind == .shared && $0.space == audience })
        #expect(shared.author == aliceAccount.did && shared.gadget == link && shared.message == "try this")
        let sharedWithBob = await bob.sharedWithMe(bobNotices)
        let remote = try #require(sharedWithBob.first { $0.link == link })
        #expect(remote.cid == v1.cid && remote.manifest.id == RemoteGadget.installID(link))
        #expect(remote.manifest.permissions == [.notifications] && remote.manifest.network == ["api.example.com"])
        #expect(remote.manifest.widgets == app.manifest.widgets)
        let (installed, gotPreview) = try await bob.download(remote)
        #expect(installed.sources == app.sources && gotPreview == preview)
        #expect(try await bob.update(for: v1) == nil, "no update yet")

        // Carol has the link but isn't in: she asks, Alice approves, Carol gets in.
        await #expect(throws: GadgetError.self) { _ = try await carol.fetch(link) }
        try await carol.requestAccess(link, message: "can I?")
        let request = try #require(try await alice.notices().first { $0.kind == .accessRequest && $0.author == carolAccount.did })
        #expect(request.gadget == link && request.message == "can I?")
        try await alice.approve(request)
        #expect(Set(try await alice.members(audience)) == [bobAccount.did, carolAccount.did])
        #expect(try await carol.notices().contains { $0.kind == .shared && $0.gadget == link })
        #expect(try await carol.fetch(link).cid == v1.cid)

        // A new version: same link, new CID, offered to Bob as an update (never applied silently).
        var app2 = app
        app2.manifest.version = "1.1.0"
        app2.sources["App.tsx"] = "export default function App() { return 1 as any }"
        let (link2, v2) = try await alice.publish(app2, to: audience, replacing: link.rkey)
        #expect(link2 == link && v2.cid != v1.cid)
        let update = try #require(try await bob.update(for: v1))
        #expect(update.cid == v2.cid && update.manifest.version == "1.1.0")
        #expect(try await bob.download(update).app.sources["App.tsx"] == app2.sources["App.tsx"])

        // Bob remixes into his own audience; the record points back at the version he forked.
        let bobAudience = try await bob.createAudience("Remixes")
        let (remixLink, _) = try await bob.publish(installed, to: bobAudience, forkedFrom: v1)
        #expect(try await bob.fetch(remixLink).forkedFrom == v1)

        // Republishing tells everyone in the group again.
        #expect(try await alice.renotify(link) == 2)
        #expect(try await bob.notices().filter { $0.gadget == link }.count >= 2)

        // Spam control: Alice drops Carol's notices from her inbox.
        try await alice.removeFromInbox(carolAccount.did)
        #expect(!(try await alice.notices()).contains { $0.author == carolAccount.did })

        // Taking it down: members see it gone.
        try await alice.unpublish(link)
        await #expect(throws: GadgetError.self) { _ = try await bob.fetch(link) }
    }
}
