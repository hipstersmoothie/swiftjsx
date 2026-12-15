import CryptoKit
import Foundation
import Testing
import SwiftJSXHost
@testable import SwiftJSXAtproto

@Suite struct AtprotoCryptoTests {
    // Vectors from @atproto/crypto and multiformats.
    @Test func didKeyMatchesAtproto() throws {
        let key = try P256Key(raw: Data(hex: "9085d2bef69286a6cbb51623c8fa258629945cd55ca705cc4e66700396894e0c"))
        #expect(key.didKey == "did:key:zDnaexhwt5EdJEnhM7od5VWEjgw6ZRon65ZYJfRjr7LfN9RB7")
    }

    @Test func signaturesAreCompactLowSAndVerify() throws {
        let key = P256Key()
        for i in 0..<50 {
            let message = Data("message \(i)".utf8)
            let signature = try key.sign(message)
            #expect(signature.count == 64)
            // s ≤ n/2
            #expect(signature[32] < 0x80 || (signature[32] == 0x7F))
            let parsed = try P256.Signing.ECDSASignature(rawRepresentation: signature)
            #expect(key.privateKey.publicKey.isValidSignature(parsed, for: message))
        }
    }

    @Test func blobCIDs() {
        #expect(CID.rawSHA256(Data("hello".utf8)) == "bafkreibm6jg3ux5qumhcn2b3flc3tyu6dmlb4xa7u5bf44yegnrjhc4yeq")
    }

    @Test func jwtsAndDPoPProofs() throws {
        let key = P256Key()
        let proof = try DPoP.proof(method: "POST", url: URL(string: "https://pds.example/xrpc/x?y=1")!, key: key, nonce: "n1", accessToken: "tok")
        let parts = proof.split(separator: ".").map(String.init)
        #expect(parts.count == 3)
        let header = try JSONSerialization.jsonObject(with: Base64URL.decode(parts[0])!) as! [String: Any]
        #expect(header["alg"] as? String == "ES256" && header["typ"] as? String == "dpop+jwt")
        let payload = try #require(JWT.payload(proof))
        #expect(payload["htu"] as? String == "https://pds.example/xrpc/x", "no query in htu")
        #expect(payload["nonce"] as? String == "n1")
        #expect(payload["ath"] as? String == Base64URL.encode(Data(SHA256.hash(data: Data("tok".utf8)))))
        let signature = try P256.Signing.ECDSASignature(rawRepresentation: Base64URL.decode(parts[2])!)
        #expect(key.privateKey.publicKey.isValidSignature(signature, for: Data((parts[0] + "." + parts[1]).utf8)))
    }

    @Test func spaceRefsAndLinks() {
        let ref = SpaceRef("at:space/did:plc:abc/at.gadg.space/friends")
        #expect(ref?.authority == "did:plc:abc" && ref?.type == "at.gadg.space" && ref?.skey == "friends")
        #expect(ref?.description == "at:space/did:plc:abc/at.gadg.space/friends")
        #expect(SpaceRef("at://did:plc:abc/x/y") == nil)
        let uri = SpaceRecordURI("at:space/did:plc:abc/at.gadg.space/friends/did:plc:abc/at.gadg.gadget/3n4o")
        #expect(uri?.rkey == "3n4o" && uri?.space == ref)
    }

    @Test func spaceCredentialSignatureBase() throws {
        let key = try P256Key(raw: Data(hex: "9085d2bef69286a6cbb51623c8fa258629945cd55ca705cc4e66700396894e0c"))
        let credential = SpaceCredential(token: "abc.def.ghi", key: key, space: SpaceRef("at:space/did:plc:a/t.t/k")!, expiresAt: .distantFuture)
        let headers = try credential.headers(audience: "did:plc:b")
        #expect(headers["Signature-Input"] == #"sig=("authorization" "atproto-space-audience");tag="atproto-space-credential""#)
        let base = "\"authorization\": Atproto-Space-Credential abc.def.ghi\n\"atproto-space-audience\": did:plc:b\n\"@signature-params\": (\"authorization\" \"atproto-space-audience\");tag=\"atproto-space-credential\""
        let sig = String(try #require(headers["Signature"]).dropFirst(5).dropLast())
        let signature = try P256.Signing.ECDSASignature(rawRepresentation: Data(base64Encoded: sig)!)
        #expect(key.privateKey.publicKey.isValidSignature(signature, for: Data(base.utf8)))
    }
}

/// Against the local dev network (`node spikes/atproto/dev-network.mjs`); skipped without
/// GADGAT_DEV_NETWORK=http://127.0.0.1:2585.
@Suite(.serialized, .enabled(if: DevNetwork.url != nil)) struct AtprotoNetworkTests {
    @Test func oauthLoginFromAHandleThenRefresh() async throws {
        let network = try await DevNetwork.load()
        let alice = network.accounts[0]
        let session = try await network.login(alice)
        #expect(await session.did == alice.did)
        #expect(await session.state.scope.contains("space:at.gadg.space"))
        // A DPoP-signed request as her, then again after a refresh.
        let spaces = Spaces(account: session, resolver: network.resolver)
        _ = try await spaces.list(type: "at.gadg.space")
        let before = await session.state.accessToken
        try await session.refresh()
        #expect(await session.state.accessToken != before)
        _ = try await spaces.list(type: "at.gadg.space")
    }

    /// gadg.at's real client: the local PDS fetches https://gadg.at/oauth/client-metadata.json
    /// (needs the internet), checks its scopes, and the session can do what gadg.at does.
    /// (The PDS sends a custom-scheme redirect through its own page first, and grants the
    /// scopes in canonical form: `self` becomes the DID, default actions are left out.)
    @Test(.enabled(if: ProcessInfo.processInfo.environment["GADGAT_INTERNET"] != nil))
    func oauthLoginWithTheDeployedClient() async throws {
        let network = try await DevNetwork.load()
        let (account, other) = (network.accounts[0], network.accounts[1])
        var client = OAuthClient.gadgat(resolver: network.resolver)
        client.allowHTTP = true  // the local PDS; the client itself is the real one
        let pending = try await client.start(account.handle)
        let redirect = try await network.authorize(pending.authorizationURL, as: account)
        let session = try await client.finish(pending, callback: redirect)
        #expect(await session.did == account.did)
        #expect(await session.state.clientID == "https://gadg.at/oauth/client-metadata.json")
        let granted = await session.state.scope.split(separator: " ").map(String.init)
        #expect(granted.count == 8 && granted.contains("blob:*/*"))

        let gadgets = Gadgets(account: session, resolver: network.resolver)
        try await gadgets.ensureInbox()
        let audience = try await gadgets.createAudience("Deployed \(UUID().uuidString.prefix(4))")
        let app = MiniApp(manifest: MiniAppManifest(id: "com.example.deployed", name: "Deployed"), sources: ["App.tsx": "export default function App() { return null }"])
        let (link, _) = try await gadgets.publish(app, to: audience, preview: Data([0x89, 0x50, 1, 2]))
        try await gadgets.share(audience, with: [other.did], gadget: link)
        #expect(try await gadgets.download(try await gadgets.fetch(link)).app.sources == app.sources)
        try await gadgets.unpublish(link)
        try await gadgets.unshare(audience, from: [other.did])

        // A step-up with the deployed client: the base scopes plus one public write.
        var stepUp = OAuthClient.gadgat(resolver: network.resolver, publishing: ["app.bsky.feed.post"])
        stepUp.allowHTTP = true
        let again = try await stepUp.start(account.handle)
        let upgraded = try await stepUp.finish(again, callback: try await network.authorize(again.authorizationURL, as: account))
        #expect(DataSync.scope(await upgraded.state.scope, allowsPublishing: "app.bsky.feed.post"))
    }

    @Test func aLoginForOneHandleCantBecomeAnother() async throws {
        let network = try await DevNetwork.load()
        let client = network.client
        let pending = try await client.start(network.accounts[0].handle)
        // The browser signs in as Carol (same PDS) instead.
        let redirect = try await network.authorize(pending.authorizationURL, as: network.accounts[2])
        do {
            _ = try await client.finish(pending, callback: redirect)
            Issue.record("logged in as the wrong account")
        } catch OAuthClient.OAuthError.wrongAccount {
        }
    }

    @Test func spacesKeepBlobsPrivateAndLetMembersRead() async throws {
        let network = try await DevNetwork.load()
        let (alice, bob, carol) = (network.accounts[0], network.accounts[1], network.accounts[2])
        let aliceSpaces = Spaces(account: try await network.login(alice), resolver: network.resolver)
        let bobSpaces = Spaces(account: try await network.login(bob), resolver: network.resolver)
        let carolSpaces = Spaces(account: try await network.password(carol), resolver: network.resolver)

        let space = try await aliceSpaces.create(type: "at.gadg.space", skey: "test-\(UUID().uuidString.prefix(6).lowercased())",
                                                 policy: Spaces.memberPolicy())
        let secret = Data("source \(UUID())".utf8)
        let blob = try await aliceSpaces.uploadBlob(secret, mimeType: "application/json")
        let cid = try #require((blob["ref"] as? [String: Any])?["$link"] as? String)
        #expect(cid == CID.rawSHA256(secret))
        let written = try await aliceSpaces.putRecord(space, collection: "at.gadg.gadget", record: [
            "$type": "at.gadg.gadget", "name": "Test", "source": blob, "createdAt": ISO8601DateFormatter().string(from: Date()),
        ])
        #expect(written.uri.hasPrefix(space.description))

        // Not public.
        let publicBlob = try await XRPC.send(XRPC.query("com.atproto.sync.getBlob", ["did": alice.did, "cid": cid], at: alice.pds))
        #expect(publicBlob.1.statusCode == 400)

        // Bob isn't a member yet; then he is.
        await #expect(throws: XRPCError.self) { _ = try await bobSpaces.credential(for: space) }
        try await aliceSpaces.putMembers(space, [bob.did])
        #expect(try await aliceSpaces.members(space) == [bob.did])
        let credential = try await bobSpaces.credential(for: space)
        let records = try await bobSpaces.records(space, repo: alice.did, collection: "at.gadg.gadget", credential: credential)
        #expect(records.count == 1 && records[0].cid == written.cid)
        #expect(try await bobSpaces.blob(space, repo: alice.did, cid: cid, credential: credential) == secret)
        #expect(try await aliceSpaces.blob(space, repo: alice.did, cid: cid) == secret, "the owner, without a credential")
        await #expect(throws: XRPCError.self) { _ = try await carolSpaces.credential(for: space) }

        try await aliceSpaces.removeMembers(space, [bob.did])
        await #expect(throws: XRPCError.self) { _ = try await bobSpaces.credential(for: space) }
    }

    @Test func anInboxTakesNoticesFromAnyone() async throws {
        let network = try await DevNetwork.load()
        let (alice, bob) = (network.accounts[0], network.accounts[1])
        let aliceSpaces = Spaces(account: try await network.login(alice), resolver: network.resolver)
        let bobSpaces = Spaces(account: try await network.login(bob), resolver: network.resolver)
        let inbox = try await aliceSpaces.create(type: "at.gadg.inbox", skey: "self", policy: Spaces.memberPolicy(publicWrite: true))
        #expect(try await aliceSpaces.create(type: "at.gadg.inbox", skey: "self", policy: Spaces.memberPolicy(publicWrite: true)) == inbox,
                "creating it again returns the same inbox")
        let marker = UUID().uuidString
        try await bobSpaces.putRecord(inbox, collection: "at.gadg.notice", record: [
            "$type": "at.gadg.notice", "kind": "at.gadg.notice#accessRequest", "space": "at:space/\(alice.did)/at.gadg.space/x",
            "message": marker, "createdAt": ISO8601DateFormatter().string(from: Date()),
        ])
        let credential = try await aliceSpaces.credential(for: inbox)
        let writers = try await aliceSpaces.writers(credential)
        #expect(writers.contains { $0.repo == bob.did && !$0.removed })
        let notices = try await aliceSpaces.records(inbox, repo: bob.did, collection: "at.gadg.notice", credential: credential)
        #expect(notices.contains { String(decoding: $0.value, as: UTF8.self).contains(marker) })
        await #expect(throws: XRPCError.self) { _ = try await bobSpaces.credential(for: inbox) }
    }
}

/// The dev network's config and its stand-in browser.
struct DevNetwork: Sendable {
    struct Account: Decodable, Sendable {
        let handle: String
        let did: String
        let password: String
        let pds: URL
    }
    struct Config: Decodable {
        let plc: URL
        let pdses: [URL]
        let accounts: [Account]
    }

    static let url = ProcessInfo.processInfo.environment["GADGAT_DEV_NETWORK"].flatMap(URL.init(string:))

    let base: URL
    let plc: URL
    let pdses: [URL]
    let accounts: [Account]

    static func load() async throws -> DevNetwork {
        let base = try #require(url)
        let (data, _) = try await URLSession.shared.data(from: base.appendingPathComponent("config"))
        let config = try JSONDecoder().decode(Config.self, from: data)
        return DevNetwork(base: base, plc: config.plc, pdses: config.pdses, accounts: config.accounts)
    }

    var resolver: IdentityResolver { IdentityResolver(plc: plc, fallbackHandleResolvers: pdses) }
    var client: OAuthClient { .loopback(resolver: resolver) }

    func authorize(_ url: URL, as account: Account) async throws -> URL {
        var request = URLRequest(url: base.appendingPathComponent("authorize"))
        request.httpMethod = "POST"
        request.httpBody = try JSONSerialization.data(withJSONObject: ["url": url.absoluteString, "identifier": account.handle, "password": account.password])
        let (data, _) = try await URLSession.shared.data(for: request)
        let object = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
        guard let redirect = (object["redirect"] as? String).flatMap(URL.init(string:)) else {
            throw URLError(.badServerResponse, userInfo: [NSLocalizedDescriptionKey: "\(object)"])
        }
        return redirect
    }

    func login(_ account: Account) async throws -> OAuthSession {
        let pending = try await client.start(account.handle)
        return try await client.finish(pending, callback: try await authorize(pending.authorizationURL, as: account))
    }

    func password(_ account: Account) async throws -> PasswordSession {
        try await PasswordSession(identifier: account.handle, password: account.password, pds: account.pds)
    }
}

extension Data {
    init(hex: String) {
        var bytes: [UInt8] = []
        var index = hex.startIndex
        while index < hex.endIndex {
            let next = hex.index(index, offsetBy: 2)
            bytes.append(UInt8(hex[index..<next], radix: 16)!)
            index = next
        }
        self.init(bytes)
    }
}

@Suite struct HandleResolutionTests {
    /// A name with no TXT record answers at once instead of waiting out the timeout (most
    /// handles, *.bsky.social included, have none and resolve over HTTPS).
    @Test func missingTXTRecordsAnswerQuickly() async {
        let start = ContinuousClock.now
        let records = await DNS.txt("_atproto.no-such-handle-\(UUID().uuidString.prefix(8)).test", timeout: .seconds(3))
        #expect(records.isEmpty)
        #expect(start.duration(to: .now) < .seconds(2))
    }

    /// On the internet (GADGAT_INTERNET=1): a real DNS handle and a real HTTPS one.
    @Test(.enabled(if: ProcessInfo.processInfo.environment["GADGAT_INTERNET"] != nil))
    func realHandlesResolve() async throws {
        let resolver = IdentityResolver()
        var start = ContinuousClock.now
        #expect(try await resolver.resolveHandle("bsky.app") == "did:plc:z72i7hdynmk6r22z27h6tvur")
        print("bsky.app (DNS): \(start.duration(to: .now))")
        start = .now
        #expect(try await resolver.resolveHandle("jay.bsky.team").hasPrefix("did:plc:"))
        print("jay.bsky.team: \(start.duration(to: .now))")
    }

    @Test(.enabled(if: ProcessInfo.processInfo.environment["GADGAT_INTERNET"] != nil))
    func followsFromTheBlueskyAppView() async throws {
        let people = try await Follows().of("pfrazee.com", limit: 150)
        #expect(people.count == 150, "pages through the cursor, stops at the limit")
        #expect(people.allSatisfy { $0.did.hasPrefix("did:") && !$0.handle.isEmpty })
        #expect(Set(people.map(\.did)).count == people.count)
    }
}
