import SpriteKit
import SwiftUI
#if canImport(Lottie)
import Lottie
#endif

// Motion polish for ordinary UI: particles over views (and `celebrate()`),
// hero transitions between views (`matchedId`), animated text effects, and
// Lottie animations.

// MARK: Particles over views

/// `<ParticleView>`: a transparent layer of particles (confetti over a
/// screen, snow on a card), touch-through.
struct ParticleViewHost: View {
    let node: Node
    @State private var scene = ParticleScene(size: CGSize(width: 300, height: 300))

    var body: some View {
        SpriteView(scene: scene, options: [.allowsTransparency])
            .allowsHitTesting(false)
            .onAppear { scene.apply(node) }
            .onChange(of: ParticleScene.key(node)) { scene.apply(node) }
    }
}

final class ParticleScene: SKScene {
    private let emitter = SKEmitterNode()
    private var spec: (preset: String, emoji: String?, origin: Any?, burst: Double?, first: Bool) = ("confetti", nil, nil, nil, true)
    private var lastBurst: Double?

    override init(size: CGSize) {
        super.init(size: size)
        scaleMode = .resizeFill
        backgroundColor = .clear
        anchorPoint = CGPoint(x: 0, y: 1)
        addChild(emitter)
    }

    required init?(coder: NSCoder) { fatalError() }

    static func key(_ node: Node) -> String {
        Scene2DModel.key(node.prop("preset"), node.prop("emoji"), node.prop("color"), node.prop("colors"), node.prop("origin"),
                         node.prop("burst"), node.prop("count"), node.prop("emitting"), node.prop("birthRate"), node.prop("size"), node.prop("speed"))
    }

    @MainActor func apply(_ node: Node) {
        let preset = node.string("preset") ?? "confetti"
        Scene2DModel.configure(emitter, preset: preset == "fireworks" ? "explosion" : preset == "hearts" ? "bubbles" : preset, texture: Self.dot)
        // Over a whole view, confetti and snow fall from the top edge across its width.
        if let emoji = node.string("emoji") ?? (preset == "hearts" ? "❤️" : nil) {
            emitter.particleTexture = Self.emojiTexture(emoji)
            emitter.particleColorBlendFactor = 0
            emitter.particleColorSequence = nil
            emitter.particleBlendMode = .alpha
            emitter.particleScale = CGFloat(node.double("size") ?? 28) / 64
            emitter.particleScaleRange = emitter.particleScale / 3
            emitter.particleScaleSpeed = 0
        }
        if preset == "hearts" {
            emitter.particleSpeed = 90
            emitter.particleLifetime = 3
            emitter.particleBirthRate = 6
            emitter.particleAlphaSequence = SKKeyframeSequence(keyframeValues: [0, 1, 1, 0], times: [0, 0.1, 0.7, 1])
        }
        if preset == "fireworks" {
            emitter.particleSpeed = 260
            emitter.yAcceleration = -160
            emitter.particleLifetime = 1.6
        }
        if let color = platformColor(node.prop("color")) {
            emitter.particleColorSequence = nil
            emitter.particleColor = color
            emitter.particleColorBlendFactor = 1
        }
        if let colors = (node.prop("colors") as? [Any])?.compactMap({ platformColor($0) }), colors.count >= 2 {
            emitter.particleColorSequence = SKKeyframeSequence(keyframeValues: colors, times: colors.indices.map { NSNumber(value: Double($0) / Double(colors.count - 1)) })
            emitter.particleColorSequence?.interpolationMode = .step
            emitter.particleColorBlendFactor = 1
        }
        if let rate = node.cgFloat("birthRate") { emitter.particleBirthRate = rate }
        if let speed = node.cgFloat("speed") { emitter.particleSpeed = speed }
        spec = (preset, node.string("emoji"), node.prop("origin"), node.double("burst"), spec.first)
        place()
        let burst = node.double("burst")
        if let burst {
            if burst != lastBurst, !spec.first || burst > 0 {
                let count = node.double("count") ?? burst
                emitter.numParticlesToEmit = Int(max(count, 1))
                emitter.particleBirthRate = max(CGFloat(count) * 10, 300)
                emitter.resetSimulation()
            } else if spec.first {
                emitter.particleBirthRate = 0
            }
            lastBurst = burst
        } else if (node.prop("emitting") as? Bool) == false {
            emitter.particleBirthRate = 0
        } else if preset == "fireworks" {
            emitter.numParticlesToEmit = 0
            emitter.particleBirthRate = 120
        }
        spec.first = false
    }

    override func didChangeSize(_ oldSize: CGSize) {
        super.didChangeSize(oldSize)
        place()
    }

    /// The emitter's spot: "top" (across the top edge), "bottom", "center", or [x, y] 0…1.
    private func place() {
        let origin = spec.origin as? String ?? (["confetti", "snow", "rain"].contains(spec.preset) ? "top" : spec.preset == "hearts" || spec.preset == "bubbles" ? "bottom" : "center")
        switch origin {
        case "top":
            emitter.position = CGPoint(x: size.width / 2, y: 10)
            emitter.particlePositionRange = CGVector(dx: size.width, dy: 0)
            if spec.preset == "confetti" { emitter.emissionAngle = -.pi / 2; emitter.particleSpeed = 120; emitter.yAcceleration = -200 }
        case "bottom":
            emitter.position = CGPoint(x: size.width / 2, y: -size.height + 10)
            emitter.particlePositionRange = CGVector(dx: size.width * 0.8, dy: 0)
            emitter.emissionAngle = .pi / 2
        default:
            if let array = spec.origin as? [Any], array.count >= 2, let x = float(array[0]), let y = float(array[1]) {
                emitter.position = CGPoint(x: size.width * CGFloat(x), y: -size.height * CGFloat(y))
            } else {
                emitter.position = CGPoint(x: size.width / 2, y: -size.height / 2)
            }
        }
    }

    @MainActor static let dot: SKTexture = {
        let image = Scene2DModel.render(Circle().fill(RadialGradient(colors: [.white, .white.opacity(0)], center: .center, startRadius: 0, endRadius: 16)).frame(width: 32, height: 32))
        return image.map { SKTexture(cgImage: $0) } ?? SKTexture()
    }()

    @MainActor static var emojis: [String: SKTexture] = [:]
    @MainActor static func emojiTexture(_ emoji: String) -> SKTexture {
        if let cached = emojis[emoji] { return cached }
        let texture = Scene2DModel.render(Text(emoji).font(.system(size: 54)).frame(width: 64, height: 64)).map { SKTexture(cgImage: $0) } ?? SKTexture()
        emojis[emoji] = texture
        return texture
    }
}

// MARK: Hero transitions

extension EnvironmentValues {
    /// The app's namespace for `matchedId` (one per runtime view).
    @Entry var matchedNamespace: Namespace.ID? = nil
}

/// `matchedId`: when a view with this id goes away and another with the
/// same id appears in the same animated change, it flies from one to the other.
struct MatchedModifier: ViewModifier {
    let id: String?
    @Environment(\.matchedNamespace) private var namespace

    func body(content: Content) -> some View {
        if let id, let namespace {
            content.matchedGeometryEffect(id: id, in: namespace)
        } else {
            content
        }
    }
}

// MARK: Text effects

/// `textEffect`: animated text (every Text inside the view).
struct TextEffectModifier: ViewModifier {
    let spec: [String: Any]?
    @State private var start = Date()
    @Environment(\.staticDrawing) private var drawing

    func body(content: Content) -> some View {
        if drawing.isLive, let spec, let type = spec["type"] as? String {
            let speed = (spec["speed"] as? NSNumber)?.doubleValue ?? 1
            let amount = (spec["amount"] as? NSNumber)?.doubleValue ?? 1
            let duration = (spec["duration"] as? NSNumber)?.doubleValue ?? 1.2
            TimelineView(.animation) { context in
                content.textRenderer(TextEffect(type: type, time: context.date.timeIntervalSince(start), speed: speed, amount: amount, duration: duration))
            }
            .onChange(of: TextEffectModifier.key(spec)) { start = Date() }
        } else {
            content
        }
    }

    static func key(_ spec: [String: Any]) -> String { Scene2DModel.key(spec) }
}

struct TextEffect: TextRenderer {
    var type: String
    var time: Double
    var speed: Double
    var amount: Double
    var duration: Double

    func draw(layout: Text.Layout, in context: inout GraphicsContext) {
        let glyphs = layout.flatMap { $0 }.flatMap { $0 }
        let count = max(glyphs.count, 1)
        for (index, glyph) in glyphs.enumerated() {
            var copy = context
            let i = Double(index)
            switch type {
            case "wave":
                copy.translateBy(x: 0, y: sin(time * 4 * speed - i * 0.45) * 4 * amount)
            case "bounce":
                copy.translateBy(x: 0, y: -abs(sin(time * 3 * speed - i * 0.3)) * 6 * amount)
            case "shimmer":
                let phase = (time * speed * 0.8).truncatingRemainder(dividingBy: 1.6) - 0.3
                let distance = abs(i / Double(count) - phase)
                copy.opacity = 0.45 + 0.55 * max(0, 1 - distance * 4)
            case "jitter":
                let tick = Int(time * 14 * speed)
                var rng = Synth.Noise(seed: UInt64((tick &* 7919) &+ index &* 104_729) | 1)
                copy.translateBy(x: rng.next() * 1.5 * amount, y: rng.next() * 1.5 * amount)
            case "rainbow":
                copy.addFilter(.hueRotation(.degrees((time * 120 * speed + i * 18).truncatingRemainder(dividingBy: 360))))
            case "typewriter":
                let shown = min(time / max(duration, 0.05), 1) * Double(count)
                if i >= shown { continue }
                copy.opacity = min(1, shown - i)
            case "fadeIn":
                let progress = time / max(duration, 0.05) * Double(count) / 3 - i / 3
                let p = min(max(progress, 0), 1)
                copy.opacity = p
                copy.translateBy(x: 0, y: (1 - p) * 8)
            default:
                break
            }
            copy.draw(glyph)
        }
    }
}

// MARK: Lottie

struct LottieHost: View {
    let node: Node
    @Environment(\.jsxRuntime) private var runtime

    var body: some View {
        #if canImport(Lottie)
        LottieContent(node: node, runtime: runtime)
        #else
        Color.clear
        #endif
    }
}

#if canImport(Lottie)
private struct LottieContent: View {
    let node: Node
    let runtime: JSXRuntime?

    var body: some View {
        let source = node.string("src") ?? ""
        let loop = node.prop("loop") as? Bool ?? true
        let playing = node.prop("playing") as? Bool ?? true
        let speed = node.double("speed") ?? 1
        let progress = node.double("progress")
        LottieView {
            try await LottieContent.load(source, runtime: runtime, node: node)
        } placeholder: {
            Color.clear
        }
        .playbackMode(progress.map { .paused(at: .progress($0)) } ?? (playing ? .playing(.fromProgress(0, toProgress: 1, loopMode: loop ? .loop : .playOnce)) : .paused))
        .animationSpeed(speed)
        .animationDidFinish { completed in
            if completed, node.prop("onFinish") != nil { runtime?.dispatch(node.id, "onFinish") }
        }
        .resizable()
        .id(source)
    }

    @MainActor static func load(_ source: String, runtime: JSXRuntime?, node: Node) async throws -> LottieAnimation? {
        guard let url = URL(string: source), ["http", "https"].contains(url.scheme?.lowercased() ?? "") else {
            report("Lottie needs an https URL to a .json animation", runtime: runtime, node: node)
            return nil
        }
        if let refusal = runtime?.loadRefusal(url) {
            report(refusal, runtime: runtime, node: node)
            return nil
        }
        do {
            let (data, _) = try await URLSession.shared.data(from: url)
            return try LottieAnimation.from(data: data)
        } catch {
            report("Couldn't load the Lottie animation at \(url.absoluteString): \(error.localizedDescription)", runtime: runtime, node: node)
            return nil
        }
    }

    @MainActor static func report(_ message: String, runtime: JSXRuntime?, node: Node) {
        print("[swiftjsx] \(message)")
        if node.prop("onError") != nil { runtime?.dispatch(node.id, "onError", message) }
    }
}
#endif
