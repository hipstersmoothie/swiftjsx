import Foundation
import Testing
@testable import SwiftJSXAtproto

/// Atmosphere groups without a network: profiles from both namespaces, links to a group's
/// gadgets, and the parts of a group's space that keep each gadget's data.
struct GroupTests {
    @Test func theReferenceHostsProfileGivesABannerTopicsALocationAndLinks() {
        let blob = { (cid: String) -> [String: Any] in ["$type": "blob", "ref": ["$link": cid], "mimeType": "image/png", "size": 10] }
        let profile = AtmosphereGroups.profile([
            "displayName": "Tuesday Book Club", "description": "One novel a month.",
            "avatar": blob("bafkreiavatar"), "banner": blob("bafkreibanner"),
            "topics": [["topic": "books"], ["topic": "fiction"], ["nope": 1]],
            "location": ["$type": "community.lexicon.location.address", "locality": "Portland", "region": "OR", "country": "US"],
            "online": true, "url": "https://club.example",
            "links": [["url": "https://chat.example", "title": "Chat"], ["url": "javascript:alert(1)"], ["url": "ftp://files.example"]],
            "joinPolicy": "approval",
        ])
        #expect(profile.displayName == "Tuesday Book Club")
        #expect(profile.avatar == "bafkreiavatar" && profile.banner == "bafkreibanner")
        #expect(profile.topics == ["books", "fiction"])
        #expect(profile.location == "Portland, OR, US")
        #expect(profile.online)
        #expect(profile.website == "https://club.example")
        #expect(profile.links == [.init(url: "https://chat.example", title: "Chat")])
        #expect(profile.joinPolicy == "approval")
    }

    @Test func theStandardsAboutHasNoBannerAndItsWebsiteMustBeTheWeb() {
        let profile = AtmosphereGroups.profile(["displayName": String(repeating: "x", count: 100), "website": "javascript:void(0)"])
        #expect(profile.displayName.count == 64)
        #expect(profile.banner == nil && profile.website == nil && profile.topics.isEmpty)
    }

    @Test func aGroupGadgetsLinkNamesItsAuthor() throws {
        let link = GadgetLink(did: "did:plc:group", audience: "self", rkey: "3lb2xyz", author: "did:plc:alice")
        #expect(link.url.absoluteString == "https://gadg.at/did:plc:group/self/3lb2xyz?by=did:plc:alice")
        #expect(GadgetLink(url: link.url) == link)
        #expect(link.repo == "did:plc:alice" && link.isInGroup)
        #expect(link.uri.repo == "did:plc:alice" && link.uri.space.authority == "did:plc:group")
        #expect(RemoteGadget.installID(link) == "gadg.group.self.alice.3lb2xyz")
        #expect(link.dataPartition == "alice.3lb2xyz")
        // Not a DID: not a link.
        #expect(GadgetLink(url: URL(string: "https://gadg.at/did:plc:group/self/3lb2xyz?by=alice")!) == nil)
        // The author's own space: no author in the link, as before.
        let own = GadgetLink(did: "did:plc:alice", audience: "friends", rkey: "1", author: "did:plc:alice")
        #expect(own.author == nil && !own.url.absoluteString.contains("?"))
    }

    @Test func spaceRefsInEitherFormat() {
        #expect(SpaceRef("at://did:plc:group/space/org.atgrp.meta/self") == SpaceRef(authority: "did:plc:group", type: "org.atgrp.meta", skey: "self"))
        #expect(SpaceRef("at://did:plc:group/app.bsky.feed.post/self") == nil)
    }

    @Test func aDataTargetKeepsEachGadgetToItsOwnPart() {
        let space = SpaceRef(authority: "did:plc:group", type: "at.gadg.space", skey: "self")
        let target = DataSync.Target(space: space, partition: "alice.3lb2xyz")
        #expect(target.description == "at:space/did:plc:group/at.gadg.space/self#alice.3lb2xyz")
        #expect(DataSync.Target(target.description) == target)
        #expect(target.key("todo:1") == "alice.3lb2xyz~todo:1")
        #expect(target.local("alice.3lb2xyz~todo:1") == "todo:1")
        #expect(target.local("bob.9~todo:1") == nil)
        let plain = DataSync.Target(space: space)
        #expect(plain.local("todo:1") == "todo:1" && plain.local("alice.3lb2xyz~todo:1") == nil)
        #expect(DataSync.Target("at:space/did:plc:group/at.gadg.space/self#bad partition!").partition == nil)
    }
}
