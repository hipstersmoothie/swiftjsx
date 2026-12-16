import Foundation

/// The accounts someone follows, for picking who to share with. Read from a Bluesky
/// AppView's public API: no login and no extra OAuth scope, and it's the user's own
/// public social graph.
public struct Follows: Sendable {
    public struct Person: Hashable, Sendable, Identifiable {
        public let did: String
        public let handle: String
        public let displayName: String?
        public var id: String { did }
    }

    public static let bluesky = URL(string: "https://public.api.bsky.app")!

    public let appView: URL
    public let session: URLSession

    public init(appView: URL = Follows.bluesky, session: URLSession = .shared) {
        self.appView = appView
        self.session = session
    }

    /// Who `actor` (a DID or handle) follows, up to `limit`, in the AppView's order (newest first).
    public func of(_ actor: String, limit: Int = 500) async throws -> [Person] {
        var people: [Person] = []
        var cursor: String?
        repeat {
            var params = ["actor": actor, "limit": "100"]
            if let cursor { params["cursor"] = cursor }
            let data = try XRPC.check(try await XRPC.send(XRPC.query("app.bsky.graph.getFollows", params, at: appView), session: session),
                                      "getFollows")
            let object = try XRPC.object(data)
            for follow in object["follows"] as? [[String: Any]] ?? [] {
                guard let did = follow["did"] as? String, let handle = follow["handle"] as? String,
                      handle != "handle.invalid" else { continue }
                let name = (follow["displayName"] as? String).flatMap { $0.isEmpty ? nil : String($0.prefix(64)) }
                people.append(Person(did: did, handle: handle, displayName: name))
            }
            cursor = object["cursor"] as? String
        } while cursor != nil && people.count < limit
        return Array(people.prefix(limit))
    }

    /// The Bluesky display names of `dids` (those that have one), 25 to a request. Public;
    /// a failed request just leaves its people out.
    public func displayNames(_ dids: [String]) async -> [String: String] {
        var out: [String: String] = [:]
        let unique = Array(Set(dids)).sorted()
        for start in stride(from: 0, to: unique.count, by: 25) {
            var components = URLComponents(url: appView.appendingPathComponent("xrpc/app.bsky.actor.getProfiles"), resolvingAgainstBaseURL: false)!
            components.queryItems = unique[start..<min(start + 25, unique.count)].map { URLQueryItem(name: "actors", value: $0) }
            var request = URLRequest(url: components.url!)
            request.setValue("application/json", forHTTPHeaderField: "Accept")
            guard let data = try? XRPC.check(try await XRPC.send(request, session: session), "getProfiles"),
                  let object = try? XRPC.object(data) else { continue }
            for profile in object["profiles"] as? [[String: Any]] ?? [] {
                guard let did = profile["did"] as? String, let name = profile["displayName"] as? String,
                      !name.trimmingCharacters(in: .whitespaces).isEmpty else { continue }
                out[did] = String(name.prefix(64))
            }
        }
        return out
    }
}
