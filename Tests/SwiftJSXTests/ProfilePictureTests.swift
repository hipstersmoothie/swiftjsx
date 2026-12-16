import CoreGraphics
import Foundation
import ImageIO
import Testing
import UniformTypeIdentifiers
@testable import SwiftJSX
@testable import SwiftJSXAtproto
@testable import SwiftJSXHost

/// Profile pictures for gadgets (`useGroup()`'s `avatar`): made small and square on the
/// host, handed over as `data:` URLs, drawn at once (widgets included).
@Suite struct ProfilePictureTests {
    /// A `width`×`height` PNG, red on the left half and blue on the right.
    static func png(_ width: Int, _ height: Int) -> Data {
        let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        context.setFillColor(CGColor(red: 1, green: 0, blue: 0, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: width / 2, height: height))
        context.setFillColor(CGColor(red: 0, green: 0, blue: 1, alpha: 1))
        context.fill(CGRect(x: width / 2, y: 0, width: width - width / 2, height: height))
        let out = NSMutableData()
        let destination = CGImageDestinationCreateWithData(out, UTType.png.identifier as CFString, 1, nil)!
        CGImageDestinationAddImage(destination, context.makeImage()!, nil)
        CGImageDestinationFinalize(destination)
        return out as Data
    }

    static func size(_ image: Data) -> (Int, Int, String?) {
        let source = CGImageSourceCreateWithData(image as CFData, nil)!
        let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as! [CFString: Any]
        return (properties[kCGImagePropertyPixelWidth] as! Int, properties[kCGImagePropertyPixelHeight] as! Int,
                CGImageSourceGetType(source) as String?)
    }

    @Test func aPictureBecomesASmallSquareJPEG() throws {
        let wide = try #require(ProfilePicture.thumbnail(Self.png(900, 600)))
        let (width, height, type) = Self.size(wide)
        #expect(width == ProfilePicture.side && height == ProfilePicture.side)
        #expect(type == UTType.jpeg.identifier)
        #expect(wide.count < 8_000, "\(wide.count) bytes")

        // Small pictures aren't scaled up, only cropped square.
        let small = try #require(ProfilePicture.thumbnail(Self.png(40, 64)))
        #expect(Self.size(small).0 == 40 && Self.size(small).1 == 40)

        #expect(ProfilePicture.thumbnail(Data("not a picture".utf8)) == nil)
        #expect(ProfilePicture.dataURL(small).hasPrefix("data:image/jpeg;base64,"))
    }

    /// A `data:` URL is ready on the first frame (and in a widget, which never loads).
    @Test func dataURLsDrawWithoutLoading() throws {
        let jpeg = try #require(ProfilePicture.thumbnail(Self.png(300, 300)))
        let loader = ImageLoader(session: .shared)
        let image = try #require(loader.cached(URL(string: ProfilePicture.dataURL(jpeg))!))
        #expect(image.size.width > 0)
        // Not base64, or too long: left to the ordinary load.
        #expect(loader.cached(URL(string: "data:text/plain,hello")!) == nil)
        let huge = "data:image/jpeg;base64," + String(repeating: "A", count: ImageLoader.inlineDataLimit)
        #expect(loader.cached(URL(string: huge)!) == nil)
        // The network policy never stands in a data: URL's way.
        #expect(GuestNetworkPolicy.hosts([]).allows(URL(string: ProfilePicture.dataURL(jpeg))!))
    }

    @Test func blueskyPicturesAreItsThumbnails() {
        let full = "https://cdn.bsky.app/img/avatar/plain/did:plc:abc/bafkreiabc@jpeg"
        #expect(Profiles.thumbnail(full)?.absoluteString == "https://cdn.bsky.app/img/avatar_thumbnail/plain/did:plc:abc/bafkreiabc@jpeg")
        #expect(Profiles.thumbnail("https://example.com/me.png")?.absoluteString == "https://example.com/me.png")
        #expect(Profiles.thumbnail("http://example.com/me.png") == nil)
        #expect(Profiles.thumbnail("javascript:alert(1)") == nil)
        #expect(Profiles.name("  ") == nil)
        #expect(Profiles.name(String(repeating: "x", count: 100))?.count == 64)
    }
}
