import ActivityKit
import CoreSpotlight
import Foundation
import SwiftJSX
import SwiftJSXCompiler
import SwiftJSXHost

/// The OS surfaces gadgets reach through the host (`GadgetDataStore.system`):
/// Live Activities and Spotlight items. Calls come from any gadget runtime (the open one,
/// a widget's, a Shortcuts action's) and are checked against its manifest.
final class GadgetSystem: GadgetSystemService, @unchecked Sendable {
    static let shared = GadgetSystem()

    struct Failure: Error, CustomStringConvertible {
        let description: String
        init(_ description: String) { self.description = description }
    }

    func call(appID: String, name: String, args: [String: Any]) throws -> Any {
        switch name {
        case "activity.list":
            return Activity<GadgetActivityAttributes>.activities
                .filter { $0.attributes.appID == appID && $0.activityState == .active }
                .map { activity -> [String: Any] in
                    let props = (try? JSONSerialization.jsonObject(with: Data(activity.content.state.props.utf8))) ?? [String: Any]()
                    return ["id": activity.id, "activity": activity.attributes.activity, "props": props]
                }
        case "spotlight.set":
            let items = try SpotlightItem.parse(args["items"])
            index(items, appID: appID)
            return NSNull()
        case "spotlight.opened":
            return lock.withLock { opened.removeValue(forKey: appID) } ?? NSNull()
        default:
            throw Failure("\(name) needs a callback")
        }
    }

    // MARK: Spotlight

    struct SpotlightItem: Equatable {
        var id: String
        var title: String
        var subtitle: String?
        var keywords: [String]

        static let maxItems = 500

        static func parse(_ value: Any?) throws -> [SpotlightItem] {
            guard let list = value as? [[String: Any]] else { throw Failure("setSearchableItems takes a list of { id, title, subtitle?, keywords? }") }
            guard list.count <= maxItems else { throw Failure("setSearchableItems: at most \(maxItems) items (got \(list.count))") }
            return try list.map { item in
                guard let id = item["id"] as? String, !id.isEmpty, id.count <= 200,
                      let title = item["title"] as? String, !title.isEmpty else {
                    throw Failure("setSearchableItems: every item needs an id (a string, up to 200 characters) and a title")
                }
                return SpotlightItem(id: id, title: String(title.prefix(300)), subtitle: (item["subtitle"] as? String).map { String($0.prefix(300)) },
                                     keywords: ((item["keywords"] as? [Any]) ?? []).compactMap { $0 as? String }.prefix(20).map { String($0.prefix(100)) })
            }
        }
    }

    private let lock = NSLock()
    /// What each gadget last indexed (to skip re-indexing the same list).
    private var indexed: [String: [SpotlightItem]] = [:]
    /// An item opened from Spotlight, per gadget, until the gadget asks (`useOpenedItem`).
    private var opened: [String: String] = [:]

    static let itemPrefix = "gadget-item:"
    private static func domain(_ appID: String) -> String { "gadget-item.\(appID)" }

    private func index(_ items: [SpotlightItem], appID: String) {
        let changed = lock.withLock { () -> Bool in
            guard indexed[appID] != items else { return false }
            indexed[appID] = items
            return true
        }
        guard changed else { return }
        let appName = Task { @MainActor in Library.shared.allApps.first { $0.id == appID }?.manifest.name ?? "gadg.at" }
        Task.detached {
            let name = await appName.value
            let searchable = items.map { item in
                let attributes = CSSearchableItemAttributeSet(contentType: .text)
                attributes.title = item.title
                attributes.displayName = item.title
                attributes.contentDescription = [item.subtitle, name].compactMap { $0 }.joined(separator: " · ")
                attributes.keywords = item.keywords + [name]
                return CSSearchableItem(uniqueIdentifier: "\(Self.itemPrefix)\(appID)/\(item.id)",
                                        domainIdentifier: Self.domain(appID), attributeSet: attributes)
            }
            let index = CSSearchableIndex.default()
            try? await index.deleteSearchableItems(withDomainIdentifiers: [Self.domain(appID)])
            if !searchable.isEmpty { try? await index.indexSearchableItems(searchable) }
            let count = searchable.count
            await MainActor.run { Automation.log("spotlight: \(appID) indexed \(count) items") }
        }
    }

    /// Removes a gadget's items (it was deleted).
    func forgetItems(appID: String) {
        lock.withLock { _ = indexed.removeValue(forKey: appID); _ = opened.removeValue(forKey: appID) }
        CSSearchableIndex.default().deleteSearchableItems(withDomainIdentifiers: [Self.domain(appID)])
    }

    /// A Spotlight result was opened: `identifier` is an item's unique id. Returns
    /// the gadget and item, and holds the item for the gadget until it asks.
    func open(identifier: String) -> (appID: String, item: String)? {
        guard identifier.hasPrefix(Self.itemPrefix) else { return nil }
        let rest = identifier.dropFirst(Self.itemPrefix.count)
        guard let slash = rest.firstIndex(of: "/") else { return nil }
        let appID = String(rest[..<slash]), item = String(rest[rest.index(after: slash)...])
        lock.withLock { opened[appID] = item }
        return (appID, item)
    }

    /// The gadget is open already: hands it the item now (and not again at its next launch).
    func deliverOpened(appID: String, to store: GadgetDataStore) {
        guard let item = lock.withLock({ opened.removeValue(forKey: appID) }) else { return }
        store.broadcast("spotlightOpen", ["id": item])
    }

    // MARK: Async calls

    func callAsync(appID: String, name: String, args: [String: Any]) async throws -> Any {
        let box = UncheckedArgs(args)
        return try await handle(appID: appID, name: name, args: box).value
    }

    private struct UncheckedArgs: @unchecked Sendable {
        let value: [String: Any]
        init(_ value: [String: Any]) { self.value = value }
    }

    private struct UncheckedResult: @unchecked Sendable {
        let value: Any
    }

    @MainActor
    private func handle(appID: String, name: String, args box: UncheckedArgs) async throws -> UncheckedResult {
        let args = box.value
        guard let app = Library.shared.allApps.first(where: { $0.id == appID }) else { throw Failure("no gadget \(appID) in the library") }
        switch name {
        case "activity.start":
            guard ActivityAuthorizationInfo().areActivitiesEnabled else {
                throw Failure("Live Activities are turned off for gadg.at (Settings › gadg.at › Live Activities)")
            }
            let activity = args["activity"] as? String ?? ""
            let props = Self.json(args["props"])
            let state = try await render(app, activity: activity, props: props)
            let attributes = GadgetActivityAttributes(appID: app.id, activity: activity, appName: app.manifest.name,
                                                      symbol: app.manifest.icon.symbol ?? "app", color: app.manifest.icon.color)
            let started = try Activity.request(attributes: attributes, content: .init(state: state, staleDate: nil), pushType: nil)
            Automation.log("live activity: started \(app.id) \(activity) \(started.id) (\(state.packed.count) bytes)")
            return UncheckedResult(value: started.id)
        case "activity.update", "activity.end":
            let id = args["id"] as? String ?? ""
            guard let running = Activity<GadgetActivityAttributes>.activities.first(where: { $0.id == id && $0.attributes.appID == appID }) else {
                throw Failure("no Live Activity \(id) of this gadget (it may have ended)")
            }
            let props = args["props"].flatMap { $0 is NSNull ? nil : $0 }.map { Self.json($0) }
            var state: GadgetActivityAttributes.ContentState?
            if let props { state = try await render(app, activity: running.attributes.activity, props: props) }
            try await Self.change(id: id, update: name == "activity.update", state: state,
                                  dismissNow: args["dismiss"] as? String == "now")
            return UncheckedResult(value: NSNull())
        default:
            throw Failure("unknown host call \(name)")
        }
    }

    /// Updates or ends activity `id` (off the main actor: an `Activity` isn't Sendable).
    private nonisolated static func change(id: String, update: Bool, state: GadgetActivityAttributes.ContentState?,
                                           dismissNow: Bool) async throws {
        guard let running = Activity<GadgetActivityAttributes>.activities.first(where: { $0.id == id }) else { return }
        if update {
            guard let state else { throw Failure("updateLiveActivity needs props") }
            await running.update(ActivityContent(state: state, staleDate: nil))
        } else {
            await running.end(state.map { ActivityContent(state: $0, staleDate: nil) }, dismissalPolicy: dismissNow ? .immediate : .default)
        }
    }

    @MainActor
    private func render(_ app: MiniApp, activity: String, props: String) async throws -> GadgetActivityAttributes.ContentState {
        let storage = Library.shared.storage
        let compiler = GuestCompiler(mode: .production, cacheDirectory: storage.buildCache)
        defer { compiler.close() }
        let start = ContinuousClock.now
        let content = try await LiveActivityRenderer.render(app, activity: activity, propsJSON: props, compiler: compiler, storage: storage)
        lastRender = ContinuousClock.now - start
        lastContent = content
        return .init(packed: try content.packed(), props: props)
    }

    /// The last activity drawn (automation saves a picture of it).
    @MainActor private(set) var lastContent: LiveActivityContent?
    /// How long the last activity took to draw (build from cache plus headless render).
    @MainActor private(set) var lastRender: Duration?

    private static func json(_ value: Any?) -> String {
        guard let value, JSONSerialization.isValidJSONObject(value),
              let data = try? JSONSerialization.data(withJSONObject: value) else { return "{}" }
        return String(decoding: data, as: UTF8.self)
    }
}
