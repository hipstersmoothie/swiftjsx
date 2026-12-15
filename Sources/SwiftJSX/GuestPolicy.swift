import Foundation

/// What a guest app (a mini-app the host runs on someone's behalf) may do.
/// Hand it to `JSXRuntime(guest:)`. The Swift side enforces it: JS gets a
/// rejected promise or an error event that says what was refused and why.
///
/// Guests never get the `native` backend, and each one's storage
/// (localStorage, AsyncStorage) lives under its own `storageDirectory`.
public struct GuestPolicy: Sendable, Hashable {
    /// Stable id of the app (`manifest.json`'s `id`): namespaces its
    /// notifications. Letters, digits, `.`, `-` and `_`.
    public var appID: String
    /// The app's own folder: `localStorage.json` and `AsyncStorage/` go here.
    public var storageDirectory: URL
    /// Permissions the user granted beyond the free ones (haptics, speech,
    /// share sheet, clipboard writes, keeping the screen awake).
    public var capabilities: Set<GuestCapability>
    /// Which hosts `fetch`, `XMLHttpRequest`, `WebSocket`, `<Image src>`,
    /// `loadFont` and notification attachments may reach.
    public var network: GuestNetworkPolicy
    /// Where `openURL` may send the user.
    public var openURL: GuestURLPolicy
    /// A guest whose JS runs longer than this without returning to the event
    /// loop is stopped (an infinite loop). `nil`: never.
    public var hangTimeout: Duration?
    /// Host services beyond the engine's own (a gadget's data store), which the
    /// guest's JS calls synchronously (`__host.call`). nil: none.
    public var bridge: GuestBridgeRef?

    public init(appID: String, storageDirectory: URL, capabilities: Set<GuestCapability> = [],
                network: GuestNetworkPolicy = .hosts([]), openURL: GuestURLPolicy = .web,
                hangTimeout: Duration? = .seconds(10), bridge: (any GuestBridge)? = nil) {
        self.appID = appID
        self.storageDirectory = storageDirectory
        self.capabilities = capabilities
        self.network = network
        self.openURL = openURL
        self.hangTimeout = hangTimeout
        self.bridge = bridge.map(GuestBridgeRef.init)
    }

    /// Whether `appID` can be used as a namespace (and a folder name).
    public static func isValidAppID(_ id: String) -> Bool {
        !id.isEmpty && id.count <= 128 && id != "." && id != ".."
            && id.unicodeScalars.allSatisfy { CharacterSet.alphanumerics.contains($0) && $0.isASCII || "._-".unicodeScalars.contains($0) }
    }
}

/// Services the host gives one guest on top of the engine's: JS calls
/// `__host.call(name, args)` and gets the answer synchronously, on its own JS
/// thread, so implementations must be thread-safe and quick (no network: queue
/// that and answer from what's at hand). Events go back through `connect`.
public protocol GuestBridge: AnyObject, Sendable {
    /// Answers a call from the guest's JS. `args` and the result are JSON values
    /// (dictionaries, arrays, strings, numbers, booleans, NSNull). A thrown
    /// error becomes a JS `Error` with its description.
    func call(_ name: String, _ args: Any) throws -> Any
    /// A runtime of this guest started: `emit(name, payload)` reaches its JS
    /// listeners until the returned object is released (when the runtime stops).
    func connect(_ emit: @escaping @Sendable (String, Any) -> Void) -> AnyObject
}

/// A `GuestBridge` in a `GuestPolicy` (equal when it's the same object).
public final class GuestBridgeRef: Hashable, @unchecked Sendable {
    public let bridge: any GuestBridge
    public init(_ bridge: any GuestBridge) { self.bridge = bridge }
    public static func == (a: GuestBridgeRef, b: GuestBridgeRef) -> Bool { a.bridge === b.bridge }
    public func hash(into hasher: inout Hasher) { hasher.combine(ObjectIdentifier(bridge)) }
}

/// Permissions a guest must be granted. Everything not listed here is either
/// free (haptics, speech, share sheet, clipboard writes, keep awake) or not
/// available to guests at all (the `native` backend, the app icon badge).
public enum GuestCapability: String, Sendable, Hashable, Codable, CaseIterable {
    /// Schedule local notifications and hear about taps on them.
    case notifications
    /// `navigator.geolocation` and the map's user location.
    case location
    /// Read the clipboard (`navigator.clipboard.readText`).
    case clipboard
    /// Take photos with the camera (`takePhoto`, `<CameraView>`).
    case camera
    /// Save to the photo library (`savePhoto`). Picking photos needs nothing.
    case photos
    /// Read the whole address book (`getContacts`). Picking one contact needs nothing.
    case contacts
    /// Read calendar events (`getEvents`). Adding one in the system's sheet needs nothing.
    case calendar
    /// Read and save Health data (steps, workouts, sleep, heart rate; water…).
    case health
    /// The microphone: a live level and pitch, and recording.
    case microphone
    /// Speech recognition (it listens through the microphone too).
    case speech
    /// Rooms with other phones, peer to peer over iroh (`useRoom`). Traffic
    /// may pass through n0's public relays when phones can't connect directly.
    case multiplayer
}

/// Where a guest's network requests may go.
public enum GuestNetworkPolicy: Sendable, Hashable {
    /// Anywhere on http(s) / ws(s).
    case any
    /// Only these hosts (`api.example.com`, or `*.example.com` for it and its
    /// subdomains). Empty: no network at all.
    case hosts([String])

    /// Whether a request to `url` is allowed. `data:` URLs need no network
    /// and are always fine; `file:` and other schemes never are.
    public func allows(_ url: URL) -> Bool {
        let scheme = url.scheme?.lowercased() ?? ""
        if scheme == "data" { return true }
        guard ["http", "https", "ws", "wss"].contains(scheme), let host = url.host()?.lowercased(), !host.isEmpty else { return false }
        switch self {
        case .any:
            return true
        case .hosts(let patterns):
            return patterns.contains { pattern in
                let pattern = pattern.lowercased()
                if pattern.hasPrefix("*.") {
                    let domain = pattern.dropFirst(2)
                    return host == domain || host.hasSuffix("." + domain)
                }
                return host == pattern
            }
        }
    }
}

/// Where `openURL` may go from a guest.
public enum GuestURLPolicy: String, Sendable, Hashable, Codable {
    /// Nowhere.
    case none
    /// Web pages only (http/https), in Safari or the in-app browser. No other
    /// apps' URL schemes (`tel:`, `sms:`, other apps).
    case web
    /// Any URL, other apps included.
    case any

    public func allows(_ url: URL) -> Bool {
        switch self {
        case .none: false
        case .web: ["http", "https"].contains(url.scheme?.lowercased() ?? "")
        case .any: true
        }
    }
}

/// Why a guest's request was refused, as JS sees it (the message is written
/// for whoever has to fix the app, so it says what to change).
enum GuestDenial {
    static func network(_ url: URL, appID: String) -> String {
        if let scheme = url.scheme?.lowercased(), !["http", "https", "ws", "wss", "data"].contains(scheme) {
            return "\(appID) can't load \(scheme): URLs; guest apps can only use http(s) and ws(s)."
        }
        let host = url.host() ?? url.absoluteString
        return "\(appID) isn't allowed to reach \(host). Add \"\(host)\" to \"network\" in manifest.json."
    }

    static func capability(_ capability: GuestCapability, appID: String, feature: String) -> String {
        "\(feature) needs the \"\(capability.rawValue)\" permission, which \(appID) doesn't have. Add it to \"capabilities\" in manifest.json; the user grants it when installing."
    }

    static func unavailable(_ feature: String) -> String {
        "\(feature) isn't available to guest apps."
    }

    static func openURL(_ url: URL, policy: GuestURLPolicy) -> String {
        switch policy {
        case .none: "openURL isn't allowed for this app."
        default: "openURL(\(url.absoluteString)) isn't allowed: guest apps can only open web pages (http/https)."
        }
    }
}

/// Things several runtimes may each ask for by path (two runtimes of one
/// guest, an app and its widget): one live instance per path, so they don't
/// write the same files from two places.
final class SharedByPath<Value: AnyObject>: @unchecked Sendable {
    private let lock = NSLock()
    private var live: [String: WeakBox] = [:]
    private struct WeakBox { weak var value: Value? }

    func get(_ url: URL, make: () -> Value) -> Value {
        lock.withLock {
            let key = url.standardizedFileURL.path
            if let value = live[key]?.value { return value }
            let value = make()
            live = live.filter { $0.value.value != nil }
            live[key] = WeakBox(value: value)
            return value
        }
    }
}

extension GuestPolicy {
    /// Writes the guest's pending `localStorage` changes to disk now (they're
    /// otherwise saved within 200 ms): before a process that ran it in the
    /// background (a widget button) may be suspended.
    public func flushStorage() {
        WebStorage.at(storageDirectory.appendingPathComponent("localStorage.json")).flush()
    }
}
