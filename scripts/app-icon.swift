// Draws the app icon (Apps/Host/Host/Assets.xcassets/AppIcon.appiconset/AppIcon.png):
// the sparkle from gadg.at's favicon on its pink. swiftc scripts/app-icon.swift -o /tmp/icon && /tmp/icon AppIcon.png

import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

let size = 1024
let s = CGFloat(size) / 64
let ctx = CGContext(data: nil, width: size, height: size, bitsPerComponent: 8, bytesPerRow: 0,
                    space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
func color(_ hex: UInt32) -> CGColor {
    CGColor(srgbRed: CGFloat(hex >> 16 & 0xff) / 255, green: CGFloat(hex >> 8 & 0xff) / 255, blue: CGFloat(hex & 0xff) / 255, alpha: 1)
}
// Flip to SVG coordinates (y down).
ctx.translateBy(x: 0, y: CGFloat(size)); ctx.scaleBy(x: 1, y: -1)
ctx.setFillColor(color(0xFF5C8A)); ctx.fill(CGRect(x: 0, y: 0, width: size, height: size))
// The sparkle from the site's favicon: M32 12c2 12 8 18 20 20-12 2-18 8-20 20-2-12-8-18-20-20 12-2 18-8 20-20z
let p = CGMutablePath()
func pt(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: x * s, y: y * s) }
var cur = (x: CGFloat(32), y: CGFloat(12))
p.move(to: pt(cur.x, cur.y))
for c in [(2.0, 12.0, 8.0, 18.0, 20.0, 20.0), (-12, 2, -18, 8, -20, 20), (-2, -12, -8, -18, -20, -20), (12, -2, 18, -8, 20, -20)] as [(CGFloat, CGFloat, CGFloat, CGFloat, CGFloat, CGFloat)] {
    p.addCurve(to: pt(cur.x + c.4, cur.y + c.5), control1: pt(cur.x + c.0, cur.y + c.1), control2: pt(cur.x + c.2, cur.y + c.3))
    cur = (cur.x + c.4, cur.y + c.5)
}
p.closeSubpath()
ctx.addPath(p); ctx.setFillColor(color(0xFFD23F)); ctx.fillPath()
ctx.addPath(p); ctx.setStrokeColor(color(0x17141F)); ctx.setLineWidth(2.2 * s); ctx.setLineJoin(.round); ctx.strokePath()
let out = URL(fileURLWithPath: CommandLine.arguments[1])
let dest = CGImageDestinationCreateWithURL(out as CFURL, UTType.png.identifier as CFString, 1, nil)!
CGImageDestinationAddImage(dest, ctx.makeImage()!, nil)
CGImageDestinationFinalize(dest)
