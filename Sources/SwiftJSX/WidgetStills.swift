import CoreGraphics
import CryptoKit
import Foundation
import ImageIO
import SwiftUI
import UniformTypeIdentifiers
import WidgetKit

// Making a widget's tree drawable where nothing runs. iOS stores a widget as
// an archive of its views, and refuses the whole widget over one view it can't
// store: a Metal shader (`effect`) is one. So the host, which can draw anything,
// draws ahead of time what the widget can't:
//
// - a `<Canvas>`'s drawing commands, recorded (`recorded`) and replayed as vectors
// - a view with a shader `effect`, as a picture (`effectStill`), light and dark
// - photos from the network, made small and put in the tree
//
// and a tree drawn without a runtime never uses a shader (`StaticDrawing`).

/// How views draw: live in an app, or from a tree with no runtime.
enum StaticDrawing {
    case live
    /// For a widget's archive: no shaders, no custom text renderers.
    case archived
    /// Offscreen, to learn each effect's size and surroundings.
    case measuring(EffectMeasurements)
    /// Offscreen into a picture: shaders are fine.
    case baking

    var isLive: Bool { if case .live = self { true } else { false } }
}

extension EnvironmentValues {
    @Entry var staticDrawing: StaticDrawing = .live
}

/// What `StaticDrawing.measuring` finds, by node id.
final class EffectMeasurements {
    var sizes: [Int: CGSize] = [:]
    var environments: [Int: EnvironmentValues] = [:]
}

/// Records the size and the environment (font, colors, color scheme) of a view with an effect.
struct MeasureEffect: ViewModifier {
    let id: Int
    let into: EffectMeasurements
    @Environment(\.self) private var environment

    func body(content: Content) -> some View {
        into.environments[id] = environment
        return content.background {
            // Its closure runs while the picture is drawn, with the final size.
            Canvas { context, size in
                into.sizes[id] = size
                // (A canvas that draws nothing may be skipped.)
                context.fill(Path(CGRect(origin: .zero, size: size)), with: .color(.black.opacity(0.001)))
            }
        }
    }
}

/// An `effectStill` in place of the view it's a picture of. The view stays, invisible, for its size.
struct EffectStill: ViewModifier {
    let still: [String: Any]
    let label: String
    @Environment(\.colorScheme) private var colorScheme

    func body(content: Content) -> some View {
        let source = (still[colorScheme == .dark ? "dark" : "light"] ?? still["light"]) as? String
        let bleed = (still["bleed"] as? NSNumber).map { CGFloat($0.doubleValue) } ?? 0
        if let image = source.flatMap(URL.init(string:)).flatMap(ImageLoader.still.cached) {
            content.opacity(0).overlay {
                fullColor(platformImage(image).resizable())
                    .padding(-bleed)
                    .accessibilityLabel(label)
                    .accessibilityHidden(label.isEmpty)
            }
        } else {
            content
        }
    }
}

/// A picture that keeps its colors on a tinted Home Screen, where iOS otherwise
/// draws an opaque one as a blank rectangle.
func fullColor(_ image: Image) -> some View {
    image.widgetAccentedRenderingMode(.fullColor)
}

// MARK: - Recording canvases and photos (with the runtime)

extension JSXRuntime {
    /// What each `<Canvas>` draws at its size in `size`, as its `recorded` prop.
    func recordCanvases(in size: CGSize) -> [Int: JSONValue] {
        func hasCanvas(_ node: Node) -> Bool { node.type == "Canvas" || node.children.contains(where: hasCanvas) }
        guard hasCanvas(tree.root) else { return [:] }
        recordedCanvases = [:]
        defer { recordedCanvases = nil }
        _ = renderImage(size: size, scale: 1)
        return (recordedCanvases ?? [:]).mapValues { canvas in
            .object(["width": .number(canvas.size.width), "height": .number(canvas.size.height),
                     "commands": JSONValue(any: canvas.commands).finite])
        }
    }

    /// The photos `tree` shows that a widget couldn't load, as small `data:` URLs by their URL.
    func inlinePhotos(of tree: ViewTreeNode, timeout: Duration = .seconds(6)) async -> [String: String] {
        var urls: [String] = []
        func add(_ value: JSONValue?) {
            guard case .string(let url)? = value, !urls.contains(url),
                  !url.hasPrefix("data:") || url.utf8.count > ImageLoader.inlineDataLimit / 2 else { return }
            urls.append(url)
        }
        for node in tree.all(where: { $0.type == "Image" || $0.type == "Canvas" }) {
            if node.type == "Image" { add(node.props["src"]) }
            guard case .object(let recorded)? = node.props["recorded"], case .array(let commands)? = recorded["commands"] else { continue }
            for case .array(let command) in commands where command.first == .string("image") && command.count > 1 { add(command[1]) }
        }
        let wanted = urls.prefix(8).compactMap { text in
            URL(string: text).flatMap { loadRefusal($0) == nil ? (text, $0) : nil }
        }
        guard !wanted.isEmpty else { return [:] }
        let loader = images
        return await withTaskGroup(of: (String, String?)?.self) { group in
            for (text, url) in wanted {
                group.addTask {
                    guard let image = try? await loader.load(url), let picture = Still.cgImage(image) else { return (text, nil) }
                    return (text, Still.dataURL(picture, maxPixels: Still.photoPixels))
                }
            }
            group.addTask { try? await Task.sleep(for: timeout); return nil }
            var result: [String: String] = [:]
            var left = wanted.count
            while left > 0, let next = await group.next() {
                guard let (text, data) = next else { break }
                left -= 1
                if let data { result[text] = data }
            }
            group.cancelAll()
            return result
        }
    }
}

extension JSONValue {
    /// Without NaN and infinities, which JSON can't hold (one would lose the whole timeline).
    var finite: JSONValue {
        switch self {
        case .number(let n): n.isFinite ? self : .number(0)
        case .array(let a): .array(a.map(\.finite))
        case .object(let o): .object(o.mapValues(\.finite))
        default: self
        }
    }

    /// With `change` made to every string in it.
    func mapStrings(_ change: (String) -> String) -> JSONValue {
        switch self {
        case .string(let s): .string(change(s))
        case .array(let a): .array(a.map { $0.mapStrings(change) })
        case .object(let o): .object(o.mapValues { $0.mapStrings(change) })
        default: self
        }
    }
}

extension ViewTreeNode {
    /// With `change` made to every node, parents first.
    func mapNodes(_ change: (inout ViewTreeNode) -> Void) -> ViewTreeNode {
        var copy = self
        change(&copy)
        copy.children = copy.children.map { $0.mapNodes(change) }
        return copy
    }
}

// MARK: - Pictures

enum Still {
    /// A photo's longest side, in pixels.
    static let photoPixels = 640
    /// All of a timeline's effect pictures, decoded: about 8 MB (an extension gets 30 for everything).
    static let pixelBudget = 2_000_000

    static func cgImage(_ image: PlatformImage) -> CGImage? {
        #if canImport(UIKit)
        // Upright, whatever way the camera was held.
        if image.imageOrientation != .up {
            let format = UIGraphicsImageRendererFormat()
            format.scale = 1
            return UIGraphicsImageRenderer(size: image.size, format: format).image { _ in image.draw(in: CGRect(origin: .zero, size: image.size)) }.cgImage
        }
        return image.cgImage
        #else
        return image.cgImage(forProposedRect: nil, context: nil, hints: nil)
        #endif
    }

    /// `image` as a `data:` URL, at most `maxPixels` on its longest side: JPEG
    /// when it's opaque, else HEIC (it keeps transparency, and is far smaller than PNG).
    static func dataURL(_ image: CGImage, maxPixels: Int? = nil) -> String? {
        var picture = image
        let scale = maxPixels.map { min(1, Double($0) / Double(max(image.width, image.height))) } ?? 1
        let width = max(1, Int(Double(image.width) * scale)), height = max(1, Int(Double(image.height) * scale))
        guard let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
                                      space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        context.interpolationQuality = .high
        context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        var opaque = false
        if let bytes = context.data?.assumingMemoryBound(to: UInt8.self) {
            opaque = true
            let row = context.bytesPerRow
            search: for y in 0..<height {
                for x in 0..<width where bytes[y * row + x * 4 + 3] < 255 { opaque = false; break search }
            }
        }
        if let drawn = context.makeImage() { picture = drawn }
        let types: [(UTType, String)] = opaque ? [(.jpeg, "jpeg")] : [(.heic, "heic"), (.png, "png")]
        for (type, name) in types {
            let data = NSMutableData()
            guard let destination = CGImageDestinationCreateWithData(data, type.identifier as CFString, 1, nil) else { continue }
            CGImageDestinationAddImage(destination, picture, [kCGImageDestinationLossyCompressionQuality: 0.85] as CFDictionary)
            if CGImageDestinationFinalize(destination) { return "data:image/\(name);base64," + (data as Data).base64EncodedString() }
        }
        return nil
    }

    static func hash(_ text: String) -> String {
        SHA256.hash(data: Data(text.utf8)).prefix(12).map { String(format: "%02x", $0) }.joined()
    }
}

// MARK: - Effects as pictures (from the tree)

extension WidgetTimeline {
    /// Where a widget's contents sit: iOS's margins, about this wide on every side.
    public static let margin = 16.0
    static let reference = "still:"

    /// Draws each view with a shader `effect` into a picture, for the extension,
    /// which can't run shaders. Views with a button or a ticking date inside
    /// stay views (a picture would freeze them) and lose the effect.
    /// - `previous`: the timeline this one replaces. Pictures of the same thing are kept.
    /// - `draws`: false in the background, where iOS doesn't let an app use the GPU
    ///   (`needsPictures` then says whether any is missing).
    @MainActor
    public mutating func bakeEffects(width: Double, height: Double, reusing previous: WidgetTimeline? = nil, draws: Bool = true) {
        var made: [String: String] = [:]
        var pixels = 0
        /// The tree with its stills, for one entry's contents or background.
        func baked(_ tree: ViewTreeNode, _ size: CGSize) -> ViewTreeNode {
            var targets: [(id: Int, key: String, node: ViewTreeNode)] = []
            func find(_ node: ViewTreeNode, _ around: String) {
                if EffectBaker.usesShader(node), EffectBaker.canBake(node) {
                    targets.append((node.id, Still.hash(around + EffectBaker.signature(node)), node))
                    return
                }
                let inside = around + EffectBaker.signature(node, children: false)
                for (index, child) in node.children.enumerated() { find(child, inside + "/\(index)") }
            }
            find(tree, "\(size)")
            guard !targets.isEmpty else { return tree }
            func known(_ key: String) -> String? { made[key] ?? previous?.images?[key] }
            func source(_ key: String, _ scheme: ColorScheme) -> String { key + (scheme == .dark ? "d" : "l") }
            for scheme in [ColorScheme.light, .dark] {
                let missing = targets.filter { known(source($0.key, scheme)) == nil }
                guard !missing.isEmpty else { continue }
                guard draws else { needsPictures = true; continue }
                let found = EffectBaker.measure(tree, size: size, colorScheme: scheme)
                for target in missing where pixels < Still.pixelBudget {
                    guard let picture = EffectBaker.draw(target.node, found, colorScheme: scheme), let url = Still.dataURL(picture) else { continue }
                    // The same in light and dark is decoded once.
                    if !made.values.contains(url) { pixels += picture.width * picture.height }
                    made[source(target.key, scheme)] = url
                }
            }
            var stills: [Int: JSONValue] = [:]
            for target in targets {
                guard let light = known(source(target.key, .light)) else { continue }
                made[source(target.key, .light)] = light
                var still: [String: JSONValue] = ["light": .string(Self.reference + source(target.key, .light)),
                                                  "bleed": .number(EffectBaker.bleed(target.node))]
                if let dark = known(source(target.key, .dark)) {
                    made[source(target.key, .dark)] = dark
                    still["dark"] = .string(Self.reference + source(target.key, .dark))
                }
                stills[target.id] = .object(still)
            }
            return tree.mapNodes { node in if let still = stills[node.id] { node.props["effectStill"] = still } }
        }
        for index in entries.indices {
            let inset = entries[index].margins == false ? 0 : Self.margin * 2
            entries[index].tree = baked(entries[index].tree, CGSize(width: width - inset, height: height - inset))
            entries[index].background = entries[index].background.map { baked($0, CGSize(width: width, height: height)) }
        }
        images = (images ?? [:]).merging(made) { _, new in new }
        shareImages()
    }

    /// Moves pictures out of the trees into `images`, so one that's in every entry is stored once.
    mutating func shareImages() {
        var shared = images ?? [:]
        func move(_ tree: ViewTreeNode) -> ViewTreeNode {
            tree.mapNodes { node in
                node.props = node.props.mapValues { $0.mapStrings { text in
                    guard text.utf8.count > 512, text.hasPrefix("data:image/") else { return text }
                    let key = Still.hash(text)
                    shared[key] = text
                    return Self.reference + key
                } }
            }
        }
        for index in entries.indices {
            entries[index].tree = move(entries[index].tree)
            entries[index].background = entries[index].background.map(move)
        }
        images = shared.isEmpty ? nil : shared
    }
}

@MainActor
enum EffectBaker {
    /// The effects that aren't shaders: they're drawn by the widget itself.
    nonisolated static let plain: Set<String> = ["glow"]

    static func usesShader(_ node: ViewTreeNode) -> Bool {
        guard let effect = node.props["effect"] else { return false }
        return EffectModifier.specs(effect.propValue).keys.contains { !plain.contains($0) }
    }

    static func canBake(_ node: ViewTreeNode) -> Bool {
        node.all(where: { $0.props["intent"] != nil || ($0.type == "Text" && $0.props["dateStyle"] != nil) }).isEmpty
    }

    /// Room around the view for effects that draw outside it.
    static func bleed(_ node: ViewTreeNode) -> Double {
        let specs = EffectModifier.specs(node.props["effect"]?.propValue)
        func number(_ type: String, _ key: String, _ fallback: Double) -> Double {
            specs[type].map { ($0[key] as? NSNumber)?.doubleValue ?? fallback } ?? 0
        }
        let most = max(abs(number("wave", "amplitude", 6)), abs(number("ripple", "amplitude", 12)), number("sketch", "amount", 1.5) * 2,
                       abs(number("chromatic", "offset", 4)), number("bloom", "radius", 10))
        return min(40, most.rounded(.up))
    }

    /// What a view looks like, as text: its type and props (and what's inside), without ids.
    static func signature(_ node: ViewTreeNode, children: Bool = true) -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        let props = (try? encoder.encode(node.props)).map { String(decoding: $0, as: UTF8.self) } ?? ""
        return node.type + (node.text ?? "") + props + (children ? "[" + node.children.map { signature($0) }.joined(separator: ",") + "]" : "")
    }

    static func measure(_ tree: ViewTreeNode, size: CGSize, colorScheme: ColorScheme) -> EffectMeasurements {
        let found = EffectMeasurements()
        _ = image(StaticTreeView(tree, drawing: .measuring(found))
            .frame(width: size.width, height: size.height)
            .environment(\.colorScheme, colorScheme), scale: 1)
        return found
    }

    /// Props that act on the finished view, outside its effect: the widget applies those to the picture.
    static let outside: Set<String> = [
        "shadow", "opacity", "hidden", "blur", "fixedSize", "zIndex", "layoutPriority", "position", "offset", "scale", "scaleX", "scaleY",
        "rotation", "rotation3D", "rotateX", "rotateY", "perspective", "keyframes", "initial", "transition", "redacted", "blendMode",
        "matchedId", "transitionSource", "animatedStyle", "relativeWidth", "relativeHeight", "aspectRatio",
    ]

    static func draw(_ node: ViewTreeNode, _ found: EffectMeasurements, colorScheme: ColorScheme) -> CGImage? {
        guard let size = found.sizes[node.id], var environment = found.environments[node.id], size.width >= 1, size.height >= 1 else { return nil }
        var alone = node
        for prop in outside { alone.props[prop] = nil }
        if case .array(let list)? = alone.props["effect"] {
            alone.props["effect"] = .array(list.filter { spec in
                guard case .object(let o) = spec, case .string(let type)? = o["type"] else { return false }
                return !plain.contains(type)
            })
        }
        let scale: CGFloat = max(size.width, size.height) <= 200 ? 3 : 2
        environment.displayScale = scale
        let bleed = bleed(node)
        return image(NodeView(node: Node.rebuilt(from: alone))
            .frame(width: size.width, height: size.height)
            .padding(bleed)
            .environment(\.staticDrawing, .baking)
            .environment(\.self, environment), scale: scale)
    }

    private static func image(_ view: some View, scale: CGFloat) -> CGImage? {
        let renderer = ImageRenderer(content: view)
        renderer.scale = scale
        return renderer.cgImage
    }
}
