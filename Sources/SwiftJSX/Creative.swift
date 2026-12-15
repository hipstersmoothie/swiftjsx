import CoreImage
import CoreImage.CIFilterBuiltins
import Foundation
import ImageIO
import PDFKit
import SwiftUI
import UniformTypeIdentifiers
#if canImport(PencilKit) && canImport(UIKit)
import PencilKit
#endif

// Tools for making things: photo filters (Core Image), a drawing canvas
// (PencilKit), and opening and saving files.

// MARK: Photo filters

enum ImageFilters {
    struct FilterError: Error { var message: String }

    static let names = ["mono", "noir", "chrome", "fade", "instant", "process", "tonal", "transfer", "sepia", "vignette", "blur",
                        "sharpen", "pixelate", "comic", "crystallize", "bloom", "posterize", "invert", "vibrance", "adjust", "hue",
                        "grain", "thermal", "xray", "edges"]

    /// `filters: [{ type, amount? … }]` applied in order to the image at
    /// `uri`; a JPEG (or PNG with `format: "png"`) `data:` URL back.
    @MainActor static func apply(_ args: [String: Any], refusal: (URL) -> String?) async throws -> [String: Any] {
        guard let uri = args["uri"] as? String, let url = URL(string: uri) else {
            throw FilterError(message: "filterImage needs an image uri (from pickPhoto, takePhoto or an https URL)")
        }
        if url.scheme != "data", let refusal = refusal(url) { throw FilterError(message: refusal) }
        let filters = args["filters"] as? [[String: Any]] ?? []
        for filter in filters where !names.contains(filter["type"] as? String ?? "") {
            throw FilterError(message: "Unknown filter \"\(filter["type"] ?? "")\": use \(names.joined(separator: ", "))")
        }
        let (cg, orientation) = try await VisionServices.load(url)
        let input = UncheckedSendable((cg, filters, args))
        return try await Task.detached(priority: .userInitiated) { () throws -> UncheckedSendable<[String: Any]> in
            let (cg, filters, args) = input.value
            var image = CIImage(cgImage: cg).oriented(orientation)
            let maxSize = CGFloat((args["maxSize"] as? NSNumber)?.doubleValue ?? 2000)
            let longest = max(image.extent.width, image.extent.height)
            if longest > maxSize {
                let scale = maxSize / longest
                image = image.transformed(by: CGAffineTransform(scaleX: scale, y: scale))
            }
            let extent = image.extent
            for filter in filters { image = try Self.filter(image, filter, extent: extent) }
            image = image.cropped(to: extent)
            let context = CIContext()
            guard let out = context.createCGImage(image, from: extent) else { throw FilterError(message: "Couldn't apply the filters") }
            let png = args["format"] as? String == "png"
            let data = NSMutableData()
            guard let destination = CGImageDestinationCreateWithData(data, (png ? UTType.png : UTType.jpeg).identifier as CFString, 1, nil) else {
                throw FilterError(message: "Couldn't encode the image")
            }
            CGImageDestinationAddImage(destination, out, [kCGImageDestinationLossyCompressionQuality: 0.88] as CFDictionary)
            CGImageDestinationFinalize(destination)
            return UncheckedSendable(["uri": "data:image/\(png ? "png" : "jpeg");base64," + (data as Data).base64EncodedString(),
                                      "width": out.width, "height": out.height])
        }.value.value
    }

    static func filter(_ image: CIImage, _ spec: [String: Any], extent: CGRect) throws -> CIImage {
        let type = spec["type"] as? String ?? ""
        let amount = (spec["amount"] as? NSNumber)?.doubleValue
        func effect(_ name: String) -> CIImage { image.applyingFilter(name) }
        let side = max(extent.width, extent.height)
        switch type {
        case "mono": return effect("CIPhotoEffectMono")
        case "noir": return effect("CIPhotoEffectNoir")
        case "chrome": return effect("CIPhotoEffectChrome")
        case "fade": return effect("CIPhotoEffectFade")
        case "instant": return effect("CIPhotoEffectInstant")
        case "process": return effect("CIPhotoEffectProcess")
        case "tonal": return effect("CIPhotoEffectTonal")
        case "transfer": return effect("CIPhotoEffectTransfer")
        case "invert": return effect("CIColorInvert")
        case "thermal": return effect("CIThermal")
        case "xray": return effect("CIXRay")
        case "sepia": return image.applyingFilter("CISepiaTone", parameters: [kCIInputIntensityKey: amount ?? 0.9])
        case "vignette":
            return image.applyingFilter("CIVignette", parameters: [kCIInputIntensityKey: amount ?? 1, kCIInputRadiusKey: side / 400])
        case "blur":
            return image.clampedToExtent().applyingFilter("CIGaussianBlur", parameters: [kCIInputRadiusKey: (amount ?? 0.5) * side / 60])
        case "sharpen": return image.applyingFilter("CISharpenLuminance", parameters: [kCIInputSharpnessKey: amount ?? 0.6])
        case "pixelate":
            return image.applyingFilter("CIPixellate", parameters: [kCIInputScaleKey: max((amount ?? 0.5) * side / 25, 2),
                                                                     kCIInputCenterKey: CIVector(x: extent.midX, y: extent.midY)])
        case "comic": return effect("CIComicEffect")
        case "crystallize":
            return image.applyingFilter("CICrystallize", parameters: [kCIInputRadiusKey: max((amount ?? 0.5) * side / 30, 2),
                                                                       kCIInputCenterKey: CIVector(x: extent.midX, y: extent.midY)])
        case "bloom":
            return image.applyingFilter("CIBloom", parameters: [kCIInputIntensityKey: amount ?? 0.8, kCIInputRadiusKey: side / 80])
        case "posterize": return image.applyingFilter("CIColorPosterize", parameters: ["inputLevels": amount.map { max($0 * 12, 2) } ?? 5])
        case "vibrance": return image.applyingFilter("CIVibrance", parameters: ["inputAmount": amount ?? 0.8])
        case "hue": return image.applyingFilter("CIHueAdjust", parameters: [kCIInputAngleKey: (amount ?? 0.5) * 2 * .pi])
        case "edges": return image.applyingFilter("CIEdges", parameters: [kCIInputIntensityKey: (amount ?? 0.5) * 10])
        case "grain":
            let noise = CIFilter.randomGenerator().outputImage!.cropped(to: extent)
                .applyingFilter("CIColorMatrix", parameters: ["inputRVector": CIVector(x: 0, y: 1, z: 0, w: 0), "inputGVector": CIVector(x: 0, y: 1, z: 0, w: 0),
                                                              "inputBVector": CIVector(x: 0, y: 1, z: 0, w: 0), "inputAVector": CIVector(x: 0, y: 0, z: 0, w: CGFloat(amount ?? 0.25))])
            return noise.applyingFilter("CISoftLightBlendMode", parameters: [kCIInputBackgroundImageKey: image])
        case "adjust":
            // brightness -1…1, contrast 0…2 (1 none), saturation 0…2 (1 none), exposure in stops, warmth -1…1.
            var out = image.applyingFilter("CIColorControls", parameters: [
                kCIInputBrightnessKey: (spec["brightness"] as? NSNumber)?.doubleValue ?? 0,
                kCIInputContrastKey: (spec["contrast"] as? NSNumber)?.doubleValue ?? 1,
                kCIInputSaturationKey: (spec["saturation"] as? NSNumber)?.doubleValue ?? 1,
            ])
            if let ev = (spec["exposure"] as? NSNumber)?.doubleValue { out = out.applyingFilter("CIExposureAdjust", parameters: [kCIInputEVKey: ev]) }
            if let warmth = (spec["warmth"] as? NSNumber)?.doubleValue {
                out = out.applyingFilter("CITemperatureAndTint", parameters: ["inputNeutral": CIVector(x: 6500, y: 0),
                                                                              "inputTargetNeutral": CIVector(x: 6500 + warmth * 2500, y: 0)])
            }
            return out
        default:
            throw FilterError(message: "Unknown filter \(type)")
        }
    }
}

// MARK: Files

/// Opening files the person picks (no permission: they choose) and saving
/// files where they choose.
@MainActor
final class FileServices {
    struct FileError: Error { var message: String }
    nonisolated static let maxBytes = 10_000_000
    private var delegates: [NSObject] = []

    static func contentTypes(_ names: [String]) -> [UTType] {
        let types = names.compactMap { name -> UTType? in
            switch name.lowercased() {
            case "pdf": .pdf
            case "text", "txt": .plainText
            case "csv": .commaSeparatedText
            case "json": .json
            case "image", "images": .image
            case "audio": .audio
            case "markdown", "md": UTType(filenameExtension: "md") ?? .plainText
            case "any", "all", "*": .item
            default: UTType(filenameExtension: name) ?? UTType(name)
            }
        }
        return types.isEmpty ? [.item] : types
    }

    /// What JS gets for a file: name, type, size, and `text` (text files,
    /// and a PDF's text) or `uri` (a `data:` URL for the rest).
    nonisolated static func describe(_ url: URL) throws -> [String: Any] {
        let data = try Data(contentsOf: url)
        guard data.count <= maxBytes else {
            throw FileError(message: "\(url.lastPathComponent) is \(data.count / 1_000_000) MB: files open up to 10 MB")
        }
        let type = UTType(filenameExtension: url.pathExtension) ?? .data
        var out: [String: Any] = ["name": url.lastPathComponent, "size": data.count, "type": type.preferredMIMEType ?? "application/octet-stream"]
        if type.conforms(to: .text) || type.conforms(to: .json) || type.conforms(to: .commaSeparatedText), let text = String(data: data, encoding: .utf8) {
            out["text"] = text
        } else {
            if type.conforms(to: .pdf), let pdf = PDFDocument(data: data) {
                out["text"] = pdf.string ?? ""
                out["pages"] = pdf.pageCount
            }
            out["uri"] = "data:\(type.preferredMIMEType ?? "application/octet-stream");base64," + data.base64EncodedString()
        }
        return out
    }

    /// The bytes to save: `text`, or a `data:` URL in `uri`.
    nonisolated static func contents(_ args: [String: Any]) throws -> Data {
        if let text = args["text"] as? String { return Data(text.utf8) }
        if let uri = args["uri"] as? String, uri.hasPrefix("data:"), let comma = uri.firstIndex(of: ","),
           let data = Data(base64Encoded: String(uri[uri.index(after: comma)...])) {
            return data
        }
        throw FileError(message: "exportFile needs { name, text } or { name, uri: a data: URL }")
    }

    func close() { delegates = [] }

    #if canImport(UIKit)
    func pick(_ args: [String: Any], done: @escaping (Result<Any, FileError>) -> Void) {
        guard let presenter = topViewController() else { return done(.success([Any]())) }
        let picker = UIDocumentPickerViewController(forOpeningContentTypes: Self.contentTypes(args["types"] as? [String] ?? ["any"]), asCopy: true)
        picker.allowsMultipleSelection = args["multiple"] as? Bool ?? false
        let delegate = PickerDelegate { [weak self] urls in
            self?.delegates.removeAll { $0 is PickerDelegate }
            do { done(.success(try urls.map(Self.describe))) } catch { done(.failure((error as? FileError) ?? FileError(message: error.localizedDescription))) }
        }
        delegates.append(delegate)
        picker.delegate = delegate
        presenter.present(picker, animated: true)
    }

    func export(_ args: [String: Any], done: @escaping (Result<Any, FileError>) -> Void) {
        guard let presenter = topViewController() else { return done(.success("cancelled")) }
        let name = (args["name"] as? String).map { $0.replacingOccurrences(of: "/", with: "-") } ?? "export.txt"
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString).appendingPathComponent(name)
        do {
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Self.contents(args).write(to: url)
        } catch {
            return done(.failure((error as? FileError) ?? FileError(message: error.localizedDescription)))
        }
        let picker = UIDocumentPickerViewController(forExporting: [url], asCopy: true)
        let delegate = PickerDelegate { [weak self] urls in
            self?.delegates.removeAll { $0 is PickerDelegate }
            try? FileManager.default.removeItem(at: url.deletingLastPathComponent())
            done(.success(urls.isEmpty ? "cancelled" : "saved"))
        }
        delegates.append(delegate)
        picker.delegate = delegate
        presenter.present(picker, animated: true)
    }

    private final class PickerDelegate: NSObject, UIDocumentPickerDelegate {
        let finish: ([URL]) -> Void
        init(_ finish: @escaping ([URL]) -> Void) { self.finish = finish }
        func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) { finish(urls) }
        func documentPickerWasCancelled(_ controller: UIDocumentPickerViewController) { finish([]) }
    }
    #else
    func pick(_ args: [String: Any], done: @escaping (Result<Any, FileError>) -> Void) {
        done(.failure(FileError(message: "Picking files needs a phone")))
    }

    func export(_ args: [String: Any], done: @escaping (Result<Any, FileError>) -> Void) {
        done(.failure(FileError(message: "Saving files needs a phone")))
    }
    #endif
}

// MARK: Drawing

/// `<DrawingCanvas>`s showing, for their refs (export, clear, undo).
@MainActor
final class DrawingRegistry {
    #if canImport(PencilKit) && canImport(UIKit)
    private var canvases: [Int: WeakCanvas] = [:]
    final class WeakCanvas { weak var view: PKCanvasView?; init(_ view: PKCanvasView) { self.view = view } }
    func add(_ id: Int, _ view: PKCanvasView) { canvases[id] = WeakCanvas(view) }
    func canvas(_ id: Int) -> PKCanvasView? { canvases[id]?.view }
    #endif

    func handle(_ id: Int, _ name: String, _ args: [String: Any]) -> Result<Any, ImageFilters.FilterError> {
        #if canImport(PencilKit) && canImport(UIKit)
        guard let canvas = canvas(id) else { return .failure(.init(message: "That DrawingCanvas isn't showing")) }
        switch name {
        case "drawingClear":
            canvas.drawing = PKDrawing()
            return .success(NSNull())
        case "drawingUndo":
            canvas.undoManager?.undo()
            return .success(NSNull())
        case "drawingRedo":
            canvas.undoManager?.redo()
            return .success(NSNull())
        case "drawingData":
            return .success(canvas.drawing.dataRepresentation().base64EncodedString())
        default: // drawingExport
            let drawing = canvas.drawing
            let bounds = args["crop"] as? Bool == true ? drawing.bounds.insetBy(dx: -8, dy: -8) : canvas.bounds
            guard bounds.width > 0, bounds.height > 0 else { return .success(NSNull()) }
            let traits = UITraitCollection(userInterfaceStyle: canvas.traitCollection.userInterfaceStyle)
            var image = UIImage()
            traits.performAsCurrent { image = drawing.image(from: bounds, scale: 2) }
            if let fill = platformColor(args["background"]) {
                let renderer = UIGraphicsImageRenderer(size: bounds.size, format: { let f = UIGraphicsImageRendererFormat(); f.scale = 2; return f }())
                image = renderer.image { context in
                    fill.setFill()
                    context.fill(CGRect(origin: .zero, size: bounds.size))
                    image.draw(at: .zero)
                }
            }
            guard let png = image.pngData() else { return .failure(.init(message: "Couldn't export the drawing")) }
            return .success(["uri": "data:image/png;base64," + png.base64EncodedString(), "width": bounds.width, "height": bounds.height])
        }
        #else
        return .failure(.init(message: "Drawing needs an iPhone or iPad"))
        #endif
    }
}

struct DrawingHost: View {
    let node: Node
    @Environment(\.jsxRuntime) private var runtime

    var body: some View {
        #if canImport(PencilKit) && canImport(UIKit)
        DrawingCanvasView(node: node, runtime: runtime)
        #else
        ZStack {
            Color.gray.opacity(0.1)
            Label("Drawing needs an iPhone or iPad", systemImage: "pencil.tip").font(.footnote).foregroundStyle(.secondary)
        }
        #endif
    }
}

#if canImport(PencilKit) && canImport(UIKit)
private struct DrawingCanvasView: UIViewRepresentable {
    let node: Node
    let runtime: JSXRuntime?

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeUIView(context: Context) -> PKCanvasView {
        let canvas = PKCanvasView()
        canvas.backgroundColor = .clear
        canvas.isOpaque = false
        canvas.delegate = context.coordinator
        if let data = node.string("drawing").flatMap({ Data(base64Encoded: $0) }), let drawing = try? PKDrawing(data: data) {
            canvas.drawing = drawing
            context.coordinator.loaded = node.string("drawing")
        }
        runtime?.drawings.add(node.id, canvas)
        return canvas
    }

    func updateUIView(_ canvas: PKCanvasView, context: Context) {
        let coordinator = context.coordinator
        coordinator.node = node
        coordinator.runtime = runtime
        canvas.drawingPolicy = (node.prop("fingerDrawing") as? Bool) == false ? .pencilOnly : .anyInput
        canvas.isRulerActive = node.bool("ruler")
        canvas.tool = Self.tool(node.dict("tool"))
        // A new `drawing` prop (loading a saved one) replaces what's there.
        if let string = node.string("drawing"), string != coordinator.loaded {
            coordinator.loaded = string
            if let data = Data(base64Encoded: string), let drawing = try? PKDrawing(data: data) { canvas.drawing = drawing }
        }
        if node.bool("toolPicker") {
            let picker = coordinator.picker
            picker.addObserver(canvas)
            picker.setVisible(true, forFirstResponder: canvas)
            DispatchQueue.main.async { canvas.becomeFirstResponder() }
        } else {
            coordinator.picker.setVisible(false, forFirstResponder: canvas)
        }
    }

    static func tool(_ spec: [String: Any]?) -> PKTool {
        let spec = spec ?? [:]
        let color = platformColor(spec["color"]) ?? .label
        let width = CGFloat((spec["width"] as? NSNumber)?.doubleValue ?? 6)
        switch spec["type"] as? String ?? "pen" {
        case "eraser": return PKEraserTool(.bitmap, width: width * 3)
        case "pencil": return PKInkingTool(.pencil, color: color, width: width)
        case "marker": return PKInkingTool(.marker, color: color, width: width * 2)
        case "monoline": return PKInkingTool(.monoline, color: color, width: width)
        case "fountainPen": return PKInkingTool(.fountainPen, color: color, width: width)
        case "watercolor": return PKInkingTool(.watercolor, color: color, width: width * 2)
        case "crayon": return PKInkingTool(.crayon, color: color, width: width * 2)
        default: return PKInkingTool(.pen, color: color, width: width)
        }
    }

    @MainActor
    final class Coordinator: NSObject, PKCanvasViewDelegate {
        var node: Node?
        weak var runtime: JSXRuntime?
        var loaded: String?
        let picker = PKToolPicker()
        private var pending: DispatchWorkItem?

        func canvasViewDrawingDidChange(_ canvasView: PKCanvasView) {
            // Debounced: once the stroke settles, with the stroke count.
            pending?.cancel()
            let count = canvasView.drawing.strokes.count
            let work = DispatchWorkItem { [weak self] in
                guard let self, let node = self.node, node.prop("onChange") != nil else { return }
                self.runtime?.dispatch(node.id, "onChange", ["strokes": count])
            }
            pending = work
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.4, execute: work)
        }
    }
}
#endif
