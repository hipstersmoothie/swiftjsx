import CoreImage
import Foundation
import ImageIO
import Testing
import UniformTypeIdentifiers
@testable import SwiftJSX
import SwiftJSXCompiler
#if canImport(AppKit)
import AppKit
#endif

/// The on-device model (where this Mac has it) and Vision on images, from a guest.
@MainActor
@Suite(.serialized) struct IntelligenceTests {
    static let fixture = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        .appendingPathComponent("Fixtures/intelligence/App.tsx")

    /// A PNG with "HELLO GADGETS" in big type and a QR code for gadg.at.
    static func testImage() throws -> String {
        let width = 800, height = 400
        let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        context.setFillColor(CGColor(gray: 1, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        #if canImport(AppKit)
        let graphics = NSGraphicsContext(cgContext: context, flipped: false)
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = graphics
        NSAttributedString(string: "HELLO GADGETS", attributes: [.font: NSFont.boldSystemFont(ofSize: 56), .foregroundColor: NSColor.black])
            .draw(at: CGPoint(x: 30, y: 300))
        NSGraphicsContext.restoreGraphicsState()
        #endif
        let qr = CIFilter(name: "CIQRCodeGenerator", parameters: ["inputMessage": Data("https://gadg.at".utf8), "inputCorrectionLevel": "M"])!
            .outputImage!.transformed(by: CGAffineTransform(scaleX: 8, y: 8))
        let qrImage = CIContext().createCGImage(qr, from: qr.extent)!
        context.draw(qrImage, in: CGRect(x: 30, y: 20, width: qrImage.width, height: qrImage.height))
        let image = context.makeImage()!
        let data = NSMutableData()
        let destination = CGImageDestinationCreateWithData(data, UTType.png.identifier as CFString, 1, nil)!
        CGImageDestinationAddImage(destination, image, nil)
        CGImageDestinationFinalize(destination)
        return "data:image/png;base64," + (data as Data).base64EncodedString()
    }

    @Test func schemasConvert() throws {
        #if canImport(FoundationModels)
        guard #available(macOS 26, iOS 26, *) else { return }
        _ = try SchemaConverter.schema(["type": "object", "__order": ["title", "tags", "mood"], "properties": [
            "title": ["type": "string"], "tags": ["type": "array", "items": ["type": "string"], "maxItems": 3],
            "mood": ["type": "string", "enum": ["happy", "sad"]],
        ]])
        #expect(throws: LanguageModels.ModelError.self) { try SchemaConverter.schema(["type": "date"]) }
        #endif
    }

    @Test func visionAndTheModelFromAGuest() async throws {
        let compiler = GuestCompiler()
        defer { compiler.close() }
        let build = try await compiler.build(files: [
            "App.tsx": String(contentsOf: Self.fixture, encoding: .utf8),
            "main.tsx": "import App from \"./App\";\nimport { render } from \"swiftjsx\";\nrender(<App />);",
        ], entry: "main.tsx")
        #expect(build.errors.isEmpty, "\(build.errors)")
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("SwiftJSXAI-\(UUID().uuidString)")
        let runtime = JSXRuntime(guest: GuestPolicy(appID: "ai.test", storageDirectory: root, network: .hosts([])))
        defer { runtime.close() }
        let image = try Self.testImage()
        runtime.load(app: "globalThis.TEST_IMAGE = \(String(data: try JSONEncoder().encode(image), encoding: .utf8)!);\n" + (try #require(build.bundle)))
        #expect(await eventually(timeout: .seconds(90)) { runtime.texts().contains("done") }, "\(runtime.texts()) \(runtime.error ?? "")")
        let texts = runtime.texts()
        #expect(texts.contains { $0.hasPrefix("text ") && $0.uppercased().contains("HELLO GADGETS") }, "\(texts)")
        #expect(texts.contains("codes qr:https://gadg.at"), "\(texts)")
        #expect(texts.contains { $0.hasPrefix("refused") && $0.contains("elsewhere.test") }, "\(texts)")
        if texts.contains("ai available") {
            #expect(texts.contains { $0.hasPrefix("reply ") && $0.contains("banana") && $0.hasSuffix("streamed true") }, "\(texts)")
            #expect(texts.contains("object string number true"), "\(texts)")
        } else {
            #expect(texts.contains { $0.hasPrefix("ai error") && $0.contains("on-device model") }, "\(texts)")
        }
        print("[intelligence] \(texts.filter { $0.hasPrefix("ai") || $0.hasPrefix("reply") || $0.hasPrefix("object") })")
    }
}
