import Foundation
import SwiftJSX
#if canImport(GadgetNet)
import GadgetNet
#endif

/// Multiplayer rooms over iroh (Native/gadgetnet). Only the app links this,
/// not its widget and share extensions, so they don't carry iroh.
public enum SwiftJSXMultiplayer {
    /// Call once at launch. A no-op (rooms report that multiplayer isn't
    /// built in) until scripts/build-gadgetnet.sh has built the xcframework.
    public static func install() {
        #if canImport(GadgetNet)
        MultiplayerSupport.makeTransport = { secret, localOnly in
            let node = try await NetNode(options: NodeOptions(
                secret: secret, relay: localOnly ? "disabled" : "default", localOnly: localOnly))
            return IrohTransport(node: node)
        }
        #endif
    }
}

#if canImport(GadgetNet)
struct IrohTransport: MultiplayerTransport {
    let node: NetNode

    var id: String { node.id() }
    var secret: Data { node.secret() }

    func address(waitMilliseconds: UInt64) async -> String {
        await node.addr(waitMs: waitMilliseconds)
    }

    func join(topic: Data, peers: [String], events: @escaping @Sendable (String, String, Data) -> Void) async throws -> any MultiplayerRoom {
        IrohRoom(room: try await node.join(topic: topic, peers: peers, listener: Listener(events)))
    }

    func shutdown() async {
        await node.shutdown()
    }

    private final class Listener: RoomListener, @unchecked Sendable {
        let handle: @Sendable (String, String, Data) -> Void
        init(_ handle: @escaping @Sendable (String, String, Data) -> Void) { self.handle = handle }
        func onEvent(kind: String, peer: String, data: Data) { handle(kind, peer, data) }
    }
}

struct IrohRoom: MultiplayerRoom {
    let room: Room

    var maxSize: Int { Int(room.maxSize()) }

    func broadcast(_ data: Data, fast: Bool) async throws {
        if fast { try await room.broadcastNeighbors(data: data) } else { try await room.broadcast(data: data) }
    }

    func leave() {
        room.leave()
    }
}
#endif
