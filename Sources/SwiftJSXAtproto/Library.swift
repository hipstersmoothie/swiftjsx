import Foundation
import SwiftJSXHost

/// What the user installed, kept in their own account so another phone can
/// offer the same gadgets (`at.gadg.install` records in a private data space,
/// `at:space/<me>/at.gadg.data/~library`; `~` can't start a gadget id, so it
/// can't clash with a gadget's own data space). And likes: a notice in the
/// author's inbox, which only the author reads, since gadgets aren't public.
public struct InstallRecord: Hashable, Sendable {
    public let link: GadgetLink
    public let cid: String
    public let name: String
    public let installedAt: String?
}

extension Gadgat {
    public static let installCollection = "at.gadg.install"
    public static let librarySkey = "~library"
}

extension Gadgets {
    func library() async -> SpaceRef {
        SpaceRef(authority: await me, type: DataSync.spaceType, skey: Gadgat.librarySkey)
    }

    /// The record key for an installed gadget: its install id, which comes from its link.
    static func installKey(_ link: GadgetLink) -> String {
        String(RemoteGadget.installID(link).prefix(500))
    }

    /// Notes in the user's library that they installed `gadget` (this version).
    public func recordInstall(_ gadget: RemoteGadget) async throws {
        let library = try await spaces.create(type: DataSync.spaceType, skey: Gadgat.librarySkey, policy: Spaces.memberPolicy())
        try await spaces.putRecord(library, collection: Gadgat.installCollection, rkey: Self.installKey(gadget.link), record: [
            "$type": Gadgat.installCollection, "gadget": gadget.link.recordURI, "cid": gadget.cid,
            "name": String(gadget.manifest.name.prefix(100)), "installedAt": ISO8601DateFormatter().string(from: Date()),
        ])
    }

    /// Forgets an install (the user deleted the gadget).
    public func removeInstall(_ link: GadgetLink) async throws {
        try await spaces.deleteRecord(await library(), collection: Gadgat.installCollection, rkey: Self.installKey(link))
    }

    /// Everything in the user's library (empty before the first install).
    public func installs() async throws -> [InstallRecord] {
        let library = await library()
        let records: [SpaceRecord]
        do { records = try await spaces.records(library, repo: library.authority, collection: Gadgat.installCollection) }
        catch let error as XRPCError where error.status == 400 || error.status == 404 { return [] }
        return records.compactMap { record in
            guard let object = try? JSONSerialization.jsonObject(with: record.value) as? [String: Any],
                  let link = (object["gadget"] as? String).flatMap(GadgetLink.init(uri:)),
                  let cid = object["cid"] as? String else { return nil }
            return InstallRecord(link: link, cid: cid, name: object["name"] as? String ?? "",
                                 installedAt: object["installedAt"] as? String)
        }
    }

    // MARK: Likes

    /// Tells the author the user likes their gadget. Returns the notice's key, for `unlike`.
    @discardableResult
    public func like(_ gadget: GadgetLink) async throws -> String {
        // A like names the audience it's in; a public gadget has none (yet).
        guard !gadget.isPublic else { throw GadgetError.notFound(gadget) }
        return try await notify(gadget.did, .like, space: gadget.space, gadget: gadget, message: nil)
    }

    public func unlike(_ gadget: GadgetLink, key: String) async throws {
        try await spaces.deleteRecord(Gadgat.inbox(of: gadget.did), collection: Gadgat.noticeCollection, rkey: key)
    }

    /// Who liked each of the user's gadgets, from their inbox.
    public static func likes(_ notices: [GadgetNotice]) -> [GadgetLink: Set<String>] {
        var out: [GadgetLink: Set<String>] = [:]
        for notice in notices where notice.kind == .like {
            if let gadget = notice.gadget { out[gadget, default: []].insert(notice.author) }
        }
        return out
    }
}
