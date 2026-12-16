import Foundation
import Observation
import RealityKit
import SwiftUI
#if canImport(UIKit)
import UIKit
typealias PlatformColor = UIColor
#else
import AppKit
typealias PlatformColor = NSColor
#endif

// `<Scene3D>`: a RealityKit scene described in JSX, in the spirit of
// react-three-fiber.
//
//     <Scene3D camera={{ position: [0, 1.2, 3] }} controls="orbit" environment="studio" frame={{ height: 320 }}>
//       <Box size={0.5} position={[0, 0.25, 0]} rotation={[0, 30, 0]} material={{ color: "orange", roughness: 0.3 }} onTap={…} />
//       <Sphere radius={0.2} position={[0.8, 0.2, 0]} material={{ color: "#4af", metallic: 1, roughness: 0.1 }} physics="dynamic" />
//       <Plane size={[4, 4]} material={{ color: "#ddd" }} physics="static" />
//       <Text3D text="Hello" size={0.2} depth={0.05} position={[0, 1, 0]} />
//       <Model src="https://example.com/chair.usdz" />
//       <Light type="point" position={[1, 2, 1]} intensity={2000} />
//       <Particles preset="confetti" position={[0, 1, 0]} />
//     </Scene3D>
//
// Children are entities, synced from the React nodes: the scene observes the
// nodes and applies what changed (a prop, a child added or removed) on the
// next main-queue turn, without SwiftUI re-rendering. An `animatedStyle`
// worklet that returns `position` / `rotation` / `scale` / `material` moves
// entities every frame with no React render. Units are meters and degrees;
// +y is up, the camera looks down -z.

/// A scene model in the runtime's weak list (NSHashTable needs a class).
@MainActor
final class SceneModelBox: NSObject {
    weak var model: SceneModel?
    init(_ model: SceneModel) { self.model = model }
}

/// Scene models alive, for leak checks (the host's gallery logs it).
public enum SceneStats {
    nonisolated(unsafe) public static var alive = 0
}

/// How the scene's nodes become entities, kept between updates.
@MainActor
final class SceneModel {
    /// The scene's root: everything hangs off it (turned by turntable controls).
    let root = Entity()
    private(set) var entries: [Int: Entry] = [:]
    private var byEntity: [ObjectIdentifier: Int] = [:]
    private weak var node: Node?
    private weak var runtime: JSXRuntime?
    private var tracking = false
    private var scheduled = false
    /// Image-based light the materials receive (from `environment`).
    let lighting = Entity()
    private var environmentName: String?
    /// The camera, circling `orbitTarget` at `distance` (orbit controls).
    let camera = PerspectiveCamera()
    var orbitTarget: SIMD3<Float> = .zero
    var azimuth: Float = 0, elevation: Float = 0, distance: Float = 3

    /// Orbit angles from a camera position.
    func setOrbit(from position: SIMD3<Float>) {
        let offset = position - orbitTarget
        distance = max(0.3, simd_length(offset))
        azimuth = atan2(offset.x, offset.z)
        elevation = asin(max(-1, min(1, offset.y / distance)))
        placeCamera()
    }

    func placeCamera() {
        let offset = SIMD3<Float>(sin(azimuth) * cos(elevation), sin(elevation), cos(azimuth) * cos(elevation)) * distance
        camera.look(at: orbitTarget, from: orbitTarget + offset, relativeTo: nil)
    }

    /// Turntable angle in radians, and degrees per second it turns by itself.
    var turn: Float = 0
    var autoRotate: Float = 0

    /// Entities by their `name` prop (camera follow, contacts).
    private(set) var names: [String: Int] = [:]
    /// `camera.follow`: the entity the camera chases, from `offset`, with `lag` seconds of smoothing.
    private var follow: (name: String, offset: SIMD3<Float>, lookAhead: SIMD3<Float>, lag: Float)?
    private var followEye: SIMD3<Float>?, followAt: SIMD3<Float> = .zero
    private var cameraKey: String?
    private var lastShake = ""
    private var shakeAmount: Float = 0, shakeDecay: Float = 0

    /// Applies the `camera` prop when it changes (position/target/fov), or starts following.
    private func applyCamera(_ node: Node) {
        let spec = node.dict("camera") ?? [:]
        let key = Self.key(node.prop("camera"))
        guard key != cameraKey else { return }
        cameraKey = key
        camera.camera.fieldOfViewInDegrees = float(spec["fov"]) ?? 50
        if let name = spec["follow"] as? String {
            let lag = float(spec["lag"]) ?? 0.12
            follow = (name, vector(spec["offset"]) ?? [0, 2, 5], vector(spec["lookAhead"]) ?? .zero, max(0, lag))
        } else {
            follow = nil
            followEye = nil
            orbitTarget = vector(spec["target"]) ?? .zero
            setOrbit(from: vector(spec["position"]) ?? [0, 1, 3])
        }
    }

    /// Every frame: the turntable spin, the follow camera, screen shake.
    func frame(_ dt: Float) {
        if autoRotate != 0 {
            turn += autoRotate * .pi / 180 * dt
            root.orientation = simd_quatf(angle: turn, axis: [0, 1, 0])
        }
        var shake = SIMD3<Float>.zero
        if shakeAmount > 0.0005 {
            shake = SIMD3<Float>(.random(in: -1...1), .random(in: -1...1), .random(in: -1...1)) * shakeAmount
            shakeAmount = max(0, shakeAmount - shakeDecay * dt)
        }
        if let follow, let id = names[follow.name], let target = entries[id]?.entity {
            let at = target.position(relativeTo: nil) + follow.lookAhead
            let eye = target.position(relativeTo: nil) + follow.offset
            let t: Float = follow.lag <= 0 ? 1 : 1 - exp(-dt / follow.lag)
            if let last = followEye {
                followEye = last + (eye - last) * t
                followAt += (at - followAt) * t
            } else {
                followEye = eye
                followAt = at
            }
            camera.look(at: followAt + shake, from: followEye! + shake, relativeTo: nil)
        } else if shakeDecay > 0 {
            // Shaking the orbit camera (and putting it back once it settles).
            if shake == .zero { shakeDecay = 0 }
            let offset = SIMD3<Float>(sin(azimuth) * cos(elevation), sin(elevation), cos(azimuth) * cos(elevation)) * distance
            camera.look(at: orbitTarget + shake, from: orbitTarget + offset + shake, relativeTo: nil)
        }
    }

    /// `onContact` on either entity of a collision that just began.
    private var recentContacts: [String: TimeInterval] = [:]
    func contact(_ a: Entity, _ b: Entity, impulse: Float) {
        guard let runtime, let idA = nodeID(for: a), let idB = nodeID(for: b), idA != idB else { return }
        // RealityKit can report a pair more than once as it begins touching.
        let pair = "\(min(idA, idB))-\(max(idA, idB))", now = Date.timeIntervalSinceReferenceDate
        if let last = recentContacts[pair], now - last < 0.25 { return }
        recentContacts[pair] = now
        if recentContacts.count > 200 { recentContacts = recentContacts.filter { now - $0.value < 1 } }
        for (me, other) in [(idA, idB), (idB, idA)] {
            guard let target = runtime.tree.node(me), target.prop("onContact") != nil else { continue }
            let otherNode = runtime.tree.node(other)
            var info: [String: Any] = ["impulse": Double(impulse)]
            if let name = otherNode?.string("name") { info["other"] = name }
            if let p = entries[other]?.entity.position(relativeTo: root) { info["position"] = [p.x, p.y, p.z].map(Double.init) }
            runtime.fire(target, "onContact", info)
        }
    }
    /// USDZ models still downloading.
    private(set) var loadingModels = 0
    /// Syncs done, and entities whose props were applied, for tests and measuring.
    private(set) var syncs = 0
    private(set) var applied = 0

    final class Entry {
        let entity: Entity
        /// The entity that has the mesh (the entity itself, or a centered child).
        var model: ModelEntity?
        var geometryKey = ""
        var materialKey = ""
        var transformKey = ""
        var physicsKey = ""
        var particlesKey = ""
        var lightKey = ""
        var tapKey = ""
        var modelSource: String?
        /// The node it shows, and its `name` prop (camera follow, contacts).
        weak var node: Node?
        var name: String?
        init(_ entity: Entity) { self.entity = entity }
    }

    init() {
        root.name = "scene"
        root.addChild(lighting)
        SceneStats.alive += 1
    }

    deinit { SceneStats.alive -= 1 }

    /// Starts following `node`'s children (call once the scene shows).
    func attach(_ node: Node, runtime: JSXRuntime?) {
        self.node = node
        self.runtime = runtime
        runtime?.scenes.add(box)
        sync()
    }

    func detach() {
        node = nil
    }

    /// The node id behind an entity a gesture hit (or its nearest ancestor that has one).
    func nodeID(for entity: Entity) -> Int? {
        var current: Entity? = entity
        while let e = current {
            if let id = byEntity[ObjectIdentifier(e)] { return id }
            current = e.parent
        }
        return nil
    }

    func entity(for id: Int) -> Entity? { entries[id]?.entity }

    /// A model or texture that didn't load: the node's `onError`, and the log.
    private func warn(_ id: Int, _ message: String) {
        print("[swiftjsx] Scene3D: \(message)")
        if runtime?.tree.node(id)?.props["onError"] != nil { runtime?.dispatch(id, "onError", message) }
    }

    private lazy var box = SceneModelBox(self)

    /// Keeps the per-frame subscription (turntable spin) alive.
    var subscription: EventSubscription?
    var contacts: EventSubscription?

    // MARK: Following the nodes

    /// What changed since the last sync: the tree's shape (children added, removed or
    /// moved), the scene's own props, and which entities' props. Each is observed on its
    /// own, so an animated style moving one entity every frame updates only that entity.
    private var structureDirty = true
    private var sceneDirty = true
    private var dirtyNodes: Set<Int> = []
    private var receiversDirty = true

    /// Applies the nodes now, then again (once per main-queue turn) whenever
    /// anything they read changes.
    func sync() {
        guard let node else { return }
        syncs += 1
        if structureDirty {
            structureDirty = false
            var placed: [(node: Node, parent: Int?)] = []
            // Only the shape is observed here (children and their types), not props.
            withObservationTracking {
                walk(node.children, nil, into: &placed)
            } onChange: { [weak self] in
                self?.mark { $0.structureDirty = true }
            }
            var seen: Set<Int> = []
            for (child, parentID) in placed {
                seen.insert(child.id)
                let isNew = entries[child.id] == nil
                let entry = entries[child.id] ?? make(child)
                entry.node = child
                let parent = parentID.flatMap { entries[$0]?.entity } ?? root
                if entry.entity.parent !== parent { parent.addChild(entry.entity) }
                if isNew { dirtyNodes.insert(child.id) }
            }
            for (id, entry) in entries where !seen.contains(id) {
                entry.entity.removeFromParent()
                byEntity[ObjectIdentifier(entry.entity)] = nil
                if let name = entry.name, names[name] == id { names[name] = nil }
                entries[id] = nil
                dirtyNodes.remove(id)
            }
            receiversDirty = true
        }
        if sceneDirty {
            sceneDirty = false
            withObservationTracking { applyScene(node) } onChange: { [weak self] in
                self?.mark { $0.sceneDirty = true }
            }
        }
        let ids = dirtyNodes
        dirtyNodes = []
        for id in ids { observe(id) }
        if receiversDirty {
            receiversDirty = false
            applyLightReceivers()
        }
    }

    private func walk(_ children: [Node], _ parent: Int?, into placed: inout [(node: Node, parent: Int?)]) {
        for child in children where Self.entityTypes.contains(child.type) {
            placed.append((child, parent))
            if child.type == "Group" { walk(child.children, child.id, into: &placed) }
        }
    }

    /// Applies one entity's props, and observes them for its next change.
    private func observe(_ id: Int) {
        guard let entry = entries[id], let node = entry.node else { return }
        applied += 1
        let geometry = entry.geometryKey
        withObservationTracking {
            update(entry, node)
            let name = node.string("name")
            if name != entry.name {
                if let old = entry.name, names[old] == id { names[old] = nil }
                entry.name = name
            }
            if let name { names[name] = id }
        } onChange: { [weak self] in
            self?.mark { $0.dirtyNodes.insert(id) }
        }
        if entry.geometryKey != geometry { receiversDirty = true }
    }

    /// Notes a change (observation callbacks come from any thread) and syncs once, on a later main-queue turn.
    private nonisolated func mark(_ change: @escaping @MainActor (SceneModel) -> Void) {
        DispatchQueue.main.async { [weak self] in
            MainActor.assumeIsolated {
                guard let self else { return }
                change(self)
                guard !self.scheduled else { return }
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

    private func applyScene(_ node: Node) {
        autoRotate = Float(node.double("autoRotate") ?? 0)
        if !node.bool("ar") { applyCamera(node) }
        // Juice: a new `shake` value shakes the camera.
        let shake = node.prop("shake")
        let shakeTrigger = (shake as? [String: Any])?["trigger"] ?? shake
        let shakeKey = Self.key(shakeTrigger)
        if shakeKey != lastShake {
            if !lastShake.isEmpty, shakeTrigger != nil, !(shakeTrigger is NSNull) {
                let spec = shake as? [String: Any] ?? [:]
                shakeAmount = float(spec["amount"]) ?? 0.08
                shakeDecay = shakeAmount / max(0.05, float(spec["duration"]) ?? 0.3)
            }
            lastShake = shakeKey
        }
        let environment = node.string("environment") ?? "studio"
        if environment != environmentName {
            environmentName = environment
            Task { await setEnvironment(environment) }
        }
        if let gravity = vector(node.prop("gravity")) {
            var simulation = root.components[PhysicsSimulationComponent.self] ?? PhysicsSimulationComponent()
            simulation.gravity = gravity
            root.components.set(simulation)
        }
    }

    static let entityTypes: Set<String> = ["Box", "Sphere", "Plane", "Cylinder", "Cone", "Text3D", "Model", "Group", "Light", "Particles"]

    private func make(_ node: Node) -> Entry {
        let entity: Entity
        switch node.type {
        case "Box", "Sphere", "Plane", "Cylinder", "Cone": entity = ModelEntity()
        case "Light":
            switch node.string("type") ?? "directional" {
            case "point": entity = PointLight()
            case "spot": entity = SpotLight()
            default: entity = DirectionalLight()
            }
        default: entity = Entity()
        }
        entity.name = "node-\(node.id)"
        let entry = Entry(entity)
        entry.model = entity as? ModelEntity
        entries[node.id] = entry
        byEntity[ObjectIdentifier(entity)] = node.id
        return entry
    }

    private func update(_ entry: Entry, _ node: Node) {
        let entity = entry.entity
        // Geometry: rebuilt only when its props change.
        let geometryKey = Self.key(node.type, ["size", "radius", "height", "width", "depth", "cornerRadius", "text", "font", "weight", "src"].map { node.prop($0) })
        if geometryKey != entry.geometryKey {
            entry.geometryKey = geometryKey
            buildGeometry(entry, node)
            entry.physicsKey = ""   // its collision shape follows the mesh
        }
        let materialKey = Self.key(node.prop("material"))
        if materialKey != entry.materialKey {
            entry.materialKey = materialKey
            applyMaterial(entry, node)
        }
        // Transform: only when the props change, so physics bodies keep moving between renders.
        let transformKey = Self.key(node.prop("position"), node.prop("rotation"), node.prop("scale"), node.prop("lookAt"))
        if transformKey != entry.transformKey {
            entry.transformKey = transformKey
            entity.position = vector(node.prop("position")) ?? .zero
            entity.orientation = rotation(node.prop("rotation"))
            entity.scale = vector(node.prop("scale"), uniform: true) ?? .one
            if let target = vector(node.prop("lookAt")) { entity.look(at: target, from: entity.position, relativeTo: entity.parent) }
            if var motion = entity.components[PhysicsMotionComponent.self] {
                motion.linearVelocity = .zero
                motion.angularVelocity = .zero
                entity.components.set(motion)
            }
        }
        entity.isEnabled = (node.prop("visible") as? Bool) ?? true
        let physicsKey = Self.key(node.prop("physics"), node.prop("onTap"), node.prop("onDrag"), node.prop("onContact") != nil)
        if physicsKey != entry.physicsKey {
            entry.physicsKey = physicsKey
            applyPhysics(entry, node)
        }
        if node.type == "Light" {
            let key = Self.key(node.prop("color"), node.prop("intensity"), node.prop("castsShadow"), node.prop("range"), node.prop("angle"))
            if key != entry.lightKey { entry.lightKey = key; applyLight(entity, node) }
        }
        if node.type == "Particles" {
            let key = Self.key(node.prop("preset"), node.prop("color"), node.prop("colors"), node.prop("birthRate"), node.prop("size"),
                               node.prop("speed"), node.prop("lifeSpan"), node.prop("emitting"), node.prop("burst"), node.prop("count"), node.prop("spread"))
            if key != entry.particlesKey { entry.particlesKey = key; applyParticles(entity, node) }
        }
    }

    // MARK: Geometry and materials

    private func buildGeometry(_ entry: Entry, _ node: Node) {
        switch node.type {
        case "Box":
            let size = vector(node.prop("size"), uniform: true) ?? [0.5, 0.5, 0.5]
            entry.model?.model = ModelComponent(mesh: .generateBox(size: size, cornerRadius: Float(node.double("cornerRadius") ?? 0)), materials: [SimpleMaterial()])
        case "Sphere":
            entry.model?.model = ModelComponent(mesh: .generateSphere(radius: Float(node.double("radius") ?? 0.25)), materials: [SimpleMaterial()])
        case "Plane":
            let size = (node.prop("size") as? [Any]).flatMap { $0.count == 2 ? SIMD2<Float>(float($0[0]) ?? 1, float($0[1]) ?? 1) : nil }
                ?? SIMD2(Float(node.double("width") ?? node.double("size") ?? 2), Float(node.double("depth") ?? node.double("size") ?? 2))
            entry.model?.model = ModelComponent(mesh: .generatePlane(width: size.x, depth: size.y, cornerRadius: Float(node.double("cornerRadius") ?? 0)), materials: [SimpleMaterial()])
        case "Cylinder":
            entry.model?.model = ModelComponent(mesh: .generateCylinder(height: Float(node.double("height") ?? 0.5), radius: Float(node.double("radius") ?? 0.25)), materials: [SimpleMaterial()])
        case "Cone":
            entry.model?.model = ModelComponent(mesh: .generateCone(height: Float(node.double("height") ?? 0.5), radius: Float(node.double("radius") ?? 0.25)), materials: [SimpleMaterial()])
        case "Text3D":
            entry.model?.removeFromParent()
            let size = CGFloat(node.double("size") ?? 0.2)
            let weight: PlatformFont.Weight = switch node.string("weight") {
            case "bold": .bold
            case "heavy", "black": .heavy
            case "semibold": .semibold
            case "light": .light
            default: .medium
            }
            let mesh = MeshResource.generateText(node.string("text") ?? "", extrusionDepth: Float(node.double("depth") ?? 0.04),
                                                 font: .systemFont(ofSize: size, weight: weight), containerFrame: .zero, alignment: .center,
                                                 lineBreakMode: .byWordWrapping)
            let model = ModelEntity(mesh: mesh, materials: [SimpleMaterial()])
            // Centered on its position (text meshes start at the baseline's left end).
            let bounds = mesh.bounds
            model.position = -bounds.center
            entry.entity.addChild(model)
            entry.model = model
        case "Model":
            loadModel(entry, node)
        default:
            break
        }
    }

    private func loadModel(_ entry: Entry, _ node: Node) {
        guard let src = node.string("src"), let url = URL(string: src), src != entry.modelSource else { return }
        entry.modelSource = src
        entry.entity.children.removeAll()
        if let refusal = runtime?.loadRefusal(url) { return warn(node.id, refusal) }
        let fit = node.double("fit").map(Float.init)
        let id = node.id
        loadingModels += 1
        Task { [weak self, weak entity = entry.entity] in
            defer { self?.loadingModels -= 1 }
            do {
                let (download, _) = try await URLSession.shared.download(from: url)
                let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + "." + (url.pathExtension.isEmpty ? "usdz" : url.pathExtension))
                try FileManager.default.moveItem(at: download, to: file)
                defer { try? FileManager.default.removeItem(at: file) }
                let loaded = try await Entity(contentsOf: file)
                guard let entity, self?.entries.values.contains(where: { $0.entity === entity && $0.modelSource == src }) == true else { return }
                if let fit {
                    let bounds = loaded.visualBounds(relativeTo: nil)
                    let largest = max(bounds.extents.x, bounds.extents.y, bounds.extents.z)
                    if largest > 0 { loaded.scale *= fit / largest }
                    loaded.position = -loaded.visualBounds(relativeTo: nil).center
                }
                entity.addChild(loaded)
                self?.applyLightReceivers()
            } catch {
                self?.warn(id, "Model \(src): \(error.localizedDescription)")
            }
        }
    }

    private func applyMaterial(_ entry: Entry, _ node: Node) {
        guard let model = entry.model, model.model != nil else { return }
        let spec = node.dict("material") ?? [:]
        // Opacity 0: not drawn at all (a transparent material still shows reflections), still solid
        // for physics: invisible walls.
        if let opacity = float(spec["opacity"]), opacity <= 0.001 {
            model.components.set(OpacityComponent(opacity: 0))
        } else {
            model.components.remove(OpacityComponent.self)
        }
        let base = platformColor(spec["color"]) ?? PlatformColor(white: 0.85, alpha: 1)
        if spec["unlit"] as? Bool == true {
            model.model?.materials = [UnlitMaterial(color: base)]
            return
        }
        var material = PhysicallyBasedMaterial()
        material.baseColor = .init(tint: base)
        material.metallic = .init(floatLiteral: float(spec["metallic"]) ?? 0)
        material.roughness = .init(floatLiteral: float(spec["roughness"]) ?? 0.5)
        if let emissive = platformColor(spec["emissive"]) {
            material.emissiveColor = .init(color: emissive)
            material.emissiveIntensity = float(spec["emissiveIntensity"]) ?? 1
        }
        if let opacity = float(spec["opacity"]), opacity < 1 {
            material.blending = .transparent(opacity: .init(floatLiteral: opacity))
        }
        if let clearcoat = float(spec["clearcoat"]) { material.clearcoat = .init(floatLiteral: clearcoat) }
        model.model?.materials = [material]
        if let texture = spec["texture"] as? String, let url = URL(string: texture) {
            if let refusal = runtime?.loadRefusal(url) { return warn(node.id, refusal) }
            let key = entry.materialKey
            Task { [weak model] in
                guard let (data, _) = try? await URLSession.shared.data(from: url),
                      let source = CGImageSourceCreateWithData(data as CFData, nil),
                      let image = CGImageSourceCreateImageAtIndex(source, 0, nil),
                      let resource = try? await TextureResource(image: image, options: .init(semantic: .color)),
                      let model, entry.materialKey == key else { return }
                material.baseColor = .init(tint: .white, texture: .init(resource))
                model.model?.materials = [material]
            }
        }
    }

    // MARK: Physics and input

    private func applyPhysics(_ entry: Entry, _ node: Node) {
        let entity = entry.entity
        let spec: [String: Any] = (node.prop("physics") as? String).map { ["mode": $0] } ?? node.dict("physics") ?? [:]
        let interactive = node.prop("onTap") != nil || node.prop("onDrag") != nil
        let contacts = node.prop("onContact") != nil
        let mode = spec["mode"] as? String
        guard mode != nil || interactive || contacts else {
            entity.components.remove(PhysicsBodyComponent.self)
            entity.components.remove(CollisionComponent.self)
            return
        }
        if let shape = collisionShape(entry, node) {
            // `sensor`: a trigger that physics bodies pass through (still reporting contacts).
            // (Two triggers never report each other, so `onContact` alone gets a default shape.)
            let trigger = spec["sensor"] as? Bool ?? false
            entity.components.set(CollisionComponent(shapes: [shape], mode: trigger ? .trigger : .default))
        }
        if interactive { entity.components.set(InputTargetComponent()) }
        guard let mode else {
            entity.components.remove(PhysicsBodyComponent.self)
            return
        }
        let material = PhysicsMaterialResource.generate(staticFriction: float(spec["friction"]) ?? 0.6,
                                                        dynamicFriction: float(spec["friction"]) ?? 0.5,
                                                        restitution: float(spec["restitution"]) ?? 0.4)
        let bodyMode: PhysicsBodyMode = switch mode {
        case "static": .static
        case "kinematic": .kinematic
        default: .dynamic
        }
        var body = PhysicsBodyComponent(massProperties: .init(mass: float(spec["mass"]) ?? 1), material: material, mode: bodyMode)
        body.linearDamping = float(spec["linearDamping"]) ?? 0.1
        body.angularDamping = float(spec["angularDamping"]) ?? 0.2
        entity.components.set(body)
        if bodyMode == .dynamic, entity.components[PhysicsMotionComponent.self] == nil {
            entity.components.set(PhysicsMotionComponent())
        }
    }

    private func collisionShape(_ entry: Entry, _ node: Node) -> ShapeResource? {
        switch node.type {
        case "Box": return .generateBox(size: vector(node.prop("size"), uniform: true) ?? [0.5, 0.5, 0.5])
        case "Sphere": return .generateSphere(radius: Float(node.double("radius") ?? 0.25))
        case "Plane":
            let bounds = entry.model?.model?.mesh.bounds
            let extents = bounds?.extents ?? [2, 0, 2]
            return ShapeResource.generateBox(width: extents.x, height: 0.02, depth: extents.z).offsetBy(translation: [0, -0.01, 0])
        default:
            let bounds = entry.entity.visualBounds(relativeTo: entry.entity)
            guard bounds.extents.x > 0 else { return .generateBox(size: [0.2, 0.2, 0.2]) }
            return ShapeResource.generateBox(size: bounds.extents).offsetBy(translation: bounds.center)
        }
    }

    /// `ref.current.applyImpulse([x, y, z])` (newton-seconds) on a dynamic body.
    func applyImpulse(_ id: Int, _ impulse: SIMD3<Float>, torque: SIMD3<Float>?) -> Bool {
        guard let entity = entries[id]?.entity, entity.components[PhysicsBodyComponent.self] != nil else { return false }
        if let body = entity as? (Entity & HasPhysicsBody) {
            body.applyLinearImpulse(impulse, relativeTo: nil)
            if let torque { body.applyAngularImpulse(torque, relativeTo: nil) }
        } else {
            var motion = entity.components[PhysicsMotionComponent.self] ?? PhysicsMotionComponent()
            let mass = entity.components[PhysicsBodyComponent.self]?.massProperties.mass ?? 1
            motion.linearVelocity += impulse / max(mass, 0.001)
            if let torque { motion.angularVelocity += torque / max(mass, 0.001) }
            entity.components.set(motion)
        }
        return true
    }

    /// `ref.current.setVelocity([x, y, z])` (meters/second) on a dynamic or kinematic body.
    func setVelocity(_ id: Int, _ velocity: SIMD3<Float>) -> Bool {
        guard let entity = entries[id]?.entity, entity.components[PhysicsBodyComponent.self] != nil else { return false }
        var motion = entity.components[PhysicsMotionComponent.self] ?? PhysicsMotionComponent()
        motion.linearVelocity = velocity
        entity.components.set(motion)
        return true
    }

    /// Where a body is now (physics moves it without React knowing).
    func transform(of id: Int) -> [String: Any]? {
        guard let entity = entries[id]?.entity else { return nil }
        let p = entity.position(relativeTo: root)
        let euler = eulerDegrees(entity.orientation(relativeTo: root))
        return ["position": [p.x, p.y, p.z].map(Double.init), "rotation": [euler.x, euler.y, euler.z].map(Double.init)]
    }

    // MARK: Lights and particles

    private func applyLight(_ entity: Entity, _ node: Node) {
        let color = platformColor(node.prop("color")) ?? .white
        if let light = entity as? DirectionalLight {
            light.light.color = color
            light.light.intensity = Float(node.double("intensity") ?? 2000)
            if node.bool("castsShadow") { light.shadow = DirectionalLightComponent.Shadow() } else { light.shadow = nil }
            if node.prop("rotation") == nil, node.prop("lookAt") == nil {
                light.look(at: .zero, from: vector(node.prop("position")) ?? [1, 2, 1], relativeTo: light.parent)
            }
        } else if let light = entity as? PointLight {
            light.light.color = color
            light.light.intensity = Float(node.double("intensity") ?? 5000)
            light.light.attenuationRadius = Float(node.double("range") ?? 5)
        } else if let light = entity as? SpotLight {
            light.light.color = color
            light.light.intensity = Float(node.double("intensity") ?? 10000)
            light.light.attenuationRadius = Float(node.double("range") ?? 6)
            light.light.outerAngleInDegrees = Float(node.double("angle") ?? 45)
            if node.bool("castsShadow") { light.shadow = SpotLightComponent.Shadow() } else { light.shadow = nil }
        }
    }

    private var bursts: [Int: Any] = [:]

    private func applyParticles(_ entity: Entity, _ node: Node) {
        var emitter = Self.particles(node.string("preset") ?? "sparkles")
        let colors = (node.prop("colors") as? [Any])?.compactMap(platformColor) ?? []
        if colors.count >= 2 {
            emitter.mainEmitter.color = .constant(.random(a: colors[0], b: colors[1]))
        } else if let color = platformColor(node.prop("color")) ?? colors.first {
            emitter.mainEmitter.color = .constant(.single(color))
        }
        if let rate = node.double("birthRate") { emitter.mainEmitter.birthRate = Float(rate) }
        if let size = node.double("size") { emitter.mainEmitter.size = Float(size) }
        if let speed = node.double("speed") { emitter.speed = Float(speed) }
        if let life = node.double("lifeSpan") { emitter.mainEmitter.lifeSpan = life }
        if let spread = vector(node.prop("spread")) { emitter.emitterShapeSize = spread }
        emitter.isEmitting = (node.prop("emitting") as? Bool) ?? true
        // `burst`: a number that changes for each burst (a counter): `count` particles at once, or
        // that many when there's no `count`.
        let burst = node.prop("burst")
        let previous = bursts[node.id]
        bursts[node.id] = burst
        let existing = entity.components[ParticleEmitterComponent.self]
        entity.components.set(emitter)
        if let fires = (burst as? NSNumber)?.intValue, fires > 0, previous == nil || Self.key(previous) != Self.key(burst) {
            let count = node.double("count").map { Int($0) } ?? fires
            var fired = entity.components[ParticleEmitterComponent.self] ?? emitter
            fired.burstCount = count
            fired.burst()
            entity.components.set(fired)
        }
        _ = existing
    }

    static func particles(_ preset: String) -> ParticleEmitterComponent {
        switch preset {
        case "fireworks": return .Presets.fireworks
        case "rain": return .Presets.rain
        case "snow": return .Presets.snow
        case "impact": return .Presets.impact
        case "sparks": return .Presets.sparks
        case "magic", "sparkles": return .Presets.magic
        case "fire":
            var fire = ParticleEmitterComponent.Presets.sparks
            fire.emitterShape = .sphere
            fire.emitterShapeSize = [0.08, 0.02, 0.08]
            fire.emissionDirection = [0, 1, 0]
            fire.speed = 0.25
            fire.speedVariation = 0.1
            fire.mainEmitter.birthRate = 600
            fire.mainEmitter.lifeSpan = 0.9
            fire.mainEmitter.size = 0.05
            fire.mainEmitter.sizeMultiplierAtEndOfLifespan = 0.1
            fire.mainEmitter.acceleration = [0, 0.4, 0]
            fire.mainEmitter.blendMode = .additive
            fire.mainEmitter.color = .evolving(start: .single(PlatformColor(red: 1, green: 0.85, blue: 0.3, alpha: 1)),
                                               end: .single(PlatformColor(red: 0.9, green: 0.15, blue: 0.05, alpha: 1)))
            fire.mainEmitter.noiseStrength = 0.2
            return fire
        case "confetti":
            var confetti = ParticleEmitterComponent()
            confetti.emitterShape = .plane
            confetti.emitterShapeSize = [0.6, 0, 0.6]
            confetti.emissionDirection = [0, 1, 0]
            confetti.speed = 1.2
            confetti.speedVariation = 0.6
            confetti.mainEmitter.birthRate = 120
            confetti.mainEmitter.lifeSpan = 3
            confetti.mainEmitter.size = 0.025
            confetti.mainEmitter.sizeVariation = 0.01
            confetti.mainEmitter.acceleration = [0, -1.5, 0]
            confetti.mainEmitter.spreadingAngle = 0.6
            confetti.mainEmitter.angularSpeed = 6
            confetti.mainEmitter.angularSpeedVariation = 4
            confetti.mainEmitter.billboardMode = .free(axis: [0, 1, 0], variation: 1)
            confetti.mainEmitter.opacityCurve = .quickFadeInOut
            confetti.mainEmitter.color = .constant(.random(a: PlatformColor(red: 1, green: 0.3, blue: 0.4, alpha: 1),
                                                           b: PlatformColor(red: 0.2, green: 0.6, blue: 1, alpha: 1)))
            return confetti
        default:
            return .Presets.magic
        }
    }

    // MARK: Environment lighting

    /// Sets the environment light and waits for it (snapshots).
    func loadEnvironment(_ name: String) async {
        environmentName = name
        await setEnvironment(name)
    }

    private func setEnvironment(_ name: String) async {
        guard name != "none" else {
            lighting.components.remove(ImageBasedLightComponent.self)
            return
        }
        guard let image = Self.environmentImage(name),
              let resource = try? await EnvironmentResource(equirectangular: image, withName: "swiftjsx-\(name)") else { return }
        guard environmentName == name else { return }
        lighting.components.set(ImageBasedLightComponent(source: .single(resource), intensityExponent: 0.4))
        applyLightReceivers()
        self.environment = resource
        onEnvironment?()
    }

    /// The scene's environment, for the skybox (when `background` is "environment").
    private(set) var environment: EnvironmentResource?
    /// Called when the environment has loaded (the view shows it as the sky).
    var onEnvironment: (() -> Void)?

    /// Every model receives the environment's light.
    private func applyLightReceivers() {
        guard lighting.components[ImageBasedLightComponent.self] != nil else { return }
        func visit(_ entity: Entity) {
            if entity is ModelEntity || entity.components[ModelComponent.self] != nil {
                entity.components.set(ImageBasedLightReceiverComponent(imageBasedLight: lighting))
            }
            entity.children.forEach(visit)
        }
        visit(root)
    }

    /// A small equirectangular sky: a vertical gradient (and a bright band, like softboxes, for "studio").
    static func environmentImage(_ name: String) -> CGImage? {
        let stops: [(Double, (Double, Double, Double))] = switch name {
        case "sunset": [(0, (0.25, 0.2, 0.45)), (0.45, (1.0, 0.55, 0.3)), (0.55, (0.9, 0.4, 0.3)), (1, (0.15, 0.1, 0.15))]
        case "dawn": [(0, (0.55, 0.7, 0.95)), (0.5, (1.0, 0.85, 0.75)), (1, (0.4, 0.4, 0.45))]
        case "night": [(0, (0.02, 0.03, 0.1)), (0.5, (0.1, 0.12, 0.25)), (1, (0.02, 0.02, 0.04))]
        case "day": [(0, (0.35, 0.6, 1.0)), (0.5, (0.85, 0.92, 1.0)), (0.55, (0.5, 0.5, 0.45)), (1, (0.3, 0.28, 0.25))]
        default: [(0, (0.95, 0.95, 0.97)), (0.3, (1.0, 1.0, 1.0)), (0.5, (0.75, 0.76, 0.8)), (1, (0.35, 0.35, 0.38))]
        }
        let width = 256, height = 128
        var pixels = [UInt8](repeating: 255, count: width * height * 4)
        for y in 0..<height {
            let t = Double(y) / Double(height - 1)
            var color = stops.last!.1
            for (a, b) in zip(stops, stops.dropFirst()) where t >= a.0 && t <= b.0 {
                let f = (t - a.0) / max(b.0 - a.0, 0.0001)
                color = (a.1.0 + (b.1.0 - a.1.0) * f, a.1.1 + (b.1.1 - a.1.1) * f, a.1.2 + (b.1.2 - a.1.2) * f)
            }
            for x in 0..<width {
                var c = color
                // Studio: two soft light panels above.
                if name == "studio", t > 0.12, t < 0.3, (x % 128) > 30, (x % 128) < 70 { c = (1, 1, 1) }
                let i = (y * width + x) * 4
                pixels[i] = UInt8(min(255, c.0 * 255)); pixels[i + 1] = UInt8(min(255, c.1 * 255)); pixels[i + 2] = UInt8(min(255, c.2 * 255))
            }
        }
        guard let provider = CGDataProvider(data: Data(pixels) as CFData) else { return nil }
        return CGImage(width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: width * 4,
                       space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipLast.rawValue),
                       provider: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent)
    }

    /// After every sync: new models receive the environment's light.
    func finishSync() { applyLightReceivers() }

    // MARK: Values

    static func key(_ values: Any?...) -> String {
        values.map { value -> String in
            guard let value else { return "-" }
            if let dict = value as? [String: Any] {
                return "{" + dict.keys.sorted().map { "\($0):\(key(dict[$0]))" }.joined(separator: ",") + "}"
            }
            if let array = value as? [Any] { return "[" + array.map { key($0) }.joined(separator: ",") + "]" }
            return "\(value)"
        }.joined(separator: "|")
    }

    private static func key(_ values: [Any?]) -> String { values.map { key($0) }.joined(separator: "|") }
    private static func key(_ type: String, _ values: [Any?]) -> String { type + ":" + key(values) }
}

// MARK: Prop parsing

typealias PlatformFont = MeshResource.Font

func float(_ value: Any?) -> Float? {
    // Not `value is Bool`: an NSNumber 0 or 1 from JS casts to Bool too.
    guard let number = value as? NSNumber, CFGetTypeID(number) != CFBooleanGetTypeID() else { return nil }
    return number.floatValue
}

/// `[x, y, z]`, `{ x, y, z }`, or (with `uniform`) one number for all three.
func vector(_ value: Any?, uniform: Bool = false) -> SIMD3<Float>? {
    if let array = value as? [Any], array.count >= 3, let x = float(array[0]), let y = float(array[1]), let z = float(array[2]) { return [x, y, z] }
    if let dict = value as? [String: Any] { return [float(dict["x"]) ?? 0, float(dict["y"]) ?? 0, float(dict["z"]) ?? 0] }
    if uniform, let n = float(value) { return [n, n, n] }
    return nil
}

/// Euler angles in degrees, `[x, y, z]`, applied in that order (pitch, then yaw, then roll).
func rotation(_ value: Any?) -> simd_quatf {
    guard let degrees = vector(value) else { return simd_quatf(angle: 0, axis: [0, 1, 0]) }
    let r = degrees * .pi / 180
    return simd_quatf(angle: r.y, axis: [0, 1, 0]) * simd_quatf(angle: r.x, axis: [1, 0, 0]) * simd_quatf(angle: r.z, axis: [0, 0, 1])
}

func eulerDegrees(_ q: simd_quatf) -> SIMD3<Float> {
    // For the y·x·z order `rotation` builds.
    let m = simd_float3x3(q)
    let x = asin(-max(-1, min(1, m[2][1])))
    let y = atan2(m[2][0], m[2][2])
    let z = atan2(m[0][1], m[1][1])
    return SIMD3(x, y, z) * 180 / .pi
}

@MainActor
func platformColor(_ value: Any?) -> PlatformColor? {
    guard let color = color(value) else { return nil }
    let resolved = color.resolve(in: EnvironmentValues())
    return PlatformColor(red: CGFloat(resolved.red), green: CGFloat(resolved.green), blue: CGFloat(resolved.blue), alpha: CGFloat(resolved.opacity))
}

// MARK: The view

struct Scene3DHost: View {
    let node: Node
    @Environment(\.jsxRuntime) private var runtime
    @State private var model = SceneModel()
    @State private var dragStart: Float?
    @State private var orbitStart: (Float, Float, Float)?
    @State private var zoomStart: Float?
    /// Bumped when the environment loads, so the sky updates. (A class held
    /// weakly by the model: a closure over this view's state would keep the model alive.)
    @State private var environmentLoaded = Tick()

    @Observable final class Tick { var count = 0 }

    var body: some View {
        let controls = node.string("controls") ?? "orbit"
        let ar = node.bool("ar")
        let _ = environmentLoaded.count
        if runtime == nil || runtime?.stillScenes[node.id] != nil {
            // A widget (no RealityKit there) or an offscreen render: the picture taken for it.
            snapshot
        } else if ar && !(runtime?.guest.map { $0.capabilities.contains(.camera) } ?? true) {
            unavailable("AR needs the \"camera\" permission in manifest.json.")
        } else {
            if ar && !Self.arAvailable {
                // The simulator or a Mac: the scene in 3D, framed around what's in it.
                scene(controls: controls == "none" ? "orbit" : controls, ar: false)
                    .overlay(alignment: .top) {
                        Label("AR runs on a phone", systemImage: "arkit")
                            .font(.caption).padding(.horizontal, 10).padding(.vertical, 5)
                            .background(.ultraThinMaterial, in: Capsule()).padding(8)
                    }
            } else {
                scene(controls: controls, ar: ar)
            }
        }
    }

    @ViewBuilder
    private var snapshot: some View {
        if let url = node.string("snapshot") ?? runtime?.stillScenes[node.id], let comma = url.firstIndex(of: ","),
           let data = Data(base64Encoded: String(url[url.index(after: comma)...])), let image = platformImage(data) {
            image.resizable().scaledToFill()
        } else {
            Color.clear
        }
    }

    private func platformImage(_ data: Data) -> Image? {
        #if canImport(UIKit)
        UIImage(data: data).map { Image(uiImage: $0) }
        #else
        NSImage(data: data).map { Image(nsImage: $0) }
        #endif
    }

    private func unavailable(_ text: String) -> some View {
        ZStack {
            Color.black
            Label(text, systemImage: "arkit").font(.footnote).foregroundStyle(.white.opacity(0.7)).padding()
        }
    }

    @ViewBuilder
    private func scene(controls: String, ar: Bool) -> some View {
        let reality = RealityView { content in
            await setUp(&content, ar: ar)
        } update: { content in
            content.environment = background()
        }
        .gesture(SpatialTapGesture().targetedToAnyEntity().onEnded { value in
            guard let id = model.nodeID(for: value.entity), let target = runtime?.tree.node(id), target.prop("onTap") != nil else { return }
            runtime?.fire(target, "onTap", model.transform(of: id) ?? [:])
        })
        .simultaneousGesture(entityDrag)
        .onDisappear { model.detach() }
        if !ar && controls == "turntable" {
            reality.simultaneousGesture(turntable)
        } else if !ar && controls == "orbit" {
            reality.simultaneousGesture(orbit).simultaneousGesture(zoom)
        } else {
            reality
        }
    }

    private func background() -> RealityViewEnvironment {
        if node.string("background") == "environment", let environment = model.environment { return .skybox(environment) }
        return .default
    }

    /// Whether `ar` can show the camera (a real iPhone or iPad).
    static var arAvailable: Bool {
        #if os(iOS) && !targetEnvironment(simulator)
        true
        #else
        false
        #endif
    }

    private func setUp(_ content: inout RealityViewCameraContent, ar: Bool) async {
        #if os(iOS)
        if ar {
            content.camera = .spatialTracking
            let anchor = AnchorEntity(.plane(.horizontal, classification: .any, minimumBounds: [0.2, 0.2]))
            anchor.addChild(model.root)
            content.add(anchor)
            model.attach(node, runtime: runtime)
            model.finishSync()
            return
        }
        #endif
        content.camera = .virtual
        model.onEnvironment = { [weak tick = environmentLoaded] in tick?.count += 1 }
        let spec = node.dict("camera") ?? [:]
        let camera = model.camera
        let target = vector(spec["target"]) ?? .zero
        content.add(camera)
        content.add(model.root)
        let pivot = Entity()
        pivot.position = target
        content.add(pivot)
        content.cameraTarget = pivot
        // Turntable spin, the follow camera, shake. Weak: the model keeps the subscriptions.
        model.subscription = content.subscribe(to: SceneEvents.Update.self, on: nil, componentType: nil) { [weak model] event in
            MainActor.assumeIsolated {
                model?.frame(Float(min(event.deltaTime, 0.05)))
            }
        }
        model.contacts = content.subscribe(to: CollisionEvents.Began.self, on: nil, componentType: nil) { [weak model] event in
            MainActor.assumeIsolated {
                model?.contact(event.entityA, event.entityB, impulse: event.impulse)
            }
        }
        model.attach(node, runtime: runtime)
        model.finishSync()
        // An AR scene shown without AR, with no camera of its own: frame what's in it
        // (it's sized for a desk, so the default camera would be far away).
        if node.bool("ar"), node.dict("camera") == nil {
            let bounds = model.root.visualBounds(relativeTo: nil)
            let size = max(bounds.extents.x, bounds.extents.y, bounds.extents.z)
            if size > 0, size.isFinite {
                model.orbitTarget = bounds.center
                pivot.position = bounds.center
                model.setOrbit(from: bounds.center + SIMD3<Float>(0, size * 0.8, size * 2.2))
            }
        }
    }

    /// Orbit: dragging circles the camera around its target.
    private var orbit: some Gesture {
        DragGesture(minimumDistance: 2)
            .onChanged { value in
                let start = orbitStart ?? (model.azimuth, model.elevation, model.distance)
                if orbitStart == nil { orbitStart = start }
                model.azimuth = start.0 - Float(value.translation.width) * 0.008
                model.elevation = min(1.45, max(-1.2, start.1 + Float(value.translation.height) * 0.006))
                model.placeCamera()
            }
            .onEnded { _ in orbitStart = nil }
    }

    /// Orbit: pinching moves the camera closer or farther.
    private var zoom: some Gesture {
        MagnifyGesture()
            .onChanged { value in
                let start = zoomStart ?? model.distance
                if zoomStart == nil { zoomStart = start }
                model.distance = min(50, max(0.3, start / Float(value.magnification)))
                model.placeCamera()
            }
            .onEnded { _ in zoomStart = nil }
    }

    /// Dragging spins the scene around its vertical axis.
    private var turntable: some Gesture {
        DragGesture(minimumDistance: 2)
            .onChanged { value in
                let start = dragStart ?? model.turn
                if dragStart == nil { dragStart = start }
                model.turn = start + Float(value.translation.width) * 0.01
                model.root.orientation = simd_quatf(angle: model.turn, axis: [0, 1, 0])
            }
            .onEnded { _ in dragStart = nil }
    }

    /// `onDrag` on an entity: the finger's movement in points and velocity, like views' `onDrag`.
    private var entityDrag: some Gesture {
        DragGesture(minimumDistance: 4).targetedToAnyEntity()
            .onChanged { value in
                guard let id = model.nodeID(for: value.entity), let target = runtime?.tree.node(id), target.prop("onDrag") != nil else { return }
                runtime?.fire(target, "onDrag", ["x": value.translation.width, "y": value.translation.height])
            }
            .onEnded { value in
                guard let id = model.nodeID(for: value.entity), let target = runtime?.tree.node(id), target.prop("onDragEnd") != nil else { return }
                runtime?.fire(target, "onDragEnd", ["x": value.translation.width, "y": value.translation.height,
                                                     "velocityX": value.velocity.width, "velocityY": value.velocity.height])
            }
    }
}
