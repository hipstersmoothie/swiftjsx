import AVFoundation
import CoreLocation
import Foundation
import UserNotifications
#if canImport(UIKit)
import UIKit
#endif

// First-party platform services for JS, like `haptic()`: local notifications,
// the app badge, text-to-speech and keeping the screen awake. No native
// backend needed. Results come back through command callbacks; ongoing
// events (a notification tapped, a word spoken) through `__swiftjsx_emit`.

/// Owns UNUserNotificationCenter's delegate (process-wide): notifications
/// show as banners while the app is open, and taps reach JS, including the
/// tap that launched the app (held until a runtime that wants it has loaded).
///
/// Guests' notifications are namespaced: their identifiers and categories
/// are prefixed with `<appID>/` and tagged in `userInfo`, so each runtime
/// sees, lists and cancels only its own, and events go only to runtimes of
/// the app that scheduled them. The host's own app sees only untagged ones.
final class NotificationHub: NSObject, UNUserNotificationCenterDelegate, @unchecked Sendable {
    @MainActor static let shared = NotificationHub()

    /// UNUserNotificationCenter needs an app bundle (it raises in `swift test`).
    static var isAvailable: Bool { Bundle.main.bundleURL.pathExtension == "app" }

    /// `userInfo` key naming the guest app that scheduled a notification.
    static let appKey = "swiftjsx.app"

    @MainActor private var runtimes: [Weak] = []
    /// Events for apps with no live runtime yet, by namespace ("" is the host's).
    @MainActor private var pending: [String: [(String, [String: Any])]] = [:]
    /// Notification categories by namespace; the system gets their union.
    @MainActor private var categories: [String: [UNNotificationCategory]] = [:]
    private struct Weak { weak var runtime: JSXRuntime? }

    /// Become the delegate. Call as early as possible (before launch ends) so
    /// a tap that launched the app isn't missed.
    @MainActor func install() {
        guard Self.isAvailable, UNUserNotificationCenter.current().delegate !== self else { return }
        UNUserNotificationCenter.current().delegate = self
    }

    /// A runtime has loaded: send it its events from now on, and any held ones.
    @MainActor func attach(_ runtime: JSXRuntime) {
        install()
        runtimes.removeAll { $0.runtime == nil || $0.runtime === runtime }
        runtimes.append(Weak(runtime: runtime))
        let key = runtime.guest?.appID ?? ""
        let held = pending.removeValue(forKey: key) ?? []
        for (name, payload) in held { runtime.emit(name, payload) }
    }

    /// The runtime is closing: no more events for it.
    @MainActor func detach(_ runtime: JSXRuntime) {
        runtimes.removeAll { $0.runtime == nil || $0.runtime === runtime }
    }

    @MainActor func setCategories(_ list: [UNNotificationCategory], namespace: String?) {
        categories[namespace ?? ""] = list
        guard Self.isAvailable else { return }
        UNUserNotificationCenter.current().setNotificationCategories(Set(categories.values.joined()))
    }

    @MainActor private func emit(_ name: String, _ payload: [String: Any], namespace: String?) {
        let key = namespace ?? ""
        let live = runtimes.compactMap(\.runtime).filter { ($0.guest?.appID ?? "") == key }
        if live.isEmpty {
            pending[key, default: []].append((name, payload))
            if pending[key]!.count > 20 { pending[key]!.removeFirst() }
            if let namespace, name == "notificationResponse" { GuestNotifications.onResponse?(namespace) }
        }
        for runtime in live { runtime.emit(name, payload) }
    }

    /// The guest app a notification belongs to (nil: the host's own).
    static func namespace(of content: UNNotificationContent) -> String? {
        content.userInfo[appKey] as? String
    }

    /// An identifier as its app knows it (without the guest prefix).
    static func localID(_ identifier: String, namespace: String?) -> String {
        guard let namespace, identifier.hasPrefix(namespace + "/") else { return identifier }
        return String(identifier.dropFirst(namespace.count + 1))
    }

    static func describe(_ notification: UNNotification) -> [String: Any] {
        let content = notification.request.content
        return [
            "id": localID(notification.request.identifier, namespace: namespace(of: content)),
            "title": content.title,
            "subtitle": content.subtitle,
            "body": content.body,
            "data": content.userInfo["data"] ?? NSNull(),
        ]
    }

    func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification,
                                withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void) {
        completionHandler([.banner, .list, .sound])
        let payload = UncheckedSendable(Self.describe(notification))
        let namespace = Self.namespace(of: notification.request.content)
        DispatchQueue.main.async { MainActor.assumeIsolated { self.emit("notification", payload.value, namespace: namespace) } }
    }

    func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse,
                                withCompletionHandler completionHandler: @escaping () -> Void) {
        var payload = Self.describe(response.notification)
        payload["action"] = response.actionIdentifier == UNNotificationDefaultActionIdentifier ? "open"
            : response.actionIdentifier == UNNotificationDismissActionIdentifier ? "dismiss" : response.actionIdentifier
        if let text = (response as? UNTextInputNotificationResponse)?.userText { payload["text"] = text }
        let sendable = UncheckedSendable(payload)
        let namespace = Self.namespace(of: response.notification.request.content)
        DispatchQueue.main.async { MainActor.assumeIsolated { self.emit("notificationResponse", sendable.value, namespace: namespace) } }
        completionHandler()
    }
}

/// Hooks for hosts running guest apps.
public enum GuestNotifications {
    /// Called when the user taps a guest app's notification and that app
    /// isn't running: open it (`JSXRuntime(guest:)` with this app id), and
    /// the tap is delivered to it once it loads.
    @MainActor public static var onResponse: ((_ appID: String) -> Void)?
}

/// Notification commands from JS. `done` gets the result (on main).
/// `namespace`: the guest app's id (its notifications are kept apart from
/// everyone else's); `network`: where a guest's attachments may come from.
@MainActor
func handleNotificationCommand(_ name: String, _ args: [String: Any], namespace: String? = nil, network: GuestNetworkPolicy? = nil,
                               done: @escaping @MainActor (Any) -> Void) {
    if name == "notificationsCategories" {
        let categories = (args["categories"] as? [[String: Any]] ?? []).map { notificationCategory($0, namespace: namespace) }
        NotificationHub.shared.setCategories(categories, namespace: namespace)
        return done(NSNull())
    }
    guard NotificationHub.isAvailable else { return done(name == "notificationsStatus" ? "unavailable" : NSNull()) }
    let center = UNUserNotificationCenter.current()
    let prefix = namespace.map { $0 + "/" } ?? ""
    /// Whether a request or delivered notification is this app's.
    let mine: @Sendable (UNNotificationContent) -> Bool = { NotificationHub.namespace(of: $0) == namespace }
    switch name {
    case "notificationsRequest":
        var options: UNAuthorizationOptions = [.alert, .sound, .badge]
        if args["provisional"] as? Bool == true { options.insert(.provisional) }
        center.requestAuthorization(options: options) { granted, _ in
            DispatchQueue.main.async { MainActor.assumeIsolated { done(granted) } }
        }
    case "notificationsStatus":
        center.getNotificationSettings { settings in
            let status: String = switch settings.authorizationStatus {
            case .authorized, .ephemeral: "granted"
            case .provisional: "provisional"
            case .denied: "denied"
            default: "notDetermined"
            }
            DispatchQueue.main.async { MainActor.assumeIsolated { done(status) } }
        }
    case "notificationsSchedule":
        let content = UNMutableNotificationContent()
        content.title = args["title"] as? String ?? ""
        content.subtitle = args["subtitle"] as? String ?? ""
        content.body = args["body"] as? String ?? ""
        if args["sound"] as? Bool != false { content.sound = .default }
        if let badge = args["badge"] as? NSNumber { content.badge = badge }
        var userInfo: [String: Any] = [:]
        if let data = args["data"], !(data is NSNull) { userInfo["data"] = data }
        if let namespace { userInfo[NotificationHub.appKey] = namespace }
        content.userInfo = userInfo
        if let thread = args["group"] as? String { content.threadIdentifier = prefix + thread }
        if let category = args["category"] as? String { content.categoryIdentifier = prefix + category }
        if let score = (args["relevance"] as? NSNumber)?.doubleValue { content.relevanceScore = score }
        #if os(iOS)
        switch args["interruptionLevel"] as? String {
        case "passive": content.interruptionLevel = .passive
        case "timeSensitive": content.interruptionLevel = .timeSensitive
        case "critical": content.interruptionLevel = .critical
        default: break
        }
        #endif
        let repeats = args["repeats"] as? Bool ?? false
        var trigger: UNNotificationTrigger?
        if let seconds = (args["seconds"] as? NSNumber)?.doubleValue {
            trigger = UNTimeIntervalNotificationTrigger(timeInterval: max(seconds, repeats ? 60 : 1), repeats: repeats)
        } else if let ms = (args["at"] as? NSNumber)?.doubleValue {
            let date = Date(timeIntervalSince1970: ms / 1000)
            let parts: Set<Calendar.Component> = repeats ? [.hour, .minute] : [.year, .month, .day, .hour, .minute, .second]
            trigger = UNCalendarNotificationTrigger(dateMatching: Calendar.current.dateComponents(parts, from: date), repeats: repeats)
        }
        let id = args["id"] as? String ?? UUID().uuidString
        let attachments = (args["attachments"] as? [Any] ?? []).compactMap { item -> (String, URL)? in
            let dict = item as? [String: Any]
            guard let url = ((item as? String) ?? (dict?["url"] as? String)).flatMap(URL.init(string:)) else { return nil }
            // A guest's attachments: only from hosts it may reach (no file: URLs).
            if let network, !network.allows(url) || url.scheme == "data" { return nil }
            return (dict?["id"] as? String ?? UUID().uuidString, url)
        }
        let request = UncheckedSendable((content, trigger))
        Task {
            // The system takes local files only: download others first.
            request.value.0.attachments = await notificationAttachments(attachments)
            let scheduled = UNNotificationRequest(identifier: prefix + id, content: request.value.0, trigger: request.value.1)
            let added = (try? await center.add(scheduled)) != nil
            done(added ? id : NSNull())
        }
    case "notificationsCancel":
        if let ids = args["ids"] as? [String] {
            center.removePendingNotificationRequests(withIdentifiers: ids.map { prefix + $0 })
            center.removeDeliveredNotifications(withIdentifiers: ids.map { prefix + $0 })
            done(NSNull())
        } else {
            // Everything of this app's (not other apps' in the same host).
            Task {
                let pending = await center.pendingNotificationRequests().filter { mine($0.content) }.map(\.identifier)
                let delivered = await center.deliveredNotifications().filter { mine($0.request.content) }.map(\.request.identifier)
                center.removePendingNotificationRequests(withIdentifiers: pending)
                center.removeDeliveredNotifications(withIdentifiers: delivered)
                done(NSNull())
            }
        }
    case "notificationsPending":
        center.getPendingNotificationRequests { requests in
            let list: [[String: Any]] = requests.filter { mine($0.content) }.map { request in
                var item: [String: Any] = ["id": NotificationHub.localID(request.identifier, namespace: namespace),
                                           "title": request.content.title, "body": request.content.body]
                let next = (request.trigger as? UNCalendarNotificationTrigger)?.nextTriggerDate()
                    ?? (request.trigger as? UNTimeIntervalNotificationTrigger)?.nextTriggerDate()
                if let next { item["at"] = next.timeIntervalSince1970 * 1000 }
                return item
            }
            let sendable = UncheckedSendable(list)
            DispatchQueue.main.async { MainActor.assumeIsolated { done(sendable.value) } }
        }
    case "badge":
        center.setBadgeCount((args["count"] as? NSNumber)?.intValue ?? 0) { _ in
            DispatchQueue.main.async { MainActor.assumeIsolated { done(NSNull()) } }
        }
    default:
        done(NSNull())
    }
}

/// `{ id, actions: [{ id, title, destructive, foreground, authenticate,
/// systemImage, textInput: { button, placeholder } }], dismissAction }`.
/// A guest's category ids are prefixed with its namespace.
private func notificationCategory(_ dict: [String: Any], namespace: String?) -> UNNotificationCategory {
    let actions = (dict["actions"] as? [[String: Any]] ?? []).map { action -> UNNotificationAction in
        var options: UNNotificationActionOptions = []
        if action["destructive"] as? Bool == true { options.insert(.destructive) }
        if action["foreground"] as? Bool == true { options.insert(.foreground) }
        if action["authenticate"] as? Bool == true { options.insert(.authenticationRequired) }
        let id = action["id"] as? String ?? ""
        let title = action["title"] as? String ?? id
        let icon = (action["systemImage"] as? String).map { UNNotificationActionIcon(systemImageName: $0) }
        if let input = action["textInput"] as? [String: Any] {
            return UNTextInputNotificationAction(identifier: id, title: title, options: options, icon: icon,
                                                 textInputButtonTitle: input["button"] as? String ?? "Send",
                                                 textInputPlaceholder: input["placeholder"] as? String ?? "")
        }
        return UNNotificationAction(identifier: id, title: title, options: options, icon: icon)
    }
    // Without customDismissAction, swiping one away sends no "dismiss" response.
    let options: UNNotificationCategoryOptions = dict["dismissAction"] as? Bool == true ? [.customDismissAction] : []
    let prefix = namespace.map { $0 + "/" } ?? ""
    return UNNotificationCategory(identifier: prefix + (dict["id"] as? String ?? ""), actions: actions, intentIdentifiers: [], options: options)
}

/// Images, audio or video shown with a notification. Remote URLs are
/// downloaded (the system wants files, and moves them into its own store).
private func notificationAttachments(_ items: [(String, URL)]) async -> [UNNotificationAttachment] {
    var attachments: [UNNotificationAttachment] = []
    for (id, url) in items {
        var file = url
        if !url.isFileURL {
            guard let (temporary, _) = try? await URLSession.shared.download(from: url) else { continue }
            let name = url.lastPathComponent.isEmpty ? "attachment" : url.lastPathComponent
            file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + "-" + name)
            guard (try? FileManager.default.moveItem(at: temporary, to: file)) != nil else { continue }
        }
        if let attachment = try? UNNotificationAttachment(identifier: id, url: file) { attachments.append(attachment) }
    }
    return attachments
}

/// `setKeepAwake(on)`: no auto-lock while any runtime wants it on (cooking
/// steps, a timer). A runtime that closes lets go of its hold.
@MainActor
enum KeepAwake {
    private static var holders = Set<ObjectIdentifier>()

    static func set(_ runtime: JSXRuntime, _ on: Bool) {
        if on { holders.insert(ObjectIdentifier(runtime)) } else { holders.remove(ObjectIdentifier(runtime)) }
        apply()
    }

    static func release(_ runtime: JSXRuntime) {
        guard holders.remove(ObjectIdentifier(runtime)) != nil else { return }
        apply()
    }

    static var isOn: Bool { !holders.isEmpty }

    private static func apply() {
        #if canImport(UIKit)
        UIApplication.shared.isIdleTimerDisabled = !holders.isEmpty
        #endif
    }
}

/// Text-to-speech for one runtime: `speech.speak(text, options)` resolves
/// with "finished" or "cancelled"; words being spoken are emitted as
/// "speechWord" `{ id, start, length }` (UTF-16 offsets, like JS strings).
final class Speaker: NSObject, AVSpeechSynthesizerDelegate, @unchecked Sendable {
    private let synthesizer = AVSpeechSynthesizer()
    /// Utterance → (JS utterance id, command callback).
    @MainActor private var utterances: [ObjectIdentifier: (id: Int, callback: Int)] = [:]
    @MainActor private weak var runtime: JSXRuntime?

    @MainActor init(runtime: JSXRuntime) {
        self.runtime = runtime
        super.init()
        synthesizer.delegate = self
    }

    @MainActor func speak(_ args: [String: Any], callback: Int) {
        let utterance = AVSpeechUtterance(string: args["text"] as? String ?? "")
        if let rate = (args["rate"] as? NSNumber)?.floatValue {
            // 0…1 like the web's 0.1…10 squeezed: 0.5 is the default speed.
            utterance.rate = AVSpeechUtteranceMinimumSpeechRate + (AVSpeechUtteranceMaximumSpeechRate - AVSpeechUtteranceMinimumSpeechRate) * min(max(rate, 0), 1)
        }
        if let pitch = (args["pitch"] as? NSNumber)?.floatValue { utterance.pitchMultiplier = min(max(pitch, 0.5), 2) }
        if let volume = (args["volume"] as? NSNumber)?.floatValue { utterance.volume = volume }
        if let voice = args["voice"] as? String {
            utterance.voice = AVSpeechSynthesisVoice(identifier: voice) ?? AVSpeechSynthesisVoice(language: voice)
        } else if let language = args["language"] as? String {
            utterance.voice = AVSpeechSynthesisVoice(language: language)
        }
        utterances[ObjectIdentifier(utterance)] = ((args["id"] as? NSNumber)?.intValue ?? 0, callback)
        #if os(iOS)
        // Duck other audio (music keeps playing, quieter) while speaking.
        try? AVAudioSession.sharedInstance().setCategory(.playback, mode: .spokenAudio, options: [.duckOthers])
        try? AVAudioSession.sharedInstance().setActive(true)
        #endif
        synthesizer.speak(utterance)
    }

    /// The runtime is closing: stop talking.
    @MainActor func close() {
        utterances = [:]
        synthesizer.stopSpeaking(at: .immediate)
        synthesizer.delegate = nil
    }

    @MainActor func control(_ name: String) {
        switch name {
        case "speechStop": synthesizer.stopSpeaking(at: .immediate)
        case "speechPause": synthesizer.pauseSpeaking(at: .word)
        default: synthesizer.continueSpeaking()
        }
    }

    static func voices() -> [[String: Any]] {
        AVSpeechSynthesisVoice.speechVoices().map {
            ["id": $0.identifier, "name": $0.name, "language": $0.language, "quality": $0.quality == .premium ? "premium" : $0.quality == .enhanced ? "enhanced" : "default"]
        }
    }

    private func finish(_ utterance: AVSpeechUtterance, _ result: String) {
        let key = ObjectIdentifier(utterance)
        DispatchQueue.main.async {
            MainActor.assumeIsolated {
                guard let entry = self.utterances.removeValue(forKey: key) else { return }
                self.runtime?.resolveCommand(entry.callback, result)
                #if os(iOS)
                if self.utterances.isEmpty {
                    try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
                }
                #endif
            }
        }
    }

    func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didFinish utterance: AVSpeechUtterance) { finish(utterance, "finished") }
    func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didCancel utterance: AVSpeechUtterance) { finish(utterance, "cancelled") }

    func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, willSpeakRangeOfSpeechString range: NSRange, utterance: AVSpeechUtterance) {
        let key = ObjectIdentifier(utterance)
        DispatchQueue.main.async {
            MainActor.assumeIsolated {
                guard let entry = self.utterances[key] else { return }
                self.runtime?.emit("speechWord", ["id": entry.id, "start": range.location, "length": range.length])
            }
        }
    }
}

/// `navigator.geolocation` for one runtime: one-shot positions resolve their
/// command callback; watched positions are emitted as "location" events
/// (errors as "locationError"). Asks for when-in-use permission when needed.
final class Locator: NSObject, CLLocationManagerDelegate, @unchecked Sendable {
    private let manager = CLLocationManager()
    @MainActor private var waiting: [Int] = []
    @MainActor private var watchers: Set<Int> = []
    @MainActor private weak var runtime: JSXRuntime?

    @MainActor init(runtime: JSXRuntime) {
        self.runtime = runtime
        super.init()
        manager.delegate = self
    }

    @MainActor func get(_ args: [String: Any], callback: Int) {
        apply(args)
        let maximumAge = (args["maximumAge"] as? NSNumber)?.doubleValue ?? 0
        if let last = manager.location, -last.timestamp.timeIntervalSinceNow * 1000 <= maximumAge {
            return resolve(callback, Self.position(last))
        }
        waiting.append(callback)
        start()
    }

    @MainActor func watch(_ args: [String: Any]) {
        apply(args)
        if let id = (args["id"] as? NSNumber)?.intValue { watchers.insert(id) }
        start()
    }

    /// The runtime is closing: no more updates.
    @MainActor func close() {
        waiting = []
        watchers = []
        manager.stopUpdatingLocation()
        manager.delegate = nil
    }

    @MainActor func clear(_ args: [String: Any]) {
        if let id = (args["id"] as? NSNumber)?.intValue { watchers.remove(id) }
        if watchers.isEmpty { manager.stopUpdatingLocation() }
    }

    @MainActor private func apply(_ args: [String: Any]) {
        if args["enableHighAccuracy"] as? Bool == true { manager.desiredAccuracy = kCLLocationAccuracyBest }
    }

    /// Starts once permitted (asking first if nobody has).
    @MainActor private func start() {
        switch manager.authorizationStatus {
        case .notDetermined:
            if Bundle.main.object(forInfoDictionaryKey: "NSLocationWhenInUseUsageDescription") == nil {
                fail(1, "Location needs NSLocationWhenInUseUsageDescription in the app's Info.plist")
            } else {
                manager.requestWhenInUseAuthorization()
            }
        case .denied, .restricted:
            fail(1, "User denied Geolocation")
        default:
            if !waiting.isEmpty { manager.requestLocation() }
            if !watchers.isEmpty { manager.startUpdatingLocation() }
        }
    }

    @MainActor private func resolve(_ callback: Int, _ value: Any) {
        runtime?.resolveCommand(callback, value)
    }

    @MainActor private func fail(_ code: Int, _ message: String) {
        let error: [String: Any] = ["error": ["code": code, "message": message]]
        for callback in waiting { resolve(callback, error) }
        waiting = []
        if !watchers.isEmpty { runtime?.emit("locationError", ["code": code, "message": message]) }
    }

    static func position(_ location: CLLocation) -> [String: Any] {
        func valid(_ value: Double, _ ok: Bool) -> Any { ok ? value : NSNull() }
        return [
            "coords": [
                "latitude": location.coordinate.latitude,
                "longitude": location.coordinate.longitude,
                "accuracy": location.horizontalAccuracy,
                "altitude": valid(location.altitude, location.verticalAccuracy >= 0),
                "altitudeAccuracy": valid(location.verticalAccuracy, location.verticalAccuracy >= 0),
                "heading": valid(location.course, location.course >= 0),
                "speed": valid(location.speed, location.speed >= 0),
            ],
            "timestamp": location.timestamp.timeIntervalSince1970 * 1000,
        ]
    }

    func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        DispatchQueue.main.async { MainActor.assumeIsolated {
            guard self.manager.authorizationStatus != .notDetermined, !self.waiting.isEmpty || !self.watchers.isEmpty else { return }
            self.start()
        } }
    }

    func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        guard let last = locations.last else { return }
        let position = UncheckedSendable(Self.position(last))
        DispatchQueue.main.async { MainActor.assumeIsolated {
            for callback in self.waiting { self.resolve(callback, position.value) }
            self.waiting = []
            if !self.watchers.isEmpty { self.runtime?.emit("location", position.value) }
        } }
    }

    func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {
        // kCLErrorLocationUnknown is transient: updates keep coming.
        if (error as? CLError)?.code == .locationUnknown {
            DispatchQueue.main.async { MainActor.assumeIsolated {
                if !self.waiting.isEmpty { self.fail(2, "Position unavailable") }
            } }
            return
        }
        let denied = (error as? CLError)?.code == .denied
        DispatchQueue.main.async { MainActor.assumeIsolated {
            self.fail(denied ? 1 : 2, denied ? "User denied Geolocation" : "Position unavailable")
        } }
    }
}
