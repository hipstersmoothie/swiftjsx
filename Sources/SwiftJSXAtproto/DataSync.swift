import Foundation
import SwiftJSX
import SwiftJSXHost

/// Syncs gadgets' data stores with the signed-in user's PDS, and answers their
/// public-record calls. Set it as `GadgetDataStore.service`.
///
/// Each gadget's data is a space, `at:space/<did>/at.gadg.data/<gadget id>`, until
/// it's shared with a group (`share`): then it's the group's data space, whose
/// members all write. A gadget's own records are `at.gadg.record`s with the key
/// `<type>:<id>`; records of an existing lexicon are kept as themselves.
public final class DataSync: GadgetDataService, @unchecked Sendable {
    public static let spaceType = "at.gadg.data"
    public static let recordCollection = DataSchema.recordCollection

    /// Where a store syncs: a space, and in an atmosphere group's space (which all the
    /// group's gadgets share) the gadget's part of it, kept as `<space>#<partition>`.
    /// Records in a partition have keys `<partition>~<key>`.
    public struct Target: Hashable, Sendable, CustomStringConvertible {
        public let space: SpaceRef?
        public let partition: String?

        public init(space: SpaceRef, partition: String? = nil) {
            self.space = space
            self.partition = partition
        }

        public init(_ text: String) {
            let parts = text.split(separator: "#", maxSplits: 1).map(String.init)
            space = parts.first.flatMap(SpaceRef.init)
            partition = parts.count > 1 && Self.isPartition(parts[1]) ? parts[1] : nil
        }

        public var description: String { (space?.description ?? "") + (partition.map { "#\($0)" } ?? "") }

        static func isPartition(_ text: String) -> Bool {
            !text.isEmpty && text.count <= 200 && text.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber || "-_.:".contains($0)) }
        }

        func key(_ rkey: String) -> String { partition.map { "\($0)~\(rkey)" } ?? rkey }

        /// A record's key without the partition, or nil if it's another gadget's.
        func local(_ rkey: String) -> String? {
            guard let partition else { return rkey.contains("~") ? nil : rkey }
            return rkey.hasPrefix(partition + "~") ? String(rkey.dropFirst(partition.count + 1)) : nil
        }
    }

    public let resolver: IdentityResolver
    /// Whether the user let `gadget` (its id) publish `collection` publicly. The host
    /// asks when installing; default: no.
    public var publishGrant: @Sendable (_ gadget: String, _ collection: String) -> Bool = { _, _ in false }
    /// How long to wait after a write before syncing (writes in a burst go together).
    public var debounce: Duration = .milliseconds(600)

    private let lock = NSLock()
    private var session: (any Account)?
    private var handle: String?
    private var did: String?
    private var created = Set<String>()
    private var credentials: [String: SpaceCredential] = [:]
    private var scheduled = Set<ObjectIdentifier>()
    private var running: [ObjectIdentifier: Task<Void, Never>] = [:]
    private var again = Set<ObjectIdentifier>()
    private var stores: [ObjectIdentifier: GadgetDataStore] = [:]

    public init(resolver: IdentityResolver = IdentityResolver()) {
        self.resolver = resolver
    }

    /// Signs in (or out, with nil): every known store syncs as the new account.
    public func setAccount(_ account: (any Account)?, did: String?, handle: String?) {
        let known = lock.withLock { () -> [GadgetDataStore] in
            self.session = account
            self.did = did
            self.handle = handle
            created = []
            credentials = [:]
            return Array(stores.values)
        }
        for store in known {
            store.setStatus([:])
            if account != nil { storeChanged(store) }
        }
    }

    public func account() -> (did: String, handle: String?)? {
        lock.withLock { did.map { ($0, handle) } }
    }

    private var current: (any Account)? { lock.withLock { session } }

    // MARK: Syncing

    public func storeChanged(_ store: GadgetDataStore) {
        let id = ObjectIdentifier(store)
        let first = lock.withLock { () -> Bool in
            stores[id] = store
            guard session != nil else { return false }
            if running[id] != nil { again.insert(id); return false }
            return scheduled.insert(id).inserted
        }
        guard first else { return }
        let delay = debounce
        Task { [weak self] in
            try? await Task.sleep(for: delay)
            self?.startSync(store)
        }
    }

    private func startSync(_ store: GadgetDataStore) {
        let id = ObjectIdentifier(store)
        let task = Task { [weak self] in
            guard let self else { return }
            do {
                try await self.sync(store)
            } catch {
                store.setStatus(["state": "error", "error": String(describing: error)])
            }
            let repeatIt = self.lock.withLock { () -> Bool in
                running[id] = nil
                return again.remove(id) != nil
            }
            if repeatIt { self.storeChanged(store) }
        }
        lock.withLock {
            scheduled.remove(id)
            running[id] = task
        }
    }

    /// Syncs one store now: pushes its pending writes, then pulls every writer's records.
    public func sync(_ store: GadgetDataStore) async throws {
        guard let account = current else { return }
        let did = await account.did
        let spaces = Spaces(account: account, resolver: resolver)
        let target = try await target(store, did: did, spaces: spaces)
        guard let space = target.space else { return }
        let shared = space.authority != did || space.skey != Self.personalKey(store)
        store.setStatus(["state": "syncing", "shared": shared])
        store.setSyncTarget(space: target.description, did: did)
        try await push(store, target: target, spaces: spaces)
        try await pull(store, target: target, did: did, spaces: spaces)
        store.setStatus(["state": "synced", "shared": shared])
    }

    /// The gadget is being deleted: deletes its own data space from the PDS (signed
    /// in). A group's space it was shared into stays (it's the group's data). Throws
    /// if the PDS can't be reached; signed out, there's nothing to do.
    public func deleteRemoteData(_ store: GadgetDataStore) async throws {
        guard let account = current else { return }
        let did = await account.did
        let space = SpaceRef(authority: did, type: Self.spaceType, skey: Self.personalKey(store))
        let id = ObjectIdentifier(store)
        lock.withLock {
            running[id]?.cancel()
            stores[id] = nil
            scheduled.remove(id)
            again.remove(id)
            created.remove(space.description)
        }
        do {
            try await Spaces(account: account, resolver: resolver).delete(space)
        } catch let error as XRPCError where ["SpaceNotFound", "NotFound", "RecordNotFound"].contains(error.error) {}
    }

    /// The gadget's id (its folder), which keys its personal space.
    static func personalKey(_ store: GadgetDataStore) -> String {
        store.directory.lastPathComponent
    }

    private func target(_ store: GadgetDataStore, did: String, spaces: Spaces) async throws -> Target {
        let current = store.syncTarget
        let target: Target
        if let text = current.space, case let parsed = Target(text), let ref = parsed.space, ref.authority != current.did || current.did == did {
            target = parsed  // a group's space, or this account's own
        } else {
            target = Target(space: SpaceRef(authority: did, type: Self.spaceType, skey: Self.personalKey(store)))
        }
        if let space = target.space, space.authority == did, space.type == Self.spaceType, lock.withLock({ !created.contains(space.description) }) {
            try await spaces.create(type: Self.spaceType, skey: space.skey, policy: Spaces.memberPolicy())
            lock.withLock { _ = created.insert(space.description) }
        }
        return target
    }

    private func push(_ store: GadgetDataStore, target: Target, spaces: Spaces) async throws {
        guard let space = target.space else { return }
        for (collection, id, version) in store.pendingWrites() {
            let (nsid, local) = Self.remote(collection, id)
            let rkey = target.key(local)
            if DataSchema.isTypeName(collection) {
                var record: [String: Any] = ["$type": Self.recordCollection, "type": collection, "updatedAt": version.updatedAt]
                if version.deleted == true { record["deleted"] = true } else { record["value"] = version.value?.any ?? NSNull() }
                let written = try await spaces.putRecord(space, collection: nsid, rkey: rkey, record: record)
                store.pushed(collection, id: id, version: version, cid: written.cid)
            } else if version.deleted == true {
                do {
                    try await spaces.deleteRecord(space, collection: nsid, rkey: rkey)
                } catch let error as XRPCError where error.error == "RecordNotFound" {}
                store.pushed(collection, id: id, version: version, cid: nil)
            } else {
                var record = version.value?.any as? [String: Any] ?? [:]
                record["$type"] = nsid
                let written = try await spaces.putRecord(space, collection: nsid, rkey: rkey, record: record)
                store.pushed(collection, id: id, version: version, cid: written.cid)
            }
        }
    }

    /// Where an item lives on the PDS: (collection, record key).
    static func remote(_ collection: String, _ id: String) -> (String, String) {
        DataSchema.isTypeName(collection) ? (recordCollection, "\(collection):\(id)") : (collection, id)
    }

    private func pull(_ store: GadgetDataStore, target: Target, did: String, spaces: Spaces) async throws {
        guard let space = target.space else { return }
        let schema = store.schema
        let lexicons = schema.lexicons.filter { $0.value != .read }.keys.sorted()
        let personal = space.authority == did && space.skey == Self.personalKey(store)
        var writers = [did]
        var credential: SpaceCredential?
        if !personal {
            let cred = try await self.credential(space, spaces: spaces)
            credential = cred
            writers = try await spaces.writers(cred).filter { !$0.removed }.map(\.repo)
            if !writers.contains(did) { writers.append(did) }
        }
        for writer in writers {
            var records: [String: [String: GadgetDataStore.Version]] = [:]
            // My own records: read as the owner of my repo (no credential needed).
            let cred = writer == did && space.authority == did ? nil : credential
            for item in try await spaces.records(space, repo: writer, collection: Self.recordCollection, credential: writer == did ? nil : cred) {
                guard let rkey = target.local(item.rkey),
                      let value = try JSONSerialization.jsonObject(with: item.value) as? [String: Any],
                      let type = value["type"] as? String, DataSchema.isTypeName(type),
                      rkey.hasPrefix(type + ":") else { continue }
                let id = String(rkey.dropFirst(type.count + 1))
                records[type, default: [:]][id] = .init(value: value["deleted"] as? Bool == true ? nil : JSONValue(any: value["value"]),
                                                        updatedAt: value["updatedAt"] as? String ?? "",
                                                        deleted: value["deleted"] as? Bool == true ? true : nil, cid: item.cid)
            }
            for nsid in lexicons {
                for item in try await spaces.records(space, repo: writer, collection: nsid, credential: writer == did ? nil : cred) {
                    guard let rkey = target.local(item.rkey),
                          let value = try JSONSerialization.jsonObject(with: item.value) as? [String: Any] else { continue }
                    let stamp = value["updatedAt"] as? String ?? value["createdAt"] as? String ?? ""
                    records[nsid, default: [:]][rkey] = .init(value: JSONValue(any: value), updatedAt: stamp, deleted: nil, cid: item.cid)
                }
            }
            store.replaceWriter(writer, records: records, isMe: writer == did)
        }
        store.keepWriters(Set(writers))
    }

    private func credential(_ space: SpaceRef, spaces: Spaces) async throws -> SpaceCredential {
        if let cached = lock.withLock({ credentials[space.description] }), cached.expiresAt.timeIntervalSinceNow > 30 { return cached }
        let fresh = try await spaces.credential(for: space)
        lock.withLock { credentials[space.description] = fresh }
        return fresh
    }

    // MARK: Sharing a gadget's data

    /// Moves a gadget's data into a group data space owned by the signed-in user,
    /// whose members (`dids`) can all read and write it. Returns the space (to
    /// put in the published gadget, so members' copies sync with it).
    @discardableResult
    public func share(_ store: GadgetDataStore, key: String, with dids: [String]) async throws -> SpaceRef {
        guard let account = current else { throw DataError.signedOut }
        let did = await account.did
        let spaces = Spaces(account: account, resolver: resolver)
        let space = try await spaces.create(type: Self.spaceType, skey: key, policy: Spaces.memberPolicy())
        lock.withLock { _ = created.insert(space.description) }
        if !dids.isEmpty { try await spaces.putMembers(space, dids, write: true) }
        store.setSyncTarget(space: space.description, did: did)
        try await sync(store)
        return space
    }

    /// Follows a group data space someone shared (an installed gadget's).
    public func join(_ store: GadgetDataStore, space: SpaceRef) async throws {
        try await join(store, target: Target(space: space))
    }

    /// Follows where a gadget's data is kept: a data space someone shared, or its part
    /// of an atmosphere group's space (`RemoteGadget.dataTarget`).
    public func join(_ store: GadgetDataStore, target: Target) async throws {
        guard let account = current else { throw DataError.signedOut }
        store.setSyncTarget(space: target.description, did: await account.did)
        try await sync(store)
    }

    /// Adds or removes members of a group data space the user owns.
    public func setMembers(_ space: SpaceRef, add: [String] = [], remove: [String] = []) async throws {
        guard let account = current else { throw DataError.signedOut }
        let spaces = Spaces(account: account, resolver: resolver)
        if !add.isEmpty { try await spaces.putMembers(space, add, write: true) }
        if !remove.isEmpty { try await spaces.removeMembers(space, remove) }
    }

    // MARK: Public records

    public func publicRecords(collection: String, repo: String, limit: Int, cursor: String?) async throws -> (records: [[String: Any]], cursor: String?) {
        let did: String
        if repo == "self" {
            guard let mine = account()?.did else { throw DataError.signedOut }
            did = mine
        } else {
            did = try await resolver.resolveDID(repo)
        }
        let pds = try await resolver.pds(did)
        var params = ["repo": did, "collection": collection, "limit": String(min(max(limit, 1), 100))]
        if let cursor { params["cursor"] = cursor }
        let request = XRPC.query("com.atproto.repo.listRecords", params, at: pds)
        let object = try XRPC.object(try XRPC.check(try await XRPC.send(request, session: resolver.session), "listRecords"))
        let records = (object["records"] as? [[String: Any]] ?? []).compactMap { item -> [String: Any]? in
            guard let uri = item["uri"] as? String, let cid = item["cid"] as? String, let value = item["value"] else { return nil }
            return ["uri": uri, "cid": cid, "value": value]
        }
        return (records, object["cursor"] as? String)
    }

    public func publish(collection: String, record: [String: Any], store: GadgetDataStore) async throws -> (uri: String, cid: String) {
        guard let account = current else { throw DataError.signedOut }
        let gadget = Self.personalKey(store)
        guard publishGrant(gadget, collection) else { throw PublishError.notGranted(collection) }
        if let session = account as? OAuthSession {
            let scope = await session.state.scope
            guard Self.scope(scope, allowsPublishing: collection) else { throw PublishError.needsStepUp(collection) }
        }
        let did = await account.did
        let request = try XRPC.procedure("com.atproto.repo.createRecord", json: ["repo": did, "collection": collection, "record": record],
                                         at: await account.pds)
        let object = try XRPC.object(try XRPC.check(try await account.send(request), "createRecord"))
        guard let uri = object["uri"] as? String, let cid = object["cid"] as? String else { throw URLError(.cannotParseResponse) }
        return (uri, cid)
    }

    public func unpublish(uri: String, store: GadgetDataStore) async throws {
        guard let account = current, let parsed = AtURI(uri) else { throw DataError.signedOut }
        let did = await account.did
        guard parsed.repo == did, publishGrant(Self.personalKey(store), parsed.collection) else { throw PublishError.notGranted(parsed.collection) }
        let request = try XRPC.procedure("com.atproto.repo.deleteRecord", json: ["repo": did, "collection": parsed.collection, "rkey": parsed.rkey],
                                         at: await account.pds)
        _ = try XRPC.check(try await account.send(request), "deleteRecord")
    }

    /// Whether a granted scope string (as the PDS returned it) covers creating `collection` records.
    public static func scope(_ granted: String, allowsPublishing collection: String) -> Bool {
        granted.split(separator: " ").contains { item in
            guard item.hasPrefix("repo:") else { return false }
            let rest = item.dropFirst(5)
            let name = rest.split(separator: "?").first.map(String.init) ?? ""
            let query = rest.contains("?") ? String(rest.split(separator: "?", maxSplits: 1)[1]) : ""
            let collections = name.isEmpty ? query.split(separator: "&").filter { $0.hasPrefix("collection=") }.map { String($0.dropFirst(11)) } : [name]
            let actions = query.split(separator: "&").filter { $0.hasPrefix("action=") }.map { String($0.dropFirst(7)) }
            return (collections.contains("*") || collections.contains(collection)) && (actions.isEmpty || actions.contains("create"))
        }
    }

    public enum PublishError: Error, CustomStringConvertible, Sendable {
        case notGranted(String)
        case needsStepUp(String)

        public var description: String {
            switch self {
            case .notGranted(let collection): "The user hasn't allowed this gadget to publish \(collection) publicly."
            case .needsStepUp(let collection): "Publishing \(collection) needs the user to sign in again to allow it (gadg.at asks them)."
            }
        }
    }
}
