import Foundation
import ImageIO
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
        let (firstApplied, firstSyncs) = (model.applied, model.syncs)
        let box = try #require(scene.children.first { $0.type == "Box" })
        let entity = try #require(model.entity(for: box.id) as? ModelEntity)
        #expect(entity.model?.materials.first is PhysicallyBasedMaterial)
        let sphere = try #require(scene.children.first { $0.type == "Sphere" })
        #expect(model.entity(for: sphere.id)?.components[PhysicsBodyComponent.self]?.mode == .dynamic)
        // The spin worklet turns the box without React rendering.
        let before = entity.orientation
        #expect(await eventually { entity.orientation != before }, "the box didn't turn")
        #expect(model.syncs > 1)
        // Only the entity the worklet moves is applied again, not all seven each frame.
        #expect(model.applied - firstApplied <= model.syncs - firstSyncs, "\(model.applied - firstApplied) applies in \(model.syncs - firstSyncs) syncs")
    }

    /// Widgets get a still picture of the scene (RealityRenderer), drawn without a runtime.
    @Test func headlessRenderTakesASnapshot() async throws {
        let bundle = try await build(String(contentsOf: Self.fixture, encoding: .utf8))
        let tree = try await JSXRuntime.renderHeadless(app: bundle, sceneSnapshots: CGSize(width: 160, height: 120))
        let scene = try #require(tree.all { $0.type == "Scene3D" }.first)
        guard case .string(let url) = scene.props["snapshot"] else { Issue.record("no snapshot"); return }
        #expect(url.hasPrefix("data:image/png;base64,"))
        let data = try #require(Data(base64Encoded: String(url.dropFirst("data:image/png;base64,".count))))
        try? data.write(to: FileManager.default.temporaryDirectory.appendingPathComponent("scene3d-snapshot.png"))
        let source = try #require(CGImageSourceCreateWithData(data as CFData, nil))
        let image = try #require(CGImageSourceCreateImageAtIndex(source, 0, nil))
        #expect(image.width == 320 && image.height == 240)
        // Something was drawn: not every pixel is transparent.
        let context = CGContext(data: nil, width: image.width, height: image.height, bitsPerComponent: 8, bytesPerRow: image.width * 4,
                                space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        let pixels = context.data!.assumingMemoryBound(to: UInt8.self)
        let opaque = stride(from: 3, to: image.width * image.height * 4, by: 4).filter { pixels[$0] > 0 }.count
        #expect(opaque > image.width * image.height / 4, "\(opaque) opaque pixels")
    }

    /// Offscreen (the agent's screenshot without a window): scenes drawn as stills.
    @Test func offscreenRenderDrawsStills() async throws {
        let bundle = try await build(String(contentsOf: Self.fixture, encoding: .utf8))
        let runtime = JSXRuntime()
        defer { runtime.close() }
        runtime.load(app: bundle)
        #expect(await eventually { runtime.find("Scene3D") != nil })
        #expect(await runtime.prepareStillScenes(fallback: CGSize(width: 300, height: 300)) == 1)
        #expect(runtime.renderImage(size: CGSize(width: 300, height: 400), scale: 1) != nil)
        runtime.dropStillScenes()
        #expect(runtime.stillScenes.isEmpty)
    }
}
