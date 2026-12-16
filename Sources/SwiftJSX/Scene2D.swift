import ImageIO
import Metal
import SpriteKit
import SwiftUI
import UniformTypeIdentifiers

// <Scene2D>: a SpriteKit scene described in JSX, for 2D games and toys.
// Points from the top-left with y going down (like the rest of the UI);
// rotation in degrees clockwise. Physics moves bodies between React renders,
// so a body's `position` prop only places it (again when the prop changes).

/// A 2D scene model in the runtime's weak list.
@MainActor
final class Scene2DBox: NSObject {
    weak var model: Scene2DModel?
    init(_ model: Scene2DModel) { self.model = model }
}

@MainActor
final class Scene2DModel {
    let scene: GameScene
    private(set) var entries: [Int: Entry] = [:]
    private var byNode: [ObjectIdentifier: Int] = [:]
    private weak var node: Node?
    private(set) weak var runtime: JSXRuntime?
    private var scheduled = false
    private var sceneKey = ""
    private lazy var box = Scene2DBox(self)
    /// Textures by what they show (emoji, symbol, shape), shared between sprites.
    private var textures: [String: SKTexture] = [:]
    /// Sprites being dragged (`draggable`): node id → (finger offset, last points and times).
    var dragging: (id: Int, offset: CGPoint, samples: [(CGPoint, TimeInterval)])?
    private(set) var syncs = 0

    final class Entry {
        let sprite: SKNode
        var textureKey = ""
        var transformKey = ""
        var physicsKey = ""
        var velocityKey = ""
        var particlesKey = ""
        var labelKey = ""
        var animationKey = ""
        var tileKey = ""
        /// Art frames (pixel art), for `frame` / `fps` / controller animations.
        var frames: [SKTexture] = []
        /// A built-in controller (`control`), stepped every frame.
        var control: Controller2D?
        init(_ sprite: SKNode) { self.sprite = sprite }
    }

    init() {
        scene = GameScene(size: CGSize(width: 390, height: 600))
        scene.model = self
    }

    func attach(_ node: Node, runtime: JSXRuntime?) {
        self.node = node
        self.runtime = runtime
        runtime?.scenes2D.add(box)
        sync()
    }

    func detach() { node = nil }

    func nodeID(for sprite: SKNode) -> Int? {
        var current: SKNode? = sprite
        while let n = current {
            if let id = byNode[ObjectIdentifier(n)] { return id }
            current = n.parent
        }
        return nil
    }

    func sprite(for id: Int) -> SKNode? { entries[id]?.sprite }

    // MARK: Coordinates (top-left, y down ⇄ SpriteKit's y up with the anchor at the top-left)

    static func point(_ value: Any?) -> CGPoint? {
        guard let array = value as? [Any], array.count >= 2, let x = float(array[0]), let y = float(array[1]) else { return nil }
        return CGPoint(x: CGFloat(x), y: -CGFloat(y))
    }

    static func vector(_ value: Any?) -> CGVector? {
        point(value).map { CGVector(dx: $0.x, dy: $0.y) }
    }

    static func js(_ point: CGPoint) -> [Double] { [Double(point.x), Double(-point.y)] }
    static func js(_ vector: CGVector) -> [Double] { [Double(vector.dx), Double(-vector.dy)] }

    // MARK: Following the nodes

    func sync() {
        guard let node else { return }
        syncs += 1
        withObservationTracking {
            var seen: Set<Int> = []
            // Before the children: pixel art and tiles are sized by it.
            scene.pixelScale = CGFloat(node.double("pixelScale") ?? 3)
                apply(children: node.children, to: scene.world, seen: &seen)
            for (id, entry) in entries where !seen.contains(id) {
                entry.sprite.removeFromParent()
                byNode[ObjectIdentifier(entry.sprite)] = nil
                entries[id] = nil
            }
            applyScene(node)
        } onChange: { [weak self] in
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    guard let self, !self.scheduled else { return }
                    self.scheduled = true
                    DispatchQueue.main.async {
                        MainActor.assumeIsolated {
                            self.scheduled = false
                            self.sync()
                        }
                    }
                }
            }
        }
    }

    static let spriteTypes: Set<String> = ["Sprite", "Shape2D", "Label2D", "Particles2D", "Group2D", "TileMap2D"]

    private func apply(children: [Node], to parent: SKNode, seen: inout Set<Int>) {
        for child in children where Self.spriteTypes.contains(child.type) {
            seen.insert(child.id)
            let entry = entries[child.id] ?? make(child)
            if entry.sprite.parent !== parent {
                entry.sprite.removeFromParent()
                parent.addChild(entry.sprite)
            }
            update(entry, child)
            if child.type == "Group2D" { apply(children: child.children, to: entry.sprite, seen: &seen) }
        }
    }

    private func make(_ node: Node) -> Entry {
        let sprite: SKNode
        switch node.type {
        case "Sprite", "Shape2D": sprite = SKSpriteNode()
        case "Label2D": sprite = SKLabelNode()
        case "Particles2D": sprite = SKEmitterNode()
        case "TileMap2D": sprite = SKSpriteNode()
        default: sprite = SKNode()
        }
        let entry = Entry(sprite)
        entries[node.id] = entry
        byNode[ObjectIdentifier(sprite)] = node.id
        return entry
    }

    private func applyScene(_ node: Node) {
        let gravity = Self.vector(node.prop("gravity")) ?? CGVector(dx: 0, dy: -9.8)
        scene.physicsWorld.gravity = gravity
        scene.physicsWorld.speed = CGFloat(node.double("speed") ?? 1)
        scene.isPaused = node.bool("paused")
        scene.edges = node.string("bounds") ?? "none"
        let camera = node.dict("camera") ?? [:]
        scene.follow = camera["follow"] as? String
        scene.zoom = CGFloat(max(float(camera["zoom"]) ?? 1, 0.05))
        scene.cameraPoint = Self.point(camera["position"])
        scene.wantsContacts = true
        let key = Self.key(scene.edges, scene.zoom, camera["position"])
        if key != sceneKey { sceneKey = key; scene.layout() }
        // Juice: a new `shake` / `hitStop` value fires it.
        let shake = node.prop("shake")
        let shakeTrigger = (shake as? [String: Any])?["trigger"] ?? shake
        let shakeKey = Self.key(shakeTrigger)
        if shakeKey != lastShake {
            if !lastShake.isEmpty, shakeTrigger != nil, !(shakeTrigger is NSNull) {
                let spec = shake as? [String: Any] ?? [:]
                scene.shake(amount: CGFloat(float(spec["amount"]) ?? 8), duration: Double(float(spec["duration"]) ?? 0.3))
            }
            lastShake = shakeKey
        }
        let stop = node.prop("hitStop")
        let stopTrigger = (stop as? [String: Any])?["trigger"] ?? stop
        let stopKey = Self.key(stopTrigger)
        if stopKey != lastHitStop {
            if !lastHitStop.isEmpty, stopTrigger != nil, !(stopTrigger is NSNull) {
                scene.freeze(for: Double(float((stop as? [String: Any])?["duration"]) ?? 0.07))
            }
            lastHitStop = stopKey
        }
        let postKey = Self.key(node.prop("post"))
        if postKey != self.postKey {
            self.postKey = postKey
            scene.setPost(node.prop("post"))
        }
    }

    private var lastShake = "", lastHitStop = "", postKey = ""

    private func update(_ entry: Entry, _ node: Node) {
        let sprite = entry.sprite
        sprite.name = node.string("name")
        let transformKey = Self.key(node.prop("position"), node.prop("rotation"), node.prop("scale"))
        if transformKey != entry.transformKey {
            entry.transformKey = transformKey
            sprite.position = Self.point(node.prop("position")) ?? .zero
            sprite.zRotation = -CGFloat(node.double("rotation") ?? 0) * .pi / 180
            sprite.setScale(CGFloat(node.double("scale") ?? 1))
        }
        sprite.alpha = CGFloat(node.double("opacity") ?? 1)
        sprite.zPosition = CGFloat(node.double("zIndex") ?? 0)
        sprite.isHidden = (node.prop("visible") as? Bool) == false
        switch node.type {
        case "Sprite", "Shape2D":
            if let sprite = sprite as? SKSpriteNode { applyLook(entry, sprite, node) }
        case "Label2D":
            if let label = sprite as? SKLabelNode { applyLabel(entry, label, node) }
        case "Particles2D":
            if let emitter = sprite as? SKEmitterNode { applyParticles(entry, emitter, node) }
        case "TileMap2D":
            if let map = sprite as? SKSpriteNode { applyTileMap(entry, map, node) }
        default: break
        }
        if node.type == "Sprite" { applyAnimation(entry, node) }
        if node.has("control") {
            if entry.control == nil { entry.control = Controller2D(id: node.id) }
            entry.control?.configure(node.prop("control"))
        } else {
            entry.control = nil
        }
        let physicsKey = Self.key(node.prop("physics"), entry.textureKey, node.prop("onContact"), node.has("control"))
        if node.type != "TileMap2D", physicsKey != entry.physicsKey {
            entry.physicsKey = physicsKey
            applyPhysics(sprite, node)
        }
        let velocityKey = Self.key(node.prop("velocity"))
        if velocityKey != entry.velocityKey {
            entry.velocityKey = velocityKey
            if let velocity = Self.vector(node.prop("velocity")) { sprite.physicsBody?.velocity = velocity }
        }
    }

    // MARK: Looks

    /// The size a sprite is drawn at: `size` (one number or [w, h]).
    static func size(_ node: Node, default fallback: CGFloat = 40) -> CGSize {
        if let array = node.prop("size") as? [Any], array.count >= 2, let w = float(array[0]), let h = float(array[1]) {
            return CGSize(width: CGFloat(w), height: CGFloat(h))
        }
        let side = node.cgFloat("size") ?? node.cgFloat("radius").map { $0 * 2 } ?? fallback
        return CGSize(width: side, height: side)
    }

    /// A sprite's size: `size`, or its pixel art at the scene's `pixelScale`.
    func size(of node: Node) -> CGSize {
        if !node.has("size"), !node.has("radius"), let art = node.dict("art"), let first = PixelArt.frames(art).first {
            let w = CGFloat(first.map(\.count).max() ?? 0), h = CGFloat(first.count)
            let scale = CGFloat(node.double("pixelScale") ?? Double(scene.pixelScale))
            return CGSize(width: w * scale, height: h * scale)
        }
        return Self.size(node)
    }

    private func applyLook(_ entry: Entry, _ sprite: SKSpriteNode, _ node: Node) {
        let size = size(of: node)
        let key = Self.key(node.type, node.prop("emoji"), node.prop("systemImage"), node.prop("image"), node.prop("shape"), node.prop("color"),
                           node.prop("stroke"), node.prop("cornerRadius"), node.prop("points"), size.width, size.height, node.prop("art"))
        guard key != entry.textureKey else { return }
        entry.textureKey = key
        sprite.size = size
        sprite.colorBlendFactor = 0
        if let art = node.dict("art") {
            let palette = PixelArt.palette(art["palette"])
            entry.frames = PixelArt.frames(art).compactMap { rows in
                PixelArt.image(rows: rows, palette: palette).map { image in
                    let texture = SKTexture(cgImage: image)
                    texture.filteringMode = .nearest
                    return texture
                }
            }
            entry.animationKey = ""
            sprite.texture = entry.frames.first
            return
        }
        entry.frames = []
        if let url = node.string("image").flatMap(URL.init(string:)) {
            if let refusal = runtime?.loadRefusal(url) { print("[swiftjsx] Scene2D: \(refusal)"); return }
            if let cached = textures[url.absoluteString] { sprite.texture = cached; return }
            sprite.texture = nil
            sprite.color = .clear
            Task { [weak self, weak sprite] in
                guard let (data, _) = try? await URLSession.shared.data(from: url), let image = Self.cgImage(data) else {
                    print("[swiftjsx] Scene2D: couldn't load \(url.absoluteString)")
                    return
                }
                let texture = SKTexture(cgImage: image)
                self?.textures[url.absoluteString] = texture
                if entry.textureKey == key { sprite?.texture = texture }
            }
            return
        }
        if let cached = textures[key] { sprite.texture = cached; return }
        let rendered: CGImage?
        if let emoji = node.string("emoji") {
            rendered = Self.render(Text(emoji).font(.system(size: size.height * 0.84)).frame(width: size.width, height: size.height))
        } else if let symbol = node.string("systemImage") {
            let color = color(node.prop("color")) ?? Color.primary
            rendered = Self.render(Image(systemName: symbol).resizable().scaledToFit().foregroundStyle(color).frame(width: size.width, height: size.height))
        } else {
            rendered = Self.render(Self.shapeView(node, size: size))
        }
        guard let rendered else { return }
        let texture = SKTexture(cgImage: rendered)
        textures[key] = texture
        sprite.texture = texture
    }

    /// Which art frame shows: `frame` (an index), `fps` (loops all frames, or `frames` [i, …]),
    /// or the controller's state (`control.animations`). `flipX` mirrors it.
    private func applyAnimation(_ entry: Entry, _ node: Node) {
        guard let sprite = entry.sprite as? SKSpriteNode else { return }
        if entry.control == nil || !(entry.control?.flips ?? false) {
            let flip: CGFloat = node.bool("flipX") ? -1 : 1
            if sprite.xScale.sign != flip.sign || abs(abs(sprite.xScale) - CGFloat(node.double("scale") ?? 1)) > 0.001 {
                sprite.xScale = flip * CGFloat(node.double("scale") ?? 1)
            }
        }
        guard entry.frames.count > 1 else { return }
        if entry.control?.animations.isEmpty == false { return }
        let key = Self.key(node.prop("frame"), node.prop("fps"), node.prop("frameOrder"), entry.frames.count)
        guard key != entry.animationKey else { return }
        entry.animationKey = key
        sprite.removeAction(forKey: "frames")
        if let fps = node.double("fps"), fps > 0 {
            let order = (node.prop("frameOrder") as? [Any])?.compactMap { ($0 as? NSNumber)?.intValue } ?? Array(entry.frames.indices)
            let textures = order.map { entry.frames[(($0 % entry.frames.count) + entry.frames.count) % entry.frames.count] }
            sprite.run(.repeatForever(.animate(with: textures, timePerFrame: 1 / fps)), withKey: "frames")
        } else {
            let i = Int(node.double("frame") ?? 0)
            sprite.texture = entry.frames[((i % entry.frames.count) + entry.frames.count) % entry.frames.count]
        }
    }

    // MARK: Tile maps

    /// `<TileMap2D tiles legend tileSize>`: one picture of the level, and static
    /// bodies for solid tiles (rows of them merged into one box each).
    private func applyTileMap(_ entry: Entry, _ map: SKSpriteNode, _ node: Node) {
        let key = Self.key(node.prop("tiles"), node.prop("legend"), node.prop("tileSize"), scene.pixelScale)
        guard key != entry.tileKey else { return }
        entry.tileKey = key
        map.removeAllChildren()
        let rows = (node.prop("tiles") as? [Any])?.compactMap { $0 as? String } ?? []
        let legend = node.dict("legend") ?? [:]
        // Each legend entry: a color, or { art, color, solid, sensor, name }.
        var images: [Character: CGImage] = [:]
        var artPixels = 0
        for (k, v) in legend {
            guard let ch = k.first, let spec = v as? [String: Any], let art = spec["art"] as? [String: Any],
                  let rows = PixelArt.frames(art).first, let image = PixelArt.image(rows: rows, palette: PixelArt.palette(art["palette"])) else { continue }
            images[ch] = image
            artPixels = max(artPixels, image.width)
        }
        // Color-only tiles: 8 art pixels square, like the sprites.
        let tile = node.cgFloat("tileSize") ?? CGFloat(artPixels > 0 ? artPixels : 8) * scene.pixelScale
        let pixels = artPixels > 0 ? artPixels : 1
        guard let image = PixelArt.tilemap(rows: rows, tile: pixels, legend: { images[$0] }, colors: { ch in
            let spec = legend[String(ch)]
            return PixelArt.cgColor((spec as? [String: Any])?["color"] ?? (spec is String ? spec : nil))
        }) else { return }
        let texture = SKTexture(cgImage: image)
        texture.filteringMode = .nearest
        let cols = rows.map(\.count).max() ?? 0
        let size = CGSize(width: CGFloat(cols) * tile, height: CGFloat(rows.count) * tile)
        map.texture = texture
        map.size = size
        // The map's position is its top-left corner.
        map.anchorPoint = CGPoint(x: 0, y: 1)
        // Solid and sensor tiles: horizontal runs of the same character become one body.
        for (y, row) in rows.enumerated() {
            let chars = Array(row)
            var x = 0
            while x < chars.count {
                let ch = chars[x]
                guard let spec = legend[String(ch)] as? [String: Any], (spec["solid"] as? Bool == true || spec["sensor"] as? Bool == true) else { x += 1; continue }
                var end = x + 1
                while end < chars.count, chars[end] == ch { end += 1 }
                let body = SKNode()
                body.name = spec["name"] as? String ?? "tile"
                let width = CGFloat(end - x) * tile
                body.position = CGPoint(x: CGFloat(x) * tile + width / 2, y: -(CGFloat(y) * tile + tile / 2))
                let physics = SKPhysicsBody(rectangleOf: CGSize(width: width, height: tile))
                physics.isDynamic = false
                physics.friction = CGFloat(float(spec["friction"]) ?? 0.2)
                physics.restitution = CGFloat(float(spec["bounce"]) ?? 0)
                let sensor = spec["sensor"] as? Bool == true
                physics.categoryBitMask = sensor ? Self.sensor : Self.solid
                physics.collisionBitMask = sensor ? 0 : Self.solid
                physics.contactTestBitMask = Self.solid | Self.sensor
                body.physicsBody = physics
                map.addChild(body)
                x = end
            }
        }
    }

    @ViewBuilder
    static func shapeView(_ node: Node, size: CGSize) -> some View {
        let fill = color(node.prop("color")) ?? Color.accentColor
        let stroke = color(node.prop("stroke"))
        let lineWidth = CGFloat(node.double("strokeWidth") ?? 2)
        switch node.string("shape") ?? "rect" {
        case "circle":
            Circle().fill(fill).overlay { if let stroke { Circle().strokeBorder(stroke, lineWidth: lineWidth) } }
                .frame(width: size.width, height: size.height)
        case "capsule":
            Capsule().fill(fill).overlay { if let stroke { Capsule().strokeBorder(stroke, lineWidth: lineWidth) } }
                .frame(width: size.width, height: size.height)
        case "polygon":
            let path = polygon(node, size: size)
            path.fill(fill).overlay { if let stroke { path.stroke(stroke, lineWidth: lineWidth) } }
                .frame(width: size.width, height: size.height)
        default:
            let radius = node.cgFloat("cornerRadius") ?? 0
            RoundedRectangle(cornerRadius: radius).fill(fill)
                .overlay { if let stroke { RoundedRectangle(cornerRadius: radius).strokeBorder(stroke, lineWidth: lineWidth) } }
                .frame(width: size.width, height: size.height)
        }
    }

    /// `points` [[x, y], …] around the sprite's center, in a box of `size`.
    static func polygonPoints(_ node: Node) -> [CGPoint] {
        (node.prop("points") as? [Any] ?? []).compactMap { item in
            guard let pair = item as? [Any], pair.count >= 2, let x = float(pair[0]), let y = float(pair[1]) else { return nil }
            return CGPoint(x: CGFloat(x), y: CGFloat(y))
        }
    }

    static func polygon(_ node: Node, size: CGSize) -> Path {
        let points = polygonPoints(node)
        return Path { path in
            guard let first = points.first else { return }
            path.move(to: CGPoint(x: first.x + size.width / 2, y: first.y + size.height / 2))
            for p in points.dropFirst() { path.addLine(to: CGPoint(x: p.x + size.width / 2, y: p.y + size.height / 2)) }
            path.closeSubpath()
        }
    }

    static func render(_ view: some View) -> CGImage? {
        let renderer = ImageRenderer(content: view)
        renderer.scale = 3
        return renderer.cgImage
    }

    static func cgImage(_ data: Data) -> CGImage? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
        return CGImageSourceCreateImageAtIndex(source, 0, nil)
    }

    private func applyLabel(_ entry: Entry, _ label: SKLabelNode, _ node: Node) {
        let key = Self.key(node.prop("text"), node.prop("fontSize"), node.prop("color"), node.prop("fontWeight"), node.prop("font"), node.prop("shadow"))
        guard key != entry.labelKey else { return }
        entry.labelKey = key
        label.removeAllChildren()
        if node.string("font") == "pixel" {
            // The pixel font: a crisp picture of the text, as a child of the (empty) label.
            label.text = nil
            let text = node.string("text") ?? ""
            let color = PixelArt.cgColor(node.prop("color")) ?? PixelArt.cgColor("white")!
            guard let image = PixelArt.text(text, color: color, shadow: node.prop("shadow") as? Bool == true ? PixelArt.cgColor("#000000") : PixelArt.cgColor(node.prop("shadow")), align: "center") else { return }
            let texture = SKTexture(cgImage: image)
            texture.filteringMode = .nearest
            let unit = (node.cgFloat("fontSize") ?? 16) / 8
            let picture = SKSpriteNode(texture: texture, size: CGSize(width: CGFloat(image.width) * unit, height: CGFloat(image.height) * unit))
            label.addChild(picture)
            return
        }
        label.text = node.string("text") ?? ""
        label.fontSize = node.cgFloat("fontSize") ?? 24
        let weight = node.string("fontWeight") ?? "bold"
        label.fontName = weight == "regular" ? "HelveticaNeue" : weight == "heavy" || weight == "black" ? "HelveticaNeue-CondensedBlack" : "HelveticaNeue-Bold"
        label.fontColor = platformColor(node.prop("color")) ?? .white
        label.verticalAlignmentMode = .center
        label.horizontalAlignmentMode = .center
    }

    // MARK: Physics

    /// Category bits: ordinary bodies collide; sensors only report contacts.
    static let solid: UInt32 = 1, sensor: UInt32 = 2

    private func applyPhysics(_ sprite: SKNode, _ node: Node) {
        // A controlled character gets an upright dynamic body unless it says otherwise.
        guard let spec = node.prop("physics") ?? (node.has("control") ? ["mode": "dynamic", "rotates": false, "friction": 0] as [String: Any] : nil) else {
            sprite.physicsBody = nil
            return
        }
        let options = spec as? [String: Any] ?? [:]
        let mode = spec as? String ?? options["mode"] as? String ?? "dynamic"
        let size = size(of: node)
        let shape = options["shape"] as? String
            ?? (node.string("shape") == "circle" || node.string("emoji") != nil ? "circle" : node.string("shape") == "polygon" ? "polygon" : "rect")
        let body: SKPhysicsBody
        switch shape {
        case "circle":
            body = SKPhysicsBody(circleOfRadius: min(size.width, size.height) / 2 * (node.string("emoji") != nil ? 0.86 : 1))
        case "polygon":
            let path = CGMutablePath()
            let points = Self.polygonPoints(node).map { CGPoint(x: $0.x, y: -$0.y) }
            if let first = points.first {
                path.move(to: first)
                for p in points.dropFirst() { path.addLine(to: p) }
                path.closeSubpath()
            }
            body = points.count >= 3 ? SKPhysicsBody(polygonFrom: path) : SKPhysicsBody(rectangleOf: size)
        default:
            body = SKPhysicsBody(rectangleOf: size)
        }
        body.isDynamic = mode == "dynamic"
        body.affectedByGravity = options["gravity"] as? Bool ?? true
        if let mass = float(options["mass"]) { body.mass = CGFloat(mass) }
        body.friction = CGFloat(float(options["friction"]) ?? 0.3)
        body.restitution = CGFloat(float(options["bounce"]) ?? float(options["restitution"]) ?? 0.2)
        body.linearDamping = CGFloat(float(options["linearDamping"]) ?? 0.1)
        body.angularDamping = CGFloat(float(options["angularDamping"]) ?? 0.1)
        body.allowsRotation = options["rotates"] as? Bool ?? true
        let isSensor = options["sensor"] as? Bool ?? false
        body.categoryBitMask = isSensor ? Self.sensor : Self.solid
        body.collisionBitMask = isSensor ? 0 : Self.solid
        body.contactTestBitMask = Self.solid | Self.sensor
        if mode == "kinematic" { body.isDynamic = false }
        sprite.physicsBody = body
    }

    // MARK: Particles

    private func applyParticles(_ entry: Entry, _ emitter: SKEmitterNode, _ node: Node) {
        let key = Self.key(node.prop("preset"), node.prop("color"), node.prop("colors"), node.prop("birthRate"), node.prop("size"),
                           node.prop("speed"), node.prop("lifeSpan"), node.prop("emitting"), node.prop("burst"), node.prop("count"), node.prop("spread"))
        guard key != entry.particlesKey else { return }
        let first = entry.particlesKey.isEmpty
        entry.particlesKey = key
        Self.configure(emitter, preset: node.string("preset") ?? "sparkles", texture: node.bool("pixel") ? squareTexture : dotTexture)
        if node.bool("pixel") { emitter.particleTexture = squareTexture; emitter.particleRotationRange = 0; emitter.particleRotationSpeed = 0 }
        if let color = platformColor(node.prop("color")) {
            emitter.particleColorSequence = nil
            emitter.particleColor = color
            emitter.particleColorBlendFactor = 1
        }
        if let colors = node.prop("colors") as? [Any], colors.count >= 2 {
            let picked = colors.compactMap { platformColor($0) }
            if picked.count >= 2 {
                emitter.particleColorSequence = SKKeyframeSequence(keyframeValues: picked, times: picked.indices.map { NSNumber(value: Double($0) / Double(picked.count - 1)) })
                emitter.particleColorBlendFactor = 1
            }
        }
        if let rate = node.cgFloat("birthRate") { emitter.particleBirthRate = rate }
        if let size = node.cgFloat("size") { emitter.particleScale = size / 16; emitter.particleScaleRange = size / 32 }
        if let speed = node.cgFloat("speed") { emitter.particleSpeed = speed; emitter.particleSpeedRange = speed / 2 }
        if let life = node.cgFloat("lifeSpan") { emitter.particleLifetime = life }
        if let spread = Self.point(node.prop("spread")) { emitter.particlePositionRange = CGVector(dx: spread.x, dy: -spread.y) }
        emitter.targetNode = scene.world
        if let burst = node.double("burst") {
            // Each new burst value fires `count` (or that many) at once (not on the first render: "burst={0}").
            let count = node.double("count") ?? burst
            emitter.numParticlesToEmit = Int(count)
            emitter.particleBirthRate = first || burst == 0 || count <= 0 ? 0 : max(CGFloat(count) * 20, 200)
            emitter.resetSimulation()
        } else if (node.prop("emitting") as? Bool) == false {
            emitter.particleBirthRate = 0
        }
    }

    /// A hard white square (`pixel` particles: 8-bit sparks and debris).
    private lazy var squareTexture: SKTexture = {
        var bytes = [UInt8](repeating: 255, count: 4 * 4 * 4)
        let texture = PixelArt.makeImage(&bytes, width: 4, height: 4).map { SKTexture(cgImage: $0) } ?? SKTexture()
        texture.filteringMode = .nearest
        return texture
    }()

    /// A soft white dot every preset tints.
    private lazy var dotTexture: SKTexture = {
        let image = Self.render(Circle().fill(RadialGradient(colors: [.white, .white.opacity(0)], center: .center, startRadius: 0, endRadius: 16)).frame(width: 32, height: 32))
        return image.map { SKTexture(cgImage: $0) } ?? SKTexture()
    }()

    static func configure(_ e: SKEmitterNode, preset: String, texture: SKTexture) {
        e.particleTexture = texture
        e.numParticlesToEmit = 0
        e.xAcceleration = 0
        e.particleBlendMode = .alpha
        e.particleColorBlendFactor = 1
        e.particleColorSequence = nil
        e.particleAlphaSequence = nil
        e.particleScaleSequence = nil
        e.emissionAngleRange = .pi * 2
        e.particlePositionRange = .zero
        e.yAcceleration = 0
        e.particleRotationRange = 0
        e.particleRotationSpeed = 0
        func colors(_ list: [PlatformColor]) {
            e.particleColorSequence = SKKeyframeSequence(keyframeValues: list, times: list.indices.map { NSNumber(value: Double($0) / Double(max(list.count - 1, 1))) })
        }
        switch preset {
        case "confetti":
            e.particleBirthRate = 60; e.particleLifetime = 3.5; e.particleSpeed = 220; e.particleSpeedRange = 120
            e.emissionAngle = .pi / 2; e.emissionAngleRange = .pi / 3; e.yAcceleration = -260
            e.particleScale = 0.35; e.particleScaleRange = 0.15; e.particleRotationRange = .pi * 2; e.particleRotationSpeed = 4
            e.particleTexture = SKTexture(cgImage: render(Rectangle().fill(Color.white).frame(width: 10, height: 16))!)
            colors([.systemPink, .systemYellow, .systemTeal, .systemPurple, .systemOrange])
            e.particleColorSequence?.interpolationMode = .step
        case "fire":
            e.particleBirthRate = 140; e.particleLifetime = 0.9; e.particleLifetimeRange = 0.3; e.particleSpeed = 90; e.particleSpeedRange = 40
            e.emissionAngle = .pi / 2; e.emissionAngleRange = 0.5; e.particlePositionRange = CGVector(dx: 24, dy: 4)
            e.particleScale = 0.9; e.particleScaleSpeed = -0.8; e.particleBlendMode = .add
            colors([.systemYellow, .systemOrange, .systemRed, PlatformColor(white: 0.2, alpha: 1)])
            e.particleAlphaSequence = SKKeyframeSequence(keyframeValues: [1, 0.8, 0], times: [0, 0.5, 1])
        case "smoke":
            e.particleBirthRate = 20; e.particleLifetime = 3; e.particleSpeed = 40; e.emissionAngle = .pi / 2; e.emissionAngleRange = 0.6
            e.particleScale = 1.2; e.particleScaleSpeed = 0.6; e.particleColor = PlatformColor(white: 0.6, alpha: 1)
            e.particleAlphaSequence = SKKeyframeSequence(keyframeValues: [0.5, 0], times: [0, 1])
        case "snow":
            e.particleBirthRate = 30; e.particleLifetime = 8; e.particleSpeed = 40; e.particleSpeedRange = 20
            e.emissionAngle = -.pi / 2; e.emissionAngleRange = 0.4; e.particlePositionRange = CGVector(dx: 500, dy: 0)
            e.particleScale = 0.3; e.particleScaleRange = 0.2; e.xAcceleration = 8; e.particleColor = .white
        case "rain":
            e.particleBirthRate = 160; e.particleLifetime = 1.6; e.particleSpeed = 600; e.emissionAngle = -.pi / 2 - 0.1; e.emissionAngleRange = 0
            e.particlePositionRange = CGVector(dx: 500, dy: 0); e.particleScale = 0.6
            e.particleTexture = SKTexture(cgImage: render(Capsule().fill(Color.white).frame(width: 2, height: 18))!)
            e.particleColor = PlatformColor(red: 0.6, green: 0.75, blue: 1, alpha: 0.8)
        case "explosion":
            e.particleBirthRate = 1200; e.numParticlesToEmit = 80; e.particleLifetime = 0.7; e.particleSpeed = 320; e.particleSpeedRange = 200
            e.particleScale = 0.6; e.particleScaleSpeed = -0.8; e.particleBlendMode = .add
            colors([.white, .systemYellow, .systemOrange, .systemRed])
            e.particleAlphaSequence = SKKeyframeSequence(keyframeValues: [1, 0], times: [0, 1])
        case "trail":
            e.particleBirthRate = 120; e.particleLifetime = 0.5; e.particleSpeed = 0; e.particleScale = 0.5; e.particleScaleSpeed = -1
            e.particleBlendMode = .add; e.particleColor = .systemTeal
            e.particleAlphaSequence = SKKeyframeSequence(keyframeValues: [0.9, 0], times: [0, 1])
        case "bubbles":
            e.particleBirthRate = 8; e.particleLifetime = 4; e.particleSpeed = 60; e.emissionAngle = .pi / 2; e.emissionAngleRange = 0.3
            e.particlePositionRange = CGVector(dx: 60, dy: 0); e.particleScale = 0.5; e.particleScaleRange = 0.3; e.xAcceleration = 0
            e.particleColor = PlatformColor(white: 1, alpha: 0.6)
        default: // sparkles
            e.particleBirthRate = 30; e.particleLifetime = 1.2; e.particleLifetimeRange = 0.5; e.particleSpeed = 40; e.particleSpeedRange = 30
            e.particlePositionRange = CGVector(dx: 40, dy: 40); e.particleScale = 0.35; e.particleScaleRange = 0.25; e.particleBlendMode = .add
            e.particleColor = .systemYellow
            e.particleAlphaSequence = SKKeyframeSequence(keyframeValues: [0, 1, 0], times: [0, 0.3, 1])
        }
    }

    // MARK: Controllers

    /// Moves every sprite with a `control` from the game input, once a frame.
    func stepControllers(dt: CGFloat) {
        guard let runtime else { return }
        let pad = runtime.gamepad.state
        for (_, entry) in entries {
            guard let control = entry.control else { continue }
            control.step(entry, pad: pad, dt: dt, model: self)
        }
    }

    // MARK: Refs

    /// Adds `velocity` (points per second, y down) to a dynamic body.
    func push(_ id: Int, _ velocity: CGVector) -> Bool {
        guard let body = entries[id]?.sprite.physicsBody, body.isDynamic else { return false }
        body.velocity = CGVector(dx: body.velocity.dx + velocity.dx, dy: body.velocity.dy + velocity.dy)
        return true
    }

    func setVelocity(_ id: Int, _ velocity: CGVector) -> Bool {
        guard let body = entries[id]?.sprite.physicsBody else { return false }
        body.velocity = velocity
        return true
    }

    func state(of id: Int) -> [String: Any]? {
        guard let sprite = entries[id]?.sprite else { return nil }
        return ["position": Self.js(sprite.position), "rotation": Double(-sprite.zRotation * 180 / .pi),
                "velocity": Self.js(sprite.physicsBody?.velocity ?? .zero)]
    }

    // MARK: Events

    /// A contact between two bodies: each one's `onContact` gets the other.
    func contact(_ a: SKNode?, _ b: SKNode?, at point: CGPoint, impulse: CGFloat) {
        guard let runtime else { return }
        for (me, other) in [(a, b), (b, a)] {
            guard let me, let id = nodeID(for: me), let target = runtime.tree.node(id), target.prop("onContact") != nil else { continue }
            let otherID = other.flatMap { nodeID(for: $0) }
            var payload: [String: Any] = ["x": Double(point.x), "y": Double(-point.y), "impulse": Double(impulse)]
            payload["name"] = other?.name as Any? ?? NSNull()
            payload["id"] = otherID as Any? ?? NSNull()
            runtime.fire(target, "onContact", payload)
        }
    }

    /// The scene's `onTouch`, and taps / drags on sprites.
    func touch(_ phase: String, at point: CGPoint, time: TimeInterval) {
        guard let runtime, let node else { return }
        if node.prop("onTouch") != nil {
            runtime.fire(node, "onTouch", ["phase": phase, "x": Double(point.x), "y": Double(-point.y)])
        }
        switch phase {
        case "began":
            touchStart = (point, time)
            if let (id, sprite) = hit(point, where: { $0.bool("draggable") }) {
                dragging = (id, CGPoint(x: sprite.position.x - point.x, y: sprite.position.y - point.y), [(point, time)])
                sprite.physicsBody?.isDynamic = false
            }
        case "moved":
            guard var drag = dragging, let sprite = entries[drag.id]?.sprite else { return }
            sprite.position = CGPoint(x: point.x + drag.offset.x, y: point.y + drag.offset.y)
            drag.samples = Array((drag.samples + [(point, time)]).suffix(5))
            dragging = drag
        default:
            if let drag = dragging, let sprite = entries[drag.id]?.sprite, let target = runtime.tree.node(drag.id) {
                // Thrown: it keeps the finger's speed.
                let wasDynamic = (target.prop("physics") as? String ?? (target.prop("physics") as? [String: Any])?["mode"] as? String ?? "dynamic") == "dynamic"
                if target.prop("physics") != nil { sprite.physicsBody?.isDynamic = wasDynamic }
                if wasDynamic, let first = drag.samples.first, let last = drag.samples.last, last.1 - first.1 > 0.005 {
                    let dt = CGFloat(last.1 - first.1)
                    sprite.physicsBody?.velocity = CGVector(dx: (last.0.x - first.0.x) / dt, dy: (last.0.y - first.0.y) / dt)
                }
                if target.prop("onDragEnd") != nil {
                    runtime.fire(target, "onDragEnd", ["x": Double(sprite.position.x), "y": Double(-sprite.position.y)])
                }
            }
            dragging = nil
            if let start = touchStart, hypot(point.x - start.0.x, point.y - start.0.y) < 10, time - start.1 < 0.5 {
                if let (id, _) = hit(point, where: { $0.prop("onTap") != nil }), let target = runtime.tree.node(id) {
                    runtime.fire(target, "onTap", ["x": Double(point.x), "y": Double(-point.y)])
                } else if node.prop("onTap") != nil {
                    runtime.fire(node, "onTap", ["x": Double(point.x), "y": Double(-point.y)])
                }
            }
            touchStart = nil
        }
    }

    private var touchStart: (CGPoint, TimeInterval)?

    /// The front-most sprite at `point` whose node matches.
    private func hit(_ point: CGPoint, where match: (Node) -> Bool) -> (Int, SKNode)? {
        guard let runtime else { return nil }
        let candidates = scene.nodes(at: point).sorted { $0.zPosition > $1.zPosition }
        for sprite in candidates {
            if let id = nodeID(for: sprite), let node = runtime.tree.node(id), match(node), let found = entries[id]?.sprite {
                return (id, found)
            }
        }
        return nil
    }

    static func key(_ values: Any?...) -> String { values.map { SceneModel.key($0) }.joined(separator: "|") }
}

/// The SpriteKit scene: a world under a camera, walls, and contact reports.
final class GameScene: SKScene, @preconcurrency SKPhysicsContactDelegate {
    weak var model: Scene2DModel?
    let world = SKNode()
    let cameraNode = SKCameraNode()
    var edges = "none"
    var follow: String?
    var zoom: CGFloat = 1
    var cameraPoint: CGPoint?
    var wantsContacts = true
    /// Points per art pixel for `art` sprites and tilemaps without a size.
    var pixelScale: CGFloat = 3
    private let walls = SKNode()
    private var lastUpdate: TimeInterval?
    private var shakeAmount: CGFloat = 0
    private var shakeDecay: CGFloat = 0
    private var shakeOffset = CGPoint.zero
    private var frozenUntil: TimeInterval = 0
    private var savedSpeed: CGFloat?

    override init(size: CGSize) {
        super.init(size: size)
        anchorPoint = CGPoint(x: 0.5, y: 0.5)   // the camera frames the view; a centered anchor keeps `post` effects lined up
        scaleMode = .resizeFill
        backgroundColor = .clear
        addChild(world)
        addChild(walls)
        addChild(cameraNode)
        camera = cameraNode
        physicsWorld.contactDelegate = self
        layout()
    }

    required init?(coder: NSCoder) { fatalError() }

    override func didChangeSize(_ oldSize: CGSize) {
        super.didChangeSize(oldSize)
        shader?.uniformNamed("u_size")?.vectorFloat2Value = vector_float2(Float(size.width), Float(size.height))
        layout()
    }

    /// Walls for `bounds` and where the camera sits (centered on the view by default).
    func layout() {
        walls.physicsBody = nil
        let rect = CGRect(x: 0, y: -size.height, width: size.width, height: size.height)
        switch edges {
        case "walls": walls.physicsBody = SKPhysicsBody(edgeLoopFrom: rect)
        case "floor": walls.physicsBody = SKPhysicsBody(edgeFrom: CGPoint(x: -10_000, y: -size.height), to: CGPoint(x: 10_000, y: -size.height))
        case "box": // floor and sides, open top
            let path = CGMutablePath()
            path.move(to: CGPoint(x: 0, y: 2000))
            path.addLine(to: CGPoint(x: 0, y: -size.height))
            path.addLine(to: CGPoint(x: size.width, y: -size.height))
            path.addLine(to: CGPoint(x: size.width, y: 2000))
            walls.physicsBody = SKPhysicsBody(edgeChainFrom: path)
        default: break
        }
        walls.physicsBody?.friction = 0.3
        walls.physicsBody?.categoryBitMask = Scene2DModel.solid
        if follow == nil { cameraNode.position = cameraPoint.map { $0 } ?? CGPoint(x: size.width / 2, y: -size.height / 2) }
        cameraNode.setScale(1 / zoom)
    }

    override func update(_ currentTime: TimeInterval) {
        let dt = CGFloat(min(max(currentTime - (lastUpdate ?? currentTime), 0), 0.05))
        lastUpdate = currentTime
        // Hit-stop: physics holds still for a moment after a big hit.
        if frozenUntil > 0, currentTime >= frozenUntil || frozenUntil - currentTime > 1 {
            frozenUntil = 0
            if let savedSpeed { physicsWorld.speed = savedSpeed; self.savedSpeed = nil }
        }
        MainActor.assumeIsolated { model?.stepControllers(dt: frozenUntil > 0 ? 0 : dt) }
        cameraNode.position = CGPoint(x: cameraNode.position.x - shakeOffset.x, y: cameraNode.position.y - shakeOffset.y)
        if let follow, let target = world.childNode(withName: "//\(follow)") {
            let goal = target.convert(CGPoint.zero, to: self)
            // Eases toward it (a little lag reads as motion).
            cameraNode.position = CGPoint(x: cameraNode.position.x + (goal.x - cameraNode.position.x) * 0.15,
                                          y: cameraNode.position.y + (goal.y - cameraNode.position.y) * 0.15)
        }
        if shakeAmount > 0.1 {
            shakeOffset = CGPoint(x: CGFloat.random(in: -1...1) * shakeAmount, y: CGFloat.random(in: -1...1) * shakeAmount)
            shakeAmount = max(0, shakeAmount - shakeDecay * dt)
        } else {
            shakeOffset = .zero
        }
        cameraNode.position = CGPoint(x: cameraNode.position.x + shakeOffset.x, y: cameraNode.position.y + shakeOffset.y)
    }

    /// The camera shakes `amount` points, settling over `duration` seconds.
    func shake(amount: CGFloat, duration: Double) {
        shakeAmount = max(shakeAmount, amount)
        shakeDecay = shakeAmount / CGFloat(max(duration, 0.05))
    }

    /// Hit-stop: physics pauses for `seconds` (a punchy impact).
    func freeze(for seconds: Double) {
        if savedSpeed == nil { savedSpeed = physicsWorld.speed }
        physicsWorld.speed = 0
        frozenUntil = (lastUpdate ?? 0) + seconds
    }

    // MARK: Post effects

    /// `post`: "crt", "scanlines", "pixelate", "dither" or { type, … }: a shader over the whole scene.
    func setPost(_ value: Any?) {
        let spec = (value as? [String: Any]) ?? (value as? String).map { ["type": $0] } ?? [:]
        guard let type = spec["type"] as? String, let source = Self.postShaders[type] else {
            shader = nil
            shouldEnableEffects = false
            return
        }
        func number(_ key: String, _ fallback: Float) -> Float { float(spec[key]) ?? fallback }
        let shader = SKShader(source: source)
        // Uniform name → (the spec's key, its default).
        let defaults: [String: (String, Float)] = type == "scanlines" ? ["intensity": ("intensity", 0.3), "spacing": ("spacing", 3)]
            : type == "pixelate" ? ["px": ("size", 4)] : type == "dither" ? ["dot": ("size", 2), "levels": ("levels", 4)]
            : ["curvature": ("curvature", 0.6), "scanlines": ("scanlines", 0.35), "spacing": ("spacing", 3),
               "vignette": ("vignette", 0.6), "aberration": ("aberration", 1.2)]
        var uniforms = [SKUniform(name: "u_size", vectorFloat2: vector_float2(Float(size.width), Float(size.height)))]
        for (name, (key, fallback)) in defaults { uniforms.append(SKUniform(name: "u_\(name)", float: number(key, fallback))) }
        shader.uniforms = uniforms
        self.shader = shader
        shouldEnableEffects = true
    }

    static let postShaders: [String: String] = [
        "crt": """
        void main() {
            vec2 c = v_tex_coord * 2.0 - 1.0;
            c *= 1.0 + u_curvature * 0.12 * dot(c, c);
            // Outside the curved glass: black. (No early return: SpriteKit's translation needs one exit.)
            float inside = step(abs(c.x), 1.0) * step(abs(c.y), 1.0);
            vec2 p = clamp((c + 1.0) * 0.5, 0.0, 1.0);
            float a = u_aberration / max(u_size.x, 1.0);
            vec4 col = texture2D(u_texture, p);
            col.r = texture2D(u_texture, p + vec2(a, 0.0)).r;
            col.b = texture2D(u_texture, p - vec2(a, 0.0)).b;
            float line = 0.5 + 0.5 * cos(p.y * u_size.y * 6.2831853 / max(u_spacing, 1.0));
            float rim = smoothstep(1.45, 0.55, length(c));
            col.rgb *= (1.0 - u_scanlines * (1.0 - line)) * mix(1.0, rim, u_vignette) * (1.0 + u_scanlines * 0.25);
            gl_FragColor = vec4(col.rgb * inside, mix(1.0, col.a, inside));
        }
        """,
        "scanlines": """
        void main() {
            vec4 col = texture2D(u_texture, v_tex_coord);
            float line = 0.5 + 0.5 * cos(v_tex_coord.y * u_size.y * 6.2831853 / max(u_spacing, 1.0));
            col.rgb *= 1.0 - u_intensity * (1.0 - line);
            gl_FragColor = col;
        }
        """,
        "pixelate": """
        void main() {
            vec2 cells = u_size / max(u_px, 1.0);
            vec2 p = (floor(v_tex_coord * cells) + 0.5) / cells;
            gl_FragColor = texture2D(u_texture, p);
        }
        """,
        "dither": """
        float bayer(vec2 p) {
            int x = int(mod(p.x, 4.0)); int y = int(mod(p.y, 4.0)); int i = y * 4 + x;
            float m = 0.0;
            if (i == 0) m = 0.0; else if (i == 1) m = 8.0; else if (i == 2) m = 2.0; else if (i == 3) m = 10.0;
            else if (i == 4) m = 12.0; else if (i == 5) m = 4.0; else if (i == 6) m = 14.0; else if (i == 7) m = 6.0;
            else if (i == 8) m = 3.0; else if (i == 9) m = 11.0; else if (i == 10) m = 1.0; else if (i == 11) m = 9.0;
            else if (i == 12) m = 15.0; else if (i == 13) m = 7.0; else if (i == 14) m = 13.0; else m = 5.0;
            return (m + 0.5) / 16.0 - 0.5;
        }
        void main() {
            vec4 col = texture2D(u_texture, v_tex_coord);
            float n = max(u_levels - 1.0, 1.0);
            float t = bayer(floor(v_tex_coord * u_size / max(u_dot, 1.0)));
            col.rgb = floor(col.rgb * n + t + 0.5) / n;
            gl_FragColor = col;
        }
        """,
    ]

    func didBegin(_ contact: SKPhysicsContact) {
        let a = contact.bodyA.node, b = contact.bodyB.node, point = contact.contactPoint, impulse = contact.collisionImpulse
        MainActor.assumeIsolated { model?.contact(a, b, at: point, impulse: impulse) }
    }

    /// A point in the view (top-left, points) in the scene's coordinates.
    func scenePoint(_ viewPoint: CGPoint) -> CGPoint {
        let scale = cameraNode.xScale
        return CGPoint(x: cameraNode.position.x + (viewPoint.x - size.width / 2) * scale,
                       y: cameraNode.position.y - (viewPoint.y - size.height / 2) * scale)
    }
}

struct Scene2DHost: View {
    let node: Node
    @Environment(\.jsxRuntime) private var runtime
    @State private var model = Scene2DModel()
    @State private var touching = false

    var body: some View {
        if runtime == nil || runtime?.stillScenes[node.id] != nil {
            // A widget or an offscreen render: the picture taken for it.
            still
        } else {
            live
        }
    }

    @ViewBuilder
    private var still: some View {
        if let url = node.string("snapshot") ?? runtime?.stillScenes[node.id], let comma = url.firstIndex(of: ","),
           let data = Data(base64Encoded: String(url[url.index(after: comma)...])), let image = Scene2DModel.cgImage(data) {
            Image(decorative: image, scale: 2).resizable()
        } else {
            Color.clear
        }
    }

    private var live: some View {
        SpriteView(scene: model.scene, options: [.allowsTransparency, .ignoresSiblingOrder])
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { value in
                        let point = model.scene.scenePoint(value.location)
                        model.touch(touching ? "moved" : "began", at: point, time: value.time.timeIntervalSinceReferenceDate)
                        touching = true
                    }
                    .onEnded { value in
                        model.touch("ended", at: model.scene.scenePoint(value.location), time: value.time.timeIntervalSinceReferenceDate)
                        touching = false
                    }
            )
            .onAppear { model.attach(node, runtime: runtime) }
            .onDisappear { model.detach() }
    }
}

/// A still of a `<Scene2D>` (SKRenderer, no window): for widgets and the agent's offscreen screenshots.
@MainActor
enum Scene2DSnapshot {
    static func png(_ node: Node, runtime: JSXRuntime?, size: CGSize, scale: CGFloat = 2) async -> Data? {
        guard let device = MTLCreateSystemDefaultDevice(), size.width >= 1, size.height >= 1, let queue = device.makeCommandQueue() else { return nil }
        let model = Scene2DModel()
        model.attach(node, runtime: runtime)
        defer { model.detach() }
        let scene = model.scene
        scene.scaleMode = .fill
        scene.size = size
        scene.layout()
        // Image sprites load asynchronously: a moment for them.
        try? await Task.sleep(for: .milliseconds(150))
        let renderer = SKRenderer(device: device)
        renderer.scene = scene
        // A few frames so particles have started.
        for frame in 0..<20 { renderer.update(atTime: Double(frame) / 60) }
        let width = Int(size.width * scale), height = Int(size.height * scale)
        let descriptor = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm, width: width, height: height, mipmapped: false)
        descriptor.usage = [.renderTarget, .shaderRead]
        descriptor.storageMode = .shared
        guard let texture = device.makeTexture(descriptor: descriptor), let buffer = queue.makeCommandBuffer() else { return nil }
        let pass = MTLRenderPassDescriptor()
        pass.colorAttachments[0].texture = texture
        pass.colorAttachments[0].loadAction = .clear
        pass.colorAttachments[0].clearColor = MTLClearColor(red: 0, green: 0, blue: 0, alpha: 0)
        pass.colorAttachments[0].storeAction = .store
        renderer.render(withViewport: CGRect(x: 0, y: 0, width: width, height: height), commandBuffer: buffer, renderPassDescriptor: pass)
        buffer.commit()
        await buffer.completed()
        var bytes = [UInt8](repeating: 0, count: width * height * 4)
        texture.getBytes(&bytes, bytesPerRow: width * 4, from: MTLRegionMake2D(0, 0, width, height), mipmapLevel: 0)
        let info = CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue
        guard let context = CGContext(data: &bytes, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
                                      space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: info),
              let image = context.makeImage() else { return nil }
        let data = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(data, UTType.png.identifier as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(destination, image, nil)
        return CGImageDestinationFinalize(destination) ? data as Data : nil
    }
}
