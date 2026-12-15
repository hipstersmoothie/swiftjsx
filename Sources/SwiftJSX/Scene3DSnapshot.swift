import CoreGraphics
import Foundation
import ImageIO
import Metal
import RealityKit
import SwiftUI
import UniformTypeIdentifiers

/// A still picture of a `<Scene3D>`, rendered offscreen with `RealityRenderer`:
/// what widgets show, since they can't run RealityKit. Taken by
/// `renderHeadless(…, sceneSnapshots:)` and stored in the scene's `snapshot`
/// prop (a PNG data URL); `Scene3DHost` draws that image when there's no runtime.
/// Physics doesn't run (bodies are where they start) and USDZ models that
/// haven't loaded within the wait are missing.
@MainActor
enum SceneSnapshot {
    static func png(_ node: Node, runtime: JSXRuntime?, size: CGSize, scale: CGFloat = 2) async -> Data? {
        guard let device = MTLCreateSystemDefaultDevice(), size.width >= 1, size.height >= 1,
              let renderer = try? RealityRenderer() else { return nil }
        let model = SceneModel()
        model.attach(node, runtime: runtime)
        defer { model.detach() }
        await model.loadEnvironment(node.string("environment") ?? "studio")
        // USDZ models load asynchronously: give them a moment.
        for _ in 0..<30 where model.loadingModels > 0 { try? await Task.sleep(for: .milliseconds(100)) }
        model.finishSync()

        let spec = node.dict("camera") ?? [:]
        model.camera.camera.fieldOfViewInDegrees = float(spec["fov"]) ?? 50
        model.orbitTarget = vector(spec["target"]) ?? .zero
        model.setOrbit(from: vector(spec["position"]) ?? [0, 1, 3])
        renderer.entities.append(model.root)
        renderer.entities.append(model.camera)
        renderer.activeCamera = model.camera

        let width = Int(size.width * scale), height = Int(size.height * scale)
        let descriptor = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm_srgb, width: width, height: height, mipmapped: false)
        descriptor.usage = [.renderTarget, .shaderRead]
        descriptor.storageMode = .shared
        guard let texture = device.makeTexture(descriptor: descriptor),
              let output = try? RealityRenderer.CameraOutput(.singleProjection(colorTexture: texture)) else { return nil }
        let rendered: Bool = await withCheckedContinuation { done in
            do {
                try renderer.updateAndRender(deltaTime: 1.0 / 60, cameraOutput: output, onComplete: { _ in done.resume(returning: true) })
            } catch {
                done.resume(returning: false)
            }
        }
        guard rendered else { return nil }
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

    /// The size to draw a scene at: its `frame` if it has numbers, else `fallback`.
    static func size(of node: Node, fallback: CGSize) -> CGSize {
        let frame = node.dict("frame") ?? [:]
        func number(_ key: String) -> CGFloat? {
            guard let n = frame[key] as? NSNumber, n.doubleValue.isFinite, n.doubleValue > 0 else { return nil }
            return CGFloat(n.doubleValue)
        }
        return CGSize(width: min(number("width") ?? fallback.width, 1200), height: min(number("height") ?? fallback.height, 1200))
    }
}

extension JSXRuntime {
    /// Takes stills of the scenes for `renderImage` (where RealityKit doesn't
    /// draw) and returns how many there are.
    public func prepareStillScenes(fallback: CGSize) async -> Int {
        let shots = await sceneSnapshots(fallback: fallback)
        stillScenes = shots
        return shots.count
    }

    /// Back to live scenes after an offscreen render.
    public func dropStillScenes() { stillScenes = [:] }

    /// Snapshots of every `<Scene3D>` showing, by node id, as PNG data URLs.
    func sceneSnapshots(fallback: CGSize) async -> [Int: String] {
        var result: [Int: String] = [:]
        func scenes(_ node: Node) -> [Node] { (node.type == "Scene3D" || node.type == "Scene2D" ? [node] : []) + node.children.flatMap(scenes) }
        for scene in scenes(tree.root).prefix(4) {
            let size = SceneSnapshot.size(of: scene, fallback: fallback)
            let png = scene.type == "Scene2D" ? await Scene2DSnapshot.png(scene, runtime: self, size: size)
                : await SceneSnapshot.png(scene, runtime: self, size: size)
            if let png {
                result[scene.id] = "data:image/png;base64," + png.base64EncodedString()
            }
        }
        return result
    }
}

extension ViewTreeNode {
    /// This tree with `snapshot` props set on the nodes in `snapshots`.
    func withSnapshots(_ snapshots: [Int: String]) -> ViewTreeNode {
        guard !snapshots.isEmpty else { return self }
        var copy = self
        if let url = snapshots[id] { copy.props["snapshot"] = .string(url) }
        copy.children = children.map { $0.withSnapshots(snapshots) }
        return copy
    }
}
