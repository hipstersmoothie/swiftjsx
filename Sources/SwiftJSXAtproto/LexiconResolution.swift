import Foundation
import SwiftJSXHost

extension LexiconLibrary {
    /// Resolves an NSID the way the spec says: its authority's `_lexicon` DNS TXT record
    /// names a DID, whose repo has the schema as a `com.atproto.lexicon.schema` record
    /// keyed by the NSID. Falls back to Lexicon Garden when that fails.
    public static func atprotoResolver(_ identity: IdentityResolver) -> @Sendable (String) async throws -> Data {
        { nsid in
            do {
                return try await resolveThroughDNS(nsid, identity: identity)
            } catch {
                return try await gardenResolve(nsid)
            }
        }
    }

    /// `_lexicon.<authority, reversed>` → DID → its PDS → the schema record.
    public static func resolveThroughDNS(_ nsid: String, identity: IdentityResolver) async throws -> Data {
        let parts = nsid.split(separator: ".")
        guard parts.count >= 3 else { throw LexiconError.invalid("\"\(nsid)\" isn't an NSID") }
        let authority = parts.dropLast().reversed().joined(separator: ".")
        let records = await DNS.txt("_lexicon.\(authority)", timeout: .seconds(3))
        guard let did = records.lazy.compactMap({ $0.hasPrefix("did=") ? String($0.dropFirst(4)) : nil }).first else {
            throw LexiconError.notFound(nsid)
        }
        let pds = try await identity.pds(did)
        let request = XRPC.query("com.atproto.repo.getRecord", ["repo": did, "collection": "com.atproto.lexicon.schema", "rkey": nsid], at: pds)
        let object = try XRPC.object(try XRPC.check(try await XRPC.send(request, session: identity.session), "getRecord"))
        guard var value = object["value"] as? [String: Any] else { throw LexiconError.notFound(nsid) }
        value["$type"] = nil
        return try JSONSerialization.data(withJSONObject: value, options: [.sortedKeys])
    }
}
