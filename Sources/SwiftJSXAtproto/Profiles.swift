import Foundation

/// People's public profiles (display name and picture), for showing who's in a group.
///
/// With an AppView (Bluesky's public API): one request per 25 people, and pictures are the
/// AppView's small thumbnails. Without one (the dev network has none), or for someone the
/// AppView doesn't know: their own `app.bsky.actor.profile/self` record from their PDS, and
/// the picture is its blob there, checked against its CID. Both are public; no sign-in.
public struct Profiles: Sendable {
    public struct Profile: Hashable, Sendable, Codable {
        public var displayName: String?
        public var avatar: Picture?

        public init(displayName: String? = nil, avatar: Picture? = nil) {
            self.displayName = displayName
            self.avatar = avatar
        }
    }

    /// Where someone's picture is. The URL changes when the picture does (it has the CID in
    /// it either way), so it's a good cache key.
    public struct Picture: Hashable, Sendable, Codable {
        public var url: URL
        /// The blob's CID when the URL is a PDS's `getBlob`: the bytes are checked against it.
        public var cid: String?

        public init(url: URL, cid: String? = nil) {
            self.url = url
            self.cid = cid
        }
    }

    /// Pictures bigger than this aren't loaded (Bluesky allows avatars up to 1 MB).
    public static let maxPictureBytes = 2_000_000

    public let appView: URL?
    public let resolver: IdentityResolver

    public init(appView: URL? = Follows.bluesky, resolver: IdentityResolver = IdentityResolver()) {
        self.appView = appView
        self.resolver = resolver
    }

    private var session: URLSession { resolver.session }

    /// The profiles of `dids` that have one. A failed lookup just leaves its person out.
    public func of(_ dids: [String]) async -> [String: Profile] {
        let unique = Array(Set(dids.filter(IdentityResolver.isDID))).sorted()
        var out: [String: Profile] = [:]
        if let appView {
            for start in stride(from: 0, to: unique.count, by: 25) {
                out.merge(await fromAppView(Array(unique[start..<min(start + 25, unique.count)]), appView)) { $1 }
            }
        }
        let rest = unique.filter { out[$0] == nil }
        await withTaskGroup(of: (String, Profile?).self) { group in
            for did in rest.prefix(200) {
                group.addTask { (did, await fromPDS(did)) }
            }
            for await (did, profile) in group {
                if let profile { out[did] = profile }
            }
        }
        return out
    }

    /// A picture's bytes: at most `maxPictureBytes`, and matching its CID when it has one.
    public func picture(_ picture: Picture) async throws -> Data {
        var request = URLRequest(url: picture.url, timeoutInterval: 20)
        request.setValue("image/*", forHTTPHeaderField: "Accept")
        let (data, response) = try await XRPC.send(request, session: session)
        guard (200..<300).contains(response.statusCode) else { throw URLError(.badServerResponse) }
        guard data.count <= Self.maxPictureBytes else { throw URLError(.dataLengthExceedsMaximum) }
        if let cid = picture.cid, CID.rawSHA256(data) != cid { throw SpaceError.blobMismatch(cid) }
        return data
    }

    // MARK: Sources

    private func fromAppView(_ dids: [String], _ appView: URL) async -> [String: Profile] {
        var components = URLComponents(url: appView.appendingPathComponent("xrpc/app.bsky.actor.getProfiles"), resolvingAgainstBaseURL: false)!
        components.queryItems = dids.map { URLQueryItem(name: "actors", value: $0) }
        var request = URLRequest(url: components.url!)
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        guard let data = try? XRPC.check(try await XRPC.send(request, session: session), "getProfiles"),
              let object = try? XRPC.object(data) else { return [:] }
        var out: [String: Profile] = [:]
        for profile in object["profiles"] as? [[String: Any]] ?? [] {
            guard let did = profile["did"] as? String, dids.contains(did) else { continue }
            out[did] = Profile(displayName: Self.name(profile["displayName"]),
                               avatar: (profile["avatar"] as? String).flatMap(Self.thumbnail).map { Picture(url: $0) })
        }
        return out
    }

    private func fromPDS(_ did: String) async -> Profile? {
        guard let pds = try? await resolver.pds(did) else { return nil }
        let request = XRPC.query("com.atproto.repo.getRecord", ["repo": did, "collection": "app.bsky.actor.profile", "rkey": "self"], at: pds)
        guard let result = try? await XRPC.send(request, session: session), result.1.statusCode == 200,
              let object = try? XRPC.object(result.0), let value = object["value"] as? [String: Any] else { return nil }
        let avatar = (value["avatar"] as? [String: Any]).flatMap { blob -> Picture? in
            guard let cid = RemoteGadget.blobCID(blob), Self.isImage(blob["mimeType"]) else { return nil }
            return Picture(url: XRPC.url(pds, "com.atproto.sync.getBlob", ["did": did, "cid": cid]), cid: cid)
        }
        return Profile(displayName: Self.name(value["displayName"]), avatar: avatar)
    }

    // MARK: Helpers

    /// A display name worth showing: not blank, at most 64 characters.
    static func name(_ value: Any?) -> String? {
        guard let name = (value as? String)?.trimmingCharacters(in: .whitespacesAndNewlines), !name.isEmpty else { return nil }
        return String(name.prefix(64))
    }

    /// The AppView's picture URL, as its small thumbnail where it has one
    /// (`cdn.bsky.app/img/avatar/…` → `…/img/avatar_thumbnail/…`). Only https.
    static func thumbnail(_ text: String) -> URL? {
        guard let url = URL(string: text), url.scheme?.lowercased() == "https", url.host() != nil else { return nil }
        guard url.path().hasPrefix("/img/avatar/") else { return url }
        return URL(string: text.replacingOccurrences(of: "/img/avatar/", with: "/img/avatar_thumbnail/")) ?? url
    }

    static func isImage(_ mimeType: Any?) -> Bool {
        guard let type = mimeType as? String else { return true }
        return type.hasPrefix("image/")
    }
}
