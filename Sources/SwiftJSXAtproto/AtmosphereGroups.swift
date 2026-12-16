import Foundation
import SwiftJSXHost

// Atmosphere Groups (atmospheregroups.org, beta): a group is its own DID on a group host,
// with permissioned spaces under it. Its `meta` space holds how to present it (name,
// picture, description), its `members` space who's in it, and apps get spaces of their
// own: gadg.at's is `at.gadg.space/self`, where members publish gadgets for the group and
// those gadgets keep the group's shared data.
//
// Two namespaces are in use: the standard's `org.atgrp.*`, and `fyi.opensocial.*`, the
// reference host's (opensocial.fyi) from an earlier draft, whose profile also has a
// banner, topics, a location and links. Both are read; the standard's wins where a group
// has both.

/// An atmosphere group: its DID, how to present it, and its spaces.
public struct AtmosphereGroup: Hashable, Codable, Sendable, Identifiable {
    public enum Namespace: String, Codable, Sendable, CaseIterable {
        case atgrp = "org.atgrp"
        case opensocial = "fyi.opensocial"

        var profileCollection: String { self == .atgrp ? "org.atgrp.about" : "fyi.opensocial.profile" }
        var membershipCollection: String { "\(rawValue).membership" }
        var confirmationCollection: String { self == .atgrp ? "org.atgrp.confirmation" : "fyi.opensocial.acceptance" }
    }

    /// How the group presents itself (its `about`, or the reference host's `profile`).
    public struct Profile: Hashable, Codable, Sendable {
        public var displayName: String
        public var description: String?
        public var avatar: String?
        public var banner: String?
        public var topics: [String] = []
        public var location: String?
        public var online: Bool = false
        public var website: String?
        public var links: [Link] = []
        public var joinPolicy: String?

        public struct Link: Hashable, Codable, Sendable {
            public var url: String
            public var title: String?

            public init(url: String, title: String? = nil) {
                self.url = url
                self.title = title
            }
        }

        /// Its website, then its links.
        public var allLinks: [Link] { (website.map { [Link(url: $0)] } ?? []) + links.filter { $0.url != website } }

        public init(displayName: String) { self.displayName = displayName }
    }

    public let did: String
    public var handle: String?
    public let namespace: Namespace
    public var profile: Profile

    public var id: String { did }
    public var name: String { profile.displayName.isEmpty ? (handle ?? did) : profile.displayName }
    public var meta: SpaceRef { SpaceRef(authority: did, type: "\(namespace.rawValue).meta", skey: "self") }
    public var members: SpaceRef { SpaceRef(authority: did, type: "\(namespace.rawValue).members", skey: "self") }
    /// gadg.at's space in the group: the gadgets members publish for it, and their data.
    public var gadgets: SpaceRef { Self.gadgetSpace(did) }

    public static func gadgetSpace(_ group: String) -> SpaceRef { SpaceRef(authority: group, type: Gadgat.audienceType, skey: "self") }

    public init(did: String, handle: String? = nil, namespace: Namespace, profile: Profile) {
        self.did = did
        self.handle = handle
        self.namespace = namespace
        self.profile = profile
    }
}

/// A member of a group: their DID and the roles the group gave them.
public struct GroupMember: Hashable, Sendable, Identifiable {
    public let did: String
    public let roles: [String]
    public var id: String { did }
    public var isAdmin: Bool { roles.contains("admin") }
}

/// Reading the groups a person is in, as them.
public struct AtmosphereGroups: Sendable {
    public let spaces: Spaces

    public init(spaces: Spaces) { self.spaces = spaces }

    private var resolver: IdentityResolver { spaces.resolver }

    /// The groups the signed-in user is in. Their PDS lists the `members` spaces they hold a
    /// repo in (their confirmation), which includes groups they've left; reading the space
    /// is what proves membership, so each one is confirmed by getting a credential.
    public func mine() async throws -> [AtmosphereGroup] {
        var candidates: [(String, AtmosphereGroup.Namespace)] = []
        for namespace in AtmosphereGroup.Namespace.allCases {
            let listed = (try? await spaces.list(type: "\(namespace.rawValue).members")) ?? []
            for space in listed where space.skey == "self" && !candidates.contains(where: { $0.0 == space.authority }) {
                candidates.append((space.authority, namespace))
            }
        }
        return await withTaskGroup(of: AtmosphereGroup?.self) { tasks in
            for (did, namespace) in candidates {
                tasks.addTask {
                    let members = SpaceRef(authority: did, type: "\(namespace.rawValue).members", skey: "self")
                    guard (try? await spaces.credential(for: members)) != nil else { return nil }
                    return try? await group(did, namespace: namespace)
                }
            }
            var out: [AtmosphereGroup] = []
            for await group in tasks { if let group { out.append(group) } }
            return out.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        }
    }

    /// One group: its profile from its `meta` space (which needs a signed-in reader; many
    /// groups make it public). With no namespace given, the standard's is tried first.
    public func group(_ did: String, namespace: AtmosphereGroup.Namespace? = nil) async throws -> AtmosphereGroup {
        let handle = await resolver.verifiedHandle(did)
        var lastError: Error = GroupError.notAGroup(did)
        for ns in namespace.map({ [$0] }) ?? AtmosphereGroup.Namespace.allCases {
            let group = AtmosphereGroup(did: did, handle: handle, namespace: ns, profile: .init(displayName: ""))
            do {
                let credential = try await spaces.credential(for: group.meta)
                let records = try await spaces.records(group.meta, repo: did, collection: ns.profileCollection, credential: credential)
                guard let record = records.first(where: { $0.rkey == "self" }),
                      let object = try JSONSerialization.jsonObject(with: record.value) as? [String: Any] else {
                    return AtmosphereGroup(did: did, handle: handle, namespace: ns, profile: .init(displayName: handle ?? ""))
                }
                var profile = Self.profile(object)
                if ns == .atgrp, profile.joinPolicy == nil,
                   let config = try? await spaces.records(group.meta, repo: did, collection: "org.atgrp.config", credential: credential).first,
                   let configObject = try? JSONSerialization.jsonObject(with: config.value) as? [String: Any] {
                    profile.joinPolicy = configObject["joinPolicy"] as? String
                }
                return AtmosphereGroup(did: did, handle: handle, namespace: ns, profile: profile)
            } catch {
                lastError = error
            }
        }
        throw lastError
    }

    /// The profile's fields, from either namespace's record, trimmed to the lexicon's limits.
    static func profile(_ object: [String: Any]) -> AtmosphereGroup.Profile {
        func text(_ key: String, _ max: Int) -> String? {
            (object[key] as? String).map { String($0.prefix(max)) }.flatMap { $0.isEmpty ? nil : $0 }
        }
        var profile = AtmosphereGroup.Profile(displayName: text("displayName", 64) ?? "")
        profile.description = text("description", 2000)
        profile.avatar = (object["avatar"] as? [String: Any]).flatMap(RemoteGadget.blobCID)
        profile.banner = (object["banner"] as? [String: Any]).flatMap(RemoteGadget.blobCID)
        profile.topics = (object["topics"] as? [[String: Any]] ?? []).prefix(10).compactMap { ($0["topic"] as? String).map { String($0.prefix(64)) } }
        profile.online = object["online"] as? Bool ?? false
        let website = text("website", 2048) ?? text("url", 2048)
        profile.website = website.flatMap { Self.isWebURL($0) ? $0 : nil }
        profile.links = (object["links"] as? [[String: Any]] ?? []).prefix(5).compactMap { link in
            guard let url = link["url"] as? String, Self.isWebURL(url) else { return nil }
            return .init(url: url, title: (link["title"] as? String).map { String($0.prefix(64)) })
        }
        profile.joinPolicy = text("joinPolicy", 40)
        if let location = object["location"] as? [String: Any] {
            let parts = [location["name"], location["locality"], location["region"], location["country"]].compactMap { $0 as? String }.filter { !$0.isEmpty }
            var seen = Set<String>()
            profile.location = parts.filter { seen.insert($0).inserted }.prefix(3).joined(separator: ", ").nilIfEmpty
        }
        return profile
    }

    static func isWebURL(_ text: String) -> Bool {
        guard let url = URL(string: text), let scheme = url.scheme?.lowercased() else { return false }
        return (scheme == "https" || scheme == "http") && url.host != nil
    }

    /// The group's avatar or banner: a blob in its `meta` space, checked against its CID.
    public func image(_ group: AtmosphereGroup, cid: String) async throws -> Data {
        let credential = try await spaces.credential(for: group.meta)
        let data = try await spaces.blob(group.meta, repo: group.did, cid: cid, credential: credential)
        guard data.count <= 2_000_000 else { throw GroupError.tooBig }
        return data
    }

    /// Who's in the group: the group's membership records, each confirmed by the member's
    /// own confirmation (the spec's roster). Needs read access to the `members` space.
    public func members(_ group: AtmosphereGroup) async throws -> [GroupMember] {
        let credential = try await spaces.credential(for: group.members)
        let memberships = try await spaces.records(group.members, repo: group.did, collection: group.namespace.membershipCollection,
                                                   credential: credential, limit: 1000)
        let writers = Set(try await spaces.writers(credential).filter { !$0.removed }.map(\.repo))
        return memberships.compactMap { record -> GroupMember? in
            guard IdentityResolver.isDID(record.rkey), writers.contains(record.rkey),
                  let object = try? JSONSerialization.jsonObject(with: record.value) as? [String: Any] else { return nil }
            return GroupMember(did: record.rkey, roles: (object["roles"] as? [String] ?? []).prefix(20).map { String($0.prefix(64)) })
        }
    }

    /// Whether gadg.at is set up in the group (its `at.gadg.space/self` exists and the user
    /// may read it). Setting it up takes an admin: see `setupInstructions`.
    public func hasGadgetSpace(_ group: AtmosphereGroup) async -> Bool {
        do {
            _ = try await spaces.credential(for: group.gadgets)
            return true
        } catch {
            return false
        }
    }

    /// The gadgets members published for the group: every writer's records in its space.
    public func gadgets(in group: AtmosphereGroup) async throws -> [RemoteGadget] {
        let space = group.gadgets
        let credential = try await spaces.credential(for: space)
        let me = await spaces.account.did
        let writers = try await spaces.writers(credential).filter { !$0.removed }.map(\.repo)
        return await withTaskGroup(of: [RemoteGadget].self) { tasks in
            for writer in Set(writers + [me]) {
                tasks.addTask {
                    let records = (try? await spaces.records(space, repo: writer, collection: Gadgat.gadgetCollection,
                                                             credential: writer == me ? nil : credential, limit: 200)) ?? []
                    return records.compactMap { record in
                        try? RemoteGadget(link: GadgetLink(did: group.did, audience: space.skey, rkey: record.rkey, author: writer), record: record)
                    }
                }
            }
            var out: [RemoteGadget] = []
            for await found in tasks { out += found }
            return out.sorted { ($0.createdAt ?? "") > ($1.createdAt ?? "") }
        }
    }

    /// Publishes `app` for the group: into the group's gadg.at space, in the user's own
    /// repo (members write as themselves). With `shareData`, its data lives in its own
    /// part of that space, so every member's copy shares it. `replacing` is the rkey of a
    /// version already published there.
    public func publish(_ app: MiniApp, to group: AtmosphereGroup, replacing rkey: String? = nil, preview: Data? = nil,
                        forkedFrom: GadgetVersion? = nil, shareData: Bool) async throws -> (link: GadgetLink, version: GadgetVersion, dataTarget: String?) {
        let me = await spaces.account.did
        let rkey = rkey ?? DataIDs.tid()
        let link = GadgetLink(did: group.did, audience: group.gadgets.skey, rkey: rkey, author: me)
        let target = shareData ? DataSync.Target(space: group.gadgets, partition: link.dataPartition).description : nil
        let published = try await Gadgets(spaces: spaces).publish(app, to: group.gadgets, replacing: rkey, preview: preview,
                                                                   forkedFrom: forkedFrom, dataTarget: target)
        return (published.link, published.version, target)
    }

    /// Takes down a gadget the user published for a group.
    public func unpublish(_ link: GadgetLink) async throws {
        try await spaces.deleteRecord(link.space, collection: Gadgat.gadgetCollection, rkey: link.rkey)
    }

    /// What an admin does to add gadg.at to a group: create its space, readable and
    /// writable by members. The standard does this with a session for the group account,
    /// which gadg.at can't get yet, so the host's own console does it.
    public static func setupInstructions(_ group: AtmosphereGroup) -> String {
        "In your group host's console, add a space of type “\(Gadgat.audienceType)” with the key “self” that the member role can read and write."
    }
}

public enum GroupError: Error, CustomStringConvertible, Sendable {
    case notAGroup(String)
    case tooBig

    public var description: String {
        switch self {
        case .notAGroup(let did): "\(did) isn't a group you can read."
        case .tooBig: "The group's picture is over 2 MB."
        }
    }
}

private extension String {
    var nilIfEmpty: String? { isEmpty ? nil : self }
}
