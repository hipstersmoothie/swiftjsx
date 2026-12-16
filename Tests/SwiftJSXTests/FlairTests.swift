import Foundation
import SpriteKit
import SwiftUI
import Testing
@testable import SwiftJSX
import SwiftJSXCompiler

/// Particles over views, text effects, hero ids and Lottie.
@MainActor
@Suite(.serialized) struct FlairTests {
    static let fixture = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        .appendingPathComponent("Fixtures/flair/App.tsx")

    @Test func textEffectsDrawDifferently() throws {
        func pixels(_ effect: String?) throws -> Data {
            let text = Text("Wavy text").font(.system(size: 30))
            let view = Group {
                if let effect { text.textRenderer(TextEffect(type: effect, time: 0.4, speed: 1, amount: 3, duration: 1)) } else { text }
            }.frame(width: 200, height: 60)
            let image = try #require(ImageRenderer(content: view).cgImage)
            return try #require(image.dataProvider?.data as Data?)
        }
        let plain = try pixels(nil)
        #expect(try pixels("wave") != plain)
        #expect(try pixels("typewriter") != plain)   // 40% revealed
        #expect(try pixels("none") == plain)
    }

    @Test func particleScenesConfigure() {
        let scene = ParticleScene(size: CGSize(width: 300, height: 400))
        let node = Node(id: 1, type: "ParticleView", props: ["preset": "hearts", "burst": 20])
        scene.apply(node)
        let emitter = scene.children.compactMap { $0 as? SKEmitterNode }.first
        #expect(emitter?.numParticlesToEmit == 20 && (emitter?.particleBirthRate ?? 0) > 0)
        #expect(emitter?.particleColorBlendFactor == 0, "hearts are emoji")
        #expect(ParticleScene.emojiTexture("🎉").size().width > 0)
        // `burst` as a counter with a fixed `count`: the same number every time.
        let counted = ParticleScene(size: CGSize(width: 300, height: 400))
        counted.apply(Node(id: 2, type: "ParticleView", props: ["preset": "sparkles", "burst": 0, "count": 30]))
        let quiet = counted.children.compactMap { $0 as? SKEmitterNode }.first
        #expect(quiet?.particleBirthRate == 0, "nothing on the first render")
        for hits in [1, 2, 3] {
            counted.apply(Node(id: 2, type: "ParticleView", props: ["preset": "sparkles", "burst": hits, "count": 30]))
            #expect(quiet?.numParticlesToEmit == 30 && (quiet?.particleBirthRate ?? 0) > 0)
        }
    }

    @Test func fromAGuest() async throws {
        let compiler = GuestCompiler()
        defer { compiler.close() }
        let build = try await compiler.build(files: [
            "App.tsx": String(contentsOf: Self.fixture, encoding: .utf8),
            "main.tsx": "import App from \"./App\";\nimport { render } from \"swiftjsx\";\nrender(<App />);",
        ], entry: "main.tsx")
        #expect(build.errors.isEmpty, "\(build.errors)")
        let runtime = JSXRuntime(guest: GuestPolicy(appID: "flair.test", storageDirectory: FileManager.default.temporaryDirectory.appendingPathComponent("SwiftJSXFlair-\(UUID().uuidString)"), network: .hosts([])))
        defer { runtime.close() }
        runtime.load(app: try #require(build.bundle))
        #expect(await eventually { runtime.find("Lottie") != nil && runtime.texts().contains("Open") }, "\(runtime.texts()) \(runtime.error ?? "")")
        let hero = try #require(runtime.find("Text") { $0.string("matchedId") == "card" })
        #expect(hero.decorated)
        #expect(runtime.find("ParticleView") { $0.string("emoji") == "🎉" } != nil, "celebrate() mounts a burst")
        // Lottie's load happens in its view: check the refusal it would report.
        #expect(runtime.loadRefusal(URL(string: "https://elsewhere.test/a.json")!)?.contains("elsewhere.test") == true)
        #expect(runtime.error == nil)
    }
}
