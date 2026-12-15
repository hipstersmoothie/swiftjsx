import SwiftUI
#if canImport(UIKit)
import AVFoundation
import UIKit
#endif

/// `<CameraView facing="back" | "front" ref={camera} />`: the live camera,
/// filling its frame; `await camera.current.capturePhoto({ maxSize })` takes
/// a picture (`{ uri, width, height }`, a JPEG `data:` URL). Guests need the
/// "camera" permission; without it (or without a camera, as in the
/// simulator) it shows why instead.
struct CameraHost: View {
    let node: Node
    @Environment(\.jsxRuntime) private var runtime

    var body: some View {
        let allowed = runtime?.guest.map { $0.capabilities.contains(.camera) } ?? true
        if !allowed {
            placeholder("The camera needs the \"camera\" permission in manifest.json.")
        } else {
            #if canImport(UIKit)
            if AVCaptureDevice.default(for: .video) == nil {
                placeholder("No camera on this device.")
            } else {
                CameraPreview(node: node, runtime: runtime, front: node.prop("facing") as? String == "front")
            }
            #else
            placeholder("No camera on this device.")
            #endif
        }
    }

    private func placeholder(_ text: String) -> some View {
        ZStack {
            Color.black
            Label(text, systemImage: "camera").foregroundStyle(.white.opacity(0.7)).font(.footnote).padding()
        }
    }
}

/// The cameras that are showing, by node id, for `capturePhoto` on a ref.
@MainActor
final class CameraRegistry {
    #if canImport(UIKit)
    private var cameras: [Int: CameraController] = [:]
    func add(_ id: Int, _ camera: CameraController) { cameras[id] = camera }
    func remove(_ id: Int, _ camera: CameraController) { if cameras[id] === camera { cameras[id] = nil } }
    func capture(_ id: Int, maxSize: CGFloat, done: @escaping (Result<Any, DeviceServices.DeviceError>) -> Void) {
        guard let camera = cameras[id] else { return done(.failure(.init(message: "That CameraView isn't showing."))) }
        camera.capture(maxSize: maxSize, done: done)
    }
    func close() {
        cameras.values.forEach { $0.stop() }
        cameras = [:]
    }
    #else
    func capture(_ id: Int, maxSize: CGFloat, done: @escaping (Result<Any, DeviceServices.DeviceError>) -> Void) {
        done(.failure(.init(message: "No camera on this device.")))
    }
    func close() {}
    #endif
}

#if canImport(UIKit)
private struct CameraPreview: UIViewRepresentable {
    let node: Node
    let runtime: JSXRuntime?
    let front: Bool

    func makeUIView(context: Context) -> PreviewView {
        let view = PreviewView()
        let camera = CameraController(front: front)
        view.camera = camera
        view.previewLayer.session = camera.session
        view.previewLayer.videoGravity = .resizeAspectFill
        runtime?.cameras.add(node.id, camera)
        camera.start()
        return view
    }

    func updateUIView(_ view: PreviewView, context: Context) {
        view.camera?.use(front: front)
    }

    static func dismantleUIView(_ view: PreviewView, coordinator: ()) {
        view.camera?.stop()
    }

    final class PreviewView: UIView {
        var camera: CameraController?
        override class var layerClass: AnyClass { AVCaptureVideoPreviewLayer.self }
        var previewLayer: AVCaptureVideoPreviewLayer { layer as! AVCaptureVideoPreviewLayer }
    }
}

/// One capture session with a photo output. Starting and stopping happen on
/// its own queue (they block).
@MainActor
final class CameraController: NSObject, AVCapturePhotoCaptureDelegate {
    let session = AVCaptureSession()
    private let output = AVCapturePhotoOutput()
    private let queue = DispatchQueue(label: "swiftjsx.camera")
    private var front: Bool
    private var waiting: [(CGFloat, (Result<Any, DeviceServices.DeviceError>) -> Void)] = []

    init(front: Bool) {
        self.front = front
        super.init()
        session.sessionPreset = .photo
        if session.canAddOutput(output) { session.addOutput(output) }
        attachInput()
    }

    private func attachInput() {
        session.beginConfiguration()
        session.inputs.forEach { session.removeInput($0) }
        if let device = AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: front ? .front : .back),
           let input = try? AVCaptureDeviceInput(device: device), session.canAddInput(input) {
            session.addInput(input)
        }
        session.commitConfiguration()
    }

    func use(front: Bool) {
        guard front != self.front else { return }
        self.front = front
        attachInput()
    }

    func start() {
        let session = UncheckedSendable(session)
        AVCaptureDevice.requestAccess(for: .video) { [queue] granted in
            guard granted else { return }
            queue.async { session.value.startRunning() }
        }
    }

    func stop() {
        let session = UncheckedSendable(session)
        queue.async { session.value.stopRunning() }
    }

    func capture(maxSize: CGFloat, done: @escaping (Result<Any, DeviceServices.DeviceError>) -> Void) {
        guard session.isRunning else { return done(.failure(.init(message: "The camera isn't running (did the person allow it?)."))) }
        waiting.append((maxSize, done))
        output.capturePhoto(with: AVCapturePhotoSettings(), delegate: self)
    }

    nonisolated func photoOutput(_ output: AVCapturePhotoOutput, didFinishProcessingPhoto photo: AVCapturePhoto, error: Error?) {
        let image = UncheckedSendable(photo.fileDataRepresentation().flatMap(UIImage.init(data:)))
        let message = error?.localizedDescription
        Task { @MainActor in
            guard !waiting.isEmpty else { return }
            let (maxSize, done) = waiting.removeFirst()
            if let image = image.value {
                done(.success(DeviceServices.photo(image, maxSize: maxSize)))
            } else {
                done(.failure(.init(message: "Couldn't take the photo\(message.map { ": \($0)" } ?? "").")))
            }
        }
    }
}
#endif
