import Foundation
import Testing
@testable import SwiftJSXAtproto

/// gadg.at's takedown list: what it matches, and that it's cached and survives being offline.
@Suite struct BlocklistTests {
    @Test func matchesVersionsSourcesAndAuthors() throws {
        let list = try JSONDecoder().decode(GadgetBlocklist.self, from: Data("""
            { "cids": ["bafyrecord"], "sources": ["bafysource"], "authors": ["did:plc:spammer"], "note": "ignored" }
            """.utf8))
        #expect(list.blocks(cid: "bafyrecord", source: nil, author: nil))
        #expect(list.blocks(cid: "other", source: "bafysource", author: "did:plc:fine"))
        #expect(list.blocks(GadgetVersion(uri: "at://did:plc:spammer/at.gadg.gadget/3k", cid: "x"), source: nil))
        #expect(!list.blocks(GadgetVersion(uri: "at://did:plc:fine/at.gadg.gadget/3k", cid: "x"), source: "y"))
        #expect(GadgetBlocklist.author(of: "at://did:web:a.b/x/y") == "did:web:a.b")
        let space = try #require(SpaceRef("at:space/did:plc:spammer/at.gadg.space/friends"))
        let version = SpaceRecordURI(space: space, repo: "did:plc:spammer", collection: Gadgat.gadgetCollection, rkey: "3kabc")
        #expect(GadgetBlocklist.author(of: version.description) == "did:plc:spammer")
        #expect(list.blocks(GadgetVersion(uri: version.description, cid: "x"), source: nil))
        #expect(try JSONDecoder().decode(GadgetBlocklist.self, from: Data("{}".utf8)).isEmpty)
    }

    @Test func cachedAndOffline() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("Blocklist-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: dir) }
        let cache = dir.appendingPathComponent("blocklist.json")
        // Nothing cached and nowhere to fetch from: empty, not an error.
        let unreachable = URL(string: "http://127.0.0.1:9/blocklist.json")!
        let session = URLSession(configuration: .ephemeral)
        #expect(await GadgetBlocklist.load(cache: cache, from: unreachable, session: session).isEmpty)
        // A fresh cached copy is used without fetching.
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        try Data(#"{"authors":["did:plc:x"]}"#.utf8).write(to: cache)
        #expect(await GadgetBlocklist.load(cache: cache, from: unreachable, session: session).authors == ["did:plc:x"])
        // A stale one is still better than nothing when offline.
        #expect(await GadgetBlocklist.load(cache: cache, from: unreachable, maxAge: 0, session: session).authors == ["did:plc:x"])
    }
}
