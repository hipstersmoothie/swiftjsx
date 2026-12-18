import SwiftUI

/// `<Canvas draw={(ctx, size, time) => …}>`: immediate-mode drawing. `draw`
/// is a worklet: it runs on the main thread inside SwiftUI's Canvas,
/// recording 2D-context calls (`ctx.fillRect`, `ctx.arc`, `ctx.fillText`…)
/// that are replayed here into the GraphicsContext. It draws again when its
/// size changes, when shared values it read change (so animations drive it),
/// and every frame with `continuous` (`time` is seconds since it appeared).
///
/// For games: `update={(dt, time, size) => …}` is a worklet run at a fixed 60
/// steps a second just before each draw (catching up after a slow frame, up
/// to 4 steps), so the game's state and its picture never drift apart; it
/// makes the canvas continuous. `paused` stops the steps. `resolution` (a
/// width, or [width, height]) draws in a small grid of logical pixels scaled
/// up to fit, sharp-edged (`pixelated`, on by default with a resolution).
/// `sprites` and `tilemaps` are pixel art drawn with `ctx.drawSprite` and
/// `ctx.drawTilemap`.
struct CanvasHost: View {
    let node: Node
    @Environment(\.jsxRuntime) private var runtime
    @State private var appeared = Date()
    @State private var clock = GameClock()
    @Environment(\.staticDrawing) private var drawing

    final class GameClock {
        var last: Double?
        var accumulator = 0.0
    }

    var body: some View {
        let version = node.canvasVersion
        if !drawing.isLive {
            recorded
        } else if node.bool("continuous") || node.props["update"] != nil {
            TimelineView(.animation(paused: node.bool("frozen"))) { timeline in
                canvas(version: version, time: timeline.date.timeIntervalSince(appeared), live: true)
            }
        } else {
            canvas(version: version, time: 0, live: false)
        }
    }

    /// What it drew when the host recorded it (`recordCanvases`), stretched to this
    /// size (a widget's real size is a few points off the one it was recorded at).
    @ViewBuilder
    private var recorded: some View {
        if let recording = node.dict("recorded"), let commands = recording["commands"] as? [Any],
           let width = (recording["width"] as? NSNumber)?.doubleValue, let height = (recording["height"] as? NSNumber)?.doubleValue, width >= 1, height >= 1 {
            Canvas { context, size in
                MainActor.assumeIsolated {
                    var target = context
                    target.scaleBy(x: size.width / width, y: size.height / height)
                    replay(commands, in: target, size: CGSize(width: width, height: height), images: .still, refusal: nil)
                }
            }
        } else {
            Color.clear
        }
    }

    private var pixelated: Bool { node.prop("pixelated") as? Bool ?? node.has("resolution") }

    private func replay(_ commands: [Any], in context: GraphicsContext, size: CGSize, images: ImageLoader, refusal: ((URL) -> String?)?) {
        var target = context
        if let layout = Self.layout(node, in: size) {
            target.translateBy(x: layout.origin.x, y: layout.origin.y)
            target.scaleBy(x: layout.scale, y: layout.scale)
            target.clip(to: Path(CGRect(origin: .zero, size: layout.logical)))
        }
        var replay = CanvasReplay(context: target, images: images, refusal: refusal)
        replay.pixelArt = CanvasPixelArt(node: node, byContent: !drawing.isLive)
        replay.smoothing = !(pixelated || node.prop("smoothing") as? Bool == false)
        // An image that wasn't loaded yet: draw again when it is.
        replay.imageLoaded = { [node] in node.canvasVersion += 1 }
        replay.run(commands)
    }

    /// `resolution` 160 (a width) or [160, 144], as [w, h] (h 0: from the view's shape).
    static func resolution(_ node: Node) -> SIMD2<Double> {
        if let width = node.double("resolution") { return [width, 0] }
        if let pair = node.prop("resolution") as? [Any], pair.count == 2 { return [Double(float(pair[0]) ?? 0), Double(float(pair[1]) ?? 0)] }
        return .zero
    }

    /// The logical size and how it maps onto the view.
    static func layout(_ node: Node, in size: CGSize) -> (logical: CGSize, scale: CGFloat, origin: CGPoint)? {
        layout(resolution(node), in: size)
    }

    nonisolated static func layout(_ resolution: SIMD2<Double>, in size: CGSize) -> (logical: CGSize, scale: CGFloat, origin: CGPoint)? {
        var w = CGFloat(resolution.x), h = CGFloat(resolution.y)
        guard w >= 1, size.width >= 1, size.height >= 1 else { return nil }
        if h < 1 {
            // A width: the height follows the view's shape, in whole pixels.
            let scale = size.width / w
            h = (size.height / scale).rounded(.down)
            return (CGSize(width: w, height: max(h, 1)), scale, CGPoint(x: 0, y: (size.height - h * scale) / 2))
        }
        let scale = min(size.width / w, size.height / h)
        return (CGSize(width: w, height: h), scale, CGPoint(x: (size.width - w * scale) / 2, y: (size.height - h * scale) / 2))
    }

    @ViewBuilder
    private func canvas(version: Int, time: Double, live: Bool) -> some View {
        let drawing = Canvas { context, size in
            MainActor.assumeIsolated {
                _ = version
                guard let runtime else { return }
                let logical = Self.layout(node, in: size)?.logical ?? size
                if live, node.props["update"] != nil { step(runtime, time: time, size: logical) }
                let commands = runtime.worklets.draw(node, size: logical, time: time)
                runtime.recordedCanvases?[node.id] = (size, commands)
                replay(commands, in: context, size: size, images: runtime.images, refusal: runtime.loadRefusal)
            }
        }
        let resolution = Self.resolution(node)
        if pixelated, resolution.x >= 1, let library = EffectShaders.library {
            drawing.visualEffect { content, proxy in
                let layout = Self.layout(resolution, in: proxy.size)
                let scale = layout?.scale ?? 1
                let origin = layout?.origin ?? .zero
                return content.layerEffect(library.fxPixelGrid(.float(scale), .float2(origin)),
                                           maxSampleOffset: CGSize(width: scale, height: scale), isEnabled: scale > 1.01)
            }
        } else {
            drawing
        }
    }

    /// Fixed 1/60 s steps of the `update` worklet for the time since the last frame.
    private func step(_ runtime: JSXRuntime, time: Double, size: CGSize) {
        let dt = 1.0 / 60
        guard !node.bool("paused") else { clock.last = time; clock.accumulator = 0; return }
        guard let last = clock.last else {
            clock.last = time
            runtime.worklets.update(node, steps: 1, dt: dt, time: time, size: size)
            return
        }
        clock.last = time
        clock.accumulator = min(clock.accumulator + max(time - last, 0), dt * 4)
        let steps = Int((clock.accumulator + 1e-6) / dt)
        clock.accumulator -= Double(steps) * dt
        runtime.worklets.update(node, steps: steps, dt: dt, time: time, size: size)
    }
}

/// A canvas's pixel art: `sprites` ({ name: { palette, pixels | frames } }) and
/// `tilemaps` ({ name: { tiles: [rows], tileSize, legend: { "#": "spriteName" | color } } }),
/// rasterized once per change of the prop.
@MainActor
struct CanvasPixelArt {
    let node: Node
    /// Whose art it is, in the cache. An app's nodes have their own ids; in a widget
    /// extension every gadget's trees share the cache and repeat ids, so it's the art itself.
    private let owner: String

    init(node: Node, byContent: Bool = false) {
        self.node = node
        guard byContent else { owner = "\(node.id)|\(node.version("sprites"))|\(node.version("tilemaps"))"; return }
        let art = [node.props["sprites"], node.props["tilemaps"]].map { $0 ?? NSNull() }
        owner = (try? JSONSerialization.data(withJSONObject: art, options: .sortedKeys)).map { Still.hash(String(decoding: $0, as: UTF8.self)) } ?? "\(node.id)"
    }

    func sprite(_ name: String, frame: Int) -> CGImage? {
        guard let art = (node.props["sprites"] as? [String: Any])?[name] as? [String: Any] else { return nil }
        let frames = PixelArt.frames(art)
        guard !frames.isEmpty else { return nil }
        let index = ((frame % frames.count) + frames.count) % frames.count
        return PixelArt.cached("sprite|\(owner)|\(name)|\(index)") {
            PixelArt.image(rows: frames[index], palette: PixelArt.palette(art["palette"]))
        }
    }

    func tilemap(_ name: String) -> (CGImage, Int)? {
        guard let map = (node.props["tilemaps"] as? [String: Any])?[name] as? [String: Any] else { return nil }
        let rows = (map["tiles"] as? [Any])?.compactMap { $0 as? String } ?? (map["tiles"] as? String)?.split(separator: "\n").map(String.init) ?? []
        let tile = max((map["tileSize"] as? NSNumber)?.intValue ?? 8, 1)
        let legend = map["legend"] as? [String: Any] ?? [:]
        let image = PixelArt.cached("tilemap|\(owner)|\(name)") {
            PixelArt.tilemap(rows: rows, tile: tile, legend: { ch in
                guard let entry = legend[String(ch)] as? String, (node.props["sprites"] as? [String: Any])?[entry] != nil else { return nil }
                return sprite(entry, frame: 0)
            }, colors: { ch in PixelArt.cgColor(legend[String(ch)]) })
        }
        return image.map { ($0, tile) }
    }
}

/// Replays recorded canvas commands (see `context()` in WorkletPrelude).
@MainActor
struct CanvasReplay {
    var context: GraphicsContext
    var imageLoaded: (@MainActor () -> Void)?
    private var saved: [GraphicsContext] = []
    private static var loading: Set<URL> = []
    private let images: ImageLoader
    /// A guest's network check: images from hosts it may not reach aren't drawn.
    private let refusal: ((URL) -> String?)?

    /// The canvas's sprites and tilemaps (`ctx.drawSprite`, `ctx.drawTilemap`).
    var pixelArt: CanvasPixelArt?
    /// false: images are scaled with nearest-neighbor sampling (pixel art).
    var smoothing = true

    init(context: GraphicsContext, images: ImageLoader = .shared, refusal: ((URL) -> String?)? = nil) {
        self.context = context
        self.images = images
        self.refusal = refusal
    }

    mutating func run(_ commands: [Any]) {
        for case let command as [Any] in commands {
            guard let name = command.first as? String else { continue }
            let args = Array(command.dropFirst())
            func number(_ i: Int) -> CGFloat { i < args.count ? CGFloat((args[i] as? NSNumber)?.doubleValue ?? 0) : 0 }
            func string(_ i: Int) -> String? { i < args.count ? args[i] as? String : nil }
            // Shadow and blend mode ride as the last element of drawing commands.
            func effects() -> GraphicsContext {
                var target = context
                guard let fx = command.last as? [String: Any] else { return target }
                if let blend = (fx["blend"] as? String).flatMap(Self.blendMode) { target.blendMode = blend }
                if let shadow = fx["shadow"] as? [Any], shadow.count == 4, let c = color(shadow[0]) {
                    func n(_ i: Int) -> CGFloat { CGFloat((shadow[i] as? NSNumber)?.doubleValue ?? 0) }
                    target.addFilter(.shadow(color: c, radius: n(1) / 2, x: n(2), y: n(3)))
                }
                return target
            }
            switch name {
            case "fill":
                var target = effects()
                target.opacity *= Double(number(2))
                target.fill(Self.path(args.first), with: shading(args[safe: 1]))
            case "stroke":
                var target = effects()
                target.opacity *= Double(number(2))
                let dash = (args[safe: 6] as? [Any] ?? []).compactMap { ($0 as? NSNumber).map { CGFloat($0.doubleValue) } }
                let style = StrokeStyle(lineWidth: number(3), lineCap: lineCap(string(4)), lineJoin: lineJoin(string(5)), dash: dash)
                target.stroke(Self.path(args.first), with: shading(args[safe: 1]), style: style)
            case "clip":
                context.clip(to: Self.path(args.first))
            case "clear":
                var target = context
                target.blendMode = .clear
                target.fill(Path(CGRect(x: number(0), y: number(1), width: number(2), height: number(3))), with: .color(.black))
            case "text":
                var target = effects()
                target.opacity *= Double(number(4))
                let weight = fontWeight(string(6) ?? "regular") ?? .regular
                let text = Text(string(0) ?? "").font(Self.font(family: string(9) ?? "system", size: number(5), weight: weight))
                let resolved = target.resolve(text.foregroundStyle(color(args[safe: 3]) ?? .primary))
                target.draw(resolved, at: CGPoint(x: number(1), y: number(2)), anchor: anchor(align: string(7), baseline: string(8)))
            case "image":
                guard let url = string(0).flatMap(URL.init(string:)), refusal?(url) == nil else { continue }
                var target = effects()
                target.opacity *= Double(number(5))
                let rect = CGRect(x: number(1), y: number(2), width: number(3), height: number(4))
                if let image = images.cached(url) {
                    target.draw(platformImage(image).resizable().interpolation(smoothing ? .high : .none), in: rect)
                } else if !Self.loading.contains(url) {
                    Self.loading.insert(url)
                    let loaded = imageLoaded, images = images
                    Task { @MainActor in
                        _ = try? await images.load(url)
                        Self.loading.remove(url)
                        loaded?()
                    }
                }
            case "symbol":
                var target = effects()
                target.opacity *= Double(number(6))
                let rect = CGRect(x: number(1), y: number(2), width: number(3), height: number(4))
                let image = Image(systemName: string(0) ?? "questionmark").resizable()
                var resolved = target.resolve(image)
                resolved.shading = shading(args[safe: 5])
                target.draw(resolved, in: rect)
            case "sprite":
                // name, frame, x, y, scale, flipX, flipY, rotation (radians), alpha, anchorX, anchorY
                guard let image = pixelArt?.sprite(string(0) ?? "", frame: Int(number(1))) else { continue }
                var target = effects()
                target.opacity *= Double(number(8))
                let scale = number(4) == 0 ? 1 : number(4)
                let w = CGFloat(image.width) * scale, h = CGFloat(image.height) * scale
                target.translateBy(x: number(2), y: number(3))
                if number(7) != 0 { target.rotate(by: .radians(Double(number(7)))) }
                target.scaleBy(x: number(5) != 0 ? -1 : 1, y: number(6) != 0 ? -1 : 1)
                let rect = CGRect(x: -w * number(9), y: -h * number(10), width: w, height: h)
                target.draw(Image(decorative: image, scale: 1).interpolation(.none), in: rect)
            case "tilemap":
                // name, x, y, alpha
                guard let (image, _) = pixelArt?.tilemap(string(0) ?? "") else { continue }
                var target = effects()
                target.opacity *= Double(number(3))
                target.draw(Image(decorative: image, scale: 1).interpolation(.none),
                            in: CGRect(x: number(1), y: number(2), width: CGFloat(image.width), height: CGFloat(image.height)))
            case "ptext":
                // text, x, y, color, alpha, size, align, baseline, shadow, outline
                let text = string(0) ?? ""
                guard let color = PixelArt.cgColor(args[safe: 3]) else { continue }
                let shadow = PixelArt.cgColor(args[safe: 8]), outline = PixelArt.cgColor(args[safe: 9])
                let align = string(6) ?? "start"
                let key = "ptext|\(text)|\(String(describing: args[safe: 3] ?? ""))|\(String(describing: args[safe: 8] ?? ""))|\(String(describing: args[safe: 9] ?? ""))|\(align)"
                let lineAlign = align == "center" ? "center" : align == "end" || align == "right" ? "right" : "left"
                guard let image = PixelArt.cached(key, { PixelArt.text(text, color: color, shadow: shadow, outline: outline, align: lineAlign) }) else { continue }
                var target = effects()
                target.opacity *= Double(number(4))
                let unit = number(5) / 8
                let w = CGFloat(image.width) * unit, h = CGFloat(image.height) * unit
                let pad = outline != nil ? unit : 0
                let a = anchor(align: string(6), baseline: string(7))
                let rect = CGRect(x: number(1) - (w - pad * 2) * a.x - pad, y: number(2) - (h - pad * 2) * a.y - pad, width: w, height: h)
                target.draw(Image(decorative: image, scale: 1).interpolation(.none), in: rect)
            case "save":
                saved.append(context)
            case "restore":
                if let last = saved.popLast() { context = last }
            case "transform":
                context.concatenate(CGAffineTransform(a: number(0), b: number(1), c: number(2), d: number(3), tx: number(4), ty: number(5)))
            default:
                continue
            }
        }
    }

    /// Canvas `globalCompositeOperation` names.
    static func blendMode(_ name: String) -> GraphicsContext.BlendMode? {
        switch name {
        case "multiply": .multiply
        case "screen": .screen
        case "overlay": .overlay
        case "darken": .darken
        case "lighten": .lighten
        case "color-dodge": .colorDodge
        case "color-burn": .colorBurn
        case "hard-light": .hardLight
        case "soft-light": .softLight
        case "difference": .difference
        case "exclusion": .exclusion
        case "hue": .hue
        case "saturation": .saturation
        case "color": .color
        case "luminosity": .luminosity
        case "destination-out": .destinationOut
        case "destination-in": .destinationIn
        case "source-atop": .sourceAtop
        case "destination-over": .destinationOver
        case "xor": .xor
        case "copy": .copy
        case "lighter", "plus-lighter": .plusLighter
        default: nil
        }
    }

    /// One line of text in the system font (`ctx.measureText`).
    /// A canvas font: the system font, its "rounded" / "serif" / "monospaced" designs, or an installed family ("Marker Felt").
    static func font(family: String, size: CGFloat, weight: Font.Weight) -> Font {
        switch family.lowercased() {
        case "system", "pixel", "": .system(size: size, weight: weight)
        case "rounded", "ui-rounded": .system(size: size, weight: weight, design: .rounded)
        case "serif", "ui-serif": .system(size: size, weight: weight, design: .serif)
        case "monospaced", "monospace", "ui-monospace": .system(size: size, weight: weight, design: .monospaced)
        default: .custom(family, size: size).weight(weight)
        }
    }

    nonisolated static func measure(_ text: String, size: Double, weight: String, family: String = "system") -> CGSize {
        #if canImport(UIKit)
        typealias PlatformFont = UIFont
        #else
        typealias PlatformFont = NSFont
        #endif
        let w: PlatformFont.Weight = switch weight {
        case "ultraLight", "100": .ultraLight
        case "thin", "200": .thin
        case "light", "300": .light
        case "medium", "500": .medium
        case "semibold", "600": .semibold
        case "bold", "700": .bold
        case "heavy", "800": .heavy
        case "black", "900": .black
        default: .regular
        }
        var font = PlatformFont.systemFont(ofSize: size, weight: w)
        switch family.lowercased() {
        case "system", "pixel", "", "rounded", "ui-rounded", "serif", "ui-serif", "monospaced", "monospace", "ui-monospace": break
        default: if let custom = PlatformFont(name: family, size: size) { font = custom }
        }
        let bounds = NSAttributedString(string: text, attributes: [.font: font])
            .boundingRect(with: CGSize(width: CGFloat.greatestFiniteMagnitude, height: .greatestFiniteMagnitude),
                          options: [.usesLineFragmentOrigin], context: nil)
        return CGSize(width: ceil(bounds.width), height: ceil(bounds.height))
    }

    /// Flat path data: "M" x y, "L" x y, "Q" cx cy x y, "C" …, "A" x y r a0 a1 ccw,
    /// "E" x y w h (ellipse in a rect), "R" x y w h, "RR" x y w h r, "Z".
    static func path(_ value: Any?) -> Path {
        let items = value as? [Any] ?? []
        var path = Path()
        var i = 0
        func n() -> CGFloat {
            defer { i += 1 }
            return i < items.count ? CGFloat((items[i] as? NSNumber)?.doubleValue ?? 0) : 0
        }
        while i < items.count {
            guard let op = items[i] as? String else { i += 1; continue }
            i += 1
            switch op {
            case "M": path.move(to: CGPoint(x: n(), y: n()))
            case "L":
                let p = CGPoint(x: n(), y: n())
                if path.isEmpty { path.move(to: p) } else { path.addLine(to: p) }
            case "Q":
                let c = CGPoint(x: n(), y: n()), p = CGPoint(x: n(), y: n())
                path.addQuadCurve(to: p, control: c)
            case "C":
                let c1 = CGPoint(x: n(), y: n()), c2 = CGPoint(x: n(), y: n()), p = CGPoint(x: n(), y: n())
                path.addCurve(to: p, control1: c1, control2: c2)
            case "A":
                let center = CGPoint(x: n(), y: n()), r = n(), a0 = n(), a1 = n(), ccw = n() != 0
                // Canvas angles are clockwise on screen (y down), like SwiftUI's `clockwise: false`.
                path.addArc(center: center, radius: r, startAngle: .radians(a0), endAngle: .radians(a1), clockwise: ccw)
            case "E": path.addEllipse(in: CGRect(x: n(), y: n(), width: n(), height: n()))
            case "R": path.addRect(CGRect(x: n(), y: n(), width: n(), height: n()))
            case "RR":
                let rect = CGRect(x: n(), y: n(), width: n(), height: n())
                let r = n()
                path.addRoundedRect(in: rect, cornerSize: CGSize(width: r, height: r), style: .continuous)
            case "Z": path.closeSubpath()
            default: continue
            }
        }
        return path
    }

    private func shading(_ value: Any?) -> GraphicsContext.Shading {
        if let spec = value as? [String: Any], let gradient = spec["gradient"] as? [String: Any] {
            let stops = (gradient["stops"] as? [Any] ?? []).compactMap { item -> Gradient.Stop? in
                guard let pair = item as? [Any], pair.count == 2, let offset = pair[0] as? NSNumber, let c = color(pair[1]) else { return nil }
                return Gradient.Stop(color: c, location: offset.doubleValue)
            }
            let p = (gradient["points"] as? [NSNumber] ?? []).map { CGFloat($0.doubleValue) }
            let g = Gradient(stops: stops)
            if gradient["type"] as? String == "radial", p.count == 4 {
                return .radialGradient(g, center: CGPoint(x: p[0], y: p[1]), startRadius: p[2], endRadius: p[3])
            }
            if p.count == 4 { return .linearGradient(g, startPoint: CGPoint(x: p[0], y: p[1]), endPoint: CGPoint(x: p[2], y: p[3])) }
        }
        return .color(color(value) ?? .primary)
    }

    private func lineCap(_ name: String?) -> CGLineCap {
        switch name {
        case "round": .round
        case "square": .square
        default: .butt
        }
    }

    private func lineJoin(_ name: String?) -> CGLineJoin {
        switch name {
        case "round": .round
        case "bevel": .bevel
        default: .miter
        }
    }

    /// textAlign (start/left, center, end/right) and textBaseline (top,
    /// middle, alphabetic/bottom) as the anchor the text is drawn at.
    private func anchor(align: String?, baseline: String?) -> UnitPoint {
        let x: CGFloat = switch align {
        case "center": 0.5
        case "end", "right": 1
        default: 0
        }
        let y: CGFloat = switch baseline {
        case "top", "hanging": 0
        case "middle": 0.5
        default: 1
        }
        return UnitPoint(x: x, y: y)
    }
}

private extension Array {
    subscript(safe index: Int) -> Element? { indices.contains(index) ? self[index] : nil }
}
