import CoreGraphics
import Foundation
import Testing
@testable import SwiftJSX

/// Headless render to a view tree, the outline the agent reads, and images.
@MainActor
struct CaptureTests {
    @Test func rendersHeadlessToASerializableTree() async throws {
        let policy = GuestPolicy(appID: "headless.test", storageDirectory: FileManager.default.temporaryDirectory.appendingPathComponent("SwiftJSXHeadless-\(UUID().uuidString)"))
        // A long timeout: in the full parallel suite other tests keep the main actor busy for seconds.
        let tree = try await JSXRuntime.renderHeadless(app: try fixtureSource("Hang"), guest: policy, timeout: .seconds(20))
        #expect(tree.allText.contains("count 0"))

        let outline = tree.outline()
        #expect(outline.contains("Text #"))
        #expect(outline.contains("\"count 0\""))
        #expect(outline.contains(#"title="tap" onPress"#), "\(outline)")

        let json = try JSONEncoder().encode(tree)
        #expect(try JSONDecoder().decode(ViewTreeNode.self, from: json) == tree)
    }

    @Test func reportsAnAppThatFails() async throws {
        await #expect(throws: HeadlessRenderError.self) {
            _ = try await JSXRuntime.renderHeadless(app: "throw new Error('nope')")
        }
    }

    @Test func drawsOffscreen() async throws {
        let runtime = try fixture("Kit", threading: .background)
        defer { runtime.close() }
        #expect(await eventually { !runtime.tree.root.children.isEmpty })
        let image = try #require(runtime.renderImage(size: CGSize(width: 200, height: 300), scale: 1))
        #expect(image.width == 200 && image.height == 300)
        #expect(distinctColors(image) > 2, "the image is blank")
    }

    /// `<Button systemImage="chevron.left">` with no title drew nothing.
    @Test func aButtonThatsOnlyASymbolShows() async throws {
        let runtime = try fixture("IconButton")
        defer { runtime.close() }
        #expect(await eventually { runtime.find("Button") != nil })
        let image = try #require(runtime.renderImage(size: CGSize(width: 40, height: 40), scale: 2))
        #expect(distinctColors(image) > 1, "the button is blank")
    }

    /// Releasing an ImageRenderer that drew views with appear effects inside
    /// list, scroll or text field views used to crash SwiftUI ("no current
    /// update to enqueue action to"): an agent's screenshot of a guest could
    /// take the whole host down.
    @Test func drawingOffscreenAgainAndAgainDoesntCrash() async throws {
        let runtime = try fixture("RenderTeardown", threading: .background)
        defer { runtime.close() }
        #expect(await eventually { runtime.texts().contains("uno") })
        for _ in 0..<5 {
            #expect(runtime.renderImage(size: CGSize(width: 393, height: 852), scale: 1) != nil)
            try? await Task.sleep(for: .milliseconds(50))
        }
    }

    /// How many different colors a sample of pixels has (a blank image: 1).
    private func distinctColors(_ image: CGImage) -> Int {
        let width = image.width, height = image.height
        var pixels = [UInt8](repeating: 0, count: width * height * 4)
        let context = CGContext(data: &pixels, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
                                space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        var colors = Set<UInt32>()
        for i in stride(from: 0, to: pixels.count, by: 4 * 7) {
            colors.insert(UInt32(pixels[i]) << 16 | UInt32(pixels[i + 1]) << 8 | UInt32(pixels[i + 2]))
        }
        return colors.count
    }
}
