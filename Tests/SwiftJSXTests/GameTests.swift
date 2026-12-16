import CoreGraphics
import Foundation
import Metal
import SpriteKit
import Testing
import SwiftJSXCompiler
@testable import SwiftJSX

/// Game APIs: frame callbacks, the canvas game loop, game input, chiptune,
/// pixel art (Tests/Fixtures/Games.tsx and the Swift side directly).
@MainActor
@Suite(.serialized) struct GameTests {
    @Test func frameCallbacksRunEveryFrame() async throws {
        let runtime = try fixture("Games", threading: .background)
        #expect(await eventually { runtime.texts().contains("frames 10 dt true") })
        // A value changed in place (`pos.value.x += 1`) still re-runs what reads it.
        #expect(await eventually { runtime.texts().contains("moved 5") }, "\(runtime.texts()) \(String(describing: runtime.error))")
        #expect(runtime.error == nil)
    }

    @Test func canvasUpdateStepsAndDrawsPixelArt() async throws {
        let runtime = try fixture("Games", threading: .background)
        #expect(await eventually { runtime.find("Canvas") != nil })
        let canvas = try #require(runtime.find("Canvas"))
        let size = CGSize(width: 64, height: 48)
        runtime.worklets.update(canvas, steps: 3, dt: 1.0 / 60, time: 0, size: size)
        let commands = runtime.worklets.draw(canvas, size: size, time: 0).compactMap { $0 as? [Any] }
        let kinds = commands.compactMap { $0.first as? String }
        #expect(kinds.contains("tilemap") && kinds.contains("sprite") && kinds.contains("ptext"), "\(kinds)")
        // Three fixed steps ran before the draw.
        let text = try #require(commands.first { $0.first as? String == "ptext" })
        #expect(text[1] as? String == "HI 3")
        // Recursive and mutually recursive worklet helpers.
        #expect(commands.contains { $0.first as? String == "ptext" && $0[1] as? String == "F 120 true" }, "\(commands.filter { $0.first as? String == "ptext" })")
        // A rough rectangle is several wobbly strokes, not one.
        #expect(kinds.filter { $0 == "stroke" }.count >= 2)
        let sprite = try #require(commands.first { $0.first as? String == "sprite" })
        #expect(sprite[1] as? String == "hero")
        #expect(runtime.error == nil)
    }

    @Test func gamepadMergesSourcesAndReportsPresses() async throws {
        let runtime = try fixture("Games", threading: .background)
        #expect(await eventually { runtime.find("Canvas") != nil })
        let hub = runtime.gamepad
        hub.update("touch") { $0.x = 0.8 }
        hub.update("keyboard") { $0.x = 1; $0.a = true }
        #expect(hub.state.x == 1, "clamped to 1")
        #expect(hub.state.a)
        #expect(await eventually { runtime.texts().contains("pressed a") })
        hub.update("keyboard") { $0 = GamepadState() }
        #expect(hub.state.x == 0.8 && !hub.state.a)
    }

    @Test func chiptuneEffectsAndSongs() throws {
        for name in Synth.chipEffects {
            let samples = try #require(Synth.chipEffect(name), "\(name)")
            let peak = samples.map(abs).max() ?? 0
            #expect(samples.count > 200 && peak > 0.05 && peak <= 1, "\(name): peak \(peak)")
        }
        let sweep = Synth.sfx(["wave": "square", "from": 220, "to": 880, "duration": 0.2, "arpeggio": [0, 4, 7], "crush": 4])
        #expect(abs(Double(sweep.count) / Synth.rate - 0.2) < 0.05 && sweep.allSatisfy { abs($0) <= 1 })
        let noise = Synth.sfx(["wave": "noise", "duration": 0.1])
        #expect((noise.map(abs).max() ?? 0) > 0.05)

        // 4 beats at 120 bpm = 2 s (16 steps of sixteenths), looped seamlessly.
        let song: [String: Any] = ["bpm": 120, "tracks": [
            ["instrument": "pulse", "notes": "C5 - E5 - G5 - E5 - C5 . . . G4 - - - "],
            ["instrument": "triangle", "notes": "C3 - - - G2 - - - C3 - - - G2 - - - "],
            ["instrument": "drums", "notes": "k . h . s . h . k . h . s . h + "],
        ]]
        let looped = try #require(Synth.song(song))
        #expect(abs(Double(looped.count) / Synth.rate - 2) < 0.01, "\(Double(looped.count) / Synth.rate) s")
        #expect(looped.allSatisfy { abs($0) <= 1 })
        let rms = sqrt(looped.reduce(0) { $0 + $1 * $1 } / Float(looped.count))
        #expect(rms > 0.01)
        // Clips by source: "sfx:" and "song:" JSON.
        #expect(Synth.generated(#"sfx:{"wave":"triangle","from":"C5","duration":0.1}"#) != nil)
        #expect(Synth.generated(#"song:{"bpm":140,"tracks":[{"notes":"C4 E4 G4 C5"}]}"#) != nil)
        #expect(Synth.generated("song:{nope") == nil)
    }

    @Test func pixelArtImagesAndText() throws {
        let palette = PixelArt.palette("arcade")
        #expect(palette.count == 16)
        let image = try #require(PixelArt.image(rows: ["0.f", ".8."], palette: palette))
        #expect(image.width == 3 && image.height == 2)
        // Transparent where there's a ".", opaque where there's a color.
        let pixels = try #require(image.dataProvider?.data as Data?)
        let row = image.bytesPerRow
        #expect(pixels[3] == 255 && pixels[4 * 1 + 3] == 0 && pixels[row + 4 + 3] == 255)

        let frames = PixelArt.frames(["frames": [["8"], ["9"]]])
        #expect(frames.count == 2)
        #expect(PixelArt.frames(["pixels": ["88", "88"]]).count == 1)

        // 5x7 glyphs on a 6x8 grid: "HI" is 12 wide (less the trailing gap), 8 tall.
        let size = PixelArt.textSize("HI")
        #expect(size.width >= 10 && size.width <= 12 && size.height >= 7)
        let text = try #require(PixelArt.text("HI!", color: CGColor(red: 1, green: 1, blue: 1, alpha: 1), shadow: CGColor(red: 0, green: 0, blue: 0, alpha: 1)))
        #expect(text.width > size.width)

        let map = try #require(PixelArt.tilemap(rows: ["#.", ".#"], tile: 1, legend: { _ in nil }, colors: { $0 == "#" ? CGColor(red: 1, green: 0, blue: 0, alpha: 1) : nil }))
        #expect(map.width == 2 && map.height == 2)
    }

    /// A tile level and a platformer character: it lands on the solid tiles, runs and jumps from the game input.
    @Test func tilemapsAndPlatformerControl() async throws {
        let app = """
        import { Scene2D, Sprite, TileMap2D, render } from "swiftjsx";
        const hero = { palette: "arcade", frames: [["88", "88"], ["88", "8."]] };
        render(
          <Scene2D frame={{ height: 300 }} pixelScale={4}>
            <TileMap2D tiles={["..........", "..........", "..........", "##########"]} legend={{ "#": { color: "#ab5236", solid: true } }} position={[0, 100]} />
            <Sprite name="hero" art={hero} position={[40, 60]} control={{ mode: "platformer", speed: 120, animations: { run: [0, 1] } }} />
          </Scene2D>
        );
        """
        let compiler = GuestCompiler()
        defer { compiler.close() }
        let build = try await compiler.build(files: ["main.tsx": app], entry: "main.tsx")
        #expect(build.errors.isEmpty, "\(build.errors)")
        let runtime = JSXRuntime()
        defer { runtime.close() }
        runtime.load(app: try #require(build.bundle))
        #expect(await eventually { runtime.find("Scene2D") != nil }, "\(runtime.error ?? "")")
        let sceneNode = try #require(runtime.find("Scene2D"))
        let model = Scene2DModel()
        model.attach(sceneNode, runtime: runtime)
        let heroNode = try #require(sceneNode.children.first { $0.string("name") == "hero" })
        let hero = try #require(model.sprite(for: heroNode.id) as? SKSpriteNode)
        // Art at 4 points per pixel; the map's solid row is one merged body, 8 art pixels (32 points) a tile.
        #expect(hero.size == CGSize(width: 8, height: 8), "\(hero.size)")
        let map = try #require(sceneNode.children.first { $0.type == "TileMap2D" }.flatMap { model.sprite(for: $0.id) })
        #expect(map.children.count == 1 && map.children[0].physicsBody?.isDynamic == false)

        let renderer = SKRenderer(device: try #require(MTLCreateSystemDefaultDevice()))
        renderer.scene = model.scene
        model.scene.size = CGSize(width: 320, height: 300)
        var time = 0.0
        let ticker = Task { @MainActor in
            while !Task.isCancelled {
                time += 1.0 / 60
                renderer.update(atTime: time)
                try? await Task.sleep(for: .milliseconds(4))
            }
        }
        defer { ticker.cancel() }
        func position() -> CGPoint { (model.state(of: heroNode.id)?["position"] as? [Double]).map { CGPoint(x: $0[0], y: $0[1]) } ?? .zero }
        // Falls onto the floor: the tiles' top is at y 100 + 3 × 32 = 196, so the hero (8 tall) rests near 192.
        #expect(await eventually(timeout: .seconds(10)) { abs(position().y - 192) < 3 && abs(hero.physicsBody?.velocity.dy ?? 1) < 1 }, "\(position())")
        // Runs right.
        runtime.gamepad.update("touch") { $0.x = 1 }
        #expect(await eventually(timeout: .seconds(10)) { position().x > 100 }, "\(position())")
        #expect(hero.xScale > 0)
        // Jumps.
        runtime.gamepad.update("touch") { $0.x = 0; $0.a = true }
        #expect(await eventually(timeout: .seconds(5)) { position().y < 170 }, "\(position())")
        runtime.gamepad.update("touch") { $0 = GamepadState() }
        #expect(runtime.error == nil)
    }
}
