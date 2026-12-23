import SwiftUI
#if canImport(UIKit)
import UIKit
#elseif canImport(AppKit)
import AppKit
#endif

// What an app shows, as data and as pictures: the view tree (for widgets,
// tests, and the agent's `view_tree` tool), a headless render of a bundle
// to that tree, and screenshots (the agent's `screenshot` tool).

/// A JSON value (a prop).
public enum JSONValue: Codable, Sendable, Hashable {
    case null
    case bool(Bool)
    case number(Double)
    case string(String)
    case array([JSONValue])
    case object([String: JSONValue])

    /// A date (a chart's `x`) is text with this before it, so a tree drawn from data
    /// (a widget) has a date again and not its description.
    static let dateMark = "date:"
    static let dateFormat = Date.ISO8601FormatStyle(includingFractionalSeconds: true)

    /// A JSON value from Foundation's (`JSONSerialization`'s) types.
    public init(any value: Any?) { self.init(value) }

    /// As Foundation types (for `JSONSerialization`).
    public var any: Any {
        switch self {
        case .null: NSNull()
        case .bool(let b): b
        case .number(let n): n == n.rounded() && abs(n) < 9e15 ? NSNumber(value: Int64(n)) : NSNumber(value: n)
        case .string(let s): s
        case .array(let a): a.map(\.any)
        case .object(let o): o.mapValues(\.any)
        }
    }

    init(_ value: Any?) {
        switch value {
        case nil, is NSNull: self = .null
        case let number as NSNumber:
            self = CFGetTypeID(number) == CFBooleanGetTypeID() ? .bool(number.boolValue) : .number(number.doubleValue)
        case let string as String: self = .string(string)
        case let array as [Any]: self = .array(array.map { JSONValue($0) })
        case let dict as [String: Any]:
            // Worklets travel as code plus captured values: just say what it is.
            self = dict["__worklet"] != nil ? .string("worklet") : .object(dict.mapValues { JSONValue($0) })
        case let date as Date: self = .string(Self.dateMark + date.formatted(Self.dateFormat))
        default: self = .string(String(describing: value!))
        }
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        if container.decodeNil() { self = .null }
        else if let b = try? container.decode(Bool.self) { self = .bool(b) }
        else if let n = try? container.decode(Double.self) { self = .number(n) }
        else if let s = try? container.decode(String.self) { self = .string(s) }
        else if let a = try? container.decode([JSONValue].self) { self = .array(a) }
        else { self = .object(try container.decode([String: JSONValue].self)) }
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        switch self {
        case .null: try container.encodeNil()
        case .bool(let b): try container.encode(b)
        case .number(let n): try container.encode(n)
        case .string(let s): try container.encode(s)
        case .array(let a): try container.encode(a)
        case .object(let o): try container.encode(o)
        }
    }

    /// Compact JS-like text (`"a"`, `3`, `{x: 1}`).
    var short: String {
        switch self {
        case .null: "null"
        case .bool(let b): "\(b)"
        case .number(let n): n == n.rounded() && abs(n) < 1e15 ? String(Int(n)) : String(format: "%g", n)
        case .string(let s): "\"\(s.count > 60 ? s.prefix(57) + "…" : Substring(s))\""
        case .array(let a): "[" + a.prefix(6).map(\.short).joined(separator: ", ") + (a.count > 6 ? ", …" : "") + "]"
        case .object(let o): "{" + o.keys.sorted().prefix(6).map { "\($0): \(o[$0]!.short)" }.joined(separator: ", ") + (o.count > 6 ? ", …" : "") + "}"
        }
    }
}

/// One node of a rendered app, as data: what a widget draws, and what the
/// agent reads to see the screen. Event handlers show as `onPress: true`.
public struct ViewTreeNode: Codable, Sendable, Equatable {
    public var id: Int
    public var type: String
    /// Text content (`#text` nodes, and a `<Text>`'s strings joined).
    public var text: String?
    public var props: [String: JSONValue]
    /// Where it was laid out (window coordinates, points), when the runtime
    /// records frames (`JSXRuntime(…, recordsFrames: true)`) and it's on screen.
    public var frame: Frame?
    public var children: [ViewTreeNode]

    public struct Frame: Codable, Sendable, Equatable {
        public var x, y, width, height: Double
    }

    /// An indented outline, one node per line, for a model to read:
    ///
    ///     VStack #2 [0,0 390x844]
    ///       Text #3 "count 0"
    ///       Button #5 title="tap" onPress
    public func outline(maxDepth: Int = 64) -> String {
        var lines: [String] = []
        func visit(_ node: ViewTreeNode, _ depth: Int) {
            guard depth <= maxDepth else { return }
            if node.type == "#text" {
                lines.append(String(repeating: "  ", count: depth) + JSONValue.string(node.text ?? "").short)
                return
            }
            var line = String(repeating: "  ", count: depth) + "\(node.type) #\(node.id)"
            if let frame = node.frame {
                line += " [\(Int(frame.x)),\(Int(frame.y)) \(Int(frame.width))x\(Int(frame.height))]"
            }
            if node.type == "Text", let text = node.text { line += " " + JSONValue.string(text).short }
            let handlers = node.props.filter { $0.key.hasPrefix("on") && $0.value == .bool(true) }.keys.sorted()
            for key in node.props.keys.sorted() where !handlers.contains(key) && !Self.hiddenProps.contains(key) {
                line += " \(key)=\(node.props[key]!.short)"
            }
            if !handlers.isEmpty { line += " " + handlers.joined(separator: " ") }
            lines.append(line)
            // A Text's own strings are already on its line.
            for child in node.children where !(node.type == "Text" && child.type == "#text") { visit(child, depth + 1) }
        }
        visit(self, 0)
        return lines.joined(separator: "\n")
    }

    /// Props too noisy for the outline (still in the JSON).
    static let hiddenProps: Set<String> = ["children", "style", "animatedStyle", "recorded", "effectStill"]

    /// All the text in this subtree, in order.
    public var allText: [String] {
        (text.map { [$0] } ?? []) + children.flatMap { child in
            type == "Text" && child.type == "#text" ? [] : child.allText
        }
    }

    /// The nodes in this subtree (this one included) that match, in order.
    public func all(where match: (ViewTreeNode) -> Bool) -> [ViewTreeNode] {
        (match(self) ? [self] : []) + children.flatMap { $0.all(where: match) }
    }
}

extension Node {
    /// This node and its subtree as data.
    func snapshot() -> ViewTreeNode {
        var values: [String: JSONValue] = [:]
        for (key, value) in mergedProps where !key.hasPrefix("__") {
            values[key] = JSONValue(value)
        }
        let text: String? = type == "#text" ? self.text : type == "Text" ? textContent : nil
        let frame = inspectedFrame.map { ViewTreeNode.Frame(x: $0.minX, y: $0.minY, width: $0.width, height: $0.height) }
        return ViewTreeNode(id: id, type: type, text: text, props: values, frame: frame, children: children.map { $0.snapshot() })
    }

    /// `props` with animated-style overrides applied.
    private var mergedProps: [String: Any] {
        props.merging(animatedProps) { _, animated in animated }
    }
}

extension JSXRuntime {
    /// What the app shows now, as data (no window needed).
    public func viewTree() -> ViewTreeNode {
        tree.root.snapshot()
    }

    /// Loads `app` in a fresh runtime with no window, waits until it has
    /// rendered and gone quiet (no commit for `settle`), and returns what it
    /// rendered. For widgets, share previews and tests. Throws if the app
    /// reports an error or renders nothing within `timeout`.
    /// `sceneSnapshots`: for places where nothing runs (widgets), this big. Draws
    /// each `<Scene3D>` offscreen at its frame (or this size) into its `snapshot`
    /// prop, records what each `<Canvas>` draws, and puts photos in the tree.
    public static func renderHeadless(app: String, guest: GuestPolicy? = nil, settle: Duration = .milliseconds(150),
                                      timeout: Duration = .seconds(5), sceneSnapshots: CGSize? = nil) async throws -> ViewTreeNode {
        let runtime = guest.map { JSXRuntime(guest: $0) } ?? JSXRuntime()
        defer { runtime.close() }
        runtime.load(app: app)
        let deadline = ContinuousClock.now + timeout
        while ContinuousClock.now < deadline {
            if let error = runtime.error { throw HeadlessRenderError.appError(error) }
            if let last = runtime.lastCommit, last.duration(to: .now) >= settle {
                guard let size = sceneSnapshots else { return runtime.viewTree() }
                return await runtime.stillTree(size: size)
            }
            try await Task.sleep(for: .milliseconds(10))
        }
        throw runtime.lastCommit == nil ? HeadlessRenderError.nothingRendered : HeadlessRenderError.neverSettled
    }

    /// What the app shows now, as data that draws with no runtime and no network.
    private func stillTree(size: CGSize) async -> ViewTreeNode {
        let scenes = await sceneSnapshots(fallback: size)
        stillScenes = scenes
        defer { stillScenes = [:] }
        let canvases = recordCanvases(in: size)
        let tree = viewTree().withSnapshots(scenes).mapNodes { node in
            if let recorded = canvases[node.id] { node.props["recorded"] = recorded }
        }
        let photos = await inlinePhotos(of: tree)
        guard !photos.isEmpty else { return tree }
        return tree.mapNodes { node in
            guard node.type == "Image" || node.type == "Canvas" else { return }
            node.props = node.props.mapValues { $0.mapStrings { photos[$0] ?? $0 } }
        }
    }

    /// Draws the app offscreen at `size` with SwiftUI's `ImageRenderer` (no
    /// window needed). Views backed by UIKit/AppKit (lists, scroll views,
    /// text fields, maps) draw as placeholders this way: for what's really on
    /// screen use `screenshot()`.
    public func renderImage(size: CGSize, scale: CGFloat = 2, colorScheme: ColorScheme = .light) -> CGImage? {
        let renderer = ImageRenderer(content: AnyView(ReactView(runtime: self)
            .frame(width: size.width, height: size.height)
            .environment(\.colorScheme, colorScheme)
            .background(colorScheme == .dark ? Color.black : Color.white)))
        renderer.scale = scale
        let image = renderer.cgImage
        // Take the app's views down inside a render pass before the renderer
        // goes. Released with them still in its graph, SwiftUI removes them
        // outside any update, and a view with an appear effect inside a
        // list, scroll or text field view then hits a fatal error ("no
        // current update to enqueue action to"), taking the process down.
        renderer.content = AnyView(EmptyView())
        _ = renderer.cgImage
        return image
    }

    /// A PNG of the app as it is on screen now (sheets and alerts it presents
    /// included), from the window its `ReactView` is in. Nil when it isn't in
    /// a window.
    public func screenshot(scale: CGFloat? = nil) -> Data? {
        #if canImport(UIKit)
        guard let view = hostView, let window = view.window else { return nil }
        let frame = view.convert(view.bounds, to: window)
        let format = UIGraphicsImageRendererFormat()
        format.scale = scale ?? window.screen.scale
        let image = UIGraphicsImageRenderer(bounds: frame, format: format).image { _ in
            window.drawHierarchy(in: window.bounds, afterScreenUpdates: false)
        }
        return image.pngData()
        #elseif canImport(AppKit)
        guard let view = hostView, let content = view.window?.contentView else { return nil }
        let frame = view.convert(view.bounds, to: content)
        guard let rep = content.bitmapImageRepForCachingDisplay(in: frame) else { return nil }
        content.cacheDisplay(in: frame, to: rep)
        return rep.representation(using: .png, properties: [:])
        #endif
    }
}

public enum HeadlessRenderError: Error, CustomStringConvertible {
    case appError(String)
    case nothingRendered
    case neverSettled

    public var description: String {
        switch self {
        case .appError(let message): "The app failed: \(message)"
        case .nothingRendered: "The app didn't render anything in time."
        case .neverSettled: "The app kept re-rendering (an animation or a timer?) and never settled."
        }
    }
}

// MARK: Finding the ReactView's platform view (for screenshots)

#if canImport(UIKit)
/// Sits behind a `ReactView` and tells its runtime which UIView it's in.
struct HostViewAnchor: UIViewRepresentable {
    let runtime: JSXRuntime
    func makeUIView(context: Context) -> UIView {
        let view = UIView()
        view.isUserInteractionEnabled = false
        runtime.hostView = view
        return view
    }
    func updateUIView(_ view: UIView, context: Context) { runtime.hostView = view }
}
#elseif canImport(AppKit)
struct HostViewAnchor: NSViewRepresentable {
    let runtime: JSXRuntime
    func makeNSView(context: Context) -> NSView {
        let view = NSView()
        runtime.hostView = view
        return view
    }
    func updateNSView(_ view: NSView, context: Context) { runtime.hostView = view }
}
#endif

/// Records a node's frame for `viewTree()` (runtimes with `recordsFrames`).
struct FrameRecorder: ViewModifier {
    let node: Node
    func body(content: Content) -> some View {
        content.onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { node.inspectedFrame = $0 }
    }
}
