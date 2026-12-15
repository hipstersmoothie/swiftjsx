import Foundation

/// An XRPC error from a server: its status, and the `error`/`message` of its body.
public struct XRPCError: Error, CustomStringConvertible, Sendable {
    public let status: Int
    public let error: String?
    public let message: String?
    public let method: String

    public var description: String {
        "\(method): \(status) \(error ?? "")\(message.map { ": " + $0 } ?? "")"
    }

    init(method: String, status: Int, body: Data) {
        let json = (try? JSONSerialization.jsonObject(with: body)) as? [String: Any]
        self.method = method
        self.status = status
        error = json?["error"] as? String
        message = (json?["message"] as? String) ?? (json?["error_description"] as? String)
            ?? (json == nil ? String(decoding: body.prefix(200), as: UTF8.self) : nil)
    }
}

/// A logged-in user: their DID and PDS, and a way to send requests as them.
/// `OAuthSession` on phones; `PasswordSession` against the local dev network.
public protocol Account: Sendable {
    var did: String { get async }
    var pds: URL { get async }
    /// Sends a request to the user's PDS, authorized as them.
    func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse)
}

public enum XRPC {
    /// `<service>/xrpc/<method>?<params>`.
    public static func url(_ service: URL, _ method: String, _ params: [String: String] = [:]) -> URL {
        var components = URLComponents(url: service.appendingPathComponent("xrpc/" + method), resolvingAgainstBaseURL: false)!
        if !params.isEmpty {
            components.queryItems = params.sorted { $0.key < $1.key }.map { URLQueryItem(name: $0.key, value: $0.value) }
            // `+` in a query is a space to some servers.
            components.percentEncodedQuery = components.percentEncodedQuery?.replacingOccurrences(of: "+", with: "%2B")
        }
        return components.url!
    }

    public static func query(_ method: String, _ params: [String: String] = [:], at service: URL) -> URLRequest {
        var request = URLRequest(url: url(service, method, params))
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        return request
    }

    public static func procedure(_ method: String, json: Any?, at service: URL) throws -> URLRequest {
        var request = URLRequest(url: url(service, method))
        request.httpMethod = "POST"
        if let json {
            request.httpBody = try JSONSerialization.data(withJSONObject: json, options: [.withoutEscapingSlashes])
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        }
        return request
    }

    public static func upload(_ method: String, data: Data, mimeType: String, at service: URL) -> URLRequest {
        var request = URLRequest(url: url(service, method))
        request.httpMethod = "POST"
        request.httpBody = data
        request.setValue(mimeType, forHTTPHeaderField: "Content-Type")
        return request
    }

    /// The body, or an `XRPCError` for a non-2xx response.
    public static func check(_ result: (Data, HTTPURLResponse), _ method: String) throws -> Data {
        let (data, response) = result
        guard (200..<300).contains(response.statusCode) else {
            throw XRPCError(method: method, status: response.statusCode, body: data)
        }
        return data
    }

    /// The JSON object of a response.
    public static func object(_ data: Data) throws -> [String: Any] {
        guard let object = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw URLError(.cannotParseResponse)
        }
        return object
    }

    public static func send(_ request: URLRequest, session: URLSession = .shared) async throws -> (Data, HTTPURLResponse) {
        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse else { throw URLError(.badServerResponse) }
        return (data, http)
    }
}

/// A legacy app-password/password session (Bearer tokens). Only for the local dev
/// network and tests: real users log in with OAuth.
public actor PasswordSession: Account {
    public let did: String
    public let pds: URL
    private var accessJwt: String
    private var refreshJwt: String
    private let session: URLSession

    public init(identifier: String, password: String, pds: URL, session: URLSession = .shared) async throws {
        let request = try XRPC.procedure("com.atproto.server.createSession", json: ["identifier": identifier, "password": password], at: pds)
        let body = try XRPC.object(XRPC.check(try await XRPC.send(request, session: session), "createSession"))
        guard let did = body["did"] as? String, let access = body["accessJwt"] as? String, let refresh = body["refreshJwt"] as? String else {
            throw URLError(.cannotParseResponse)
        }
        self.did = did
        self.pds = pds
        accessJwt = access
        refreshJwt = refresh
        self.session = session
    }

    public func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        var authorized = request
        authorized.setValue("Bearer \(accessJwt)", forHTTPHeaderField: "Authorization")
        let result = try await XRPC.send(authorized, session: session)
        guard result.1.statusCode == 400, (try? XRPC.object(result.0))?["error"] as? String == "ExpiredToken" else { return result }
        var refresh = try XRPC.procedure("com.atproto.server.refreshSession", json: nil, at: pds)
        refresh.setValue("Bearer \(refreshJwt)", forHTTPHeaderField: "Authorization")
        let body = try XRPC.object(XRPC.check(try await XRPC.send(refresh, session: session), "refreshSession"))
        accessJwt = body["accessJwt"] as? String ?? accessJwt
        refreshJwt = body["refreshJwt"] as? String ?? refreshJwt
        authorized.setValue("Bearer \(accessJwt)", forHTTPHeaderField: "Authorization")
        return try await XRPC.send(authorized, session: session)
    }
}
