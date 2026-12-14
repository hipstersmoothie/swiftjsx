import Foundation
import SwiftJSXHost

/// Where the host keeps each app's conversation with the agent.
///
/// - `chats/<app id>.json`: the conversation behind the saved app.
/// - `drafts/<app id>.json`: unsaved work (the app and the conversation),
///   written after every request so a killed host loses nothing. Saving or
///   closing the editor removes it.
public extension HostStorage {
    struct Draft: Codable, Sendable {
        public var app: MiniApp
        public var chat: Agent.Saved

        public init(app: MiniApp, chat: Agent.Saved) {
            self.app = app
            self.chat = chat
        }
    }

    func chatFile(for appID: String) -> URL {
        root.appendingPathComponent("chats").appendingPathComponent(appID + ".json")
    }

    func draftFile(for appID: String) -> URL {
        root.appendingPathComponent("drafts").appendingPathComponent(appID + ".json")
    }

    func loadChat(for appID: String) -> Agent.Saved? {
        Self.read(Agent.Saved.self, from: chatFile(for: appID))
    }

    func saveChat(_ chat: Agent.Saved, for appID: String) throws {
        try Self.write(chat, to: chatFile(for: appID))
    }

    func loadDraft(for appID: String) -> Draft? {
        Self.read(Draft.self, from: draftFile(for: appID))
    }

    func saveDraft(_ draft: Draft) throws {
        try Self.write(draft, to: draftFile(for: draft.app.id))
    }

    /// Drafts of apps that were never saved, newest first.
    func unsavedDrafts() -> [Draft] {
        let folder = root.appendingPathComponent("drafts")
        let files = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.contentModificationDateKey])) ?? []
        let installed = Set(installedApps().map(\.id))
        return files
            .sorted { modified($0) > modified($1) }
            .compactMap { Self.read(Draft.self, from: $0) }
            .filter { !installed.contains($0.app.id) }
    }

    private func modified(_ url: URL) -> Date {
        (try? url.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
    }

    func removeDraft(for appID: String) {
        try? FileManager.default.removeItem(at: draftFile(for: appID))
    }

    /// Removes an app's conversation and draft (when the app is deleted).
    func removeChat(for appID: String) {
        try? FileManager.default.removeItem(at: chatFile(for: appID))
        removeDraft(for: appID)
    }

    private static func read<T: Decodable>(_ type: T.Type, from url: URL) -> T? {
        guard let data = try? Data(contentsOf: url) else { return nil }
        return try? JSONDecoder().decode(type, from: data)
    }

    private static func write<T: Encodable>(_ value: T, to url: URL) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try JSONEncoder().encode(value).write(to: url, options: .atomic)
    }
}
