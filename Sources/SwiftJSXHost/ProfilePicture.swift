import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

/// People's pictures as gadgets get them (`useGroup()`'s `avatar`): a small square JPEG in a
/// `data:` URL. Gadgets need no network to show one (so no host in their manifest, and the
/// picture's host never learns who opened which gadget), and it's kept with the gadget's
/// data, so it's there offline and in widgets.
public enum ProfilePicture {
    /// The side of the square, in pixels: a 44 pt avatar at 3x.
    public static let side = 132

    /// `image` (any format ImageIO reads) cropped to a centered square, `side` pixels on a
    /// side (smaller ones aren't scaled up), as JPEG. nil when it isn't an image.
    public static func thumbnail(_ image: Data, side: Int = side, quality: Double = 0.72) -> Data? {
        guard let source = CGImageSourceCreateWithData(image as CFData, [kCGImageSourceShouldCache: false] as CFDictionary),
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let width = properties[kCGImagePropertyPixelWidth] as? Int, let height = properties[kCGImagePropertyPixelHeight] as? Int,
              width > 0, height > 0 else { return nil }
        // Decode at about the size needed: the short side becomes `side`.
        let scale = Double(min(side, min(width, height))) / Double(min(width, height))
        let maxPixels = Int((Double(max(width, height)) * scale).rounded(.up))
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: max(maxPixels, 1),
        ]
        guard let decoded = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else { return nil }
        let edge = min(decoded.width, decoded.height)
        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(data: nil, width: edge, height: edge, bitsPerComponent: 8, bytesPerRow: 0, space: space,
                                      bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return nil }
        // White under transparent pictures (JPEG has no alpha).
        context.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: edge, height: edge))
        context.interpolationQuality = .high
        context.draw(decoded, in: CGRect(x: -(decoded.width - edge) / 2, y: -(decoded.height - edge) / 2, width: decoded.width, height: decoded.height))
        guard let square = context.makeImage() else { return nil }
        let out = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(out, UTType.jpeg.identifier as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(destination, square, [kCGImageDestinationLossyCompressionQuality: quality] as CFDictionary)
        guard CGImageDestinationFinalize(destination) else { return nil }
        return out as Data
    }

    /// A JPEG as a `data:` URL.
    public static func dataURL(_ jpeg: Data) -> String {
        "data:image/jpeg;base64," + jpeg.base64EncodedString()
    }
}
