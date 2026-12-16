import Foundation

/// A space: `at:space/<authority>/<type>/<skey>`.
public struct SpaceRef: Hashable, Codable, Sendable, CustomStringConvertible {
    public let authority: String
    public let type: String
    public let skey: String

    public init(authority: String, type: String, skey: String) {
        self.authority = authority
        self.type = type
        self.skey = skey
    }

    /// `at:space/<authority>/<type>/<skey>`, or the older `at://<authority>/space/<type>/<skey>`
    /// that some space hosts (and the Atmosphere Groups docs) still use.
    public init?(_ text: String) {
        let parts: [String]
        if text.hasPrefix("at:space/") {
            parts = text.dropFirst("at:space/".count).split(separator: "/", omittingEmptySubsequences: false).map(String.init)
        } else if text.hasPrefix("at://") {
            let all = text.dropFirst("at://".count).split(separator: "/", omittingEmptySubsequences: false).map(String.init)
            guard all.count == 4, all[1] == "space" else { return nil }
            parts = [all[0], all[2], all[3]]
        } else {
            return nil
        }
        guard parts.count == 3, IdentityResolver.isDID(parts[0]), !parts[1].isEmpty, !parts[2].isEmpty else { return nil }
        self.init(authority: parts[0], type: parts[1], skey: parts[2])
    }

    public var description: String { "at:space/\(authority)/\(type)/\(skey)" }

    public init(from decoder: Decoder) throws {
        let text = try decoder.singleValueContainer().decode(String.self)
        guard let ref = SpaceRef(text) else {
            throw DecodingError.dataCorrupted(.init(codingPath: decoder.codingPath, debugDescription: "not a space ref: \(text)"))
        }
        self = ref
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(description)
    }
}

/// A record in a space: `at:space/<authority>/<type>/<skey>/<repo>/<collection>/<rkey>`.
public struct SpaceRecordURI: Hashable, Sendable, CustomStringConvertible {
    public let space: SpaceRef
    public let repo: String
    public let collection: String
    public let rkey: String

    public init(space: SpaceRef, repo: String, collection: String, rkey: String) {
        self.space = space
        self.repo = repo
        self.collection = collection
        self.rkey = rkey
    }

    public init?(_ text: String) {
        let parts = text.split(separator: "/", omittingEmptySubsequences: false).map(String.init)
        guard parts.count == 7, let space = SpaceRef(parts[0...3].joined(separator: "/")) else { return nil }
        self.init(space: space, repo: parts[4], collection: parts[5], rkey: parts[6])
    }

    public var description: String { "\(space)/\(repo)/\(collection)/\(rkey)" }
}

/// A space credential: read access to a space, bound to a P-256 key. Each request with
/// it is signed (RFC 9421) over the credential and the DID of the repo it reads.
public struct SpaceCredential: Sendable {
    public let token: String
    public let key: P256Key
    public let space: SpaceRef
    public let expiresAt: Date

    public init(token: String, key: P256Key, space: SpaceRef, expiresAt: Date) {
        self.token = token
        self.key = key
        self.space = space
        self.expiresAt = expiresAt
    }

    /// The `Authorization`, `Atproto-Space-Audience` and signature headers for a request
    /// about `audience` (the repo's DID, or the space authority's for space-wide methods).
    public func headers(audience: String) throws -> [String: String] {
        let authorization = "Atproto-Space-Credential \(token)"
        let params = #"("authorization" "atproto-space-audience");tag="atproto-space-credential""#
        let base = "\"authorization\": \(authorization)\n\"atproto-space-audience\": \(audience)\n\"@signature-params\": \(params)"
        let signature = try key.sign(Data(base.utf8))
        return [
            "Authorization": authorization,
            "Atproto-Space-Audience": audience,
            "Signature-Input": "sig=\(params)",
            "Signature": "sig=:\(signature.base64EncodedString()):",
        ]
    }

    public func sign(_ request: inout URLRequest, audience: String) throws {
        for (name, value) in try headers(audience: audience) { request.setValue(value, forHTTPHeaderField: name) }
    }
}

/// A record listed from a space repo.
public struct SpaceRecord: Sendable {
    public let collection: String
    public let rkey: String
    public let cid: String
    /// The record as JSON.
    public let value: Data
}

/// A space writer: a repo in the space, at its latest revision.
public struct SpaceWriter: Sendable {
    public let repo: String
    public let removed: Bool
}

/// The space XRPC methods (com.atproto.space.*, memberspace.*), as an account.
public struct Spaces: Sendable {
    public let account: Account
    public let resolver: IdentityResolver

    public init(account: Account, resolver: IdentityResolver) {
        self.account = account
        self.resolver = resolver
    }

    private func call(_ request: URLRequest, _ method: String) async throws -> Data {
        try XRPC.check(try await account.send(request), method)
    }

    // MARK: The user's own spaces

    /// Creates a space with the user as its authority. Returns the existing one if `skey` is taken.
    @discardableResult
    public func create(type: String, skey: String? = nil, policy: [String: Any]) async throws -> SpaceRef {
        var body: [String: Any] = ["spaceType": type, "policy": policy]
        if let skey { body["skey"] = skey }
        let pds = await account.pds
        do {
            let data = try await call(try XRPC.procedure("com.atproto.space.createSpace", json: body, at: pds), "createSpace")
            guard let text = try XRPC.object(data)["space"] as? String, let ref = SpaceRef(text) else { throw URLError(.cannotParseResponse) }
            return ref
        } catch let error as XRPCError where error.error == "SpaceAlreadyExists" {
            guard let skey else { throw error }
            return SpaceRef(authority: await account.did, type: type, skey: skey)
        }
    }

    /// A memberspace policy (members read; with `publicWrite`, anyone writes).
    public static func memberPolicy(publicWrite: Bool = false) -> [String: Any] {
        var policy: [String: Any] = ["$type": "com.atproto.memberspace.policy"]
        if publicWrite { policy["publicWrite"] = true }
        return policy
    }

    /// Spaces the user owns or has written to.
    public func list(type: String? = nil, authority: String? = nil) async throws -> [SpaceRef] {
        var params: [String: String] = ["limit": "100"]
        if let type { params["spaceType"] = type }
        if let authority { params["spaceDid"] = authority }
        var spaces: [SpaceRef] = []
        var cursor: String?
        repeat {
            if let cursor { params["cursor"] = cursor }
            let data = try await call(XRPC.query("com.atproto.space.listSpaces", params, at: await account.pds), "listSpaces")
            let object = try XRPC.object(data)
            for view in object["spaces"] as? [[String: Any]] ?? [] {
                if let text = view["space"] as? String ?? view["uri"] as? String, let ref = SpaceRef(text) { spaces.append(ref) }
            }
            cursor = object["cursor"] as? String
        } while cursor != nil
        return spaces
    }

    public func putMembers(_ space: SpaceRef, _ dids: [String], write: Bool = false) async throws {
        let members = dids.map { ["did": $0, "read": true, "write": write] as [String: Any] }
        _ = try await call(try XRPC.procedure("com.atproto.memberspace.putMembers", json: ["space": space.description, "members": members],
                                              at: await account.pds), "putMembers")
    }

    public func removeMembers(_ space: SpaceRef, _ dids: [String]) async throws {
        _ = try await call(try XRPC.procedure("com.atproto.memberspace.removeMembers", json: ["space": space.description, "dids": dids],
                                              at: await account.pds), "removeMembers")
    }

    public func members(_ space: SpaceRef) async throws -> [String] {
        var dids: [String] = []
        var cursor: String?
        repeat {
            var params = ["space": space.description, "limit": "100"]
            if let cursor { params["cursor"] = cursor }
            let object = try XRPC.object(try await call(XRPC.query("com.atproto.memberspace.listMembers", params, at: await account.pds), "listMembers"))
            dids += (object["members"] as? [[String: Any]] ?? []).compactMap { $0["did"] as? String }
            cursor = object["cursor"] as? String
        } while cursor != nil
        return dids
    }

    public func delete(_ space: SpaceRef) async throws {
        _ = try await call(try XRPC.procedure("com.atproto.space.deleteSpace", json: ["space": space.description], at: await account.pds), "deleteSpace")
    }

    // MARK: Writing the user's repo in a space (theirs or anyone's)

    /// Uploads a blob (to the user's PDS; it's private until a space record references it,
    /// and then only readable through the space).
    public func uploadBlob(_ data: Data, mimeType: String) async throws -> [String: Any] {
        let body = try XRPC.object(try await call(XRPC.upload("com.atproto.repo.uploadBlob", data: data, mimeType: mimeType, at: await account.pds), "uploadBlob"))
        guard let blob = body["blob"] as? [String: Any] else { throw URLError(.cannotParseResponse) }
        return blob
    }

    /// Creates or replaces a record in the user's repo in a space. Returns its URI and CID.
    @discardableResult
    public func putRecord(_ space: SpaceRef, collection: String, rkey: String? = nil, record: [String: Any]) async throws -> (uri: String, cid: String) {
        var body: [String: Any] = ["space": space.description, "repo": await account.did, "collection": collection,
                                   "record": record, "validate": false]
        let method: String
        if let rkey {
            body["rkey"] = rkey
            method = "com.atproto.space.putRecord"
        } else {
            method = "com.atproto.space.createRecord"
        }
        let object = try XRPC.object(try await call(try XRPC.procedure(method, json: body, at: await account.pds), method))
        guard let uri = object["uri"] as? String, let cid = object["cid"] as? String else { throw URLError(.cannotParseResponse) }
        return (uri, cid)
    }

    public func deleteRecord(_ space: SpaceRef, collection: String, rkey: String) async throws {
        _ = try await call(try XRPC.procedure("com.atproto.space.deleteRecord", json: [
            "space": space.description, "repo": await account.did, "collection": collection, "rkey": rkey,
        ], at: await account.pds), "deleteRecord")
    }

    // MARK: Reading

    /// A credential for reading a space: a delegation token from the user's PDS,
    /// exchanged with the space host. Fails with `SpaceNotFound` when they aren't a member.
    public func credential(for space: SpaceRef) async throws -> SpaceCredential {
        let tokenData = try await call(XRPC.query("com.atproto.space.getDelegationToken", ["space": space.description], at: await account.pds),
                                       "getDelegationToken")
        guard let delegation = try XRPC.object(tokenData)["token"] as? String else { throw URLError(.cannotParseResponse) }
        let key = P256Key()
        let host = try await resolver.pds(space.authority)
        let request = try XRPC.procedure("com.atproto.space.authorizeSpaceSync", json: [
            "space": space.description, "credentialKey": key.didKey, "delegationToken": delegation,
        ], at: host)
        let object: [String: Any]
        do {
            object = try XRPC.object(try XRPC.check(try await XRPC.send(request, session: resolver.session), "authorizeSpaceSync"))
        } catch let error as XRPCError where Self.isUnknownMethod(error) {
            // Space hosts on other builds of the spaces alpha (the Atmosphere Groups reference
            // host among them) name it getSpaceCredential; the delegation token was single-use.
            let second = try await call(XRPC.query("com.atproto.space.getDelegationToken", ["space": space.description], at: await account.pds),
                                        "getDelegationToken")
            guard let token = try XRPC.object(second)["token"] as? String else { throw URLError(.cannotParseResponse) }
            let fallback = try XRPC.procedure("com.atproto.space.getSpaceCredential", json: [
                "space": space.description, "credentialKid": key.didKey, "delegationToken": token,
            ], at: host)
            object = try XRPC.object(try XRPC.check(try await XRPC.send(fallback, session: resolver.session), "getSpaceCredential"))
        }
        guard let token = object["credential"] as? String else { throw URLError(.cannotParseResponse) }
        let expiry = (JWT.payload(token)?["exp"] as? Double).map(Date.init(timeIntervalSince1970:)) ?? Date().addingTimeInterval(300)
        return SpaceCredential(token: token, key: key, space: space, expiresAt: expiry)
    }

    private var listWritersMethod: String { "com.atproto.space.listWriters" }

    /// Whether a host doesn't have a method (another build of the spaces alpha).
    static func isUnknownMethod(_ error: XRPCError) -> Bool {
        (error.status == 404 && error.error == nil) || error.error == "MethodNotImplemented" || error.error == "XRPCNotSupported"
    }

    /// The repos in a space (read with a credential, from the space host).
    public func writers(_ credential: SpaceCredential) async throws -> [SpaceWriter] {
        let host = try await resolver.pds(credential.space.authority)
        var writers: [SpaceWriter] = []
        var cursor: String?
        repeat {
            var params = ["space": credential.space.description, "limit": "1000"]
            if let cursor { params["cursor"] = cursor }
            var request = XRPC.query(listWritersMethod, params, at: host)
            try credential.sign(&request, audience: credential.space.authority)
            let object: [String: Any]
            do {
                object = try XRPC.object(try XRPC.check(try await XRPC.send(request, session: resolver.session), listWritersMethod))
            } catch let error as XRPCError where Self.isUnknownMethod(error) && listWritersMethod == "com.atproto.space.listWriters" {
                // Other builds of the spaces alpha call it listRepos.
                var fallback = XRPC.query("com.atproto.space.listRepos", params, at: host)
                try credential.sign(&fallback, audience: credential.space.authority)
                object = try XRPC.object(try XRPC.check(try await XRPC.send(fallback, session: resolver.session), "listRepos"))
            }
            for repo in object["repos"] as? [[String: Any]] ?? [] {
                guard let did = repo["repo"] as? String ?? repo["did"] as? String else { continue }
                writers.append(SpaceWriter(repo: did, removed: (repo["$type"] as? String)?.hasSuffix("#repoRemoved") == true))
            }
            cursor = object["cursor"] as? String
        } while cursor != nil
        return writers
    }

    /// Lists the records of a repo in a space: as its owner (no credential) or with one.
    /// `limit` stops paging after that many (for repos the user doesn't trust, like an
    /// inbox's writers).
    public func records(_ space: SpaceRef, repo: String, collection: String, credential: SpaceCredential? = nil,
                        limit: Int = .max) async throws -> [SpaceRecord] {
        let host = try await resolver.pds(repo)
        var records: [SpaceRecord] = []
        var cursor: String?
        repeat {
            var params = ["space": space.description, "repo": repo, "collection": collection, "limit": String(min(100, limit - records.count))]
            if let cursor { params["cursor"] = cursor }
            var request = XRPC.query("com.atproto.space.listRecords", params, at: host)
            let data: Data
            if let credential {
                try credential.sign(&request, audience: repo)
                data = try XRPC.check(try await XRPC.send(request, session: resolver.session), "listRecords")
            } else {
                data = try await call(request, "listRecords")
            }
            let object = try XRPC.object(data)
            for item in object["records"] as? [[String: Any]] ?? [] {
                guard let collection = item["collection"] as? String, let rkey = item["rkey"] as? String, let cid = item["cid"] as? String,
                      let value = item["value"] else { continue }
                records.append(SpaceRecord(collection: collection, rkey: rkey, cid: cid,
                                           value: try JSONSerialization.data(withJSONObject: value)))
            }
            cursor = object["cursor"] as? String
        } while cursor != nil && records.count < limit
        return Array(records.prefix(limit))
    }

    /// A blob referenced from a repo in a space, checked against its CID.
    public func blob(_ space: SpaceRef, repo: String, cid: String, credential: SpaceCredential? = nil) async throws -> Data {
        let host = try await resolver.pds(repo)
        var request = XRPC.query("com.atproto.space.getBlob", ["space": space.description, "repo": repo, "cid": cid], at: host)
        let data: Data
        if let credential {
            try credential.sign(&request, audience: repo)
            data = try XRPC.check(try await XRPC.send(request, session: resolver.session), "getBlob")
        } else {
            data = try await call(request, "getBlob")
        }
        guard CID.rawSHA256(data) == cid else { throw SpaceError.blobMismatch(cid) }
        return data
    }
}

public enum SpaceError: Error, CustomStringConvertible, Sendable {
    case blobMismatch(String)

    public var description: String {
        switch self {
        case .blobMismatch(let cid): "A blob didn't match its CID (\(cid))."
        }
    }
}

/// CIDs for blobs: CIDv1, raw codec (0x55), sha2-256, base32 (`bafkrei…`).
public enum CID {
    public static func rawSHA256(_ data: Data) -> String {
        let bytes = Data([0x01, 0x55, 0x12, 0x20]) + data.sha256
        return "b" + base32(bytes)
    }

    static func base32(_ data: Data) -> String {
        let alphabet = Array("abcdefghijklmnopqrstuvwxyz234567")
        var output = ""
        var buffer = 0, bits = 0
        for byte in data {
            buffer = (buffer << 8) | Int(byte)
            bits += 8
            while bits >= 5 {
                output.append(alphabet[(buffer >> (bits - 5)) & 31])
                bits -= 5
            }
            buffer &= (1 << bits) - 1
        }
        if bits > 0 { output.append(alphabet[(buffer << (5 - bits)) & 31]) }
        return output
    }
}
