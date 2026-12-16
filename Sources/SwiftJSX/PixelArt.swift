import CoreGraphics
import SwiftUI

// Pixel art without image files: sprites written as rows of characters with a
// palette (`{ palette: { r: "#e43b44", k: "#000" }, pixels: ["..rr..", ".rrrr."] }`),
// a built-in 5×7 bitmap font, and named palettes. Rasterized once at one
// pixel per art pixel and drawn scaled with nearest-neighbor sampling, so
// edges stay crisp at any size. Used by <Canvas> (`sprites`, `tilemaps`,
// `ctx.drawSprite`, pixel text), <Scene2D> (`art` on sprites, <TileMap2D>)
// and <PixelText>.
@MainActor
enum PixelArt {
    // MARK: Palettes

    /// Built-in palettes, keyed by single characters (0-9, a-f), for `palette: "arcade"`.
    static let palettes: [String: [String]] = [
        // 16 bright, saturated colors that sit well together (0 is black, 7 white).
        "arcade": ["#000000", "#1d2b53", "#7e2553", "#008751", "#ab5236", "#5f574f", "#c2c3c7", "#fff1e8",
                   "#ff004d", "#ffa300", "#ffec27", "#00e436", "#29adff", "#83769c", "#ff77a8", "#ffccaa"],
        // Four greens, darkest first: an old handheld's screen.
        "handheld": ["#0f380f", "#306230", "#8bac0f", "#9bbc0f"],
        // Soft pastels for cozy games.
        "pastel": ["#2b2d42", "#8d99ae", "#edf2f4", "#ef233c", "#ffb4a2", "#e5989b", "#b5838d", "#6d6875",
                   "#a8dadc", "#457b9d", "#1d3557", "#f1faee", "#ffd166", "#06d6a0", "#118ab2", "#073b4c"],
        // Black, white and two grays.
        "mono": ["#000000", "#555555", "#aaaaaa", "#ffffff"],
    ]

    static let paletteKeys = Array("0123456789abcdef")

    /// A palette prop: a name ("arcade") or `{ char: color }`.
    static func palette(_ value: Any?) -> [Character: CGColor] {
        var out: [Character: CGColor] = [:]
        if let name = value as? String, let list = palettes[name] {
            for (i, hex) in list.enumerated() where i < paletteKeys.count {
                if let c = cgColor(hex) { out[paletteKeys[i]] = c }
            }
        } else if let map = value as? [String: Any] {
            for (key, raw) in map {
                guard let ch = key.first, let c = cgColor(raw) else { continue }
                out[ch] = c
            }
        }
        return out
    }

    static func cgColor(_ value: Any?) -> CGColor? {
        guard let value else { return nil }
        return platformColor(value)?.cgColor
    }

    // MARK: Sprites

    /// An art prop's frames: `{ pixels: [rows] }` (one frame) or `{ frames: [[rows], …] }`,
    /// with `palette` (a name or a map). "." and " " are see-through.
    static func frames(_ art: [String: Any]) -> [[String]] {
        if let frames = art["frames"] as? [Any] {
            return frames.compactMap { ($0 as? [Any])?.compactMap { $0 as? String } }.filter { !$0.isEmpty }
        }
        if let rows = art["pixels"] as? [Any] { return [rows.compactMap { $0 as? String }] }
        if let text = art["pixels"] as? String { return [text.split(separator: "\n").map(String.init)] }
        return []
    }

    /// One frame as an image, one pixel per character.
    static func image(rows: [String], palette: [Character: CGColor]) -> CGImage? {
        let height = rows.count
        let width = rows.map(\.count).max() ?? 0
        guard width > 0, height > 0, width * height <= 1_000_000 else { return nil }
        var bytes = [UInt8](repeating: 0, count: width * height * 4)
        var cache: [Character: (UInt8, UInt8, UInt8, UInt8)] = [:]
        for (y, row) in rows.enumerated() {
            for (x, ch) in row.enumerated() where ch != "." && ch != " " {
                let rgba: (UInt8, UInt8, UInt8, UInt8)
                if let hit = cache[ch] { rgba = hit } else {
                    guard let color = palette[ch], let c = color.converted(to: CGColorSpace(name: CGColorSpace.sRGB)!, intent: .defaultIntent, options: nil),
                          let comps = c.components, comps.count >= 3 else { continue }
                    let a = comps.count >= 4 ? comps[3] : 1
                    // Premultiplied.
                    rgba = (UInt8(max(0, min(1, comps[0] * a)) * 255), UInt8(max(0, min(1, comps[1] * a)) * 255),
                            UInt8(max(0, min(1, comps[2] * a)) * 255), UInt8(max(0, min(1, a)) * 255))
                    cache[ch] = rgba
                }
                let i = (y * width + x) * 4
                bytes[i] = rgba.0; bytes[i + 1] = rgba.1; bytes[i + 2] = rgba.2; bytes[i + 3] = rgba.3
            }
        }
        return makeImage(&bytes, width: width, height: height)
    }

    static func makeImage(_ bytes: inout [UInt8], width: Int, height: Int) -> CGImage? {
        let info = CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue
        return bytes.withUnsafeMutableBytes { raw -> CGImage? in
            guard let context = CGContext(data: raw.baseAddress, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
                                          space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: info) else { return nil }
            return context.makeImage()
        }
    }

    /// A map of characters drawn with a legend (`{ "#": "brick" }` naming sprites, or colors) into one image.
    static func tilemap(rows: [String], tile: Int, legend: (Character) -> CGImage?, colors: (Character) -> CGColor?) -> CGImage? {
        let cols = rows.map(\.count).max() ?? 0
        let width = cols * tile, height = rows.count * tile
        guard width > 0, height > 0, width * height <= 16_000_000 else { return nil }
        let info = CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue
        guard let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
                                      space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: info) else { return nil }
        context.interpolationQuality = .none
        context.setShouldAntialias(false)
        for (y, row) in rows.enumerated() {
            for (x, ch) in row.enumerated() where ch != "." && ch != " " {
                // CoreGraphics' y goes up.
                let rect = CGRect(x: x * tile, y: height - (y + 1) * tile, width: tile, height: tile)
                if let image = legend(ch) {
                    context.draw(image, in: rect)
                } else if let color = colors(ch) {
                    context.setFillColor(color)
                    context.fill(rect)
                }
            }
        }
        return context.makeImage()
    }

    // MARK: The pixel font

    /// 5×7 glyphs (each row's low 5 bits, left pixel highest), drawn in a 6×8 cell.
    static let glyphs: [Character: [UInt8]] = [
        " ": [0, 0, 0, 0, 0, 0, 0],
        "A": [0x0E, 0x11, 0x11, 0x1F, 0x11, 0x11, 0x11], "B": [0x1E, 0x11, 0x11, 0x1E, 0x11, 0x11, 0x1E],
        "C": [0x0E, 0x11, 0x10, 0x10, 0x10, 0x11, 0x0E], "D": [0x1E, 0x11, 0x11, 0x11, 0x11, 0x11, 0x1E],
        "E": [0x1F, 0x10, 0x10, 0x1E, 0x10, 0x10, 0x1F], "F": [0x1F, 0x10, 0x10, 0x1E, 0x10, 0x10, 0x10],
        "G": [0x0E, 0x11, 0x10, 0x17, 0x11, 0x11, 0x0F], "H": [0x11, 0x11, 0x11, 0x1F, 0x11, 0x11, 0x11],
        "I": [0x0E, 0x04, 0x04, 0x04, 0x04, 0x04, 0x0E], "J": [0x07, 0x02, 0x02, 0x02, 0x02, 0x12, 0x0C],
        "K": [0x11, 0x12, 0x14, 0x18, 0x14, 0x12, 0x11], "L": [0x10, 0x10, 0x10, 0x10, 0x10, 0x10, 0x1F],
        "M": [0x11, 0x1B, 0x15, 0x15, 0x11, 0x11, 0x11], "N": [0x11, 0x11, 0x19, 0x15, 0x13, 0x11, 0x11],
        "O": [0x0E, 0x11, 0x11, 0x11, 0x11, 0x11, 0x0E], "P": [0x1E, 0x11, 0x11, 0x1E, 0x10, 0x10, 0x10],
        "Q": [0x0E, 0x11, 0x11, 0x11, 0x15, 0x12, 0x0D], "R": [0x1E, 0x11, 0x11, 0x1E, 0x14, 0x12, 0x11],
        "S": [0x0F, 0x10, 0x10, 0x0E, 0x01, 0x01, 0x1E], "T": [0x1F, 0x04, 0x04, 0x04, 0x04, 0x04, 0x04],
        "U": [0x11, 0x11, 0x11, 0x11, 0x11, 0x11, 0x0E], "V": [0x11, 0x11, 0x11, 0x11, 0x11, 0x0A, 0x04],
        "W": [0x11, 0x11, 0x11, 0x15, 0x15, 0x15, 0x0A], "X": [0x11, 0x11, 0x0A, 0x04, 0x0A, 0x11, 0x11],
        "Y": [0x11, 0x11, 0x11, 0x0A, 0x04, 0x04, 0x04], "Z": [0x1F, 0x01, 0x02, 0x04, 0x08, 0x10, 0x1F],
        "0": [0x0E, 0x11, 0x13, 0x15, 0x19, 0x11, 0x0E], "1": [0x04, 0x0C, 0x04, 0x04, 0x04, 0x04, 0x0E],
        "2": [0x0E, 0x11, 0x01, 0x02, 0x04, 0x08, 0x1F], "3": [0x1F, 0x02, 0x04, 0x02, 0x01, 0x11, 0x0E],
        "4": [0x02, 0x06, 0x0A, 0x12, 0x1F, 0x02, 0x02], "5": [0x1F, 0x10, 0x1E, 0x01, 0x01, 0x11, 0x0E],
        "6": [0x06, 0x08, 0x10, 0x1E, 0x11, 0x11, 0x0E], "7": [0x1F, 0x01, 0x02, 0x04, 0x08, 0x08, 0x08],
        "8": [0x0E, 0x11, 0x11, 0x0E, 0x11, 0x11, 0x0E], "9": [0x0E, 0x11, 0x11, 0x0F, 0x01, 0x02, 0x0C],
        "!": [0x04, 0x04, 0x04, 0x04, 0x04, 0x00, 0x04], "\"": [0x0A, 0x0A, 0, 0, 0, 0, 0],
        "#": [0x0A, 0x0A, 0x1F, 0x0A, 0x1F, 0x0A, 0x0A], "$": [0x04, 0x0F, 0x14, 0x0E, 0x05, 0x1E, 0x04],
        "%": [0x18, 0x19, 0x02, 0x04, 0x08, 0x13, 0x03], "&": [0x0C, 0x12, 0x14, 0x08, 0x15, 0x12, 0x0D],
        "'": [0x04, 0x04, 0, 0, 0, 0, 0], "(": [0x02, 0x04, 0x08, 0x08, 0x08, 0x04, 0x02],
        ")": [0x08, 0x04, 0x02, 0x02, 0x02, 0x04, 0x08], "*": [0x00, 0x04, 0x15, 0x0E, 0x15, 0x04, 0x00],
        "+": [0x00, 0x04, 0x04, 0x1F, 0x04, 0x04, 0x00], ",": [0, 0, 0, 0, 0x0C, 0x04, 0x08],
        "-": [0, 0, 0, 0x1F, 0, 0, 0], ".": [0, 0, 0, 0, 0, 0x0C, 0x0C],
        "/": [0x00, 0x01, 0x02, 0x04, 0x08, 0x10, 0x00], ":": [0x00, 0x0C, 0x0C, 0x00, 0x0C, 0x0C, 0x00],
        ";": [0x00, 0x0C, 0x0C, 0x00, 0x0C, 0x04, 0x08], "<": [0x02, 0x04, 0x08, 0x10, 0x08, 0x04, 0x02],
        "=": [0, 0, 0x1F, 0, 0x1F, 0, 0], ">": [0x08, 0x04, 0x02, 0x01, 0x02, 0x04, 0x08],
        "?": [0x0E, 0x11, 0x01, 0x02, 0x04, 0x00, 0x04], "@": [0x0E, 0x11, 0x01, 0x0D, 0x15, 0x15, 0x0E],
        "[": [0x0E, 0x08, 0x08, 0x08, 0x08, 0x08, 0x0E], "\\": [0x00, 0x10, 0x08, 0x04, 0x02, 0x01, 0x00],
        "]": [0x0E, 0x02, 0x02, 0x02, 0x02, 0x02, 0x0E], "^": [0x04, 0x0A, 0x11, 0, 0, 0, 0],
        "_": [0, 0, 0, 0, 0, 0, 0x1F], "`": [0x08, 0x04, 0, 0, 0, 0, 0],
        "{": [0x02, 0x04, 0x04, 0x08, 0x04, 0x04, 0x02], "|": [0x04, 0x04, 0x04, 0x04, 0x04, 0x04, 0x04],
        "}": [0x08, 0x04, 0x04, 0x02, 0x04, 0x04, 0x08], "~": [0x00, 0x00, 0x08, 0x15, 0x02, 0x00, 0x00],
        "♥": [0x00, 0x0A, 0x1F, 0x1F, 0x0E, 0x04, 0x00], "★": [0x04, 0x04, 0x1F, 0x0E, 0x0E, 0x1B, 0x11],
        "×": [0x00, 0x11, 0x0A, 0x04, 0x0A, 0x11, 0x00], "•": [0x00, 0x00, 0x0E, 0x0E, 0x0E, 0x00, 0x00],
        "←": [0x00, 0x04, 0x08, 0x1F, 0x08, 0x04, 0x00], "→": [0x00, 0x04, 0x02, 0x1F, 0x02, 0x04, 0x00],
        "↑": [0x04, 0x0E, 0x15, 0x04, 0x04, 0x04, 0x00], "↓": [0x00, 0x04, 0x04, 0x04, 0x15, 0x0E, 0x04],
        "▶": [0x10, 0x18, 0x1C, 0x1E, 0x1C, 0x18, 0x10], "■": [0x00, 0x1F, 0x1F, 0x1F, 0x1F, 0x1F, 0x00],
    ]

    static func glyph(_ ch: Character) -> [UInt8] {
        glyphs[ch] ?? glyphs[Character(ch.uppercased())] ?? glyphs["?"]!
    }

    /// The size of `text` in font pixels (6 per character, 8 per line, less the last gap).
    static func textSize(_ text: String) -> (width: Int, height: Int) {
        let lines = text.split(separator: "\n", omittingEmptySubsequences: false)
        let cols = lines.map(\.count).max() ?? 0
        return (max(cols * 6 - 1, 1), max(lines.count * 8 - 1, 1))
    }

    /// Text in the pixel font at one pixel per font pixel, with an optional
    /// 1-pixel drop shadow (down-right) or outline behind it.
    static func text(_ text: String, color: CGColor, shadow: CGColor? = nil, outline: CGColor? = nil, align: String = "left") -> CGImage? {
        let pad = outline != nil ? 1 : 0
        let lines = text.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
        let size = textSize(text)
        let width = size.width + pad * 2 + (shadow != nil ? 1 : 0), height = size.height + pad * 2 + (shadow != nil ? 1 : 0)
        guard width * height <= 4_000_000 else { return nil }
        var bytes = [UInt8](repeating: 0, count: width * height * 4)
        func rgba(_ c: CGColor) -> (UInt8, UInt8, UInt8, UInt8) {
            let s = c.converted(to: CGColorSpace(name: CGColorSpace.sRGB)!, intent: .defaultIntent, options: nil) ?? c
            let comps = s.components ?? [1, 1, 1, 1]
            let a = comps.count >= 4 ? comps[3] : 1
            return (UInt8(min(1, comps[0] * a) * 255), UInt8(min(1, (comps.count > 1 ? comps[1] : comps[0]) * a) * 255),
                    UInt8(min(1, (comps.count > 2 ? comps[2] : comps[0]) * a) * 255), UInt8(a * 255))
        }
        func plot(_ x: Int, _ y: Int, _ c: (UInt8, UInt8, UInt8, UInt8)) {
            guard x >= 0, y >= 0, x < width, y < height else { return }
            let i = (y * width + x) * 4
            bytes[i] = c.0; bytes[i + 1] = c.1; bytes[i + 2] = c.2; bytes[i + 3] = c.3
        }
        func draw(dx: Int, dy: Int, _ c: (UInt8, UInt8, UInt8, UInt8)) {
            for (row, line) in lines.enumerated() {
                let lineWidth = max(line.count * 6 - 1, 0)
                let start = align == "center" ? (size.width - lineWidth) / 2 : align == "right" ? size.width - lineWidth : 0
                for (col, ch) in line.enumerated() {
                    let bits = glyph(ch)
                    for gy in 0..<7 {
                        for gx in 0..<5 where bits[gy] & (0x10 >> gx) != 0 {
                            plot(start + col * 6 + gx + dx + pad, row * 8 + gy + dy + pad, c)
                        }
                    }
                }
            }
        }
        if let outline {
            let c = rgba(outline)
            for (dx, dy) in [(-1, 0), (1, 0), (0, -1), (0, 1), (-1, -1), (1, 1), (-1, 1), (1, -1)] { draw(dx: dx, dy: dy, c) }
        }
        if let shadow { draw(dx: 1, dy: 1, rgba(shadow)) }
        draw(dx: 0, dy: 0, rgba(color))
        return makeImage(&bytes, width: width, height: height)
    }

    /// Images made from props, kept while they're used (keyed by what they show).
    static var cache: [String: CGImage] = [:]
    private static var order: [String] = []
    static func cached(_ key: String, _ make: () -> CGImage?) -> CGImage? {
        if let hit = cache[key] { return hit }
        guard let image = make() else { return nil }
        // Full: drop the oldest half (by when they were made), not everything at once.
        if cache.count > 600 {
            for old in order.prefix(300) { cache[old] = nil }
            order.removeFirst(min(300, order.count))
        }
        order.append(key)
        cache[key] = image
        return image
    }
}

/// `<PixelText text size color shadow outline align>`: text in the built-in
/// pixel font, crisp at any size. `size` is the height of a line in points
/// (8 draws one point per font pixel; 16, 24, 32 stay sharp on every screen).
struct PixelTextHost: View {
    let node: Node

    var body: some View {
        let text = node.string("text") ?? node.textContent
        let size = max(node.cgFloat("size") ?? 16, 1)
        let unit = size / 8
        let color = PixelArt.cgColor(node.prop("color")) ?? PixelArt.cgColor("white")!
        let shadow = PixelArt.cgColor(node.prop("shadow"))
        let outline = PixelArt.cgColor(node.prop("outline"))
        let align = node.string("align") ?? "left"
        let key = "text|\(text)|\(node.prop("color") ?? "")|\(node.prop("shadow") ?? "")|\(node.prop("outline") ?? "")|\(align)"
        if let image = PixelArt.cached(key, { PixelArt.text(text, color: color, shadow: shadow, outline: outline, align: align) }) {
            Image(decorative: image, scale: 1)
                .resizable()
                .interpolation(.none)
                .frame(width: CGFloat(image.width) * unit, height: CGFloat(image.height) * unit)
                .accessibilityLabel(text)
        }
    }
}
