import Foundation
import SwiftJSXHost

/// atproto OAuth for a public native client: PAR, PKCE (S256) and DPoP (ES256), from the
/// phone, with no server of ours. The client id is a URL serving the client metadata
/// (`site/public/oauth/client-metadata.json` for gadg.at), or a loopback client in development.
public struct OAuthClient: Sendable {
    public var clientID: String
    public var redirectURI: String
    public var scope: String
    public var resolver: IdentityResolver
    public var session: URLSession
    /// http issuers and PDSes (the local dev network only).
    public var allowHTTP: Bool

    public init(clientID: String, redirectURI: String, scope: String, resolver: IdentityResolver = IdentityResolver(),
                session: URLSession = .shared, allowHTTP: Bool = false) {
        self.clientID = clientID
        self.redirectURI = redirectURI
        self.scope = scope
        self.resolver = resolver
        self.session = session
        self.allowHTTP = allowHTTP
    }

    /// The scopes gadg.at signs in with: its gadgets and inbox, and gadgets' data spaces
    /// (any collection: a gadget's own records and the lexicons it writes privately).
    public static let gadgatBaseScope = ([
        "atproto",
        "blob:*/*",
        "space:at.gadg.space?authority=self&collection=at.gadg.gadget&action=read&action=create&action=update&action=delete&manage=create&manage=update&manage=delete",
        "space:at.gadg.space?authority=*&collection=*&action=read&action=create&action=update&action=delete",
        "space:at.gadg.inbox?authority=self&collection=at.gadg.notice&action=read&action=delete&manage=create&manage=update",
        "space:at.gadg.inbox?authority=*&collection=at.gadg.notice&action=create&action=delete",
        "space:at.gadg.data?authority=self&collection=*&action=read&action=create&action=update&action=delete&manage=create&manage=update&manage=delete",
        "space:at.gadg.data?authority=*&collection=*&action=read&action=create&action=update&action=delete",
    ] + groupScopes).joined(separator: " ")

    /// Reading the atmosphere groups the user is in: their profile (`meta`) and who's in
    /// them (`members`), in the standard's namespace and the reference host's. Writing
    /// in a group is in gadg.at's own space there (`at.gadg.space`, above).
    public static let groupScopes = AtmosphereGroup.Namespace.allCases.flatMap { ns in
        ["meta", "members"].map { "space:\(ns.rawValue).\($0)?authority=*&collection=*&action=read" }
    }

    /// Whether a granted scope string covers reading groups (sessions from before groups don't).
    public static func scopeCoversGroups(_ granted: String) -> Bool {
        let parts = Set(granted.split(separator: " ").map(String.init))
        return groupScopes.allSatisfy(parts.contains) && parts.contains("space:at.gadg.space?authority=*&collection=*&action=read&action=create&action=update&action=delete")
    }

    /// Public writes a gadget may be granted ("publish" in its manifest), asked for
    /// only when one is: a PDS accepts only scopes listed verbatim in the client
    /// metadata, so this is the menu (`LexiconAccess.publishable`). Adding one is a
    /// metadata redeploy; there's deliberately no `repo:*` fallback.
    public static let gadgatPublishScopes: [String: String] = Dictionary(uniqueKeysWithValues:
        LexiconAccess.publishable.map { ($0, "repo:\($0)?action=create&action=delete") })

    /// The scope that lets the user publish `collection`, if it's on the menu.
    public static func publishScope(for collection: String) -> String? {
        gadgatPublishScopes[collection]
    }

    /// Publishing gadgets for everyone: `at.gadg.gadget` records in the user's public repo
    /// (`Gadgets.publishPublicly`). Asked for only once the user first makes a gadget
    /// public (a step-up), so signing in never asks to write publicly.
    public static let gadgatPublicGadgetScope = "repo:at.gadg.gadget?action=create&action=update&action=delete"

    /// Whether a granted scope string lets the user publish gadgets for everyone.
    public static func scopeCoversPublicGadgets(_ granted: String) -> Bool {
        granted.split(separator: " ").contains { $0 == gadgatPublicGadgetScope }
    }

    /// Every scope gadg.at may ask for: what its client metadata lists.
    public static var gadgatMetadataScope: String {
        ([gadgatBaseScope] + gadgatPublishScopes.keys.sorted().map { gadgatPublishScopes[$0]! } + [gadgatPublicGadgetScope]).joined(separator: " ")
    }

    /// The base scopes plus the public writes granted to gadgets, and publishing gadgets
    /// publicly (a step-up asks for these).
    public static func gadgatScope(publishing collections: Set<String> = [], publicGadgets: Bool = false) -> String {
        let extra = Set(collections.compactMap(publishScope(for:)))
        return ([gadgatBaseScope] + extra.sorted() + (publicGadgets ? [gadgatPublicGadgetScope] : [])).joined(separator: " ")
    }

    @available(*, deprecated, renamed: "gadgatBaseScope")
    public static var gadgatScope: String { gadgatBaseScope }

    /// gadg.at's client, as published at https://gadg.at/oauth/client-metadata.json,
    /// asking for the base scopes plus `publishing`'s.
    public static func gadgat(resolver: IdentityResolver = IdentityResolver(), publishing: Set<String> = [], publicGadgets: Bool = false) -> OAuthClient {
        OAuthClient(clientID: "https://gadg.at/oauth/client-metadata.json", redirectURI: "at.gadg:/oauth/callback",
                    scope: gadgatScope(publishing: publishing, publicGadgets: publicGadgets), resolver: resolver)
    }

    /// A loopback client (`http://localhost?…`), which needs no hosted metadata: for
    /// development against a local PDS.
    public static func loopback(scope: String = gadgatBaseScope, redirectURI: String = "http://127.0.0.1/oauth/callback",
                                resolver: IdentityResolver, allowHTTP: Bool = true) -> OAuthClient {
        var components = URLComponents(string: "http://localhost")!
        components.queryItems = [URLQueryItem(name: "redirect_uri", value: redirectURI), URLQueryItem(name: "scope", value: scope)]
        return OAuthClient(clientID: components.url!.absoluteString, redirectURI: redirectURI, scope: scope,
                           resolver: resolver, allowHTTP: allowHTTP)
    }

    public struct ServerMetadata: Codable, Sendable {
        public let issuer: String
        public let authorization_endpoint: String
        public let token_endpoint: String
        public let pushed_authorization_request_endpoint: String
    }

    /// A login in progress: open `authorizationURL` in a browser, then `finish` with where it lands.
    public struct PendingLogin: Sendable {
        public let authorizationURL: URL
        let state: String
        let verifier: String
        let dpopKey: P256Key
        let nonce: String?
        let server: ServerMetadata
        /// When the user typed a handle: the DID the token must be for.
        let expectedDID: String?
    }

    public enum OAuthError: Error, CustomStringConvertible, Sendable {
        case insecure(String)
        case badMetadata(String)
        case server(String)
        case callback(String)
        case wrongAccount

        public var description: String {
            switch self {
            case .insecure(let url): "Not https: \(url)"
            case .badMetadata(let why): "The server's OAuth setup isn't usable: \(why)"
            case .server(let why): "The server refused: \(why)"
            case .callback(let why): "Login didn't finish: \(why)"
            case .wrongAccount: "The server logged in a different account than the one asked for."
            }
        }
    }

    // MARK: Login

    /// Starts logging in someone, by handle or DID (or a PDS/entryway URL, for "sign up
    /// or log in with your provider").
    public func start(_ identifier: String) async throws -> PendingLogin {
        var expectedDID: String?
        let pds: URL
        if identifier.hasPrefix("https://") || (allowHTTP && identifier.hasPrefix("http://")), let url = URL(string: identifier) {
            pds = url
        } else {
            let did = try await resolver.resolveDID(identifier)
            expectedDID = did
            pds = try await resolver.pds(did)
        }
        let server = try await authorizationServer(for: pds)
        let key = P256Key()
        let verifier = Random.token(bytes: 32)
        let state = Random.token(bytes: 16)
        var form = [
            "client_id": clientID, "response_type": "code", "redirect_uri": redirectURI, "scope": scope, "state": state,
            "code_challenge": Base64URL.encode(Data(verifier.utf8).sha256), "code_challenge_method": "S256",
        ]
        if expectedDID != nil { form["login_hint"] = identifier.trimmingCharacters(in: CharacterSet(charactersIn: "@ ")) }
        let (body, nonce) = try await postForm(form, to: server.pushed_authorization_request_endpoint, key: key, nonce: nil)
        guard let requestURI = body["request_uri"] as? String else { throw OAuthError.server("no request_uri") }
        var auth = URLComponents(string: server.authorization_endpoint)!
        auth.queryItems = [URLQueryItem(name: "client_id", value: clientID), URLQueryItem(name: "request_uri", value: requestURI)]
        return PendingLogin(authorizationURL: auth.url!, state: state, verifier: verifier, dpopKey: key, nonce: nonce,
                            server: server, expectedDID: expectedDID)
    }

    /// Finishes a login from the URL the browser was sent back to.
    public func finish(_ pending: PendingLogin, callback: URL) async throws -> OAuthSession {
        let items = URLComponents(url: callback, resolvingAgainstBaseURL: false)?.queryItems ?? []
        // Form-encoded: `+` is a space.
        func item(_ name: String) -> String? { items.first { $0.name == name }?.value?.replacingOccurrences(of: "+", with: " ") }
        if let error = item("error") { throw OAuthError.callback(item("error_description") ?? error) }
        guard item("state") == pending.state else { throw OAuthError.callback("the state doesn't match") }
        if let iss = item("iss"), iss != pending.server.issuer { throw OAuthError.callback("the issuer doesn't match") }
        guard let code = item("code") else { throw OAuthError.callback("no code") }
        let (token, nonce) = try await postForm([
            "grant_type": "authorization_code", "code": code, "redirect_uri": redirectURI,
            "client_id": clientID, "code_verifier": pending.verifier,
        ], to: pending.server.token_endpoint, key: pending.dpopKey, nonce: pending.nonce)
        guard let sub = token["sub"] as? String, IdentityResolver.isDID(sub) else { throw OAuthError.server("no sub") }
        if let expected = pending.expectedDID, sub != expected { throw OAuthError.wrongAccount }
        // The account's PDS must be served by this authorization server.
        let pds = try await resolver.pds(sub)
        guard try await authorizationServer(for: pds).issuer == pending.server.issuer else { throw OAuthError.wrongAccount }
        let state = try OAuthSession.State(did: sub, pds: pds, server: pending.server, clientID: clientID, token: token,
                                           key: pending.dpopKey, authServerNonce: nonce)
        return OAuthSession(state: state, client: self)
    }

    /// The PDS's authorization server, and its metadata, checked.
    func authorizationServer(for pds: URL) async throws -> ServerMetadata {
        try requireSecure(pds)
        let resource = try await getJSON(pds.appendingPathComponent(".well-known/oauth-protected-resource"))
        guard let issuer = (resource["authorization_servers"] as? [String])?.first, let issuerURL = URL(string: issuer) else {
            throw OAuthError.badMetadata("no authorization server")
        }
        try requireSecure(issuerURL)
        let data = try await getData(issuerURL.appendingPathComponent(".well-known/oauth-authorization-server"))
        let metadata = try JSONDecoder().decode(ServerMetadata.self, from: data)
        guard metadata.issuer == issuer else { throw OAuthError.badMetadata("the issuer doesn't match") }
        return metadata
    }

    // MARK: Plumbing

    func requireSecure(_ url: URL) throws {
        guard url.scheme == "https" || (allowHTTP && url.scheme == "http") else { throw OAuthError.insecure(url.absoluteString) }
    }

    private func getData(_ url: URL) async throws -> Data {
        var request = URLRequest(url: url)
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        let (data, response) = try await XRPC.send(request, session: session)
        guard response.statusCode == 200 else { throw OAuthError.badMetadata("\(url.path): \(response.statusCode)") }
        return data
    }

    private func getJSON(_ url: URL) async throws -> [String: Any] {
        try XRPC.object(try await getData(url))
    }

    /// A form POST with a DPoP proof, retried once with the server's nonce. Returns the
    /// JSON body and the latest nonce.
    func postForm(_ form: [String: String], to endpoint: String, key: P256Key, nonce: String?) async throws -> ([String: Any], String?) {
        guard let url = URL(string: endpoint) else { throw OAuthError.badMetadata(endpoint) }
        try requireSecure(url)
        var nonce = nonce
        for _ in 0..<2 {
            var request = URLRequest(url: url)
            request.httpMethod = "POST"
            request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
            request.setValue("application/json", forHTTPHeaderField: "Accept")
            request.httpBody = Data(Self.formEncode(form).utf8)
            request.setValue(try DPoP.proof(method: "POST", url: url, key: key, nonce: nonce), forHTTPHeaderField: "DPoP")
            let (data, response) = try await XRPC.send(request, session: session)
            let newNonce = response.value(forHTTPHeaderField: "DPoP-Nonce")
            let body = (try? XRPC.object(data)) ?? [:]
            if response.statusCode == 400, body["error"] as? String == "use_dpop_nonce", let newNonce, newNonce != nonce {
                nonce = newNonce
                continue
            }
            guard (200..<300).contains(response.statusCode) else {
                throw OAuthError.server((body["error_description"] as? String) ?? (body["error"] as? String) ?? "\(response.statusCode)")
            }
            return (body, newNonce ?? nonce)
        }
        throw OAuthError.server("DPoP nonce")
    }

    static func formEncode(_ form: [String: String]) -> String {
        var allowed = CharacterSet.alphanumerics
        allowed.insert(charactersIn: "-._~")
        return form.sorted { $0.key < $1.key }.map { key, value in
            "\(key.addingPercentEncoding(withAllowedCharacters: allowed)!)=\(value.addingPercentEncoding(withAllowedCharacters: allowed)!)"
        }.joined(separator: "&")
    }
}

public enum DPoP {
    /// A DPoP proof JWT for one request (RFC 9449).
    public static func proof(method: String, url: URL, key: P256Key, nonce: String?, accessToken: String? = nil) throws -> String {
        var components = URLComponents(url: url, resolvingAgainstBaseURL: false)!
        components.query = nil
        components.fragment = nil
        var payload: [String: Any] = [
            "jti": Random.token(bytes: 16), "htm": method, "htu": components.url!.absoluteString,
            "iat": Int(Date().timeIntervalSince1970),
        ]
        if let nonce { payload["nonce"] = nonce }
        if let accessToken { payload["ath"] = Base64URL.encode(Data(accessToken.utf8).sha256) }
        return try JWT.es256(header: ["typ": "dpop+jwt", "jwk": key.publicJWK], payload: payload, key: key)
    }
}

/// A logged-in OAuth session: DPoP-bound tokens, refreshed as needed. Save `state`
/// (Keychain) after `onChange` to keep the user logged in.
public actor OAuthSession: Account {
    public struct State: Codable, Sendable {
        public let did: String
        public let pds: URL
        public let issuer: String
        public let tokenEndpoint: String
        public let clientID: String
        public var accessToken: String
        public var refreshToken: String?
        public var expiresAt: Date
        public var scope: String
        public var dpopKey: Data
        public var authServerNonce: String?
        public var pdsNonce: String?

        init(did: String, pds: URL, server: OAuthClient.ServerMetadata, clientID: String, token: [String: Any], key: P256Key, authServerNonce: String?) throws {
            guard let access = token["access_token"] as? String, (token["token_type"] as? String)?.lowercased() == "dpop" else {
                throw OAuthClient.OAuthError.server("no DPoP access token")
            }
            self.did = did
            self.pds = pds
            issuer = server.issuer
            tokenEndpoint = server.token_endpoint
            self.clientID = clientID
            accessToken = access
            refreshToken = token["refresh_token"] as? String
            expiresAt = Date().addingTimeInterval(TimeInterval((token["expires_in"] as? Int) ?? 300))
            scope = token["scope"] as? String ?? ""
            dpopKey = key.raw
            self.authServerNonce = authServerNonce
        }
    }

    public private(set) var state: State
    private let client: OAuthClient
    private var key: P256Key
    private var refreshing: Task<Void, Error>?
    /// Called after the tokens change (save `state`).
    private var onChange: (@Sendable (State) -> Void)?

    public init(state: State, client: OAuthClient) {
        self.state = state
        self.client = client
        key = (try? P256Key(raw: state.dpopKey)) ?? P256Key()
    }

    public var did: String { state.did }
    public var pds: URL { state.pds }

    public func setOnChange(_ handler: @escaping @Sendable (State) -> Void) { onChange = handler }

    public func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        if state.expiresAt.timeIntervalSinceNow < 30 { try await refresh() }
        var result = try await attempt(request)
        if Self.needsNonce(result) { result = try await attempt(request) }
        if result.1.statusCode == 401, Self.authError(result.1) == "invalid_token" {
            try await refresh()
            result = try await attempt(request)
            if Self.needsNonce(result) { result = try await attempt(request) }
        }
        return result
    }

    private func attempt(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        var authorized = request
        authorized.setValue("DPoP \(state.accessToken)", forHTTPHeaderField: "Authorization")
        authorized.setValue(try DPoP.proof(method: request.httpMethod ?? "GET", url: request.url!, key: key,
                                           nonce: state.pdsNonce, accessToken: state.accessToken), forHTTPHeaderField: "DPoP")
        let result = try await XRPC.send(authorized, session: client.session)
        if let nonce = result.1.value(forHTTPHeaderField: "DPoP-Nonce"), nonce != state.pdsNonce {
            state.pdsNonce = nonce
        }
        return result
    }

    private static func authError(_ response: HTTPURLResponse) -> String? {
        guard let header = response.value(forHTTPHeaderField: "WWW-Authenticate"),
              let range = header.range(of: #"error="([^"]+)""#, options: .regularExpression) else { return nil }
        return String(header[range].dropFirst(7).dropLast())
    }

    private static func needsNonce(_ result: (Data, HTTPURLResponse)) -> Bool {
        if result.1.statusCode == 401, authError(result.1) == "use_dpop_nonce" { return true }
        return result.1.statusCode == 400 && (try? XRPC.object(result.0))?["error"] as? String == "use_dpop_nonce"
    }

    /// Refreshes the tokens (once, however many requests are waiting).
    public func refresh() async throws {
        if let refreshing { return try await refreshing.value }
        let task = Task { try await performRefresh() }
        refreshing = task
        defer { refreshing = nil }
        try await task.value
    }

    private func performRefresh() async throws {
        guard let refreshToken = state.refreshToken else { throw OAuthClient.OAuthError.server("session expired; log in again") }
        let (token, nonce) = try await client.postForm([
            "grant_type": "refresh_token", "refresh_token": refreshToken, "client_id": state.clientID,
        ], to: state.tokenEndpoint, key: key, nonce: state.authServerNonce)
        guard token["sub"] as? String == state.did, let access = token["access_token"] as? String else {
            throw OAuthClient.OAuthError.wrongAccount
        }
        state.accessToken = access
        state.refreshToken = token["refresh_token"] as? String ?? refreshToken
        state.expiresAt = Date().addingTimeInterval(TimeInterval((token["expires_in"] as? Int) ?? 300))
        state.scope = token["scope"] as? String ?? state.scope
        state.authServerNonce = nonce
        onChange?(state)
    }

    /// Revokes the tokens (log out). Best effort.
    public func revoke() async {
        guard let url = URL(string: state.issuer)?.appendingPathComponent("oauth/revoke") else { return }
        _ = try? await client.postForm(["token": state.refreshToken ?? state.accessToken, "client_id": state.clientID],
                                       to: url.absoluteString, key: key, nonce: state.authServerNonce)
    }
}
