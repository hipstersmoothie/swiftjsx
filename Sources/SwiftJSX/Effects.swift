import SwiftUI

// 2.5D for ordinary views: the `effect` prop (built-in Metal shaders, see
// Shaders/Effects.metal), `rotateX` / `rotateY` with `perspective` (in
// TransformModifier), and `<MeshGradient>`.

/// The precompiled effects library for this platform (scripts/build-shaders.sh).
enum EffectShaders {
    static let library: ShaderLibrary? = {
        #if targetEnvironment(simulator)
        let name = "effects-iphonesimulator"
        #elseif os(iOS)
        let name = "effects-iphoneos"
        #elseif os(macOS)
        let name = "effects-macosx"
        #else
        let name = ""
        #endif
        guard let url = Bundle.module.url(forResource: name, withExtension: "metallib", subdirectory: "shaders") else { return nil }
        return ShaderLibrary(url: url)
    }()

    /// The effect types, in the order they're applied (distortions first, glow last).
    static let order = ["wave", "ripple", "pixelate", "chromatic", "noise", "holographic", "shine", "glow"]
}

/// `effect={{ type, … }}` or a list of them: shader effects drawn over the
/// finished view (after its background and border, before its shadow and blur).
///
/// - ripple `{ trigger, origin: { x, y }, amplitude: 12, frequency: 15, decay: 6, speed: 900 }`:
///   plays when `trigger` changes (a tap's count); without one it repeats.
/// - wave `{ amplitude: 6, wavelength: 120, speed: 0.6 }`
/// - noise `{ amount: 0.12, animated: true }`: film grain
/// - holographic `{ intensity: 0.8, tilt: { x, y } }`: rainbow foil; feed it
///   `useDeviceMotion()`'s tilt from an animated style
/// - pixelate `{ size: 8 }`, chromatic `{ offset: 4, animated }`
/// - shine `{ duration: 2.5, width: 0.15, intensity: 0.6 }`: a sweeping highlight
/// - glow `{ color, radius: 12, intensity: 0.8, pulse }`
///
/// Each type is applied at most once, in a fixed order. Adding or removing a
/// type rebuilds the view underneath (text fields lose focus): to switch an
/// effect off and on, set its `intensity` / `amplitude` to 0 instead.
struct EffectModifier: ViewModifier {
    let node: Node
    @State private var start = Date()
    @State private var rippleStart: Date?

    func body(content: Content) -> some View {
        if node.features.contains(.effect) {
            let specs = Self.specs(node.prop("effect"))
            let ripple = specs["ripple"]
            TimelineView(.animation(paused: !Self.animated(specs, rippleStart: rippleStart))) { timeline in
                let now = timeline.date
                content.modifier(EffectStack(specs: specs, time: now.timeIntervalSince(start),
                                             rippleTime: Self.rippleTime(ripple, started: rippleStart, start: start, now: now)))
            }
            .onChange(of: ripple.map { String(describing: $0["trigger"] ?? "") }) { _, new in
                if new != nil, ripple?["trigger"] != nil { rippleStart = Date() }
            }
        } else {
            content
        }
    }

    /// Effects by type; later entries of the same type win.
    static func specs(_ value: Any?) -> [String: [String: Any]] {
        let list: [Any] = (value as? [Any]) ?? (value.map { [$0] } ?? [])
        var result: [String: [String: Any]] = [:]
        for case let spec as [String: Any] in list {
            if let type = spec["type"] as? String, EffectShaders.order.contains(type) { result[type] = spec }
        }
        return result
    }

    /// Whether anything moves (TimelineView pauses otherwise).
    static func animated(_ specs: [String: [String: Any]], rippleStart: Date?) -> Bool {
        for (type, spec) in specs {
            switch type {
            case "wave", "shine": return true
            case "ripple":
                if spec["trigger"] == nil { return true }
                if let rippleStart, Date().timeIntervalSince(rippleStart) < 3 { return true }
            case "noise", "holographic", "chromatic":
                if spec["animated"] as? Bool ?? (type != "chromatic") { return true }
            case "glow":
                if spec["pulse"] as? Bool == true { return true }
            default: break
            }
        }
        return false
    }

    /// Seconds into the current ripple: since the trigger changed, or a 2.5 s loop without a trigger.
    static func rippleTime(_ spec: [String: Any]?, started: Date?, start: Date, now: Date) -> Double {
        guard let spec else { return 0 }
        if spec["trigger"] == nil { return now.timeIntervalSince(start).truncatingRemainder(dividingBy: 2.5) }
        guard let started else { return 10 }  // settled
        return now.timeIntervalSince(started)
    }
}

private struct EffectStack: ViewModifier {
    let specs: [String: [String: Any]]
    let time: Double
    let rippleTime: Double

    func number(_ type: String, _ key: String, _ fallback: Double) -> Double {
        (specs[type]?[key] as? NSNumber).map { $0.doubleValue } ?? fallback
    }

    func point(_ type: String, _ key: String) -> CGPoint? {
        guard let p = specs[type]?[key] as? [String: Any] else { return nil }
        return CGPoint(x: (p["x"] as? NSNumber)?.doubleValue ?? 0, y: (p["y"] as? NSNumber)?.doubleValue ?? 0)
    }

    func body(content: Content) -> some View {
        let library = EffectShaders.library
        let t = Float(time.truncatingRemainder(dividingBy: 3600))
        content
            .apply(specs["wave"].flatMap { _ in library }) { view, lib in
                let amplitude = number("wave", "amplitude", 6)
                return view.distortionEffect(lib.fxWave(.float(t), .float(amplitude), .float(number("wave", "wavelength", 120)),
                                                        .float(number("wave", "speed", 0.6))),
                                             maxSampleOffset: CGSize(width: 0, height: abs(amplitude)))
            }
            .apply(specs["ripple"].flatMap { _ in library }) { view, lib in
                let amplitude = number("ripple", "amplitude", 12)
                let origin = point("ripple", "origin")
                let ripple = (rippleTime, number("ripple", "frequency", 15), number("ripple", "decay", 6), number("ripple", "speed", 900))
                return view.visualEffect { content, proxy in
                    let o = origin ?? CGPoint(x: proxy.size.width / 2, y: proxy.size.height / 2)
                    return content.layerEffect(lib.fxRipple(.float2(o), .float(ripple.0), .float(amplitude), .float(ripple.1),
                                                            .float(ripple.2), .float(ripple.3)),
                                               maxSampleOffset: CGSize(width: abs(amplitude), height: abs(amplitude)))
                }
            }
            .apply(specs["pixelate"].flatMap { _ in library }) { view, lib in
                let size = number("pixelate", "size", 8)
                return view.layerEffect(lib.fxPixelate(.float(size)), maxSampleOffset: CGSize(width: size, height: size))
            }
            .apply(specs["chromatic"].flatMap { _ in library }) { view, lib in
                var offset = number("chromatic", "offset", 4)
                if specs["chromatic"]?["animated"] as? Bool == true { offset *= 0.6 + 0.4 * sin(time * 3.1) * sin(time * 1.7) }
                return view.layerEffect(lib.fxChromatic(.float2(CGPoint(x: offset, y: 0))),
                                        maxSampleOffset: CGSize(width: abs(offset), height: 0))
            }
            .apply(specs["noise"].flatMap { _ in library }) { view, lib in
                let animated = specs["noise"]?["animated"] as? Bool ?? true
                return view.colorEffect(lib.fxNoise(.float(animated ? t : 0), .float(number("noise", "amount", 0.12))))
            }
            .apply(specs["holographic"].flatMap { _ in library }) { view, lib in
                let tilt = point("holographic", "tilt") ?? .zero
                let animated = specs["holographic"]?["animated"] as? Bool ?? true
                let intensity = number("holographic", "intensity", 0.8)
                return view.visualEffect { content, proxy in
                    content.colorEffect(lib.fxHolographic(.float2(proxy.size), .float2(tilt), .float(animated ? t : 0), .float(intensity)))
                }
            }
            .apply(specs["shine"].flatMap { _ in library }) { view, lib in
                let duration = max(0.3, number("shine", "duration", 2.5))
                // Sweeps across in the first 60% of each cycle, then rests.
                let progress = min(1, time.truncatingRemainder(dividingBy: duration) / (duration * 0.6))
                let width = number("shine", "width", 0.15), intensity = number("shine", "intensity", 0.6)
                return view.visualEffect { content, proxy in
                    content.colorEffect(lib.fxShine(.float2(proxy.size), .float(progress), .float(width), .float(intensity)))
                }
            }
            .apply(specs["glow"]) { view, spec in
                let glow = color(spec["color"]) ?? .white
                var intensity = number("glow", "intensity", 0.8)
                if spec["pulse"] as? Bool == true { intensity *= 0.65 + 0.35 * sin(time * 2.4) }
                let radius = number("glow", "radius", 12)
                return view
                    .shadow(color: glow.opacity(intensity), radius: radius / 2)
                    .shadow(color: glow.opacity(intensity * 0.7), radius: radius)
                    .shadow(color: glow.opacity(intensity * 0.4), radius: radius * 2)
            }
    }
}

extension View {
    /// `transform(self, value)` when value isn't nil.
    @ViewBuilder
    func apply<T, V: View>(_ value: T?, _ transform: (Self, T) -> V) -> some View {
        if let value { transform(self, value) } else { self }
    }
}

// MARK: - MeshGradient

/// `<MeshGradient columns={3} rows={3} colors={[…]} points={[[x, y], …]} animated>`:
/// colors blended smoothly between grid points (0…1 within the view).
/// Without `points`, an even grid; `animated` drifts the inner points (a lava
/// lamp background); `speed` (default 1). Points can come from an animated
/// style too, for gradients that follow a gesture or the tilt.
struct MeshGradientHost: View {
    let node: Node
    @State private var start = Date()

    var body: some View {
        let columns = max(2, min(8, Int(node.double("columns") ?? 3)))
        let rows = max(2, min(8, Int(node.double("rows") ?? 3)))
        let count = columns * rows
        let filled = Self.colors(node.prop("colors"), count: count)
        let given = (node.prop("points") as? [Any])?.compactMap { item -> SIMD2<Float>? in
            guard let pair = item as? [NSNumber], pair.count == 2 else { return nil }
            return SIMD2(pair[0].floatValue, pair[1].floatValue)
        }
        let base = given?.count == count ? given! : (0..<count).map {
            SIMD2(Float($0 % columns) / Float(columns - 1), Float($0 / columns) / Float(rows - 1))
        }
        let animated = node.bool("animated")
        let speed = node.double("speed") ?? 1
        TimelineView(.animation(paused: !animated)) { timeline in
            let t = timeline.date.timeIntervalSince(start) * speed
            MeshGradient(width: columns, height: rows, points: animated ? Self.drift(base, columns: columns, rows: rows, time: t) : base,
                         colors: filled, smoothsColors: true)
        }
    }

    static func colors(_ value: Any?, count: Int) -> [Color] {
        var colors = (value as? [Any] ?? []).compactMap(color)
        if colors.isEmpty { colors = [.indigo, .purple, .pink, .blue, .teal, .orange, .mint, .cyan, .yellow] }
        return (0..<count).map { colors[$0 % colors.count] }
    }

    /// Inner points wander around their place; edge points slide along their edge.
    static func drift(_ points: [SIMD2<Float>], columns: Int, rows: Int, time: Double) -> [SIMD2<Float>] {
        let cellX = 0.35 / Float(columns - 1), cellY = 0.35 / Float(rows - 1)
        return points.enumerated().map { index, p in
            let c = index % columns, r = index / columns
            let seed = Double(index) * 1.7
            var q = p
            if c > 0 && c < columns - 1 { q.x += cellX * Float(sin(time * 0.9 + seed)) }
            if r > 0 && r < rows - 1 { q.y += cellY * Float(cos(time * 0.7 + seed * 1.3)) }
            return q
        }
    }
}
