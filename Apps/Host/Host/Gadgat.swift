import AuthenticationServices
import CryptoKit
import SwiftUI
import Foundation
import SwiftJSXAgent
import SwiftJSXAtproto
import SwiftJSXHost

/// What the host knows about a package's life on atproto, kept next to it
/// (`<package>/gadgat.json`; `MiniApp.save` only replaces `source/` and the manifest).
struct GadgetMeta: Codable, Equatable {
    /// Installed from someone's space, pinned to this version.
    var installedFrom: GadgetVersion?
    var authorHandle: String?
    /// Its source blob's CID, checked against gadg.at's blocklist with the version.
    var sourceCID: String?
    /// Where the user published it (one link per audience, group or "everyone";
    /// republishing keeps the link).
    var published: [GadgetVersion] = []

    /// Its public version (for everyone, listed on gadg.at), if it has one.
    var publicVersion: GadgetVersion? { published.first { $0.link?.isPublic == true } }

    /// A picture of the gadget run fresh (empty storage, so none of the author's data),
    /// taken in the publish sheet. Published only if they choose to.
    static func previewURL(_ storage: HostStorage, _ id: String) -> URL {
        storage.appsDirectory.appendingPathComponent(id).appendingPathComponent("preview.jpg")
    }

    static func url(_ storage: HostStorage, _ id: String) -> URL {
        storage.appsDirectory.appendingPathComponent(id).appendingPathComponent("gadgat.json")
    }

    static func load(_ storage: HostStorage, _ id: String) -> GadgetMeta {
        (try? Data(contentsOf: url(storage, id))).flatMap { try? JSONDecoder().decode(GadgetMeta.self, from: $0) } ?? GadgetMeta()
    }

    func save(_ storage: HostStorage, _ id: String) throws {
        let url = Self.url(storage, id)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try JSONEncoder().encode(self).write(to: url, options: .atomic)
    }
}

/// The user's atproto account in the host: login, their audiences and inbox, and
/// everything shared with them.
@MainActor @Observable
final class GadgatAccount {
    /// Development against `spikes/atproto/dev-network.mjs` (no browser, a loopback client).
    struct Dev {
        let base: URL
        let resolver: IdentityResolver
        /// Sign in through the browser sheet with gadg.at's real client (the local PDS
        /// fetches its metadata), as on a phone: the UI test.
        var browser = false
    }

    let storage: HostStorage
    private(set) var dev: Dev?
    private(set) var did: String?
    private(set) var handle: String?
    private(set) var gadgets: Gadgets?

    private(set) var audiences: [SpaceRef] = []
    private(set) var members: [SpaceRef: [String]] = [:]
    /// Access requests not yet answered.
    private(set) var requests: [GadgetNotice] = []
    /// Gadgets shared with the user that aren't installed.
    private(set) var shared: [RemoteGadget] = []
    /// Installed id → its newer version.
    private(set) var updates: [String: RemoteGadget] = [:]
    private(set) var handles: [String: String] = [:]
    private(set) var refreshing = false

    /// The atmosphere groups the user is in (§ Atmosphere groups in VISION.md).
    private(set) var groups: [AtmosphereGroup] = []
    /// Whether the session is from before groups (its scope can't read them): sign in again.
    private(set) var groupsNeedSignIn = false
    /// Group DID → whether gadg.at is set up there (its space exists and the user can read it).
    private(set) var groupHasGadgets: [String: Bool] = [:]
    /// Group DID → the gadgets members published for it.
    private(set) var groupGadgets: [String: [RemoteGadget]] = [:]
    /// Group DID → its members.
    private(set) var groupMembers: [String: [GroupMember]] = [:]
    /// Group pictures by CID.
    private(set) var groupImages: [String: UIImage] = [:]
    var error: String?

    /// Requests the user dismissed, and people whose notices they don't want (local:
    /// removing a writer from the inbox lasts only until they write again).
    private var dismissed: Set<String> { didSet { UserDefaults.standard.set(Array(dismissed), forKey: "gadgat.dismissed") } }
    private var blocked: Set<String> { didSet { UserDefaults.standard.set(Array(blocked), forKey: "gadgat.blocked") } }
    /// Shared gadgets the user hid (by link), so they leave "Shared with You".
    private var hidden: Set<String> { didSet { UserDefaults.standard.set(Array(hidden), forKey: "gadgat.hidden") } }
    /// Likes on the user's own gadgets (who liked each), from their inbox.
    private(set) var likes: [GadgetLink: Set<String>] = [:]
    /// Gadgets the user liked: link → the like notice's key, to take it back.
    private var liked: [String: String] { didSet { UserDefaults.standard.set(liked, forKey: "gadgat.liked") } }
    /// gadg.at's takedown list (`site/public/blocklist.json`), cached for a few hours.
    private(set) var blocklist = GadgetBlocklist()
    /// Shared gadget versions the user has looked at (the rest are "new").
    private var seen: Set<String> { didSet { UserDefaults.standard.set(Array(seen), forKey: "gadgat.seen") } }

    func isNew(_ gadget: RemoteGadget) -> Bool { !seen.contains(gadget.cid) }
    var newCount: Int { shared.filter(isNew).count + requests.count }

    func markSeen(_ gadget: RemoteGadget) { seen.insert(gadget.cid) }

    var isSignedIn: Bool { gadgets != nil }

    /// Syncs gadgets' data with the account (GadgetDataStore.service).
    private(set) var dataSync = DataSync()
    /// Gadget id → collections the user let it publish publicly.
    private(set) var publishGrants: [String: [String]] {
        didSet { UserDefaults.standard.set(publishGrants, forKey: "gadgat.publishGrants") }
    }

    /// Whether the user has made a gadget public: the sign-in then asks to write
    /// `at.gadg.gadget` records publicly too (a step-up the first time).
    private(set) var publishesGadgets: Bool {
        didSet { UserDefaults.standard.set(publishesGadgets, forKey: "gadgat.publishesGadgets") }
    }

    init(storage: HostStorage) {
        self.storage = storage
        publishesGadgets = UserDefaults.standard.bool(forKey: "gadgat.publishesGadgets")
        publishGrants = UserDefaults.standard.dictionary(forKey: "gadgat.publishGrants") as? [String: [String]] ?? [:]
        dismissed = Set(UserDefaults.standard.stringArray(forKey: "gadgat.dismissed") ?? [])
        blocked = Set(UserDefaults.standard.stringArray(forKey: "gadgat.blocked") ?? [])
        hidden = Set(UserDefaults.standard.stringArray(forKey: "gadgat.hidden") ?? [])
        liked = UserDefaults.standard.dictionary(forKey: "gadgat.liked") as? [String: String] ?? [:]
        seen = Set(UserDefaults.standard.stringArray(forKey: "gadgat.seen") ?? [])
        useDataSync(DataSync())
    }

    private func useDataSync(_ sync: DataSync) {
        let grants = publishGrants
        sync.publishGrant = { gadget, collection in grants[gadget]?.contains(collection) == true }
        dataSync = sync
        GadgetDataStore.service = sync
        LexiconLibrary.shared.cacheDirectory = storage.root.appendingPathComponent("lexicons")
        LexiconLibrary.shared.resolver = LexiconLibrary.atprotoResolver(sync.resolver)
    }

    /// Every collection some gadget may publish (the sign-in asks for their scopes too).
    var grantedCollections: Set<String> { Set(publishGrants.values.flatMap { $0 }) }

    /// Lets `gadget` publish `collections` publicly. Returns whether the session must be
    /// stepped up (signed in again with the new scopes) before it can.
    func grantPublishing(_ gadget: String, _ collections: [String]) async -> Bool {
        guard !collections.isEmpty else { return false }
        publishGrants[gadget] = Array(Set((publishGrants[gadget] ?? []) + collections)).sorted()
        let grants = publishGrants
        dataSync.publishGrant = { id, collection in grants[id]?.contains(collection) == true }
        guard let session = gadgets?.spaces.account as? OAuthSession else { return false }
        let scope = await session.state.scope
        return !collections.allSatisfy { DataSync.scope(scope, allowsPublishing: $0) }
    }

    /// Whether publishing for everyone needs the user to sign in again first (their
    /// session predates it). Turns the scope on for the next sign-in.
    func publicPublishingNeedsSignIn() async -> Bool {
        publishesGadgets = true
        guard let session = gadgets?.spaces.account as? OAuthSession else { return false }
        return !OAuthClient.scopeCoversPublicGadgets(await session.state.scope)
    }

    var resolver: IdentityResolver { dev?.resolver ?? IdentityResolver() }
    var client: OAuthClient {
        let publishing = grantedCollections
        let publicGadgets = publishesGadgets
        guard let dev else { return .gadgat(resolver: resolver, publishing: publishing, publicGadgets: publicGadgets) }
        guard dev.browser else { return .loopback(scope: OAuthClient.gadgatScope(publishing: publishing, publicGadgets: publicGadgets), resolver: resolver) }
        var client = OAuthClient.gadgat(resolver: resolver, publishing: publishing, publicGadgets: publicGadgets)
        client.allowHTTP = true  // the local PDS
        return client
    }

    // MARK: Session

    /// The client a saved session was made with: this one, or a loopback client whose
    /// scope (in its client id) predates a grant.
    private func clientFor(_ state: OAuthSession.State) -> OAuthClient? {
        if state.clientID == client.clientID { return client }
        guard dev != nil, dev?.browser == false, state.clientID.hasPrefix("http://localhost"),
              let scope = URLComponents(string: state.clientID)?.queryItems?.first(where: { $0.name == "scope" })?.value
        else { return nil }
        return .loopback(scope: scope, resolver: resolver)
    }

    nonisolated private static let keychainSlot = "gadgat.session"

    /// Signs back in from the Keychain, if there's a session for this client.
    @discardableResult
    func restore() -> Bool {
        guard let json = APIKeys.get(Self.keychainSlot), let state = try? JSONDecoder().decode(OAuthSession.State.self, from: Data(json.utf8)),
              let client = clientFor(state) else { return false }
        Task { await adopt(OAuthSession(state: state, client: client)) }
        return true
    }

    /// Uses the dev network instead of the real one (automation and tests).
    func useDevNetwork(_ base: URL, browser: Bool = false) async throws {
        let (data, _) = try await URLSession.shared.data(from: base.appendingPathComponent("config"))
        let config = try JSONSerialization.jsonObject(with: data) as? [String: Any] ?? [:]
        guard let plc = (config["plc"] as? String).flatMap(URL.init(string:)) else { throw URLError(.badServerResponse) }
        let pdses = (config["pdses"] as? [String] ?? []).compactMap(URL.init(string:))
        dev = Dev(base: base, resolver: IdentityResolver(plc: plc, fallbackHandleResolvers: pdses), browser: browser)
        useDataSync(DataSync(resolver: resolver))
    }

    func startLogin(_ handle: String) async throws -> OAuthClient.PendingLogin {
        try await client.start(handle.trimmingCharacters(in: .whitespaces).trimmingCharacters(in: CharacterSet(charactersIn: "@")))
    }

    func finishLogin(_ pending: OAuthClient.PendingLogin, callback: URL) async throws {
        await adopt(try await client.finish(pending, callback: callback))
    }

    /// Signs in through the system's web sign-in sheet (also a step-up: signing in again
    /// asks for the scopes of any new publish grants).
    func signIn(_ handle: String, webAuth: WebAuthenticationSession) async throws {
        if let dev, !dev.browser, let devPassword { return try await devLogin(handle, password: devPassword) }
        let pending = try await startLogin(handle)
        let callback = try await webAuth.authenticate(using: pending.authorizationURL, callback: .customScheme("at.gadg"),
                                                      preferredBrowserSession: nil, additionalHeaderFields: [:])
        try await finishLogin(pending, callback: callback)
    }

    /// The dev network's password for the signed-in test account: signing in again (a
    /// step-up) goes through the helper too, as there's no browser.
    private var devPassword: String?

    /// On the dev network: the helper signs in and consents in place of a browser.
    func devLogin(_ handle: String, password: String) async throws {
        guard let dev else { return }
        devPassword = password
        let pending = try await startLogin(handle)
        var request = URLRequest(url: dev.base.appendingPathComponent("authorize"))
        request.httpMethod = "POST"
        request.httpBody = try JSONSerialization.data(withJSONObject: ["url": pending.authorizationURL.absoluteString, "identifier": handle, "password": password])
        let (data, _) = try await URLSession.shared.data(for: request)
        guard let redirect = ((try JSONSerialization.jsonObject(with: data) as? [String: Any])?["redirect"] as? String).flatMap(URL.init(string:)) else {
            throw URLError(.badServerResponse, userInfo: [NSLocalizedDescriptionKey: String(decoding: data, as: UTF8.self)])
        }
        try await finishLogin(pending, callback: redirect)
    }

    private func adopt(_ session: OAuthSession) async {
        await session.setOnChange { state in
            if let data = try? JSONEncoder().encode(state) { APIKeys.set(String(decoding: data, as: UTF8.self), for: Self.keychainSlot) }
        }
        if let data = try? JSONEncoder().encode(await session.state) { APIKeys.set(String(decoding: data, as: UTF8.self), for: Self.keychainSlot) }
        let did = await session.did
        self.did = did
        gadgets = Gadgets(account: session, resolver: resolver)
        handle = await resolver.verifiedHandle(did)
        dataSync.setAccount(session, did: did, handle: handle)
        do { try await gadgets?.ensureInbox() } catch { self.error = "Couldn't set up your inbox: \(error)" }
        await refresh()
    }

    func logout() async {
        if let session = gadgets?.spaces.account as? OAuthSession { await session.revoke() }
        APIKeys.set(nil, for: Self.keychainSlot)
        dataSync.setAccount(nil, did: nil, handle: nil)
        gadgets = nil
        did = nil
        handle = nil
        audiences = []
        members = [:]
        requests = []
        shared = []
        updates = [:]
        groups = []
        groupHasGadgets = [:]
        groupGadgets = [:]
        groupMembers = [:]
        profiles = [:]
        pictures = [:]
        pictureJPEGs = [:]
        groupsNeedSignIn = false
    }

    // MARK: Refresh

    /// Re-reads audiences, the inbox, what's shared and updates (there's no push for spaces).
    func refresh() async {
        guard !refreshing else { return }
        guard let gadgets else { return await refreshPublicUpdates() }
        refreshing = true
        defer { refreshing = false }
        await loadBlocklist()
        do {
            audiences = try await gadgets.audiences().sorted { $0.skey < $1.skey }
            for audience in audiences { members[audience] = try? await gadgets.members(audience) }
            let notices = try await gadgets.notices(skipping: blocked.union(blocklist.authors))
            // Only for groups that still exist, from people not already in.
            requests = notices.filter {
                $0.kind == .accessRequest && audiences.contains($0.space) && !dismissed.contains($0.id) && !(members[$0.space] ?? []).contains($0.author)
            }
            let installed = installedVersions()
            let installedIDs = Set(installed.keys)
            shared = await gadgets.sharedWithMe(notices, known: installed.values.compactMap(\.link).filter { !$0.isPublic }.map(\.space))
                .filter { !installedIDs.contains($0.installID) && !hidden.contains($0.link.recordURI) && !blocked.contains($0.link.repo) && !blocklist.blocks($0) }
            likes = Gadgets.likes(notices)
            // What this account installed on another phone, not here yet.
            if let records = try? await gadgets.installs() {
                for record in records where !installedIDs.contains(RemoteGadget.installID(record.link))
                    && !shared.contains(where: { $0.link == record.link }) && !hidden.contains(record.link.recordURI) {
                    if let gadget = try? await gadgets.fetch(record.link), !blocklist.blocks(gadget), !blocked.contains(gadget.link.repo) {
                        shared.append(gadget)
                    }
                }
            }
            await refreshGroups()
            var updates: [String: RemoteGadget] = [:]
            for (id, version) in installed {
                if let newer = try? await gadgets.update(for: version), !blocklist.blocks(newer) { updates[id] = newer }
            }
            self.updates = updates
            let groupPeople = groupMembers.values.flatMap { $0.map(\.did) } + groupGadgets.values.flatMap { $0.map(\.link.repo) }
            for did in Set(notices.map(\.author) + shared.map(\.link.repo) + members.values.flatMap { $0 } + groupPeople) where handles[did] == nil {
                handles[did] = await resolver.verifiedHandle(did)
            }
            if !groupPeople.isEmpty { await loadProfiles(groupPeople) }
            updateGadgetGroups()
        } catch {
            self.error = "\(error)"
        }
    }

    /// Signed out: newer versions of installed public gadgets (anyone can read those).
    private func refreshPublicUpdates() async {
        refreshing = true
        defer { refreshing = false }
        await loadBlocklist()
        let gadgets = PublicGadgets(resolver: resolver)
        var updates: [String: RemoteGadget] = [:]
        for (id, version) in installedVersions() where version.link?.isPublic == true {
            if let newer = try? await gadgets.update(for: version), !blocklist.blocks(newer) { updates[id] = newer }
        }
        self.updates = updates
    }

    /// Who the user follows on Bluesky, for the share picker (none on the dev network).
    private(set) var follows: [Follows.Person]?

    func loadFollows() async {
        guard follows == nil, dev == nil, let did else { return }
        do { follows = try await Follows().of(did) } catch { follows = [] }
    }

    func name(_ did: String) -> String { handles[did].map { "@\($0)" } ?? did }

    private func installedVersions() -> [String: GadgetVersion] {
        var out: [String: GadgetVersion] = [:]
        for app in storage.installedApps() {
            if let version = GadgetMeta.load(storage, app.id).installedFrom { out[app.id] = version }
        }
        return out
    }

    // MARK: Publishing and sharing

    /// Publishes `app` to the audience named `audienceName` (created if new), adds the people
    /// (handles or DIDs) and tells them. Returns the link and who couldn't be notified.
    func publish(_ app: MiniApp, audienceName: String, people: [String], message: String?, preview: Data?,
                 shareData: Bool = false) async throws -> (GadgetLink, [String]) {
        guard let gadgets else { throw URLError(.userAuthenticationRequired) }
        let audience = try await gadgets.createAudience(audienceName)
        var meta = GadgetMeta.load(storage, app.id)
        let previous = meta.published.first { $0.link?.space == audience }
        var dids: [String] = []
        for person in people.map({ $0.trimmingCharacters(in: CharacterSet(charactersIn: " @")) }).filter({ !$0.isEmpty }) {
            dids.append(try await resolver.resolveDID(person))
        }
        // Shared with its data: the data moves to a group space everyone in the group writes.
        var dataSpace: SpaceRef?
        if shareData {
            let members = Set((try? await gadgets.members(audience)) ?? []).union(dids)
            let store = GadgetDataStore.at(storage.dataDirectory(for: app))
            store.configure(app.manifest)
            dataSpace = try await dataSync.share(store, key: "\(audience.skey).\(app.id)", with: Array(members).sorted())
        }
        let (link, version) = try await gadgets.publish(app, to: audience, replacing: previous?.link?.rkey, preview: preview,
                                                         forkedFrom: forkedFrom(app), dataSpace: dataSpace)
        meta.published.removeAll { $0.link?.space == audience }
        meta.published.append(version)
        try meta.save(storage, app.id)
        let undelivered = try await gadgets.share(audience, with: dids, gadget: link, message: message)
        // Everyone already in hears about it too (and anyone who's joined gadg.at since
        // they were added gets all their notices, see Gadgets.share).
        try? await gadgets.renotify(link, except: Set(dids))
        await refresh()
        return (link, undelivered.map(name))
    }

    /// Publishes `app` for everyone: public in the user's repo, listed on gadg.at. Republishing
    /// keeps the link. Call `publicPublishingNeedsSignIn` first.
    func publishPublicly(_ app: MiniApp, preview: Data?) async throws -> GadgetLink {
        guard let gadgets else { throw URLError(.userAuthenticationRequired) }
        var meta = GadgetMeta.load(storage, app.id)
        let previous = meta.publicVersion
        let (link, version) = try await gadgets.publishPublicly(app, replacing: previous?.link?.rkey, preview: preview, forkedFrom: forkedFrom(app))
        meta.published.removeAll { $0.link?.isPublic == true }
        meta.published.append(version)
        try meta.save(storage, app.id)
        return link
    }

    /// Takes one of the user's published versions down (people who installed it keep
    /// their copy; they just stop getting updates).
    func unpublish(_ app: MiniApp, _ version: GadgetVersion) async throws {
        guard let gadgets, let link = version.link else { throw URLError(.userAuthenticationRequired) }
        do { try await gadgets.unpublish(link) }
        catch let error as XRPCError where error.status == 404 {}  // already gone
        var meta = GadgetMeta.load(storage, app.id)
        meta.published.removeAll { $0.uri == version.uri }
        try meta.save(storage, app.id)
        if link.isInGroup { await refreshGroups() }
    }

    /// The version a remix came from: its manifest's `forkedFrom` names an installed gadget.
    private func forkedFrom(_ app: MiniApp) -> GadgetVersion? {
        guard let uri = app.manifest.forkedFrom, let link = GadgetLink(uri: uri) else { return nil }
        return GadgetMeta.load(storage, RemoteGadget.installID(link)).installedFrom
    }

    func approve(_ request: GadgetNotice) async {
        do { try await gadgets?.approve(request) } catch { self.error = "\(error)" }
        await refresh()
    }

    func dismiss(_ request: GadgetNotice) {
        dismissed.insert(request.id)
        requests.removeAll { $0.id == request.id }
    }

    func block(_ did: String) async {
        blocked.insert(did)
        try? await gadgets?.removeFromInbox(did)
        await refresh()
    }

    // MARK: Takedowns, hiding and blocking

    func loadBlocklist() async {
        blocklist = await GadgetBlocklist.load(cache: storage.root.appendingPathComponent("blocklist.json"))
    }

    /// Whether an installed gadget was taken down (it won't open).
    func isTakenDown(_ app: MiniApp) -> Bool {
        let meta = GadgetMeta.load(storage, app.id)
        guard let version = meta.installedFrom else { return false }
        return blocklist.blocks(version, source: meta.sourceCID)
    }

    /// Takes a shared gadget out of "Shared with You" on this phone.
    func hide(_ gadget: RemoteGadget) {
        hidden.insert(gadget.link.recordURI)
        shared.removeAll { $0.link == gadget.link }
    }

    // MARK: Likes and the library

    /// The link an installed gadget came from.
    func link(of app: MiniApp) -> GadgetLink? {
        GadgetMeta.load(storage, app.id).installedFrom?.link
    }

    func isLiked(_ link: GadgetLink) -> Bool { liked[link.recordURI] != nil }

    /// Likes or unlikes someone's gadget (a notice only its author reads).
    func toggleLike(_ link: GadgetLink) async {
        guard let gadgets else { return }
        let key = link.recordURI
        do {
            if let notice = liked[key] {
                liked[key] = nil
                try await gadgets.unlike(link, key: notice)
            } else {
                liked[key] = try await gadgets.like(link)
            }
        } catch {
            self.error = "Couldn't send that: \(error)"
        }
    }

    /// How many people like one of the user's own gadgets (all its published links).
    func likeCount(_ app: MiniApp) -> Int {
        GadgetMeta.load(storage, app.id).published.compactMap(\.link).reduce(0) { $0 + (likes[$1]?.count ?? 0) }
    }

    /// The gadget is being deleted from this phone: drop it from the account's library too.
    func forgetInstall(_ app: MiniApp) {
        guard let gadgets, let link = link(of: app) else { return }
        Task { try? await gadgets.removeInstall(link) }
    }

    // MARK: Atmosphere groups

    private var atmosphere: AtmosphereGroups? { gadgets.map { AtmosphereGroups(spaces: $0.spaces) } }

    /// Re-reads the groups the user is in, and for each whether gadg.at is set up and what's
    /// been published there.
    func refreshGroups() async {
        guard let atmosphere else { return }
        if let session = atmosphere.spaces.account as? OAuthSession {
            groupsNeedSignIn = !OAuthClient.scopeCoversGroups(await session.state.scope)
            if groupsNeedSignIn { return }
        }
        guard let found = try? await atmosphere.mine() else { return }
        groups = found
        for group in found {
            let ready = await atmosphere.hasGadgetSpace(group)
            groupHasGadgets[group.did] = ready
            if ready, let list = try? await atmosphere.gadgets(in: group) {
                groupGadgets[group.did] = list.filter { !blocklist.blocks($0) && !blocked.contains($0.link.repo) }
            }
            if let roster = try? await atmosphere.members(group) { groupMembers[group.did] = roster }
        }
    }

    // MARK: People's profiles

    /// Group members' and authors' profiles (display name and picture), by DID: Bluesky's
    /// AppView, or on the dev network (no AppView) each person's own PDS.
    private(set) var profiles: [String: Profiles.Profile] = [:]
    /// DID → their picture, small, for the group page.
    private(set) var pictures: [String: UIImage] = [:]
    /// DID → their picture as gadgets get it (`ProfilePicture`: a small square JPEG).
    private var pictureJPEGs: [String: Data] = [:]

    /// Someone's display name, else their handle, else their DID.
    func displayName(_ did: String) -> String { profiles[did]?.displayName ?? name(did) }

    /// Re-reads the profiles of `dids` (names and pictures change), then their pictures:
    /// from the disk cache when the picture hasn't changed.
    func loadProfiles(_ dids: [String]) async {
        let source = Profiles(appView: dev == nil ? Follows.bluesky : nil, resolver: resolver)
        let found = await source.of(dids)
        profiles.merge(found) { $1 }
        let cache = Self.pictureCache
        await withTaskGroup(of: (String, Data?).self) { group in
            for (did, profile) in found {
                guard let picture = profile.avatar else { continue }
                group.addTask { (did, await Self.thumbnail(picture, from: source, cache: cache)) }
            }
            for await (did, jpeg) in group {
                guard let jpeg, pictureJPEGs[did] != jpeg else { continue }
                pictureJPEGs[did] = jpeg
                pictures[did] = UIImage(data: jpeg)
            }
        }
        for (did, profile) in found where profile.avatar == nil {
            pictureJPEGs[did] = nil
            pictures[did] = nil
        }
    }

    private static var pictureCache: URL {
        FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0].appendingPathComponent("profile-pictures", isDirectory: true)
    }

    /// A picture made small, kept on disk by its URL (which changes when the picture does).
    nonisolated private static func thumbnail(_ picture: Profiles.Picture, from source: Profiles, cache: URL) async -> Data? {
        let key = SHA256.hash(data: Data(picture.url.absoluteString.utf8)).map { String(format: "%02x", $0) }.joined()
        let file = cache.appendingPathComponent(key + ".jpg")
        if let jpeg = try? Data(contentsOf: file) { return jpeg }
        guard let data = try? await source.picture(picture), let jpeg = ProfilePicture.thumbnail(data) else { return nil }
        try? FileManager.default.createDirectory(at: cache, withIntermediateDirectories: true)
        try? jpeg.write(to: file, options: .atomic)
        return jpeg
    }

    /// The group a gadget is in: the one it was installed from, or published to.
    func groupDID(forApp id: String) -> String? {
        let meta = GadgetMeta.load(storage, id)
        if let link = meta.installedFrom?.link, link.isInGroup { return link.did }
        return meta.published.compactMap(\.link).first(where: \.isInGroup)?.did
    }

    /// The group as a gadget sees it (`useGroup()`): name, topics and members (with their
    /// display names and pictures), admins first. Someone whose handle or profile couldn't
    /// be looked up this time keeps what `before` (the gadget's last copy) had.
    func gadgetGroup(_ group: AtmosphereGroup, before: [String: Any]? = nil) -> [String: Any] {
        let roster = (groupMembers[group.did] ?? []).sorted {
            ($0.isAdmin ? 0 : 1, handles[$0.did] ?? $0.did) < ($1.isAdmin ? 0 : 1, handles[$1.did] ?? $1.did)
        }
        let old = before?["did"] as? String == group.did ? before?["members"] as? [[String: Any]] ?? [] : []
        let previous = Dictionary(old.compactMap { m in (m["did"] as? String).map { ($0, m) } }) { a, _ in a }
        return [
            "did": group.did, "handle": group.handle ?? NSNull(), "name": group.name,
            "description": group.profile.description ?? NSNull(), "topics": group.profile.topics,
            "members": roster.map { member -> [String: Any] in
                let was = previous[member.did] ?? [:]
                let profile = profiles[member.did]
                // A picture they have that didn't load this time: the last one.
                let avatar: Any = pictureJPEGs[member.did].map(ProfilePicture.dataURL)
                    ?? (profile == nil || profile?.avatar != nil ? was["avatar"] : nil) ?? NSNull()
                return ["did": member.did, "handle": handles[member.did] ?? was["handle"] ?? NSNull(),
                        "name": profile.map { $0.displayName ?? NSNull() as Any } ?? was["name"] ?? NSNull(),
                        "avatar": avatar, "isAdmin": member.isAdmin]
            },
        ]
    }

    /// Tells `app` which group it's for (`useGroup`).
    func setGroup(_ group: AtmosphereGroup, for app: MiniApp) {
        let store = GadgetDataStore.at(storage.dataDirectory(for: app))
        store.setGroup(gadgetGroup(group, before: store.group))
    }

    /// Tells every gadget in a group who's in it now (`useGroup`). Kept with the gadget's
    /// data, so it's there offline; a group that's gone from the list keeps its last roster.
    func updateGadgetGroups() {
        guard !groups.isEmpty else { return }
        for app in storage.installedApps() {
            guard let did = groupDID(forApp: app.id), let group = groups.first(where: { $0.did == did }) else { continue }
            setGroup(group, for: app)
        }
    }

    /// A group's picture (avatar or banner), loaded once.
    func loadImage(_ group: AtmosphereGroup, cid: String) async {
        guard groupImages[cid] == nil, let atmosphere, let data = try? await atmosphere.image(group, cid: cid),
              let image = UIImage(data: data) else { return }
        groupImages[cid] = image
    }

    /// Whether the user is an admin of the group (who can set gadg.at up there).
    func isAdmin(_ group: AtmosphereGroup) -> Bool {
        groupMembers[group.did]?.first { $0.did == did }?.isAdmin == true
    }

    /// Publishes `app` for an atmosphere group. With `shareData`, every member's copy
    /// shares one set of its data, kept in the group's space, and this phone's data moves there.
    func publish(_ app: MiniApp, to group: AtmosphereGroup, preview: Data?, shareData: Bool) async throws -> GadgetLink {
        guard let atmosphere else { throw URLError(.userAuthenticationRequired) }
        var meta = GadgetMeta.load(storage, app.id)
        let previous = meta.published.first { $0.link?.space == group.gadgets && $0.link?.repo == did }
        let published = try await atmosphere.publish(app, to: group, replacing: previous?.link?.rkey, preview: preview,
                                                     forkedFrom: forkedFrom(app), shareData: shareData)
        meta.published.removeAll { $0.link?.space == group.gadgets && $0.link?.repo == did }
        meta.published.append(published.version)
        try meta.save(storage, app.id)
        if let target = published.dataTarget {
            let store = GadgetDataStore.at(storage.dataDirectory(for: app))
            store.configure(app.manifest)
            try await dataSync.join(store, target: DataSync.Target(target))
        }
        await refreshGroups()
        setGroup(group, for: app)
        return published.link
    }

    // MARK: Links and installs

    enum LinkState {
        case gadget(RemoteGadget)
        case needsAccess(GadgetLink)
    }

    func lookup(_ link: GadgetLink) async throws -> LinkState {
        if link.isPublic {
            // Anyone can read a public gadget, signed in or not.
            await loadBlocklist()
            let gadget = try await PublicGadgets(resolver: resolver).fetch(link)
            if blocklist.blocks(gadget) || blocked.contains(gadget.link.repo) { throw GadgetError.takenDown }
            if handles[link.did] == nil { handles[link.did] = await resolver.verifiedHandle(link.did) }
            return .gadget(gadget)
        }
        guard let gadgets else { throw URLError(.userAuthenticationRequired) }
        do {
            let gadget = try await gadgets.fetch(link)
            if blocklist.blocks(gadget) { throw GadgetError.takenDown }
            return .gadget(gadget)
        } catch GadgetError.notAMember {
            return .needsAccess(link)
        }
    }

    /// A gadget's picture, before it's installed (a public one's, signed in or not).
    func preview(_ gadget: RemoteGadget) async -> Data? {
        if let gadgets { return await gadgets.preview(gadget) }
        return gadget.link.isPublic ? await PublicGadgets(resolver: resolver).preview(gadget) : nil
    }

    func requestAccess(_ link: GadgetLink, message: String?) async throws {
        try await gadgets?.requestAccess(link, message: message)
    }

    /// Downloads, checks and saves the gadget (pinned to this version). Its storage is kept
    /// across updates: the install id comes from the link, which doesn't change.
    func install(_ remote: RemoteGadget) async throws -> MiniApp {
        guard gadgets != nil || remote.link.isPublic else { throw URLError(.userAuthenticationRequired) }
        await loadBlocklist()
        guard !blocklist.blocks(remote) else { throw GadgetError.takenDown }
        let app: MiniApp
        if let gadgets { app = try await gadgets.download(remote).app }
        else { app = try await PublicGadgets(resolver: resolver).download(remote).app }
        let problems = app.manifest.problems().filter { !$0.hasPrefix("permissions:") }
        guard problems.isEmpty else { throw GadgetError.badRecord(problems.joined(separator: "; ")) }
        try storage.install(app)
        try GadgetMeta(installedFrom: remote.version, authorHandle: handles[remote.link.repo], sourceCID: remote.sourceCID).save(storage, app.id)
        // Shared with its data: this copy syncs with the group's space.
        if let target = remote.dataTarget {
            let store = GadgetDataStore.at(storage.dataDirectory(for: app))
            store.configure(app.manifest)
            do { try await dataSync.join(store, target: DataSync.Target(target)) } catch { self.error = "Couldn't load its shared data yet: \(error)" }
        }
        if remote.link.isInGroup, let group = groups.first(where: { $0.did == remote.link.did }) { setGroup(group, for: app) }
        shared.removeAll { $0.installID == app.id }
        updates[app.id] = nil
        // Remembered in the account, so the user's other phones offer it too.
        if let gadgets { Task { try? await gadgets.recordInstall(remote) } }
        return app
    }
}
