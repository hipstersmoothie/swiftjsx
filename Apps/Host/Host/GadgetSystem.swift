import ActivityKit
import Foundation
import SwiftJSX
import SwiftJSXCompiler
import SwiftJSXHost

/// The OS surfaces gadgets reach through the host (`GadgetDataStore.system`):
/// Live Activities here. Calls come from any gadget runtime (the open one,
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
        default:
            throw Failure("\(name) needs a callback")
        }
    }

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
