import Foundation
import SwiftJSX
import SwiftJSXHost

/// gadg.at on atproto: gadgets (mini-apps) published into spaces in the author's PDS,
/// shared with chosen people, and read straight from the author's PDS. No server.
///
/// - An **audience** is a space of type `at.gadg.space` with the author as authority
///   ("Friends", "Family"). Its members can read every gadget in it.
/// - A **gadget** is an `at.gadg.gadget` record in the author's repo in an audience. Its
///   source is a JSON blob; the installing phone compiles it.
/// - Each user has an **inbox**, `at:space/<did>/at.gadg.inbox/self`: anyone may write
///   `at.gadg.notice` records into it (in their own repo), only the owner reads them.
///   It carries access requests and "shared with you" notices.
public enum Gadgat {
    public static let audienceType = "at.gadg.space"
    public static let inboxType = "at.gadg.inbox"
    public static let gadgetCollection = "at.gadg.gadget"
    public static let noticeCollection = "at.gadg.notice"
    public static let host = "gadg.at"

    /// The user's inbox.
    public static func inbox(of did: String) -> SpaceRef { SpaceRef(authority: did, type: inboxType, skey: "self") }

    /// Limits on what an installer accepts from someone else's record.
    public static let maxSourceBytes = 5_000_000
    public static let maxPreviewBytes = 2_000_000
    public static let maxFiles = 200
}

// MARK: Links

/// `https://gadg.at/<did>/<audience>/<rkey>`: a universal link into the host. It grants
/// nothing by itself: a member installs, anyone else can ask for access.
///
/// In an atmosphere group the space's authority (`did`) is the group, and the gadget is in
/// the repo of the member who published it (`author`, `?by=<did>` in the link).
///
/// A **public** gadget (`https://gadg.at/<did>/<rkey>`) is an `at.gadg.gadget` record in
/// its author's public repo, `at://<did>/at.gadg.gadget/<rkey>`: anyone can read and
/// install it, and gadg.at lists it. Its `audience` is empty.
public struct GadgetLink: Hashable, Codable, Sendable, CustomStringConvertible {
    public let did: String
    public let audience: String
    public let rkey: String
    /// Who published it, when that isn't the space's authority (a group's gadget).
    public let author: String?

    public init(did: String, audience: String, rkey: String, author: String? = nil) {
        self.did = did
        self.audience = audience
        self.rkey = rkey
        self.author = author == did ? nil : author
    }

    public init(_ uri: SpaceRecordURI) {
        self.init(did: uri.space.authority, audience: uri.space.skey, rkey: uri.rkey, author: uri.repo)
    }

    /// A public gadget, in its author's public repo.
    public static func `public`(did: String, rkey: String) -> GadgetLink { GadgetLink(did: did, audience: "", rkey: rkey) }

    /// A gadget record's URI: `at:space/…` (shared) or `at://<did>/at.gadg.gadget/<rkey>` (public).
    public init?(uri: String) {
        if let space = SpaceRecordURI(uri) {
            guard space.collection == Gadgat.gadgetCollection else { return nil }
            self.init(space)
            return
        }
        let parts = uri.split(separator: "/", omittingEmptySubsequences: false).map(String.init)
        guard parts.count == 5, parts[0] == "at:", parts[1].isEmpty, IdentityResolver.isDID(parts[2]),
              parts[3] == Gadgat.gadgetCollection, Self.isRecordKey(parts[4]) else { return nil }
        self = .public(did: parts[2], rkey: parts[4])
    }

    static func isRecordKey(_ text: String) -> Bool {
        !text.isEmpty && text.count <= 512 && text != "." && text != ".."
            && text.unicodeScalars.allSatisfy { $0.isASCII && (CharacterSet.alphanumerics.contains($0) || "._:~-".unicodeScalars.contains($0)) }
    }

    public init?(url: URL) {
        // gadg.at's page for a public gadget opens the app with `at.gadg://gadget/<did>/<rkey>`
        // (Safari keeps a tap on a gadg.at link on a gadg.at page in the browser).
        if url.scheme == "at.gadg", url.host == "gadget" {
            let parts = url.path.split(separator: "/").map(String.init)
            guard parts.count == 2, IdentityResolver.isDID(parts[0]), Self.isRecordKey(parts[1]) else { return nil }
            self = .public(did: parts[0], rkey: parts[1])
            return
        }
        guard url.scheme == "https", url.host == Gadgat.host else { return nil }
        let parts = url.path.split(separator: "/").map(String.init)
        if parts.count == 2, IdentityResolver.isDID(parts[0]), Self.isRecordKey(parts[1]) {
            self = .public(did: parts[0], rkey: parts[1])
            return
        }
        guard parts.count == 3, parts[0].hasPrefix("did:"), !parts[1].isEmpty, !parts[2].isEmpty else { return nil }
        let by = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.first { $0.name == "by" }?.value
        if let by, !IdentityResolver.isDID(by) { return nil }
        self.init(did: parts[0], audience: parts[1], rkey: parts[2], author: by)
    }

    /// The repo the gadget is in: its author's.
    public var repo: String { author ?? did }
    /// Whether it's in an atmosphere group (published by a member into the group's space).
    public var isInGroup: Bool { author != nil }
    /// Whether it's public: in its author's public repo, for anyone (and listed on gadg.at).
    public var isPublic: Bool { audience.isEmpty }
    public var url: URL {
        if isPublic { return URL(string: "https://\(Gadgat.host)/\(did)/\(rkey)")! }
        return URL(string: "https://\(Gadgat.host)/\(did)/\(audience)/\(rkey)" + (author.map { "?by=\($0)" } ?? ""))!
    }
    /// The audience's space (meaningless for a public gadget, which isn't in one).
    public var space: SpaceRef { SpaceRef(authority: did, type: Gadgat.audienceType, skey: audience) }
    public var uri: SpaceRecordURI { SpaceRecordURI(space: space, repo: repo, collection: Gadgat.gadgetCollection, rkey: rkey) }
    /// The record's URI: `at://…` for a public gadget, `at:space/…` for a shared one.
    public var recordURI: String { isPublic ? "at://\(did)/\(Gadgat.gadgetCollection)/\(rkey)" : uri.description }
    public var description: String { url.absoluteString }
    /// The part of a group's space that keeps this gadget's data (members' records for it
    /// carry it as a prefix of their keys).
    public var dataPartition: String {
        let clean = repo.replacingOccurrences(of: "did:plc:", with: "").replacingOccurrences(of: "did:web:", with: "web-")
        return "\(clean).\(rkey)"
    }
}

/// One version of a gadget: its record URI and CID (what an install pins, what a remix
/// points back to).
public struct GadgetVersion: Hashable, Codable, Sendable {
    public let uri: String
    public let cid: String

    public init(uri: String, cid: String) {
        self.uri = uri
        self.cid = cid
    }

    public var link: GadgetLink? { GadgetLink(uri: uri) }
}

// MARK: Records

/// A gadget as read from a space: the record, decoded but not yet trusted.
public struct RemoteGadget: Sendable {
    public let link: GadgetLink
    public let cid: String
    public let manifest: MiniAppManifest
    public let createdAt: String?
    public let forkedFrom: GadgetVersion?
    /// The source blob's CID (checked when downloaded).
    public let sourceCID: String
    /// The group data space its data is shared in (members' copies sync with it), if
    /// it was shared with its data.
    public let dataSpace: SpaceRef?
    /// In a group, the part of the group's space that keeps this gadget's data.
    public let dataPartition: String?
    let previewCID: String?

    /// Where its data syncs, as the data store keeps it (`<space>#<partition>` in a group).
    public var dataTarget: String? { dataSpace.map { DataSync.Target(space: $0, partition: dataPartition).description } }

    public var version: GadgetVersion { GadgetVersion(uri: link.recordURI, cid: cid) }

    /// The id it gets on this phone: derived from where it lives, never the author's own
    /// id, which names its storage (a gadget claiming "dev.swiftjsx.recipes" mustn't get
    /// the local Recipes app's data).
    public var installID: String { Self.installID(link) }

    public static func installID(_ link: GadgetLink) -> String {
        let did = link.did.replacingOccurrences(of: "did:plc:", with: "").replacingOccurrences(of: "did:web:", with: "web-")
        let clean = { (s: String) in String(s.unicodeScalars.map { CharacterSet.alphanumerics.contains($0) && $0.isASCII || "-_".unicodeScalars.contains($0) ? Character($0) : "-" }) }
        // Three parts, where a shared gadget's id has four or five: they can't meet.
        if link.isPublic { return "gadg.\(clean(did)).\(clean(link.rkey))" }
        guard let author = link.author else { return "gadg.\(clean(did)).\(clean(link.audience)).\(clean(link.rkey))" }
        let by = author.replacingOccurrences(of: "did:plc:", with: "").replacingOccurrences(of: "did:web:", with: "web-")
        return "gadg.\(clean(did)).\(clean(link.audience)).\(clean(by)).\(clean(link.rkey))"
    }

    init(link: GadgetLink, record: SpaceRecord) throws {
        guard let object = try JSONSerialization.jsonObject(with: record.value) as? [String: Any] else { throw GadgetError.badRecord("not an object") }
        func string(_ key: String, max: Int) throws -> String? {
            guard let value = object[key] else { return nil }
            guard let text = value as? String, text.count <= max else { throw GadgetError.badRecord(key) }
            return text
        }
        func strings(_ key: String, max: Int) throws -> [String] {
            guard let value = object[key] else { return [] }
            guard let list = value as? [String], list.count <= 50, list.allSatisfy({ $0.count <= max }) else { throw GadgetError.badRecord(key) }
            return list
        }
        guard let name = try string("name", max: 100), let main = try string("main", max: 200),
              let source = (object["source"] as? [String: Any]).flatMap(Self.blobCID) else { throw GadgetError.badRecord("name, main or source") }
        let icon = object["icon"] as? [String: Any]
        var json: [String: Any] = [
            "id": Self.installID(link), "name": name, "main": main,
            "version": try string("version", max: 40) ?? "1.0.0",
            "sdkVersion": object["sdkVersion"] as? Int ?? MiniAppManifest.currentSDKVersion,
            "icon": ["symbol": (icon?["symbol"] as? String).map { String($0.prefix(100)) } ?? "app",
                     "color": (icon?["color"] as? String).map { String($0.prefix(40)) } ?? "blue"],
            "permissions": try strings("permissions", max: 64),
            "network": try strings("network", max: 253),
        ]
        if let description = try string("description", max: 1000) { json["description"] = description }
        if let openURL = try string("openURL", max: 200) { json["openURL"] = openURL }
        if let widgets = object["widgets"] {
            guard let list = widgets as? [[String: Any]], list.count <= 8 else { throw GadgetError.badRecord("widgets") }
            json["widgets"] = try list.map { widget -> [String: Any] in
                guard let id = widget["id"] as? String, id.count <= 64, let title = widget["title"] as? String, title.count <= 100,
                      let families = widget["families"] as? [String], families.count <= 3 else { throw GadgetError.badRecord("widgets") }
                var out: [String: Any] = ["id": id, "title": title, "families": families.map { String($0.prefix(16)) }]
                if let description = widget["description"] as? String { out["description"] = String(description.prefix(200)) }
                return out
            }
        }
        if let actions = object["actions"] {
            guard let list = actions as? [[String: Any]], list.count <= 16 else { throw GadgetError.badRecord("actions") }
            json["actions"] = try list.map { action -> [String: Any] in
                guard let id = action["id"] as? String, id.count <= 64, let title = action["title"] as? String, title.count <= 100
                else { throw GadgetError.badRecord("actions") }
                var out: [String: Any] = ["id": id, "title": title]
                if let description = action["description"] as? String { out["description"] = String(description.prefix(200)) }
                if let input = action["input"] as? [String: Any] {
                    guard let inputTitle = input["title"] as? String, let type = input["type"] as? String else { throw GadgetError.badRecord("actions") }
                    out["input"] = ["title": String(inputTitle.prefix(100)), "type": String(type.prefix(16))]
                }
                return out
            }
        }
        if let data = object["data"] {
            guard let types = data as? [String: Any], types.count <= 32,
                  (try? JSONSerialization.data(withJSONObject: types).count) ?? .max <= 32_000 else { throw GadgetError.badRecord("data") }
            json["data"] = types
        }
        if let lexicons = object["lexicons"] {
            guard let access = lexicons as? [String: String], access.count <= 32,
                  access.allSatisfy({ Lexicon.isNSID($0.key) && LexiconAccess(rawValue: $0.value) != nil }) else { throw GadgetError.badRecord("lexicons") }
            json["lexicons"] = access
        }
        let fork = (object["forkedFrom"] as? [String: Any]).flatMap { ref -> GadgetVersion? in
            guard let uri = ref["uri"] as? String, let cid = ref["cid"] as? String, GadgetLink(uri: uri) != nil else { return nil }
            return GadgetVersion(uri: uri, cid: cid)
        }
        if let fork { json["forkedFrom"] = fork.uri }
        self.link = link
        self.cid = record.cid
        self.manifest = try JSONDecoder().decode(MiniAppManifest.self, from: JSONSerialization.data(withJSONObject: json))
        self.createdAt = object["createdAt"] as? String
        self.forkedFrom = fork
        self.sourceCID = source
        self.previewCID = (object["preview"] as? [String: Any]).flatMap(Self.blobCID)
        // Only a data space of the gadget's own author: a record can't point members at
        // someone else's. In a group, only this gadget's own part of the group's space.
        let target = (object["dataSpace"] as? String).map { DataSync.Target($0) }
        if link.isPublic {
            // Everyone's copy keeps its own data: there's no space to share it in.
            self.dataSpace = nil
            self.dataPartition = nil
        } else if link.isInGroup {
            let valid = target.flatMap { $0.space == link.space && $0.partition == link.dataPartition ? $0 : nil }
            self.dataSpace = valid?.space
            self.dataPartition = valid?.partition
        } else {
            self.dataSpace = target?.space.flatMap { $0.authority == link.did && $0.type == DataSync.spaceType && target?.partition == nil ? $0 : nil }
            self.dataPartition = nil
        }
    }

    static func blobCID(_ blob: [String: Any]) -> String? {
        (blob["ref"] as? [String: Any])?["$link"] as? String
    }
}

/// A notice in someone's inbox. Its author is the repo it's in, which their PDS vouches for.
public struct GadgetNotice: Hashable, Sendable, Identifiable {
    public enum Kind: String, Sendable {
        case shared = "at.gadg.notice#shared"
        case accessRequest = "at.gadg.notice#accessRequest"
        /// The sender likes a gadget of the inbox owner's (only the owner sees it).
        case like = "at.gadg.notice#like"
    }
    public let author: String
    public let rkey: String
    public let kind: Kind
    /// The audience it's about.
    public let space: SpaceRef
    public let gadget: GadgetLink?
    public let message: String?
    public let createdAt: String?

    public var id: String { "\(author)/\(rkey)" }
}

public enum GadgetError: Error, CustomStringConvertible, Sendable {
    case badRecord(String)
    case badSource(String)
    case notFound(GadgetLink)
    case notAMember(SpaceRef)
    case versionGone(GadgetVersion)
    /// On gadg.at's blocklist.
    case takenDown

    public var description: String {
        switch self {
        case .badRecord(let what): "The gadget's record is malformed (\(what))."
        case .badSource(let what): "The gadget's source is malformed (\(what))."
        case .notFound(let link): "No gadget at \(link)."
        case .notAMember(let space): "You haven't been given access to \(space.skey)."
        case .versionGone(let version): "That version (\(version.cid)) is no longer published."
        case .takenDown: "This gadget was taken down by gadg.at."
        }
    }
}

// MARK: The client

public struct Gadgets: Sendable {
    public let spaces: Spaces

    public init(spaces: Spaces) {
        self.spaces = spaces
    }

    public init(account: Account, resolver: IdentityResolver) {
        self.init(spaces: Spaces(account: account, resolver: resolver))
    }

    var me: String { get async { await spaces.account.did } }

    // MARK: Setup

    /// Creates the user's inbox if it isn't there yet. Call after login.
    @discardableResult
    public func ensureInbox() async throws -> SpaceRef {
        try await spaces.create(type: Gadgat.inboxType, skey: "self", policy: Spaces.memberPolicy(publicWrite: true))
    }

    // MARK: Audiences

    /// The user's audiences.
    public func audiences() async throws -> [SpaceRef] {
        let me = await me
        return try await spaces.list(type: Gadgat.audienceType).filter { $0.authority == me }
    }

    /// Creates (or returns) an audience named by `name` ("Friends" → skey "friends").
    @discardableResult
    public func createAudience(_ name: String) async throws -> SpaceRef {
        try await spaces.create(type: Gadgat.audienceType, skey: Self.slug(name), policy: Spaces.memberPolicy())
    }

    public func members(_ audience: SpaceRef) async throws -> [String] { try await spaces.members(audience) }

    /// The space key a list name becomes ("Friends" → "friends").
    public static func slug(_ name: String) -> String {
        let folded = name.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: nil).lowercased()
        var out = ""
        for scalar in folded.unicodeScalars {
            if CharacterSet.alphanumerics.contains(scalar) && scalar.isASCII { out.unicodeScalars.append(scalar) }
            else if !out.hasSuffix("-") && !out.isEmpty { out += "-" }
        }
        while out.hasSuffix("-") { out.removeLast() }
        return out.isEmpty ? "gadgets" : String(out.prefix(60))
    }

    // MARK: Publishing

    /// Publishes `app` into `audience`. With `replacing`, a new version of that gadget (same
    /// link); otherwise a new one. `forkedFrom` is the version it was remixed from.
    public func publish(_ app: MiniApp, to audience: SpaceRef, replacing rkey: String? = nil,
                        preview: Data? = nil, forkedFrom: GadgetVersion? = nil,
                        dataSpace: SpaceRef? = nil, dataTarget: String? = nil) async throws -> (link: GadgetLink, version: GadgetVersion) {
        let record = try await record(for: app, preview: preview, forkedFrom: forkedFrom, dataTarget: dataTarget ?? dataSpace?.description)
        let written = try await spaces.putRecord(audience, collection: Gadgat.gadgetCollection, rkey: rkey, record: record)
        guard let uri = SpaceRecordURI(written.uri) else { throw URLError(.cannotParseResponse) }
        return (GadgetLink(uri), GadgetVersion(uri: written.uri, cid: written.cid))
    }

    /// Publishes `app` for everyone: an `at.gadg.gadget` record in the user's public repo,
    /// which anyone can install and gadg.at lists. Its source and picture become public
    /// too. With `replacing`, a new version at the same link. Needs `OAuthClient.gadgatPublicScope`.
    public func publishPublicly(_ app: MiniApp, replacing rkey: String? = nil, preview: Data? = nil,
                                forkedFrom: GadgetVersion? = nil) async throws -> (link: GadgetLink, version: GadgetVersion) {
        let record = try await record(for: app, preview: preview, forkedFrom: forkedFrom, dataTarget: nil)
        let me = await me
        var body: [String: Any] = ["repo": me, "collection": Gadgat.gadgetCollection, "record": record]
        let method: String
        if let rkey {
            body["rkey"] = rkey
            method = "com.atproto.repo.putRecord"
        } else {
            method = "com.atproto.repo.createRecord"
        }
        let request = try XRPC.procedure(method, json: body, at: await spaces.account.pds)
        let object = try XRPC.object(try XRPC.check(try await spaces.account.send(request), method))
        guard let uri = object["uri"] as? String, let cid = object["cid"] as? String,
              let link = GadgetLink(uri: uri), link.isPublic else { throw URLError(.cannotParseResponse) }
        return (link, GadgetVersion(uri: uri, cid: cid))
    }

    /// The record for `app` (uploading its source and picture).
    func record(for app: MiniApp, preview: Data?, forkedFrom: GadgetVersion?, dataTarget: String?) async throws -> [String: Any] {
        let source = try JSONSerialization.data(withJSONObject: ["files": app.sources], options: [.sortedKeys])
        guard source.count <= Gadgat.maxSourceBytes else { throw GadgetError.badSource("over \(Gadgat.maxSourceBytes / 1_000_000) MB") }
        let m = app.manifest
        var record: [String: Any] = [
            "$type": Gadgat.gadgetCollection,
            "id": m.id, "name": m.name, "version": m.version, "sdkVersion": m.sdkVersion, "main": m.main,
            "permissions": m.permissions.map(\.rawValue), "network": m.network,
            "source": try await spaces.uploadBlob(source, mimeType: "application/json"),
            "createdAt": ISO8601DateFormatter().string(from: Date()),
        ]
        var icon: [String: Any] = [:]
        if let symbol = m.icon.symbol { icon["symbol"] = symbol }
        if let color = m.icon.color { icon["color"] = color }
        if !icon.isEmpty { record["icon"] = icon }
        if let description = m.description { record["description"] = description }
        if let openURL = m.openURL { record["openURL"] = openURL }
        if !m.widgets.isEmpty {
            record["widgets"] = m.widgets.map { widget -> [String: Any] in
                var out: [String: Any] = ["id": widget.id, "title": widget.title, "families": widget.families]
                if let description = widget.description { out["description"] = description }
                return out
            }
        }
        if !m.actions.isEmpty {
            record["actions"] = m.actions.map { action -> [String: Any] in
                var out: [String: Any] = ["id": action.id, "title": action.title]
                if let description = action.description { out["description"] = description }
                if let input = action.input { out["input"] = ["title": input.title, "type": input.type] }
                return out
            }
        }
        if let preview, preview.count <= Gadgat.maxPreviewBytes {
            record["preview"] = try await spaces.uploadBlob(preview, mimeType: preview.starts(with: [0x89, 0x50]) ? "image/png" : "image/jpeg")
        }
        if let forkedFrom { record["forkedFrom"] = ["uri": forkedFrom.uri, "cid": forkedFrom.cid] }
        if !m.data.isEmpty { record["data"] = m.data.mapValues(\.any) }
        if !m.lexicons.isEmpty { record["lexicons"] = m.lexicons.mapValues(\.rawValue) }
        if let dataTarget { record["dataSpace"] = dataTarget }
        return record
    }

    /// Takes a gadget down (installed copies keep working; they just see no updates).
    public func unpublish(_ link: GadgetLink) async throws {
        guard link.isPublic else {
            try await spaces.deleteRecord(link.space, collection: Gadgat.gadgetCollection, rkey: link.rkey)
            return
        }
        let request = try XRPC.procedure("com.atproto.repo.deleteRecord", json: [
            "repo": await me, "collection": Gadgat.gadgetCollection, "rkey": link.rkey,
        ], at: await spaces.account.pds)
        _ = try XRPC.check(try await spaces.account.send(request), "deleteRecord")
    }

    // MARK: Sharing

    /// Adds people to an audience and leaves a "shared with you" notice in each one's inbox
    /// (about `gadget`, if given). Returns the DIDs whose notice failed outright.
    ///
    /// A notice to someone who hasn't signed in to gadg.at yet (no inbox) is written but
    /// not seen: the PDS tells the inbox's host about a new writer once, at write time, and
    /// drops that if the inbox doesn't exist; the writer can't tell (a missing space and
    /// one you can't read look alike). The next notice registers the writer and shows all
    /// of them, so `renotify` after each publish, and the link always works for members.
    @discardableResult
    public func share(_ audience: SpaceRef, with dids: [String], gadget: GadgetLink? = nil, message: String? = nil) async throws -> [String] {
        guard !dids.isEmpty else { return [] }
        try await spaces.putMembers(audience, dids)
        var undelivered: [String] = []
        for did in dids {
            do { try await notify(did, .shared, space: audience, gadget: gadget, message: message) }
            catch { undelivered.append(did) }
        }
        return undelivered
    }

    /// Leaves a notice about `gadget` (new or updated) for every member of its audience, up
    /// to `limit` (so members who've joined gadg.at since they were added see it).
    @discardableResult
    public func renotify(_ gadget: GadgetLink, except: Set<String> = [], limit: Int = 50) async throws -> Int {
        var sent = 0
        for did in try await spaces.members(gadget.space).prefix(limit) where !except.contains(did) {
            if (try? await notify(did, .shared, space: gadget.space, gadget: gadget, message: nil)) != nil { sent += 1 }
        }
        return sent
    }

    public func unshare(_ audience: SpaceRef, from dids: [String]) async throws {
        try await spaces.removeMembers(audience, dids)
    }

    /// Asks the author of `link` for access (a notice in their inbox).
    public func requestAccess(_ link: GadgetLink, message: String? = nil) async throws {
        try await notify(link.did, .accessRequest, space: link.space, gadget: link, message: message)
    }

    /// Grants an access request: adds its author to the audience and tells them.
    public func approve(_ request: GadgetNotice) async throws {
        guard request.kind == .accessRequest, request.space.authority == (await me) else { return }
        try await share(request.space, with: [request.author], gadget: request.gadget)
    }

    /// Leaves a notice in `did`'s inbox; returns its record key.
    @discardableResult
    func notify(_ did: String, _ kind: GadgetNotice.Kind, space: SpaceRef, gadget: GadgetLink?, message: String?) async throws -> String {
        var record: [String: Any] = [
            "$type": Gadgat.noticeCollection, "kind": kind.rawValue, "space": space.description,
            "createdAt": ISO8601DateFormatter().string(from: Date()),
        ]
        if let gadget { record["gadget"] = gadget.uri.description }
        if let message, !message.isEmpty { record["message"] = String(message.prefix(300)) }
        let written = try await spaces.putRecord(Gadgat.inbox(of: did), collection: Gadgat.noticeCollection, record: record)
        return String(written.uri.split(separator: "/").last ?? "")
    }

    // MARK: The inbox

    /// Everything in the user's inbox, newest first.
    /// Anyone can write to an inbox, so reading it is bounded: `skipping` authors (blocked,
    /// taken down) aren't asked at all, so their PDS never hears from this phone; at most
    /// `perAuthor` notices are read from each writer; and writers are read a few at a time.
    public func notices(skipping: Set<String> = [], perAuthor: Int = Gadgets.noticesPerAuthor) async throws -> [GadgetNotice] {
        let inbox = Gadgat.inbox(of: await me)
        let credential = try await spaces.credential(for: inbox)
        let writers = try await spaces.writers(credential).filter { !$0.removed && !skipping.contains($0.repo) }.map(\.repo)
        let spaces = spaces
        var out: [GadgetNotice] = []
        await withTaskGroup(of: [GadgetNotice].self) { group in
            var next = writers.makeIterator()
            func add() -> Bool {
                guard let writer = next.next() else { return false }
                group.addTask {
                    // One sender's PDS being down mustn't hide the rest.
                    guard let records = try? await spaces.records(inbox, repo: writer, collection: Gadgat.noticeCollection,
                                                                 credential: credential, limit: perAuthor) else { return [] }
                    return records.compactMap { Gadgets.notice($0, from: writer, inbox: inbox) }
                }
                return true
            }
            for _ in 0..<Gadgets.inboxReadWidth where add() {}
            for await notices in group {
                out += notices
                _ = add()
            }
        }
        return out.sorted { ($0.createdAt ?? "") > ($1.createdAt ?? "") }
    }

    /// How many notices are read from one writer, and how many writers at once.
    public static let noticesPerAuthor = 50
    static let inboxReadWidth = 8

    /// A notice record, if it's well formed and about what it may be about.
    static func notice(_ record: SpaceRecord, from writer: String, inbox: SpaceRef) -> GadgetNotice? {
        guard let object = try? JSONSerialization.jsonObject(with: record.value) as? [String: Any],
              let kind = (object["kind"] as? String).flatMap(GadgetNotice.Kind.init(rawValue:)),
              let space = (object["space"] as? String).flatMap(SpaceRef.init), space.type == Gadgat.audienceType else { return nil }
        let gadget = (object["gadget"] as? String).flatMap(SpaceRecordURI.init).map(GadgetLink.init)
        // A notice can only be about a gadget in the audience it names.
        if let gadget, gadget.space != space { return nil }
        // Access requests and likes are for the user's own audiences (and likes, a gadget in one).
        if kind == .accessRequest || kind == .like, space.authority != inbox.authority { return nil }
        if kind == .like, gadget == nil { return nil }
        return GadgetNotice(author: writer, rkey: record.rkey, kind: kind, space: space, gadget: gadget,
                            message: (object["message"] as? String).map { String($0.prefix(300)) },
                            createdAt: object["createdAt"] as? String)
    }

    /// Drops someone's notices from the inbox (spam). Not permanent: they're back as a writer
    /// if they write again, so the host also keeps its own blocklist and filters `notices()`.
    public func removeFromInbox(_ did: String) async throws {
        let inbox = Gadgat.inbox(of: await me)
        let request = try XRPC.procedure("com.atproto.space.removeWriter", json: ["space": inbox.description, "repo": did],
                                         at: await spaces.account.pds)
        _ = try XRPC.check(try await spaces.account.send(request), "removeWriter")
    }

    // MARK: Reading

    /// The gadgets in an audience the user can read: their own, or one they're a member of.
    public func gadgets(in audience: SpaceRef) async throws -> [RemoteGadget] {
        let credential = audience.authority == (await me) ? nil : try await credential(audience)
        let records = try await spaces.records(audience, repo: audience.authority, collection: Gadgat.gadgetCollection, credential: credential)
        return records.compactMap { record in
            try? RemoteGadget(link: GadgetLink(did: audience.authority, audience: audience.skey, rkey: record.rkey), record: record)
        }
    }

    /// "Shared with you": the gadgets in every audience someone told the user about that
    /// they can actually read (a notice alone proves nothing; membership does).
    /// `known` adds audiences the user is already in without a notice (those of gadgets they
    /// installed from a link), so new gadgets there show up too.
    public func sharedWithMe(_ notices: [GadgetNotice], known: [SpaceRef] = []) async -> [RemoteGadget] {
        let me = await me
        var seen = Set<SpaceRef>()
        var out: [RemoteGadget] = []
        let spaces = notices.filter { $0.kind == .shared }.map(\.space) + known
        for space in spaces where space.type == Gadgat.audienceType && space.authority != me && seen.insert(space).inserted {
            if let found = try? await gadgets(in: space) { out += found }
        }
        return out
    }

    /// One gadget, current version. Throws `.notAMember` if the user can't read it yet.
    public func fetch(_ link: GadgetLink) async throws -> RemoteGadget {
        if link.isPublic { return try await PublicGadgets(resolver: spaces.resolver).fetch(link) }
        if link.isInGroup {
            let credential = link.repo == (await me) ? nil : try await credential(link.space)
            let records = try await spaces.records(link.space, repo: link.repo, collection: Gadgat.gadgetCollection, credential: credential, limit: 200)
            guard let record = records.first(where: { $0.rkey == link.rkey }) else { throw GadgetError.notFound(link) }
            return try RemoteGadget(link: link, record: record)
        }
        guard let found = try await gadgets(in: link.space).first(where: { $0.link.rkey == link.rkey }) else { throw GadgetError.notFound(link) }
        return found
    }

    /// The installable app: its source (checked against the record's CID) and preview.
    public func download(_ gadget: RemoteGadget) async throws -> (app: MiniApp, preview: Data?) {
        if gadget.link.isPublic { return try await PublicGadgets(resolver: spaces.resolver).download(gadget) }
        let credential = gadget.link.repo == (await me) ? nil : try await credential(gadget.link.space)
        let data = try await spaces.blob(gadget.link.space, repo: gadget.link.repo, cid: gadget.sourceCID, credential: credential)
        let app = MiniApp(manifest: gadget.manifest, sources: try Self.sources(data, main: gadget.manifest.main))
        var preview: Data?
        if let cid = gadget.previewCID {
            preview = try? await spaces.blob(gadget.link.space, repo: gadget.link.repo, cid: cid, credential: credential)
            if (preview?.count ?? 0) > Gadgat.maxPreviewBytes { preview = nil }
        }
        return (app, preview)
    }

    /// The preview picture, if it has one (for the install sheet, before installing).
    public func preview(_ gadget: RemoteGadget) async -> Data? {
        if gadget.link.isPublic { return await PublicGadgets(resolver: spaces.resolver).preview(gadget) }
        guard let cid = gadget.previewCID else { return nil }
        let credential = gadget.link.repo == (await me) ? nil : try? await credential(gadget.link.space)
        let data = try? await spaces.blob(gadget.link.space, repo: gadget.link.repo, cid: cid, credential: credential)
        return (data?.count ?? 0) <= Gadgat.maxPreviewBytes ? data : nil
    }

    /// Whether `installed` has a newer version: the current one, if its CID differs.
    public func update(for installed: GadgetVersion) async throws -> RemoteGadget? {
        guard let link = installed.link else { return nil }
        let current = try await fetch(link)
        return current.cid == installed.cid ? nil : current
    }

    func credential(_ space: SpaceRef) async throws -> SpaceCredential {
        do { return try await spaces.credential(for: space) }
        catch let error as XRPCError where error.status == 400 || error.status == 401 || error.status == 403 || error.status == 404 {
            throw GadgetError.notAMember(space)
        }
    }

    /// The source blob's files, with paths and sizes checked (no "..", only .ts/.tsx).
    static func sources(_ data: Data, main: String) throws -> [String: String] {
        guard data.count <= Gadgat.maxSourceBytes else { throw GadgetError.badSource("too big") }
        guard let object = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              let files = object["files"] as? [String: String] else { throw GadgetError.badSource("no files") }
        guard files.count <= Gadgat.maxFiles else { throw GadgetError.badSource("too many files") }
        for path in files.keys {
            let parts = path.split(separator: "/", omittingEmptySubsequences: false)
            guard !path.hasPrefix("/"), !parts.contains(where: { $0.isEmpty || $0 == "." || $0 == ".." }),
                  path.hasSuffix(".ts") || path.hasSuffix(".tsx"), path != MiniApp.entryFile else {
                throw GadgetError.badSource("path \(String(reflecting: path))")
            }
        }
        guard files[main] != nil else { throw GadgetError.badSource("no \(main)") }
        return files
    }
}

// MARK: Public gadgets

/// Public gadgets, read straight from their authors' PDSes: no account needed, so someone
/// who isn't signed in can install one.
public struct PublicGadgets: Sendable {
    public let resolver: IdentityResolver

    public init(resolver: IdentityResolver = IdentityResolver()) {
        self.resolver = resolver
    }

    /// One public gadget, current version.
    public func fetch(_ link: GadgetLink) async throws -> RemoteGadget {
        precondition(link.isPublic)
        let host = try await resolver.pds(link.did)
        let request = XRPC.query("com.atproto.repo.getRecord", ["repo": link.did, "collection": Gadgat.gadgetCollection, "rkey": link.rkey], at: host)
        let data: Data
        do { data = try XRPC.check(try await XRPC.send(request, session: resolver.session), "getRecord") }
        catch let error as XRPCError where error.status == 400 || error.status == 404 { throw GadgetError.notFound(link) }
        let object = try XRPC.object(data)
        guard let cid = object["cid"] as? String, let value = object["value"] as? [String: Any] else { throw GadgetError.notFound(link) }
        let record = SpaceRecord(collection: Gadgat.gadgetCollection, rkey: link.rkey, cid: cid,
                                 value: try JSONSerialization.data(withJSONObject: value))
        return try RemoteGadget(link: link, record: record)
    }

    /// Every public gadget of one author, newest first.
    public func gadgets(by did: String, limit: Int = 100) async throws -> [RemoteGadget] {
        let host = try await resolver.pds(did)
        let request = XRPC.query("com.atproto.repo.listRecords", ["repo": did, "collection": Gadgat.gadgetCollection, "limit": String(min(limit, 100))], at: host)
        let object = try XRPC.object(try XRPC.check(try await XRPC.send(request, session: resolver.session), "listRecords"))
        return (object["records"] as? [[String: Any]] ?? []).compactMap { item in
            guard let uri = item["uri"] as? String, let link = GadgetLink(uri: uri), link.isPublic, link.did == did,
                  let cid = item["cid"] as? String, let value = item["value"] as? [String: Any],
                  let json = try? JSONSerialization.data(withJSONObject: value) else { return nil }
            return try? RemoteGadget(link: link, record: SpaceRecord(collection: Gadgat.gadgetCollection, rkey: link.rkey, cid: cid, value: json))
        }
    }

    /// A blob of `did`'s, checked against its CID.
    func blob(_ did: String, cid: String) async throws -> Data {
        let host = try await resolver.pds(did)
        let request = XRPC.query("com.atproto.sync.getBlob", ["did": did, "cid": cid], at: host)
        let data = try XRPC.check(try await XRPC.send(request, session: resolver.session), "getBlob")
        guard CID.rawSHA256(data) == cid else { throw SpaceError.blobMismatch(cid) }
        return data
    }

    /// The installable app (its source checked against the record's CID) and preview.
    public func download(_ gadget: RemoteGadget) async throws -> (app: MiniApp, preview: Data?) {
        let data = try await blob(gadget.link.did, cid: gadget.sourceCID)
        let app = MiniApp(manifest: gadget.manifest, sources: try Gadgets.sources(data, main: gadget.manifest.main))
        return (app, await preview(gadget))
    }

    public func preview(_ gadget: RemoteGadget) async -> Data? {
        guard let cid = gadget.previewCID, let data = try? await blob(gadget.link.did, cid: cid) else { return nil }
        return data.count <= Gadgat.maxPreviewBytes ? data : nil
    }

    /// Whether `installed` (a public gadget's version) has a newer version.
    public func update(for installed: GadgetVersion) async throws -> RemoteGadget? {
        guard let link = installed.link, link.isPublic else { return nil }
        let current = try await fetch(link)
        return current.cid == installed.cid ? nil : current
    }
}
