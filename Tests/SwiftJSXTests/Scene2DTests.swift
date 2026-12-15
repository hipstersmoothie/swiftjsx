import Foundation
import Metal
import SpriteKit
import SwiftUI
import Testing
@testable import SwiftJSX
import SwiftJSXCompiler
#if canImport(AppKit)
import AppKit
#endif

/// `<Scene2D>`: JSX children become SpriteKit nodes; physics, contacts and refs.
@MainActor
@Suite(.serialized) struct Scene2DTests {
    static let fixture = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        .appendingPathComponent("Fixtures/scene2d/App.tsx")

    @Test func spritesFallCollideAndReport() async throws {
        let compiler = GuestCompiler()
        defer { compiler.close() }
        let build = try await compiler.build(files: [
            "App.tsx": String(contentsOf: Self.fixture, encoding: .utf8),
            "main.tsx": "import App from \"./App\";\nimport { render } from \"swiftjsx\";\nrender(<App />);",
        ], entry: "main.tsx")
        #expect(build.errors.isEmpty, "\(build.errors)")
        let runtime = JSXRuntime()
        defer { runtime.close() }
        runtime.load(app: try #require(build.bundle))
        #expect(await eventually { runtime.find("Scene2D") != nil }, "\(runtime.error ?? "")")
        let sceneNode = try #require(runtime.find("Scene2D"))
        let model = Scene2DModel()
        model.attach(sceneNode, runtime: runtime)
        #expect(model.entries.count == 7, "\(model.entries.count)")
        let ballNode = try #require(sceneNode.children.first { $0.string("name") == "ball" })
        let ball = try #require(model.sprite(for: ballNode.id) as? SKSpriteNode)
        #expect(ball.texture != nil && ball.position == CGPoint(x: 150, y: -60))
        #expect(ball.physicsBody?.isDynamic == true)
        let star = try #require(model.scene.world.childNode(withName: "star"))
        #expect(star.physicsBody?.collisionBitMask == 0 && star.physicsBody?.categoryBitMask == Scene2DModel.sensor)
        // Run it: SKRenderer steps the scene and its physics without a window.
        let renderer = SKRenderer(device: try #require(MTLCreateSystemDefaultDevice()))
        renderer.scene = model.scene
        model.scene.size = CGSize(width: 300, height: 400)
        var time = 0.0
        let ticker = Task { @MainActor in
            while !Task.isCancelled {
                time += 1.0 / 60
                renderer.update(atTime: time)
                try? await Task.sleep(for: .milliseconds(4))
            }
        }
        defer { ticker.cancel() }
        #expect(await eventually(timeout: .seconds(20)) { runtime.texts().contains { $0.contains("floor") } }, "\(runtime.texts())")
        #expect(runtime.texts().contains { $0.hasPrefix("hits star") }, "the ball passes through the sensor star first: \(runtime.texts())")
        #expect(await eventually { runtime.texts().contains { $0.hasPrefix("state y ") } }, "\(runtime.texts())")
        // Landed on the floor (its top is at y 290; the ball's radius is about 17).
        let state = try #require(model.state(of: ballNode.id))
        let y = (state["position"] as? [Double])?[1] ?? 0
        #expect(y > 240 && y < 295, "\(state)")
        #expect(model.push(ballNode.id, CGVector(dx: 0, dy: 900)))
        #expect((ball.physicsBody?.velocity.dy ?? 0) > 800)
        #expect(runtime.error == nil)
    }

    /// Offscreen (widgets, the agent's windowless screenshot): a still drawn by SKRenderer.
    @Test func stillsDrawWithoutAWindow() async throws {
        let compiler = GuestCompiler()
        defer { compiler.close() }
        let build = try await compiler.build(files: [
            "App.tsx": String(contentsOf: Self.fixture, encoding: .utf8),
            "main.tsx": "import App from \"./App\";\nimport { render } from \"swiftjsx\";\nrender(<App />);",
        ], entry: "main.tsx")
        let tree = try await JSXRuntime.renderHeadless(app: try #require(build.bundle), sceneSnapshots: CGSize(width: 300, height: 400))
        let scene = try #require(tree.all { $0.type == "Scene2D" }.first)
        guard case .string(let url) = scene.props["snapshot"] else { Issue.record("no snapshot"); return }
        let data = try #require(Data(base64Encoded: String(url.dropFirst("data:image/png;base64,".count))))
        try? data.write(to: FileManager.default.temporaryDirectory.appendingPathComponent("scene2d-snapshot.png"))
        let image = try #require(Scene2DModel.cgImage(data))
        #expect(image.width == 600 && image.height == 800)
    }

    /// `animatedStyle` on a sprite (the games docs' patrolling enemy) moves it with no React render.
    @Test func animatedStyleMovesASprite() async throws {
        let compiler = GuestCompiler()
        defer { compiler.close() }
        let build = try await compiler.build(files: [
            "main.tsx": """
            import { useEffect } from "react";
            import { render, Scene2D, Sprite, useSharedValue, useAnimatedStyle, withRepeat, withTiming } from "swiftjsx";
            function App() {
              const x = useSharedValue(20);
              useEffect(() => { x.set(withRepeat(withTiming(260, { duration: 0.5, easing: "linear" }), -1, true)); }, []);
              const patrol = useAnimatedStyle(() => ({ position: [x.value, 100] } as any));
              return <Scene2D frame={{ height: 300 }}><Sprite name="enemy" emoji="👾" position={[20, 100]} animatedStyle={patrol} /></Scene2D>;
            }
            render(<App />);
            """,
        ], entry: "main.tsx")
        #expect(build.errors.isEmpty, "\(build.errors)")
        let runtime = JSXRuntime()
        defer { runtime.close() }
        runtime.load(app: try #require(build.bundle))
        #expect(await eventually { runtime.find("Scene2D") != nil }, "\(runtime.error ?? "")")
        let sceneNode = try #require(runtime.find("Scene2D"))
        let model = Scene2DModel()
        model.attach(sceneNode, runtime: runtime)
        let enemyNode = try #require(sceneNode.children.first { $0.string("name") == "enemy" })
        let enemy = try #require(model.sprite(for: enemyNode.id))
        var xs: Set<Int> = []
        #expect(await eventually(timeout: .seconds(5)) {
            xs.insert(Int(enemy.position.x))
            return xs.count >= 4 && xs.contains { $0 > 100 }
        }, "the sprite stayed at \(xs)")
        #expect(enemy.position.y == -100)
        #expect(runtime.error == nil)
    }

    @Test func coordinatesAndShapes() {
        #expect(Scene2DModel.point([10, 20]) == CGPoint(x: 10, y: -20))
        #expect(Scene2DModel.js(CGPoint(x: 10, y: -20)) == [10, 20])
        #expect(abs((Scene2DModel.vector([0, 9.8])?.dy ?? 0) + 9.8) < 0.001)
        let scene = GameScene(size: CGSize(width: 200, height: 100))
        #expect(scene.scenePoint(CGPoint(x: 0, y: 0)) == CGPoint(x: 0, y: 0))
        #expect(scene.scenePoint(CGPoint(x: 200, y: 100)) == CGPoint(x: 200, y: -100))
        for preset in ["sparkles", "confetti", "fire", "smoke", "snow", "rain", "explosion", "trail", "bubbles"] {
            let emitter = SKEmitterNode()
            Scene2DModel.configure(emitter, preset: preset, texture: SKTexture())
            #expect(emitter.particleLifetime > 0, "\(preset)")
        }
    }
}
