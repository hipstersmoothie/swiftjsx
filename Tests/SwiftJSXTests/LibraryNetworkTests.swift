import Foundation
import Testing
import SwiftJSXHost
@testable import SwiftJSXAtproto

/// at.gadg.install records (the user's library, for their other phones) and likes
/// (notices only the author reads), on the local dev network. With GADGAT_INTERNET,
/// both log in with the deployed client, so the scopes users actually grant are enough.
@Suite(.serialized, .enabled(if: DevNetwork.url != nil)) struct LibraryNetworkTests {
    func session(_ network: DevNetwork, _ account: DevNetwork.Account) async throws -> OAuthSession {
        guard ProcessInfo.processInfo.environment["GADGAT_INTERNET"] != nil else { return try await network.login(account) }
        var client = OAuthClient.gadgat(resolver: network.resolver)
        client.allowHTTP = true
        let pending = try await client.start(account.handle)
        return try await client.finish(pending, callback: try await network.authorize(pending.authorizationURL, as: account))
    }

    @Test func installsAreRememberedAndLikesReachTheAuthor() async throws {
        let network = try await DevNetwork.load()
        let (alice, bob) = (network.accounts[0], network.accounts[1])
        let author = Gadgets(account: try await session(network, alice), resolver: network.resolver)
        let fan = Gadgets(account: try await session(network, bob), resolver: network.resolver)
        try await author.ensureInbox()
        try await fan.ensureInbox()
        let audience = try await author.createAudience("Library \(UUID().uuidString.prefix(4))")
        let app = MiniApp(manifest: MiniAppManifest(id: "com.example.liked", name: "Liked"), sources: ["App.tsx": "export default function App() { return null }"])
        let (link, _) = try await author.publish(app, to: audience)
        try await author.share(audience, with: [bob.did], gadget: link)
        let remote = try await fan.fetch(link)

        // Installs: recorded, listed for another phone, forgotten on delete.
        try await fan.recordInstall(remote)
        try await fan.recordInstall(remote)  // again (an update): still one
        let installs = try await fan.installs()
        #expect(installs.filter { $0.link == link }.count == 1, "\(installs)")
        #expect(installs.first { $0.link == link }?.cid == remote.cid && installs.first { $0.link == link }?.name == "Liked")
        try await fan.removeInstall(link)
        #expect(try await fan.installs().contains { $0.link == link } == false)

        // Likes: the author sees who; unliking takes it back.
        let key = try await fan.like(link)
        var likes = Gadgets.likes(try await author.notices())
        #expect(likes[link] == [bob.did], "\(likes)")
        try await fan.unlike(link, key: key)
        likes = Gadgets.likes(try await author.notices())
        #expect(likes[link] == nil)

        try await author.unpublish(link)
        try await author.unshare(audience, from: [bob.did])
    }
}
