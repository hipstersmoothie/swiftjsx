import Foundation
import RealityKit
import Testing
@testable import SwiftJSX
import SwiftJSXCompiler

/// `<Scene3D>`: JSX children become RealityKit entities, kept in sync.
@MainActor
@Suite(.serialized) struct Scene3DTests {
    static let fixture = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        .appendingPathComponent("Fixtures/scene3d/App.tsx")

    func build(_ source: String) async throws -> String {
        let compiler = GuestCompiler()
        defer { compiler.close() }
        let files = ["App.tsx": source, "main.tsx": """
        import App from "./App";
        import { render } from "swiftjsx";
        render(<App />);
        """]
        let build = try await compiler.build(files: files, entry: "main.tsx")
        #expect(build.errors.isEmpty, "\(build.errors)")
        return try #require(build.bundle)
    }

    @Test func childrenBecomeEntitiesAndFollowTheNodes() async throws {
        let bundle = try await build(String(contentsOf: Self.fixture, encoding: .utf8))
        let runtime = JSXRuntime()
        defer { runtime.close() }
        runtime.load(app: bundle)
        #expect(await eventually { runtime.find("Scene3D") != nil }, "\(runtime.error ?? "")")
        let scene = try #require(runtime.find("Scene3D"))
        let model = SceneModel()
        model.attach(scene, runtime: runtime)
        #expect(model.entries.count == 7, "\(model.entries.count)")
        let box = try #require(scene.children.first { $0.type == "Box" })
        let entity = try #require(model.entity(for: box.id) as? ModelEntity)
        #expect(entity.model?.materials.first is PhysicallyBasedMaterial)
        let sphere = try #require(scene.children.first { $0.type == "Sphere" })
        #expect(model.entity(for: sphere.id)?.components[PhysicsBodyComponent.self]?.mode == .dynamic)
        // The spin worklet turns the box without React rendering.
        let before = entity.orientation
        #expect(await eventually { entity.orientation != before }, "the box didn't turn")
        #expect(model.syncs > 1)
    }
}
