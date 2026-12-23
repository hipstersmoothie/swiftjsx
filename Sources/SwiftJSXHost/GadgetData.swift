import Foundation
import SwiftJSX

/// A gadget's record types (manifest.json's `data`) and the lexicons it uses
/// (`lexicons`), with the documents loaded so far: validates writes and
/// generates the workspace's `gadget-data.d.ts`.
public struct DataSchema: @unchecked Sendable {
    /// The NSID under which a gadget's own types live while validating.
    static let localNSID = "local.gadget.data"
    /// The collection its own records are stored in, on atproto.
    public static let recordCollection = "at.gadg.record"

    public var types: [String: JSONValue]
    public var lexicons: [String: LexiconAccess]
    public var lexicon: Lexicon

    public init(types: [String: JSONValue] = [:], lexicons: [String: LexiconAccess] = [:], docs: [LexiconDoc] = []) {
        self.types = types
        self.lexicons = lexicons
        var all = docs
        if let local = Self.localDoc(types) { all.append(local) }
        lexicon = Lexicon(all)
    }

    static func localDoc(_ types: [String: JSONValue]) -> LexiconDoc? {
        guard !types.isEmpty else { return nil }
        let object: [String: Any] = ["lexicon": 1, "id": localNSID, "defs": types.mapValues(\.any)]
        guard let data = try? JSONSerialization.data(withJSONObject: object) else { return nil }
        return try? LexiconDoc(json: data)
    }

    /// Whether `name` names a gadget's own type ("todo") rather than an NSID.
    public static func isTypeName(_ name: String) -> Bool {
        name.range(of: #"^[a-z][a-zA-Z0-9]{0,63}$"#, options: .regularExpression) != nil
    }

    /// What's wrong with manifest.json's `data`.
    static func problems(_ types: [String: JSONValue]) -> [String] {
        var out: [String] = []
        for name in types.keys.sorted() {
            guard isTypeName(name) else {
                out.append("data: \"\(name)\" must be a short camelCase name starting with a lowercase letter (\"todo\", \"shoppingItem\")")
                continue
            }
            guard case .object(let def) = types[name]!, case .string(let type) = def["type"] ?? .null else {
                out.append("data.\(name): must be a lexicon object def: { \"type\": \"object\", \"required\": [...], \"properties\": { ... } }")
                continue
            }
            if type != "object" { out.append("data.\(name): \"type\" must be \"object\"") }
            if case .object(let properties) = def["properties"] ?? .null {
                for (key, property) in properties {
                    guard case .object(let p) = property, case .string(let kind) = p["type"] ?? .null else {
                        out.append("data.\(name).properties.\(key): needs a \"type\" (string, integer, boolean, array, object, ref, union, blob, unknown)")
                        continue
                    }
                    if kind == "number" { out.append("data.\(name).properties.\(key): lexicons have no \"number\"; use \"integer\" (store cents, or tenths) or \"string\"") }
                }
            } else {
                out.append("data.\(name): needs \"properties\"")
            }
        }
        return out
    }

    /// Whether a gadget may use `collection` (`"todo"` or an NSID) for private records.
    func access(_ collection: String) -> LexiconAccess? {
        Self.isTypeName(collection) ? (types[collection] != nil ? .write : nil) : lexicons[collection]
    }

    /// Problems with writing `value` into `collection` (empty: fine).
    public func validate(_ value: Any, collection: String) -> [String] {
        if Self.isTypeName(collection) {
            guard case .object = types[collection] ?? .null, let def = lexicon.docs[Self.localNSID]?.defs[collection] else {
                return ["\"\(collection)\" isn't declared in manifest.json's \"data\""]
            }
            return lexicon.validate(value, schema: def, base: Self.localNSID)
        }
        guard lexicons[collection] != nil else {
            return ["\"\(collection)\" isn't in manifest.json's \"lexicons\""]
        }
        guard lexicon.docs[collection] != nil else { return [] } // not loaded yet: checked when it is
        return lexicon.validateRecord(value, nsid: collection)
    }

    /// `gadget-data.d.ts`: the types, and the maps that type `useCollection`,
    /// `usePublicRecords` and `publishRecord`.
    public func typeScript() -> String {
        var out = ["// Generated from manifest.json (\"data\" and \"lexicons\"). Don't edit; change manifest.json.",
                   "import type { BlobRef } from \"swiftjsx\";", ""]
        if let local = lexicon.docs[Self.localNSID] {
            for name in types.keys.sorted() {
                guard let def = local.defs[name] else { continue }
                let description = (def["description"] as? String).map { "/** \($0) */\n" } ?? ""
                out.append("\(description)export interface \(Lexicon.pascal(name)) \(lexicon.objectType(def, base: Self.localNSID, typeTag: nil, indent: ""))\n")
            }
        }
        let roots = lexicons.keys.sorted().map { ($0, "main") }
            + types.keys.sorted().map { (Self.localNSID, $0) }
        let declarations = lexicon.typeScript(reachableFrom: roots, excluding: [Self.localNSID])
        if !declarations.isEmpty { out.append(declarations + "\n") }
        func type(_ nsid: String) -> String {
            lexicon.docs[nsid]?.recordObject != nil ? Lexicon.typeName(nsid) : "{ [key: string]: unknown }"
        }
        var data = types.keys.sorted().map { "    \($0): \(Lexicon.pascal($0));" }
        data += lexicons.filter { $0.value != .read }.keys.sorted().map { "    \(String(reflecting: $0)): \(type($0));" }
        let read = lexicons.keys.sorted().map { "    \(String(reflecting: $0)): \(type($0));" }
        let publish = lexicons.filter { $0.value == .publish }.keys.sorted().map { "    \(String(reflecting: $0)): \(type($0));" }
        out.append("declare module \"swiftjsx\" {")
        out.append("  interface GadgetData {\n\(data.joined(separator: "\n"))\n  }")
        out.append("  interface PublicRecords {\n\(read.joined(separator: "\n"))\n  }")
        out.append("  interface PublishRecords {\n\(publish.joined(separator: "\n"))\n  }")
        out.append("}")
        return out.joined(separator: "\n").replacingOccurrences(of: "\n  {\n\n  }", with: " {}") + "\n"
    }
}

/// What a gadget's data store needs from outside it: syncing with the user's PDS,
/// public records, and the lexicons it uses. The host app sets one
/// (`GadgetDataStore.service`); without it, data stays on the phone.
public protocol GadgetDataService: AnyObject, Sendable {
    /// The store has writes to push (or was opened): sync it soon.
    func storeChanged(_ store: GadgetDataStore)
    /// The signed-in account, if any: (did, handle).
    func account() -> (did: String, handle: String?)?
    /// Public records of `collection` in `repo` ("self", a DID or a handle), newest first.
    func publicRecords(collection: String, repo: String, limit: Int, cursor: String?) async throws -> (records: [[String: Any]], cursor: String?)
    /// Writes a public record into the user's repo (a gadget granted "publish").
    func publish(collection: String, record: [String: Any], store: GadgetDataStore) async throws -> (uri: String, cid: String)
    /// Deletes one of the user's public records (`uri` from `publish`).
    func unpublish(uri: String, store: GadgetDataStore) async throws
}

/// The OS surfaces a gadget reaches through the host (Live Activities,
/// Spotlight…), which the host app provides: the engine and tests don't link ActivityKit.
public protocol GadgetSystemService: AnyObject, Sendable {
    /// Answers at once, on the guest's JS thread (keep it quick).
    func call(appID: String, name: String, args: [String: Any]) throws -> Any
    /// Answers later (the JS side gets a promise).
    func callAsync(appID: String, name: String, args: [String: Any]) async throws -> Any
}

enum GadgetSystemCalls {
    static let prefixes = ["activity.", "spotlight."]
    static func handles(_ name: String) -> Bool { prefixes.contains { name.hasPrefix($0) } }
}

/// A gadget's records (`useCollection`): kept on the phone and readable at once,
/// synced to a space in the user's PDS by a `GadgetDataService` when there is one.
///
/// Every item is its record key across all writers in the space. Each writer
/// has its own version; the newest `updatedAt` wins (ties: the larger author),
/// and a delete is a version marked deleted (you can't delete someone else's record).
public final class GadgetDataStore: GuestBridge, @unchecked Sendable {
    /// Set by the host app (the atproto sync); nil: local only.
    nonisolated(unsafe) public static var service: GadgetDataService?
    /// Set by the host app: Live Activities, Spotlight and the like. nil: those calls fail.
    nonisolated(unsafe) public static var system: GadgetSystemService?

    /// One store per gadget folder, shared by all its runtimes (the app, its widgets, its actions).
    public static func at(_ directory: URL) -> GadgetDataStore {
        let key = directory.standardizedFileURL.path
        return registryLock.withLock {
            if let store = registry[key] { return store }
            let store = GadgetDataStore(directory: directory)
            registry[key] = store
            return store
        }
    }
    /// Drops the store kept for `directory`, so the next `at` reads it from disk
    /// again (after its folder was deleted or replaced). Its runtimes must be closed.
    public static func forget(_ directory: URL) {
        let key = directory.standardizedFileURL.path
        _ = registryLock.withLock { registry.removeValue(forKey: key) }
    }
    nonisolated(unsafe) private static var registry: [String: GadgetDataStore] = [:]
    private static let registryLock = NSLock()

    /// The author of this phone's own versions, until they're synced as a DID.
    public static let me = "self"

    public struct Version: Codable, Sendable, Hashable {
        public var value: JSONValue?
        public var updatedAt: String
        public var deleted: Bool?
        /// The record's CID on the PDS once pushed (or pulled).
        public var cid: String?

        public init(value: JSONValue?, updatedAt: String, deleted: Bool? = nil, cid: String? = nil) {
            self.value = value
            self.updatedAt = updatedAt
            self.deleted = deleted
            self.cid = cid
        }
    }

    struct State: Codable {
        /// collection → record key → author ("self" or a DID) → version.
        var items: [String: [String: [String: Version]]] = [:]
        /// collection → record keys whose "self" version isn't on the PDS yet.
        var pending: [String: [String]] = [:]
        /// The space it syncs with (set by the service).
        var space: String?
        /// The DID that "self" stood for when it last synced.
        var syncedAs: String?
        var lastSync: String?
        /// The atmosphere group the gadget is for (`useGroup`), as the host last saw it.
        var group: JSONValue?
    }

    public let directory: URL
    private let file: URL
    private let lock = NSLock()
    private var state: State
    private var schemaValue = DataSchema()
    private var connections: [UUID: @Sendable (String, Any) -> Void] = [:]
    private var status: [String: Any] = [:]
    private var saveScheduled = false
    private var appIDValue = ""
    /// The gadget's id (from the manifest it was configured with).
    public var appID: String { lock.withLock { appIDValue } }

    init(directory: URL) {
        self.directory = directory
        file = directory.appendingPathComponent("gadget-data.json")
        state = (try? JSONDecoder().decode(State.self, from: Data(contentsOf: file))) ?? State()
    }

    public var schema: DataSchema { lock.withLock { schemaValue } }

    /// Sets the record types and lexicons from a manifest (keeping lexicon documents already loaded).
    public func configure(_ manifest: MiniAppManifest) {
        lock.withLock {
            appIDValue = manifest.id
            let docs = schemaValue.lexicon.docs.values.filter { $0.id != DataSchema.localNSID }
            schemaValue = DataSchema(types: manifest.data, lexicons: manifest.lexicons, docs: Array(docs))
        }
        LexiconLibrary.shared.load(Array(manifest.lexicons.keys)) { [weak self] docs in
            self?.addLexicons(docs)
        }
    }

    /// Adds lexicon documents (resolved later than `configure`).
    public func addLexicons(_ docs: [LexiconDoc]) {
        guard !docs.isEmpty else { return }
        lock.withLock {
            var all = Array(schemaValue.lexicon.docs.values.filter { $0.id != DataSchema.localNSID })
            for doc in docs where !all.contains(where: { $0.id == doc.id }) { all.append(doc) }
            schemaValue = DataSchema(types: schemaValue.types, lexicons: schemaValue.lexicons, docs: all)
        }
    }

    // MARK: Reading and writing (any thread)

    /// An item as the gadget sees it.
    public struct Item: Sendable {
        public var id: String
        public var value: JSONValue
        /// "self" or the DID of whoever wrote the winning version.
        public var author: String
        public var updatedAt: String

        var json: [String: Any] {
            ["id": id, "value": value.any, "author": author == GadgetDataStore.me ? NSNull() : author,
             "mine": author == GadgetDataStore.me, "updatedAt": updatedAt]
        }
    }

    /// The merged items of `collection`, by id.
    public func items(_ collection: String) -> [Item] {
        lock.withLock { Self.merged(state.items[collection] ?? [:]) }
    }

    static func winner(_ versions: [String: Version]) -> (author: String, version: Version)? {
        versions.max { a, b in
            a.value.updatedAt != b.value.updatedAt ? a.value.updatedAt < b.value.updatedAt : a.key < b.key
        }.map { ($0.key, $0.value) }
    }

    static func merged(_ records: [String: [String: Version]]) -> [Item] {
        records.keys.sorted().compactMap { id in
            guard let (author, version) = winner(records[id]!), version.deleted != true, let value = version.value else { return nil }
            return Item(id: id, value: value, author: author, updatedAt: version.updatedAt)
        }
    }

    /// Creates or replaces an item (validated against the gadget's schema). Returns it.
    @discardableResult
    public func put(_ collection: String, id: String? = nil, value: Any) throws -> Item {
        let schema = self.schema
        guard let access = schema.access(collection), access != .read else {
            throw DataError.undeclared(collection, typeName: DataSchema.isTypeName(collection))
        }
        let problems = schema.validate(value, collection: collection)
        guard problems.isEmpty else { throw DataError.invalid(collection, problems) }
        let id = id ?? DataIDs.tid()
        guard DataIDs.isRecordKey(id) else { throw DataError.badID(id) }
        let now = Self.timestamp()
        let item = lock.withLock { () -> Item in
            let version = Version(value: JSONValue(any: value), updatedAt: Self.later(than: state.items[collection]?[id], now), deleted: nil, cid: nil)
            state.items[collection, default: [:]][id, default: [:]][Self.me] = version
            markPending(collection, id)
            return Item(id: id, value: version.value!, author: Self.me, updatedAt: version.updatedAt)
        }
        changed(collection)
        return item
    }

    /// Deletes an item (everyone's versions of it, as far as the gadget sees).
    public func remove(_ collection: String, id: String) throws {
        guard let access = schema.access(collection), access != .read else {
            throw DataError.undeclared(collection, typeName: DataSchema.isTypeName(collection))
        }
        let removed = lock.withLock { () -> Bool in
            guard let versions = state.items[collection]?[id] else { return false }
            state.items[collection]![id]![Self.me] = Version(value: nil, updatedAt: Self.later(than: versions, Self.timestamp()), deleted: true, cid: versions[Self.me]?.cid)
            markPending(collection, id)
            return true
        }
        if removed { changed(collection) }
    }

    /// A time after every version of an item, so a local edit always wins over what it saw.
    private static func later(than versions: [String: Version]?, _ now: String) -> String {
        guard let newest = versions?.values.map(\.updatedAt).max(), newest >= now,
              let date = Lexicon.parseDate(newest) else { return now }
        return timestamp(date.addingTimeInterval(0.001))
    }

    private func markPending(_ collection: String, _ id: String) {
        if !(state.pending[collection]?.contains(id) ?? false) { state.pending[collection, default: []].append(id) }
    }

    nonisolated(unsafe) private static let formatter: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return f
    }()
    private static let formatterLock = NSLock()

    public static func timestamp(_ date: Date = Date()) -> String {
        formatterLock.withLock { formatter.string(from: date) }
    }

    // MARK: Sync (for the service)

    /// What to push: (collection, id, my version).
    public func pendingWrites() -> [(collection: String, id: String, version: Version)] {
        lock.withLock {
            state.pending.flatMap { collection, ids in
                ids.compactMap { id in state.items[collection]?[id]?[Self.me].map { (collection, id, $0) } }
            }
        }
    }

    /// A pushed version is on the PDS (unless it changed again since).
    public func pushed(_ collection: String, id: String, version: Version, cid: String?) {
        lock.withLock {
            guard state.items[collection]?[id]?[Self.me] == version else { return }
            state.items[collection]![id]![Self.me]!.cid = cid
            state.pending[collection]?.removeAll { $0 == id }
            if state.pending[collection]?.isEmpty == true { state.pending[collection] = nil }
        }
        scheduleSave()
    }

    /// Replaces everything one writer has in the space (from a full listing).
    /// `author` is a DID; the signed-in user's own are kept under "self" unless
    /// they have local changes that aren't pushed yet.
    public func replaceWriter(_ author: String, records: [String: [String: Version]], isMe: Bool) {
        let key = isMe ? Self.me : author
        var touched = Set<String>()
        lock.withLock {
            for collection in Set(state.items.keys).union(records.keys) {
                let incoming = records[collection] ?? [:]
                var current = state.items[collection] ?? [:]
                let pending = Set(state.pending[collection] ?? [])
                for (id, var versions) in current where versions[key] != nil && incoming[id] == nil && !pending.contains(id) {
                    versions[key] = nil
                    current[id] = versions.isEmpty ? nil : versions
                    touched.insert(collection)
                }
                for (id, version) in incoming {
                    if isMe && pending.contains(id) { continue }
                    if current[id]?[key] != version {
                        current[id, default: [:]][key] = version
                        touched.insert(collection)
                    }
                }
                state.items[collection] = current.isEmpty ? nil : current
            }
        }
        for collection in touched { changed(collection, sync: false) }
    }

    /// Writers no longer in the space (removed members): their versions go.
    public func keepWriters(_ authors: Set<String>) {
        var touched = Set<String>()
        lock.withLock {
            for (collection, records) in state.items {
                var kept = records
                for (id, versions) in records {
                    let filtered = versions.filter { $0.key == Self.me || authors.contains($0.key) }
                    if filtered.count != versions.count {
                        kept[id] = filtered.isEmpty ? nil : filtered
                        touched.insert(collection)
                    }
                }
                state.items[collection] = kept.isEmpty ? nil : kept
            }
        }
        for collection in touched { changed(collection, sync: false) }
    }

    /// The space this store syncs with, and as whom.
    public var syncTarget: (space: String?, did: String?) {
        lock.withLock { (state.space, state.syncedAs) }
    }

    /// Sets the space (and the DID "self" is) after a successful sync. When it
    /// moves to another space (shared with a group), every local version is pending again.
    public func setSyncTarget(space: String, did: String) {
        lock.withLock {
            if state.space != space || state.syncedAs != did {
                for (collection, records) in state.items {
                    for (id, versions) in records where versions[Self.me] != nil {
                        state.items[collection]![id]![Self.me]!.cid = nil
                        markPending(collection, id)
                    }
                }
            }
            state.space = space
            state.syncedAs = did
            state.lastSync = Self.timestamp()
        }
        scheduleSave()
    }

    // MARK: The group (`useGroup`)

    /// The atmosphere group the gadget is for, as the gadget sees it (`useGroup()`):
    /// `{ did, handle, name, description, topics, members: [{ did, handle, name, isAdmin }] }`.
    /// Kept with its data, so it's there offline and in widgets.
    public var group: [String: Any]? {
        lock.withLock { state.group }.flatMap { $0.any as? [String: Any] }
    }

    /// Sets (or clears, nil) the gadget's group; the host calls it when the gadget is made
    /// for, published to or installed from a group, and when its roster changes.
    public func setGroup(_ group: [String: Any]?) {
        let value = group.map { JSONValue(any: $0) }
        let changed = lock.withLock { () -> Bool in
            guard state.group != value else { return false }
            state.group = value
            return true
        }
        guard changed else { return }
        scheduleSave()
        broadcast("group", groupJSON())
    }

    /// The group with `me` (this phone's user) filled in, or null.
    private func groupJSON() -> Any {
        guard var out = group else { return NSNull() }
        let me = Self.service?.account()?.did
        out["me"] = me ?? NSNull()
        if let members = out["members"] as? [[String: Any]] {
            out["members"] = members.map { member -> [String: Any] in
                var member = member
                member["isMe"] = me != nil && member["did"] as? String == me
                return member
            }
        }
        return out
    }

    /// Every collection with records (for the sync to list).
    public var collections: [String] { lock.withLock { Array(state.items.keys) } }

    /// Sync progress for the gadget (`useSyncStatus`): "local", "syncing", "synced", "error".
    public func setStatus(_ value: [String: Any]) {
        lock.withLock { status = value }
        broadcast("dataStatus", statusJSON())
    }

    private func statusJSON() -> [String: Any] {
        let account = Self.service?.account()
        var out = lock.withLock { status }
        if out["state"] == nil { out["state"] = account == nil ? "local" : "pending" }
        out["account"] = account.map { ["did": $0.did, "handle": $0.handle ?? NSNull()] as [String: Any] } ?? NSNull()
        out["lastSync"] = lock.withLock { state.lastSync } ?? NSNull()
        if out["shared"] == nil { out["shared"] = false }
        return out
    }

    // MARK: Changes

    private func changed(_ collection: String, sync: Bool = true) {
        scheduleSave()
        broadcast("data", ["collection": collection])
        if sync { Self.service?.storeChanged(self) }
    }

    /// Sends an event to every runtime of this gadget (its JS `listen(name)`).
    public func broadcast(_ name: String, _ payload: Any) {
        let listeners = lock.withLock { Array(connections.values) }
        for emit in listeners { emit(name, payload) }
    }

    private func scheduleSave() {
        let first = lock.withLock { () -> Bool in
            defer { saveScheduled = true }
            return !saveScheduled
        }
        guard first else { return }
        DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + 0.2) { [weak self] in self?.save() }
    }

    /// Writes the store to disk now.
    public func save() {
        let data = lock.withLock { () -> Data? in
            saveScheduled = false
            return try? JSONEncoder().encode(state)
        }
        guard let data else { return }
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try? data.write(to: file, options: .atomic)
    }

    /// `gadget-data.json` for an app outside gadg.at (`StandaloneExport`): the records, and
    /// nothing about the space they synced with or the group they were shared in.
    func portableJSON() throws -> Data {
        try lock.withLock { try JSONEncoder().encode(State(items: state.items)) }
    }

    /// Forgets everything (the gadget was deleted, or tests).
    public func reset() {
        lock.withLock { state = State() }
        try? FileManager.default.removeItem(at: file)
    }

    // MARK: GuestBridge

    public func connect(_ emit: @escaping @Sendable (String, Any) -> Void) -> AnyObject {
        let id = UUID()
        lock.withLock { connections[id] = emit }
        Self.service?.storeChanged(self)
        return Connection { [weak self] in
            _ = self?.lock.withLock { self?.connections.removeValue(forKey: id) }
            self?.save()
        }
    }

    private final class Connection {
        let onEnd: () -> Void
        init(_ onEnd: @escaping () -> Void) { self.onEnd = onEnd }
        deinit { onEnd() }
    }

    public func call(_ name: String, _ args: Any) throws -> Any {
        let args = args as? [String: Any] ?? [:]
        let collection = args["collection"] as? String ?? ""
        switch name {
        case "data.list":
            guard schema.access(collection) != nil else { throw DataError.undeclared(collection, typeName: DataSchema.isTypeName(collection)) }
            return items(collection).map(\.json)
        case "data.put":
            return try put(collection, id: args["id"] as? String, value: args["value"] ?? NSNull()).json
        case "data.remove":
            try remove(collection, id: args["id"] as? String ?? "")
            return NSNull()
        case "data.status":
            return statusJSON()
        case "group.get":
            return groupJSON()
        case "data.sync":
            Self.service?.storeChanged(self)
            return NSNull()
        case _ where GadgetSystemCalls.handles(name):
            // Where there are no Live Activities, none is running (an app asks as it opens).
            if Self.system == nil, name == "activity.list" { return [[String: Any]]() }
            guard let system = Self.system else { throw DataError.other("\(name.split(separator: ".").first ?? "") isn't available here") }
            if let callback = args["callback"] as? NSNumber {
                let appID = appID, sendable = UncheckedSendableBox(args)
                Task { [weak self] in
                    do {
                        let result = try await system.callAsync(appID: appID, name: name, args: sendable.value)
                        self?.broadcast("hostResult", ["callback": callback.intValue, "ok": result])
                    } catch {
                        self?.broadcast("hostResult", ["callback": callback.intValue, "error": String(describing: error)])
                    }
                }
                return NSNull()
            }
            return try system.call(appID: appID, name: name, args: args)
        case "public.list", "public.publish", "public.unpublish":
            guard let callback = args["callback"] as? NSNumber else { throw DataError.other("missing callback") }
            startAsync(name, args, callback: callback.intValue)
            return NSNull()
        default:
            throw DataError.other("unknown host call \(name)")
        }
    }

    private func startAsync(_ name: String, _ args: [String: Any], callback: Int) {
        let collection = args["collection"] as? String ?? ""
        let schema = self.schema
        let sendable = UncheckedSendableBox(args)
        Task { [weak self] in
            guard let self else { return }
            let args = sendable.value
            do {
                guard let service = Self.service else { throw DataError.other("atproto isn't available here") }
                let result: Any
                switch name {
                case "public.list":
                    guard schema.lexicons[collection] != nil else { throw DataError.undeclaredPublic(collection) }
                    let repo = args["repo"] as? String ?? "self"
                    if repo == "self", service.account() == nil { throw DataError.signedOut }
                    let page = try await service.publicRecords(collection: collection, repo: repo,
                                                               limit: (args["limit"] as? NSNumber)?.intValue ?? 50,
                                                               cursor: args["cursor"] as? String)
                    result = ["records": page.records, "cursor": page.cursor ?? NSNull()] as [String: Any]
                case "public.publish":
                    guard schema.lexicons[collection] == .publish else { throw DataError.notPublishable(collection) }
                    guard service.account() != nil else { throw DataError.signedOut }
                    var record = args["value"] as? [String: Any] ?? [:]
                    record["$type"] = collection
                    let problems = schema.validate(record, collection: collection)
                    guard problems.isEmpty else { throw DataError.invalid(collection, problems) }
                    let written = try await service.publish(collection: collection, record: record, store: self)
                    result = ["uri": written.uri, "cid": written.cid]
                default:
                    guard let uri = args["uri"] as? String, let parsed = AtURI(uri), schema.lexicons[parsed.collection] == .publish else {
                        throw DataError.other("unpublish needs the uri publishRecord returned, of a collection the gadget may publish")
                    }
                    try await service.unpublish(uri: uri, store: self)
                    result = NSNull()
                }
                self.broadcast("hostResult", ["callback": callback, "ok": result])
            } catch {
                self.broadcast("hostResult", ["callback": callback, "error": String(describing: error)])
            }
        }
    }
}

/// `at://<repo>/<collection>/<rkey>`.
public struct AtURI: Sendable, Hashable {
    public var repo: String
    public var collection: String
    public var rkey: String

    public init?(_ text: String) {
        guard text.hasPrefix("at://") else { return nil }
        let parts = text.dropFirst(5).split(separator: "/").map(String.init)
        guard parts.count == 3 else { return nil }
        (repo, collection, rkey) = (parts[0], parts[1], parts[2])
    }
}

struct UncheckedSendableBox<T>: @unchecked Sendable {
    let value: T
    init(_ value: T) { self.value = value }
}

/// Why a data call was refused, in words for whoever writes the gadget.
public enum DataError: Error, CustomStringConvertible, Sendable {
    case undeclared(String, typeName: Bool)
    case undeclaredPublic(String)
    case notPublishable(String)
    case invalid(String, [String])
    case badID(String)
    case signedOut
    case other(String)

    public var description: String {
        switch self {
        case .undeclared(let name, true):
            "\"\(name)\" isn't a record type of this gadget. Declare it in manifest.json's \"data\": { \"\(name)\": { \"type\": \"object\", \"required\": [...], \"properties\": { ... } } }."
        case .undeclared(let name, false):
            "\"\(name)\" isn't in manifest.json's \"lexicons\" with \"write\" or \"publish\" (add \"\(name)\": \"write\" to keep records of it in the gadget's space)."
        case .undeclaredPublic(let name):
            "\"\(name)\" isn't in manifest.json's \"lexicons\". Add \"\(name)\": \"read\"."
        case .notPublishable(let name):
            "Publishing \(name) needs \"\(name)\": \"publish\" in manifest.json's \"lexicons\" (the user grants it)."
        case .invalid(let name, let problems):
            "Invalid \(name): " + problems.joined(separator: "; ")
        case .badID(let id):
            "\"\(id)\" can't be an id: use letters, digits and . - _ : ~ (or leave it out for a new one)."
        case .signedOut:
            "Not signed in to atproto: reading your own records and publishing need an account (useSyncStatus().account is null)."
        case .other(let message):
            message
        }
    }
}
