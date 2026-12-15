import Foundation
import SwiftUI
import Testing
@testable import SwiftJSX
import SwiftJSXCompiler

/// 2.5D: shader effects, tilts, `<MeshGradient>`, device motion and haptic patterns.
@MainActor
@Suite(.serialized) struct EffectsTests {
    static let fixture = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        .appendingPathComponent("Fixtures/effects/App.tsx")

    /// The precompiled metallib loads and its shaders draw (a gray square gets rainbow foil).
    @Test func builtInShadersDraw() throws {
        let library = try #require(EffectShaders.library)
        let view = Rectangle().fill(Color(white: 0.5)).frame(width: 40, height: 40)
            .colorEffect(library.fxHolographic(.float2(CGSize(width: 40, height: 40)), .float2(CGPoint.zero), .float(0), .float(1)))
        let image = try #require(ImageRenderer(content: view).cgImage)
        let plain = try #require(ImageRenderer(content: Rectangle().fill(Color(white: 0.5)).frame(width: 40, height: 40)).cgImage)
        #expect(pixel(image, 20, 20) != pixel(plain, 20, 20))
        let pixelated = Rectangle().fill(LinearGradient(colors: [.black, .white], startPoint: .leading, endPoint: .trailing))
            .frame(width: 40, height: 40).layerEffect(library.fxPixelate(.float(20)), maxSampleOffset: CGSize(width: 20, height: 20))
        let blocks = try #require(ImageRenderer(content: pixelated).cgImage)
        // Inside one 20-point block every pixel is the same.
        #expect(pixel(blocks, 2, 10) == pixel(blocks, 17, 10))
    }

    @Test func effectSpecsAndPatterns() {
        let specs = EffectModifier.specs([["type": "noise"], ["type": "bogus"], ["type": "glow", "pulse": true]])
        #expect(Set(specs.keys) == ["noise", "glow"])
        #expect(EffectModifier.animated(["pixelate": [:]], rippleStart: nil) == false)
        #expect(EffectModifier.animated(["ripple": [:]], rippleStart: nil))
        #expect(EffectModifier.animated(["ripple": ["trigger": 0]], rippleStart: nil) == false)
        if case .success(let events) = HapticPlayer.events("dice") { #expect(events.count == 4) } else { Issue.record("dice preset") }
        if case .failure(let error) = HapticPlayer.events([["time": 40]]) { #expect(error.message.contains("30 seconds")) } else { Issue.record("too long") }
        let drifted = MeshGradientHost.drift([SIMD2(0, 0), SIMD2(0.5, 0.5), SIMD2(1, 1)], columns: 3, rows: 1, time: 1)
        #expect(drifted[0] == SIMD2(0, 0) && drifted[1].x != 0.5)
    }

    @Test func tiltEffectsAndMotionFromJSX() async throws {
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
        #expect(await eventually { runtime.find("MeshGradient") != nil }, "\(runtime.error ?? "")")
        let card = try #require(runtime.find("VStack")?.children.first { $0.type == "VStack" })
        #expect(await eventually { card.animatedProps["effect"] != nil })
        #expect(card.features.contains(.effect) && card.features.contains(.transform))
        #expect((card.prop("rotateY") as? NSNumber)?.doubleValue == 0)  // at rest without a sensor
        #expect(await eventually { runtime.texts().contains { $0.contains("Unknown haptic pattern") } }, "\(runtime.texts())")
        #expect(runtime.error == nil, "\(runtime.error ?? "")")
    }

    private func pixel(_ image: CGImage, _ x: Int, _ y: Int) -> [UInt8] {
        let context = CGContext(data: nil, width: image.width, height: image.height, bitsPerComponent: 8, bytesPerRow: image.width * 4,
                                space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        let data = context.data!.assumingMemoryBound(to: UInt8.self)
        let scale = image.width / 40
        let offset = ((image.height - 1 - y * scale) * image.width + x * scale) * 4
        return (0..<4).map { data[offset + $0] }
    }
}
