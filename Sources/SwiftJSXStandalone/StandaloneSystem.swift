#if os(iOS)
import ActivityKit
import CoreSpotlight
import SwiftJSX
import SwiftJSXCompiler
import SwiftJSXHost
import SwiftJSXStandaloneWidgets

/// Live Activities and Spotlight for the one gadget (gadg.at's own is `GadgetSystem`, for
/// every gadget in its library).
final class StandaloneSystem: GadgetSystemService, @unchecked Sendable {
    static let shared = StandaloneSystem()

    private struct Failure: Error, CustomStringConvertible {
        let description: String
        init(_ description: String) { self.description = description }
    }

    private let lock = NSLock()
    /// The item opened from Spotlight, until the gadget asks (`useOpenedItem`).
    private var openedItem: String?

    func call(appID: String, name: String, args: [String: Any]) throws -> Any {
        switch name {
        case "activity.list":
            return Activity<StandaloneActivityAttributes>.activities
                .filter { $0.activityState == .active }
                .map { activity -> [String: Any] in
                    let props = (try? JSONSerialization.jsonObject(with: Data(activity.content.state.props.utf8))) ?? [String: Any]()
                    return ["id": activity.id, "activity": activity.attributes.activity, "props": props]
                }
        case "spotlight.set":
            guard let items = args["items"] as? [[String: Any]] else {
                throw Failure("setSearchableItems takes a list of { id, title, subtitle?, keywords? }")
            }
            try index(items)
            return NSNull()
        case "spotlight.opened":
            return lock.withLock { defer { openedItem = nil }; return openedItem } ?? NSNull()
        default:
            throw Failure("\(name) needs a callback")
        }
    }

    // MARK: Spotlight

    private func index(_ items: [[String: Any]]) throws {
        guard items.count <= 500 else { throw Failure("setSearchableItems: at most 500 items (got \(items.count))") }
        let searchable = try items.map { item -> CSSearchableItem in
            guard let id = item["id"] as? String, !id.isEmpty, id.count <= 200, let title = item["title"] as? String, !title.isEmpty else {
                throw Failure("setSearchableItems: every item needs an id (a string, up to 200 characters) and a title")
            }
            let attributes = CSSearchableItemAttributeSet(contentType: .text)
            attributes.title = title
            attributes.displayName = title
            attributes.contentDescription = item["subtitle"] as? String
            attributes.keywords = (item["keywords"] as? [Any])?.compactMap { $0 as? String }
            return CSSearchableItem(uniqueIdentifier: id, domainIdentifier: "items", attributeSet: attributes)
        }
        let box = Unchecked(searchable)
        Task.detached {
            let index = CSSearchableIndex.default()
            try? await index.deleteSearchableItems(withDomainIdentifiers: ["items"])
            if !box.value.isEmpty { try? await index.indexSearchableItems(box.value) }
        }
    }

    /// An item was opened from Spotlight: the gadget gets it now, or when it asks.
    @MainActor
    func opened(_ item: String, in gadget: StandaloneGadget) {
        if gadget.running != nil, let app = gadget.app {
            GadgetDataStore.at(gadget.storage.dataDirectory(for: app)).broadcast("spotlightOpen", ["id": item])
        } else {
            lock.withLock { openedItem = item }
        }
    }

    // MARK: Live Activities

    private struct Unchecked<Value>: @unchecked Sendable {
        let value: Value
        init(_ value: Value) { self.value = value }
    }

    func callAsync(appID: String, name: String, args: [String: Any]) async throws -> Any {
        let activity = args["activity"] as? String ?? "", id = args["id"] as? String ?? ""
        let props = args["props"].flatMap { $0 is NSNull ? nil : $0 }.map(Self.json)
        switch name {
        case "activity.start":
            guard ActivityAuthorizationInfo().areActivitiesEnabled else {
                throw Failure("Live Activities are turned off for this app in Settings")
            }
            let state = try await render(activity, props ?? "{}")
            return try await start(activity, state)
        case "activity.update", "activity.end":
            guard let running = Self.activity(id) else { throw Failure("no Live Activity \(id) (it may have ended)") }
            let kind = running.attributes.activity
            var content: ActivityContent<StandaloneActivityAttributes.ContentState>?
            if let props { content = ActivityContent(state: try await render(kind, props), staleDate: nil) }
            if name == "activity.end" {
                await Self.activity(id)?.end(content, dismissalPolicy: args["dismiss"] as? String == "now" ? .immediate : .default)
            } else {
                guard let content else { throw Failure("updateLiveActivity needs props") }
                await Self.activity(id)?.update(content)
            }
            return NSNull()
        default:
            throw Failure("unknown host call \(name)")
        }
    }

    private static func activity(_ id: String) -> Activity<StandaloneActivityAttributes>? {
        Activity<StandaloneActivityAttributes>.activities.first { $0.id == id }
    }

    @MainActor
    private func start(_ activity: String, _ state: StandaloneActivityAttributes.ContentState) throws -> String {
        let manifest = StandaloneGadget.shared.app?.manifest
        let attributes = StandaloneActivityAttributes(activity: activity, name: manifest?.name ?? "", symbol: manifest?.icon.symbol ?? "app")
        return try Activity.request(attributes: attributes, content: .init(state: state, staleDate: nil), pushType: nil).id
    }

    @MainActor
    private func render(_ activity: String, _ props: String) async throws -> StandaloneActivityAttributes.ContentState {
        let gadget = StandaloneGadget.shared
        guard let app = gadget.app else { throw Failure(gadget.failure ?? "The app didn't load.") }
        let compiler = GuestCompiler(mode: .production, cacheDirectory: gadget.storage.buildCache)
        defer { compiler.close() }
        let content = try await LiveActivityRenderer.render(app, activity: activity, propsJSON: props, compiler: compiler, storage: gadget.storage)
        return .init(packed: try content.packed(), props: props)
    }

    private static func json(_ value: Any) -> String {
        guard JSONSerialization.isValidJSONObject(value), let data = try? JSONSerialization.data(withJSONObject: value) else { return "{}" }
        return String(decoding: data, as: UTF8.self)
    }
}
#endif
