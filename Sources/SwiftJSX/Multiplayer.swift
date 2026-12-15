import CryptoKit
import Foundation

/// Rooms between phones, peer to peer over iroh (Native/gadgetnet): each is a
/// gossip topic. A room's topic comes from the gadget's id and the room's
/// secret, so an invite for one gadget can't join another gadget's rooms.
///
/// An invite is `https://gadg.at/join/<app id>#<ticket>`; the ticket holds the
/// room's secret and the addresses of the people already in it. Messages are
/// JSON text, signed by the sender's key (the Rust side checks), up to about
/// 3.9 KB. Best effort: nothing is stored, so a newcomer gets state from peers.
@MainActor
final class MultiplayerDriver {
    struct NetError: Error { var message: String }

    /// Tests run on one machine: no relays, no n0 DNS, a fresh identity.
    nonisolated(unsafe) static var localOnly = false
    static let maxMessage = 3800
    static let maxRooms = 4

    let appID: String
    var emit: (String, Any) -> Void = { _, _ in }

    init(appID: String) {
        self.appID = appID
    }

    /// The link for a room's invite.
    static func link(appID: String, ticket: String) -> String {
        "https://gadg.at/join/\(appID)#\(ticket)"
    }

    /// The ticket in an invite link (or the bare ticket), and whether it's for `appID`.
    static func ticket(from invite: String, appID: String) -> Result<String, NetError> {
        // https://gadg.at/join/<id>#<ticket> or at.gadg://join/<id>#<ticket>
        if let url = URL(string: invite), let scheme = url.scheme, scheme == "https" || scheme == "at.gadg" {
            let parts = (scheme == "at.gadg" ? [url.host ?? ""] : []) + url.pathComponents.filter { $0 != "/" }
            guard parts.count == 2, parts[0] == "join", let fragment = url.fragment, !fragment.isEmpty else {
                return .failure(NetError(message: "That isn't a room invite"))
            }
            guard parts[1] == appID else { return .failure(NetError(message: "That invite is for another gadget (\(parts[1]))")) }
            return .success(fragment)
        }
        return .success(invite)
    }

    struct Ticket: Codable {
        /// The room's secret, hex.
        var k: String
        /// Peers' addresses (iroh EndpointAddr JSON).
        var p: [String]

        func encoded() -> String {
            let data = (try? JSONEncoder().encode(self)) ?? Data()
            return data.base64EncodedString().replacingOccurrences(of: "+", with: "-")
                .replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: "=", with: "")
        }

        static func decode(_ text: String) -> Ticket? {
            var base64 = text.replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
            while base64.count % 4 != 0 { base64 += "=" }
            guard let data = Data(base64Encoded: base64) else { return nil }
            return try? JSONDecoder().decode(Ticket.self, from: data)
        }
    }

    /// The 32-byte topic for a room of this gadget.
    static func topic(appID: String, secret: String) -> Data {
        Data(SHA256.hash(data: Data("gadg.at room \(appID) \(secret)".utf8)))
    }

    /// Whether an app linked SwiftJSXMultiplayer (iroh) and installed it.
    static var isBuiltIn: Bool { MultiplayerSupport.makeTransport != nil }

    private var node: Task<any MultiplayerTransport, Error>?
    private var rooms: [Int: any MultiplayerRoom] = [:]

    private func transport() async throws -> any MultiplayerTransport {
        if let node { return try await node.value }
        guard let make = MultiplayerSupport.makeTransport else {
            throw NetError(message: "Multiplayer isn't built into this app")
        }
        let key = "swiftjsx.multiplayer.\(appID)"
        let local = Self.localOnly
        let saved = local ? Data() : (UserDefaults.standard.data(forKey: key) ?? Data())
        let task = Task {
            let made = try await make(saved, local)
            if !local, saved.isEmpty { UserDefaults.standard.set(made.secret, forKey: key) }
            return made
        }
        node = task
        do {
            return try await task.value
        } catch {
            node = nil
            throw error
        }
    }

    /// Joins `invite` (a link or ticket), or starts a new room. Returns
    /// `{ me, invite, maxSize }`; events come as "room" `{ id, kind, peer, data }`.
    func join(id: Int, invite: String?) async -> Result<[String: Any], NetError> {
        guard rooms.count < Self.maxRooms else { return .failure(NetError(message: "A gadget can be in up to \(Self.maxRooms) rooms at once")) }
        var ticket = Ticket(k: Self.randomSecret(), p: [])
        if let invite, !invite.isEmpty {
            switch Self.ticket(from: invite, appID: appID) {
            case .failure(let error): return .failure(error)
            case .success(let text):
                guard let decoded = Ticket.decode(text), decoded.k.count == 32 else {
                    return .failure(NetError(message: "That invite is damaged; ask for a new link"))
                }
                ticket = decoded
            }
        }
        do {
            let node = try await transport()
            let room = try await node.join(topic: Self.topic(appID: appID, secret: ticket.k), peers: ticket.p) { [weak self] kind, peer, data in
                Task { @MainActor in self?.deliver(id: id, kind: kind, peer: peer, data: data) }
            }
            let me = await node.address(waitMilliseconds: Self.localOnly ? 0 : 4000)
            // Newest first: the people most likely still there.
            ticket.p = Array(([me] + ticket.p.filter { $0 != me }).prefix(4))
            rooms[id] = room
            return .success(["me": node.id, "invite": Self.link(appID: appID, ticket: ticket.encoded()),
                             "maxSize": min(room.maxSize, Self.maxMessage)])
        } catch let error as NetError {
            return .failure(error)
        } catch {
            return .failure(NetError(message: "Couldn't start multiplayer: \(error)"))
        }
    }

    private func deliver(id: Int, kind: String, peer: String, data: Data) {
        guard rooms[id] != nil else { return }
        var payload: [String: Any] = ["id": id, "kind": kind, "peer": peer]
        if kind == "message" {
            guard let text = String(data: data, encoding: .utf8) else { return }
            payload["data"] = text
        }
        emit("room", payload)
    }

    func send(id: Int, text: String, fast: Bool) async -> Result<Void, NetError> {
        guard let room = rooms[id] else { return .failure(NetError(message: "Not in that room")) }
        let data = Data(text.utf8)
        guard data.count <= Self.maxMessage else {
            return .failure(NetError(message: "A room message is up to \(Self.maxMessage) bytes of JSON; this one is \(data.count). Send less at once, or split it."))
        }
        do {
            try await room.broadcast(data, fast: fast)
            return .success(())
        } catch {
            return .failure(NetError(message: "Couldn't send: \(error)"))
        }
    }

    func leave(id: Int) {
        rooms.removeValue(forKey: id)?.leave()
    }

    func close() {
        for (_, room) in rooms { room.leave() }
        rooms = [:]
        if let node {
            self.node = nil
            Task { try? await node.value.shutdown() }
        }
    }

    static func randomSecret() -> String {
        (0..<16).map { _ in String(format: "%02x", UInt8.random(in: 0...255)) }.joined()
    }
}

public enum MultiplayerSupport {
    /// Set by `SwiftJSXMultiplayer.install()`: makes the peer-to-peer node
    /// from a saved secret (empty: new), and whether to stay on this machine.
    /// Its own product, so widget and share extensions don't carry iroh.
    nonisolated(unsafe) public static var makeTransport: (@Sendable (_ secret: Data, _ localOnly: Bool) async throws -> any MultiplayerTransport)?
}

/// The peer-to-peer node under rooms (iroh, from SwiftJSXMultiplayer).
public protocol MultiplayerTransport: Sendable {
    /// This node's id in rooms.
    var id: String { get }
    /// Its secret key, kept so the gadget has the same id next launch.
    var secret: Data { get }
    /// Its address (JSON) for invites, after waiting a little for a relay.
    func address(waitMilliseconds: UInt64) async -> String
    /// Joins a 32-byte topic via `peers` (addresses). Events: "joined",
    /// "peerUp", "peerDown", "message" (with data), "lagged", "closed".
    func join(topic: Data, peers: [String], events: @escaping @Sendable (_ kind: String, _ peer: String, _ data: Data) -> Void) async throws -> any MultiplayerRoom
    func shutdown() async
}

public protocol MultiplayerRoom: Sendable {
    var maxSize: Int { get }
    /// To everyone (`fast`: direct neighbors only).
    func broadcast(_ data: Data, fast: Bool) async throws
    func leave()
}

extension JSXRuntime {
    static let multiplayerCommands: Set<String> = ["roomJoin", "roomSend", "roomLeave", "roomInvite"]

    func handleMultiplayerCommand(_ name: String, _ args: [String: Any], done: @escaping (Any) -> Void) {
        let driver = multiplayerDriver
        let id = (args["id"] as? NSNumber)?.intValue ?? 0
        let denied = { (message: String) in done(["__swiftjsxDenied": message]) }
        switch name {
        case "roomJoin":
            Task {
                switch await driver.join(id: id, invite: args["invite"] as? String) {
                case .success(let info): done(info)
                case .failure(let error): denied(error.message)
                }
            }
        case "roomSend":
            Task {
                switch await driver.send(id: id, text: args["data"] as? String ?? "null", fast: args["fast"] as? Bool ?? false) {
                case .success: done(NSNull())
                case .failure(let error): denied(error.message)
                }
            }
        case "roomLeave":
            driver.leave(id: id)
            done(NSNull())
        default: // roomInvite: the invite this gadget was opened with, once.
            let invite = pendingInvite
            pendingInvite = nil
            done(invite ?? NSNull())
        }
    }

    /// The host opened this gadget from a room invite link: `useRoom()` joins it.
    public func deliverInvite(_ link: String) {
        pendingInvite = link
        emit("roomInvite", link)
    }
}
