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
    /// Where the user published it (one link per audience; republishing keeps the link).
    var published: [GadgetVersion] = []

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
    var error: String?

    /// Requests the user dismissed, and people whose notices they don't want (local:
    /// removing a writer from the inbox lasts only until they write again).
    private var dismissed: Set<String> { didSet { UserDefaults.standard.set(Array(dismissed), forKey: "gadgat.dismissed") } }
    private var blocked: Set<String> { didSet { UserDefaults.standard.set(Array(blocked), forKey: "gadgat.blocked") } }
    /// Shared gadget versions the user has looked at (the rest are "new").
    private var seen: Set<String> { didSet { UserDefaults.standard.set(Array(seen), forKey: "gadgat.seen") } }

    func isNew(_ gadget: RemoteGadget) -> Bool { !seen.contains(gadget.cid) }
    var newCount: Int { shared.filter(isNew).count + requests.count }

    func markSeen(_ gadget: RemoteGadget) { seen.insert(gadget.cid) }

    var isSignedIn: Bool { gadgets != nil }

    init(storage: HostStorage) {
        self.storage = storage
        dismissed = Set(UserDefaults.standard.stringArray(forKey: "gadgat.dismissed") ?? [])
        blocked = Set(UserDefaults.standard.stringArray(forKey: "gadgat.blocked") ?? [])
        seen = Set(UserDefaults.standard.stringArray(forKey: "gadgat.seen") ?? [])
    }

    var resolver: IdentityResolver { dev?.resolver ?? IdentityResolver() }
    var client: OAuthClient {
        guard let dev else { return .gadgat(resolver: resolver) }
        guard dev.browser else { return .loopback(resolver: resolver) }
        var client = OAuthClient.gadgat(resolver: resolver)
        client.allowHTTP = true  // the local PDS
        return client
    }

    // MARK: Session

    nonisolated private static let keychainSlot = "gadgat.session"

    /// Signs back in from the Keychain, if there's a session for this client.
    func restore() {
        guard let json = APIKeys.get(Self.keychainSlot), let state = try? JSONDecoder().decode(OAuthSession.State.self, from: Data(json.utf8)),
              state.clientID == client.clientID else { return }
        Task { await adopt(OAuthSession(state: state, client: client)) }
    }

    /// Uses the dev network instead of the real one (automation and tests).
    func useDevNetwork(_ base: URL, browser: Bool = false) async throws {
        let (data, _) = try await URLSession.shared.data(from: base.appendingPathComponent("config"))
        let config = try JSONSerialization.jsonObject(with: data) as? [String: Any] ?? [:]
        guard let plc = (config["plc"] as? String).flatMap(URL.init(string:)) else { throw URLError(.badServerResponse) }
        let pdses = (config["pdses"] as? [String] ?? []).compactMap(URL.init(string:))
        dev = Dev(base: base, resolver: IdentityResolver(plc: plc, fallbackHandleResolvers: pdses), browser: browser)
    }

    func startLogin(_ handle: String) async throws -> OAuthClient.PendingLogin {
        try await client.start(handle.trimmingCharacters(in: .whitespaces).trimmingCharacters(in: CharacterSet(charactersIn: "@")))
    }

    func finishLogin(_ pending: OAuthClient.PendingLogin, callback: URL) async throws {
        await adopt(try await client.finish(pending, callback: callback))
    }

    /// On the dev network: the helper signs in and consents in place of a browser.
    func devLogin(_ handle: String, password: String) async throws {
        guard let dev else { return }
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
        do { try await gadgets?.ensureInbox() } catch { self.error = "Couldn't set up your inbox: \(error)" }
        await refresh()
    }

    func logout() async {
        if let session = gadgets?.spaces.account as? OAuthSession { await session.revoke() }
        APIKeys.set(nil, for: Self.keychainSlot)
        gadgets = nil
        did = nil
        handle = nil
        audiences = []
        members = [:]
        requests = []
        shared = []
        updates = [:]
    }

    // MARK: Refresh

    /// Re-reads audiences, the inbox, what's shared and updates (there's no push for spaces).
    func refresh() async {
        guard let gadgets, !refreshing else { return }
        refreshing = true
        defer { refreshing = false }
        do {
            audiences = try await gadgets.audiences().sorted { $0.skey < $1.skey }
            for audience in audiences { members[audience] = try? await gadgets.members(audience) }
            let notices = try await gadgets.notices().filter { !blocked.contains($0.author) }
            // Only for groups that still exist, from people not already in.
            requests = notices.filter {
                $0.kind == .accessRequest && audiences.contains($0.space) && !dismissed.contains($0.id) && !(members[$0.space] ?? []).contains($0.author)
            }
            let installed = installedVersions()
            let installedIDs = Set(installed.keys)
            shared = await gadgets.sharedWithMe(notices, known: installed.values.compactMap { $0.link?.space })
                .filter { !installedIDs.contains($0.installID) }
            var updates: [String: RemoteGadget] = [:]
            for (id, version) in installed {
                if let newer = try? await gadgets.update(for: version) { updates[id] = newer }
            }
            self.updates = updates
            for did in Set(notices.map(\.author) + shared.map(\.link.did) + members.values.flatMap { $0 }) where handles[did] == nil {
                handles[did] = await resolver.verifiedHandle(did)
            }
        } catch {
            self.error = "\(error)"
        }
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
    func publish(_ app: MiniApp, audienceName: String, people: [String], message: String?, preview: Data?) async throws -> (GadgetLink, [String]) {
        guard let gadgets else { throw URLError(.userAuthenticationRequired) }
        let audience = try await gadgets.createAudience(audienceName)
        var meta = GadgetMeta.load(storage, app.id)
        let previous = meta.published.first { $0.link?.space == audience }
        let (link, version) = try await gadgets.publish(app, to: audience, replacing: previous?.link?.rkey, preview: preview,
                                                         forkedFrom: forkedFrom(app))
        meta.published.removeAll { $0.link?.space == audience }
        meta.published.append(version)
        try meta.save(storage, app.id)
        var dids: [String] = []
        for person in people.map({ $0.trimmingCharacters(in: CharacterSet(charactersIn: " @")) }).filter({ !$0.isEmpty }) {
            dids.append(try await resolver.resolveDID(person))
        }
        let undelivered = try await gadgets.share(audience, with: dids, gadget: link, message: message)
        // Everyone already in hears about it too (and anyone who's joined gadg.at since
        // they were added gets all their notices, see Gadgets.share).
        try? await gadgets.renotify(link, except: Set(dids))
        await refresh()
        return (link, undelivered.map(name))
    }

    /// The version a remix came from: its manifest's `forkedFrom` names an installed gadget.
    private func forkedFrom(_ app: MiniApp) -> GadgetVersion? {
        guard let uri = app.manifest.forkedFrom, let link = SpaceRecordURI(uri).map(GadgetLink.init) else { return nil }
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

    // MARK: Links and installs

    enum LinkState {
        case gadget(RemoteGadget)
        case needsAccess(GadgetLink)
    }

    func lookup(_ link: GadgetLink) async throws -> LinkState {
        guard let gadgets else { throw URLError(.userAuthenticationRequired) }
        do {
            return .gadget(try await gadgets.fetch(link))
        } catch GadgetError.notAMember {
            return .needsAccess(link)
        }
    }

    func requestAccess(_ link: GadgetLink, message: String?) async throws {
        try await gadgets?.requestAccess(link, message: message)
    }

    /// Downloads, checks and saves the gadget (pinned to this version). Its storage is kept
    /// across updates: the install id comes from the link, which doesn't change.
    func install(_ remote: RemoteGadget) async throws -> MiniApp {
        guard let gadgets else { throw URLError(.userAuthenticationRequired) }
        let (app, _) = try await gadgets.download(remote)
        let problems = app.manifest.problems().filter { !$0.hasPrefix("permissions:") }
        guard problems.isEmpty else { throw GadgetError.badRecord(problems.joined(separator: "; ")) }
        try storage.install(app)
        try GadgetMeta(installedFrom: remote.version, authorHandle: handles[remote.link.did]).save(storage, app.id)
        shared.removeAll { $0.installID == app.id }
        updates[app.id] = nil
        return app
    }
}
