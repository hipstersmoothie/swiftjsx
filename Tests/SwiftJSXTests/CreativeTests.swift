import CoreGraphics
import CoreText
import Foundation
import Testing
@testable import SwiftJSX
import SwiftJSXCompiler

/// Photo filters, files and the drawing canvas.
@MainActor
@Suite(.serialized) struct CreativeTests {
    static let fixture = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        .appendingPathComponent("Fixtures/creative/App.tsx")

    @Test func filtersFromAGuest() async throws {
        let compiler = GuestCompiler()
        defer { compiler.close() }
        let build = try await compiler.build(files: [
            "App.tsx": String(contentsOf: Self.fixture, encoding: .utf8),
            "main.tsx": "import App from \"./App\";\nimport { render } from \"swiftjsx\";\nrender(<App />);",
        ], entry: "main.tsx")
        #expect(build.errors.isEmpty, "\(build.errors)")
        let runtime = JSXRuntime(guest: GuestPolicy(appID: "creative.test", storageDirectory: FileManager.default.temporaryDirectory.appendingPathComponent("SwiftJSXCreative-\(UUID().uuidString)"), network: .hosts([])))
        defer { runtime.close() }
        let image = try IntelligenceTests.testImage()
        runtime.load(app: "globalThis.TEST_IMAGE = \(String(data: try JSONEncoder().encode(image), encoding: .utf8)!);\n" + (try #require(build.bundle)))
        #expect(await eventually(timeout: .seconds(60)) { runtime.texts().contains("done") }, "\(runtime.texts()) \(runtime.error ?? "")")
        let texts = runtime.texts()
        #expect(texts.contains("filtered 400x200 data:image/jpeg;base64"), "\(texts)")
        #expect(texts.contains("all 12/12"), "\(texts)")
        #expect(texts.contains { $0.hasPrefix("unknown Unknown filter \"sparkle\"") }, "\(texts)")
        #expect(runtime.find("DrawingCanvas") != nil)
    }

    @Test func filesDescribeThemselves() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("files-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let csv = dir.appendingPathComponent("scores.csv")
        try "name,score\nAda,3\n".write(to: csv, atomically: true, encoding: .utf8)
        let described = try FileServices.describe(csv)
        #expect(described["text"] as? String == "name,score\nAda,3\n" && described["type"] as? String == "text/csv" && described["uri"] == nil)
        // A one-page PDF with text: its text and a data: URL.
        let pdf = dir.appendingPathComponent("note.pdf")
        var box = CGRect(x: 0, y: 0, width: 300, height: 200)
        let context = try #require(CGContext(pdf as CFURL, mediaBox: &box, nil))
        context.beginPDFPage(nil)
        let line = CTLineCreateWithAttributedString(NSAttributedString(string: "Pancakes for two", attributes: [.font: CTFontCreateWithName("Helvetica" as CFString, 18, nil)]))
        context.textPosition = CGPoint(x: 20, y: 100)
        CTLineDraw(line, context)
        context.endPDFPage()
        context.closePDF()
        let pdfInfo = try FileServices.describe(pdf)
        #expect((pdfInfo["text"] as? String)?.contains("Pancakes for two") == true, "\(pdfInfo["text"] ?? "")")
        #expect(pdfInfo["pages"] as? Int == 1 && (pdfInfo["uri"] as? String)?.hasPrefix("data:application/pdf;base64,") == true)
        #expect(String(data: try FileServices.contents(["text": "hi"]), encoding: .utf8) == "hi")
        #expect(try FileServices.contents(["uri": "data:text/plain;base64,aGk="]) == Data("hi".utf8))
        #expect(throws: FileServices.FileError.self) { try FileServices.contents([:]) }
        #expect(FileServices.contentTypes(["pdf", "csv", "md", "any"]).count == 4)
    }
}
