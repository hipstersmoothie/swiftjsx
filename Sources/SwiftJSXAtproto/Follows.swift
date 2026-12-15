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
}
