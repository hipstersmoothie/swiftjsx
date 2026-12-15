import CoreImage
import Foundation
import ImageIO
import UniformTypeIdentifiers
import Vision

/// Apple Vision on an image (a photo's `data:` URL or an https image the
/// guest may load): text, barcodes, what's in it, faces, and lifting the
/// subject off its background. All on the phone; no permission needed.
enum VisionServices {
    struct VisionError: Error { var message: String }

    static let commands: Set<String> = ["recognizeText", "scanBarcodes", "classifyImage", "detectFaces", "removeBackground"]

    @MainActor static func run(_ name: String, _ args: [String: Any], refusal: (URL) -> String?) async throws -> Any {
        guard let uri = args["uri"] as? String ?? args["image"] as? String, let url = URL(string: uri) else {
            throw VisionError(message: "\(name) needs an image: { uri } from pickPhoto(), takePhoto() or an https URL")
        }
        if url.scheme != "data", let refusal = refusal(url) { throw VisionError(message: refusal) }
        let (image, orientation) = try await load(url)
        let input = UncheckedSendable((args, image))
        return try await Task.detached(priority: .userInitiated) { () throws -> UncheckedSendable<Any> in
            UncheckedSendable(try perform(name, input.value.0, image: input.value.1, orientation: orientation))
        }.value.value
    }

    static func load(_ url: URL) async throws -> (CGImage, CGImagePropertyOrientation) {
        let data: Data
        if url.scheme == "data" {
            let string = url.absoluteString
            guard let comma = string.firstIndex(of: ","), let decoded = Data(base64Encoded: String(string[string.index(after: comma)...])) else {
                throw VisionError(message: "That data: URL isn't a base64 image")
            }
            data = decoded
        } else if ["http", "https"].contains(url.scheme?.lowercased() ?? "") {
            data = try await URLSession.shared.data(from: url).0
        } else {
            throw VisionError(message: "Images come from a data: URL (a photo) or https")
        }
        guard let source = CGImageSourceCreateWithData(data as CFData, nil), let image = CGImageSourceCreateImageAtIndex(source, 0, nil) else {
            throw VisionError(message: "Couldn't read that image")
        }
        let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any]
        let raw = (properties?[kCGImagePropertyOrientation] as? NSNumber)?.uint32Value ?? 1
        return (image, CGImagePropertyOrientation(rawValue: raw) ?? .up)
    }

    /// A box in the image, top-left origin, 0…1.
    static func box(_ rect: CGRect) -> [String: Double] {
        ["x": rect.minX, "y": 1 - rect.maxY, "width": rect.width, "height": rect.height]
    }

    static func perform(_ name: String, _ args: [String: Any], image: CGImage, orientation: CGImagePropertyOrientation) throws -> Any {
        let handler = VNImageRequestHandler(cgImage: image, orientation: orientation)
        switch name {
        case "recognizeText":
            let request = VNRecognizeTextRequest()
            request.recognitionLevel = args["fast"] as? Bool == true ? .fast : .accurate
            request.usesLanguageCorrection = true
            request.automaticallyDetectsLanguage = true
            if let languages = args["languages"] as? [String] { request.recognitionLanguages = languages }
            try handler.perform([request])
            return (request.results ?? []).compactMap { observation -> [String: Any]? in
                guard let best = observation.topCandidates(1).first else { return nil }
                return ["text": best.string, "confidence": Double(best.confidence), "box": box(observation.boundingBox)]
            }
        case "scanBarcodes":
            let request = VNDetectBarcodesRequest()
            try handler.perform([request])
            return (request.results ?? []).compactMap { observation -> [String: Any]? in
                guard let payload = observation.payloadStringValue else { return nil }
                return ["value": payload, "type": symbology(observation.symbology), "box": box(observation.boundingBox)]
            }
        case "classifyImage":
            let request = VNClassifyImageRequest()
            try handler.perform([request])
            let limit = (args["limit"] as? NSNumber)?.intValue ?? 8
            return (request.results ?? []).filter { $0.confidence > 0.05 }.sorted { $0.confidence > $1.confidence }.prefix(limit).map {
                ["label": $0.identifier.replacingOccurrences(of: "_", with: " "), "confidence": Double($0.confidence)] as [String: Any]
            }
        case "detectFaces":
            let request = VNDetectFaceRectanglesRequest()
            try handler.perform([request])
            return (request.results ?? []).map { ["box": box($0.boundingBox), "confidence": Double($0.confidence)] as [String: Any] }
        case "removeBackground":
            let request = VNGenerateForegroundInstanceMaskRequest()
            do { try handler.perform([request]) } catch {
                throw VisionError(message: "Lifting the subject isn't available here (it needs a phone; the simulator can't): \(error.localizedDescription)")
            }
            guard let result = request.results?.first, !result.allInstances.isEmpty else {
                throw VisionError(message: "No subject found to lift from the background")
            }
            let buffer = try result.generateMaskedImage(ofInstances: result.allInstances, from: handler, croppedToInstancesExtent: args["crop"] as? Bool ?? true)
            let ci = CIImage(cvPixelBuffer: buffer)
            let context = CIContext()
            guard let cg = context.createCGImage(ci, from: ci.extent) else { throw VisionError(message: "Couldn't make the cutout") }
            let data = NSMutableData()
            guard let destination = CGImageDestinationCreateWithData(data, UTType.png.identifier as CFString, 1, nil) else {
                throw VisionError(message: "Couldn't encode the cutout")
            }
            CGImageDestinationAddImage(destination, cg, nil)
            CGImageDestinationFinalize(destination)
            return ["uri": "data:image/png;base64," + (data as Data).base64EncodedString(), "width": cg.width, "height": cg.height]
        default:
            throw VisionError(message: "Unknown vision command \(name)")
        }
    }

    static func symbology(_ symbology: VNBarcodeSymbology) -> String {
        switch symbology {
        case .qr: "qr"
        case .ean13: "ean13"
        case .ean8: "ean8"
        case .upce: "upce"
        case .code128: "code128"
        case .code39: "code39"
        case .pdf417: "pdf417"
        case .aztec: "aztec"
        case .dataMatrix: "dataMatrix"
        default: symbology.rawValue.replacingOccurrences(of: "VNBarcodeSymbology", with: "")
        }
    }
}
