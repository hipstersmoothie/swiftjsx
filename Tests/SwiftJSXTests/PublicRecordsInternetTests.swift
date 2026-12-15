import Foundation
import Testing
@testable import SwiftJSX
import SwiftJSXAgent
import SwiftJSXAtproto
@testable import SwiftJSXHost

/// The docs' Bluesky example, against the real network (read-only, public records,
/// signed out) and graded the way the eval grades "bluesky-posts".
@MainActor
@Suite(.serialized, .enabled(if: ProcessInfo.processInfo.environment["GADGAT_INTERNET"] != nil))
struct PublicRecordsInternetTests {
    @Test func theDocsBlueskyExampleLoadsPosts() async throws {
        let page = try #require(Docs.topics["data"])
        let code = try #require(page.matches(of: /```tsx\n([\s\S]*?)```/).map { String($0.output.1) }.first { $0.contains("usePublicRecords") })
        let previous = GadgetDataStore.service
        GadgetDataStore.service = DataSync()
        defer { GadgetDataStore.service = previous }
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("public-records-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        var app = MiniApp.blank(id: "local.bluesky")
        app.manifest.lexicons = ["app.bsky.feed.post": .read]
        app.sources["App.tsx"] = code
        let session = EditSession(app: app, storage: HostStorage(root: root))
        defer { session.close() }
        _ = await session.start()
        await session.settle()
        #expect(session.problems.isEmpty, "\(session.problems)")
        let prompt = EvalPrompt(id: "bluesky-posts", prompt: "", expect: .init(anyText: ["bsky.app"], lexicon: "app.bsky.feed.post", records: true))
        let failures = await prompt.failures(session, outcome: .finished)
        #expect(failures.isEmpty, "\(failures) — \(session.runtime?.viewTree().outline().prefix(800) ?? "")")
    }
}
