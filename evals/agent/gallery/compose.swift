// Composes the gallery: one PNG per prompt (left model | right model, first
// screen and, when there is one, the seeded screen) and an overview.
//     swift compose.swift <info.json> <shots dir> <out dir>
import AppKit

let args = CommandLine.arguments
let info = try! JSONSerialization.jsonObject(with: Data(contentsOf: URL(fileURLWithPath: args[1]))) as! [String: Any]
let shots = URL(fileURLWithPath: args[2])
let out = URL(fileURLWithPath: args[3])
let names = ["left": info["left"] as! String, "right": info["right"] as! String]
let prompts = info["prompts"] as! [String: String]
let apps = info["apps"] as! [[String: Any]]
let ids = apps.filter { $0["side"] as? String == "left" }.map { $0["id"] as! String }

func meta(_ id: String, _ side: String) -> [String: Any] {
    apps.first { $0["id"] as? String == id && $0["side"] as? String == side }!
}

func image(_ name: String) -> NSImage? {
    NSImage(contentsOf: shots.appendingPathComponent("\(name).png"))
}

func draw(_ text: String, in rect: NSRect, size: CGFloat, weight: NSFont.Weight = .regular, color: NSColor = .black, center: Bool = false) {
    let style = NSMutableParagraphStyle()
    style.alignment = center ? .center : .left
    style.lineBreakMode = .byWordWrapping
    (text as NSString).draw(with: rect, options: [.usesLineFragmentOrigin], attributes: [
        .font: NSFont.systemFont(ofSize: size, weight: weight), .foregroundColor: color, .paragraphStyle: style,
    ])
}

func textHeight(_ text: String, width: CGFloat, size: CGFloat, weight: NSFont.Weight = .regular) -> CGFloat {
    (text as NSString).boundingRect(with: NSSize(width: width, height: 10_000), options: [.usesLineFragmentOrigin],
                                    attributes: [.font: NSFont.systemFont(ofSize: size, weight: weight)]).height
}

/// Draws into a bitmap of `size` (points = pixels), top-left origin, and saves a PNG.
func render(_ size: NSSize, to url: URL, _ body: () -> Void) {
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(size.width), pixelsHigh: Int(size.height), bitsPerSample: 8,
                               samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.saveGraphicsState()
    // A flipped context, so text and images draw upright with y growing downward.
    let context = NSGraphicsContext(cgContext: NSGraphicsContext(bitmapImageRep: rep)!.cgContext, flipped: true)
    NSGraphicsContext.current = context
    // Flip so y grows downward.
    let transform = NSAffineTransform()
    transform.translateX(by: 0, yBy: size.height)
    transform.scaleX(by: 1, yBy: -1)
    transform.concat()
    NSColor(white: 0.94, alpha: 1).setFill()
    NSRect(origin: .zero, size: size).fill()
    body()
    NSGraphicsContext.restoreGraphicsState()
    try! rep.representation(using: .png, properties: [:])!.write(to: url)
}

/// An image drawn in a flipped context, scaled to `width`, with a rounded clip; returns its height.
@discardableResult
func place(_ image: NSImage?, x: CGFloat, y: CGFloat, width: CGFloat, maxHeight: CGFloat? = nil) -> CGFloat {
    guard let image, image.size.width > 0 else {
        draw("(no screenshot)", in: NSRect(x: x, y: y + 20, width: width, height: 30), size: 16, color: .gray, center: true)
        return 60
    }
    var height = width * image.size.height / image.size.width
    if let maxHeight { height = min(height, maxHeight) }
    let rect = NSRect(x: x, y: y, width: width, height: height)
    NSGraphicsContext.saveGraphicsState()
    NSBezierPath(roundedRect: rect, xRadius: width * 0.06, yRadius: width * 0.06).addClip()
    // Flipped context: draw the image upright.
    image.draw(in: rect, from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
    NSGraphicsContext.restoreGraphicsState()
    NSColor(white: 0.8, alpha: 1).setStroke()
    let border = NSBezierPath(roundedRect: rect, xRadius: width * 0.06, yRadius: width * 0.06)
    border.lineWidth = 1
    border.stroke()
    return height
}

func label(_ id: String, _ side: String) -> String {
    let m = meta(id, side)
    let cost = m["cost"] as! Double
    let calls = m["calls"] as! Int
    return "\(names[side]!)\n$\(String(format: "%.3f", cost)) · \(calls) model calls\((m["passed"] as? Bool ?? true) ? "" : " · failed")"
}

// MARK: One per prompt

let column: CGFloat = 600, gap: CGFloat = 50, margin: CGFloat = 50
let width = margin * 2 + column * 2 + gap
for id in ids {
    let prompt = "“\(prompts[id] ?? id)”"
    let promptHeight = textHeight(prompt, width: width - margin * 2, size: 30, weight: .semibold)
    let rows: [(String, String)] = [("", "First screen")] + ((image("\(id)-left-seeded") != nil || image("\(id)-right-seeded") != nil) ? [("-seeded", "With sample data")] : [])
    func shotHeight(_ suffix: String) -> CGFloat {
        ["left", "right"].compactMap { image("\(id)-\($0)\(suffix)") }.map { column * $0.size.height / $0.size.width }.max() ?? 100
    }
    let header = margin + 40 + promptHeight + 30 + 70
    var total = header
    for (suffix, _) in rows { total += 50 + shotHeight(suffix) + 30 }
    total += margin
    render(NSSize(width: width, height: total), to: out.appendingPathComponent("\(id).png")) {
        draw(id, in: NSRect(x: margin, y: margin, width: width, height: 40), size: 24, weight: .bold, color: .gray)
        draw(prompt, in: NSRect(x: margin, y: margin + 40, width: width - margin * 2, height: promptHeight + 10), size: 30, weight: .semibold)
        var y = margin + 40 + promptHeight + 30
        for (i, side) in ["left", "right"].enumerated() {
            draw(label(id, side), in: NSRect(x: margin + CGFloat(i) * (column + gap), y: y, width: column, height: 70), size: 22, weight: .medium, center: true)
        }
        y += 70
        for (suffix, title) in rows {
            draw(title, in: NSRect(x: margin, y: y + 10, width: width - margin * 2, height: 30), size: 20, color: .gray, center: true)
            y += 50
            for (i, side) in ["left", "right"].enumerated() {
                place(image("\(id)-\(side)\(suffix)"), x: margin + CGFloat(i) * (column + gap), y: y, width: column)
            }
            y += shotHeight(suffix) + 30
        }
    }
}

// MARK: Overview: every prompt's first screens (seeded when there is one), 5 pairs a row

let thumb: CGFloat = 240, pairGap: CGFloat = 16, cell = thumb * 2 + pairGap, cellGap: CGFloat = 60
let perRow = 5
let thumbHeight = thumb * 2.05
let titleBlock: CGFloat = 70
let rowsCount = (ids.count + perRow - 1) / perRow
let overviewWidth = margin * 2 + CGFloat(perRow) * cell + CGFloat(perRow - 1) * cellGap
let top: CGFloat = 130
let overviewHeight = top + CGFloat(rowsCount) * (titleBlock + thumbHeight + cellGap) + margin
render(NSSize(width: overviewWidth, height: overviewHeight), to: out.appendingPathComponent("overview.png")) {
    let totals = ["left", "right"].map { side in apps.filter { $0["side"] as? String == side }.reduce(0.0) { $0 + ($1["cost"] as! Double) } }
    draw("Agent eval: \(names["left"]!) (left, $\(String(format: "%.2f", totals[0])) for all) vs \(names["right"]!) (right, $\(String(format: "%.2f", totals[1])) for all)",
         in: NSRect(x: margin, y: margin, width: overviewWidth - margin * 2, height: 60), size: 34, weight: .bold)
    for (n, id) in ids.enumerated() {
        let x = margin + CGFloat(n % perRow) * (cell + cellGap)
        let y = top + CGFloat(n / perRow) * (titleBlock + thumbHeight + cellGap)
        draw(id, in: NSRect(x: x, y: y, width: cell, height: 30), size: 24, weight: .semibold, center: true)
        for (i, side) in ["left", "right"].enumerated() {
            let m = meta(id, side)
            draw("$\(String(format: "%.3f", m["cost"] as! Double)) · \(m["calls"] as! Int) calls",
                 in: NSRect(x: x + CGFloat(i) * (thumb + pairGap), y: y + 34, width: thumb, height: 28), size: 17, color: .darkGray, center: true)
            let seeded = image("\(id)-\(side)-seeded")
            place(seeded ?? image("\(id)-\(side)"), x: x + CGFloat(i) * (thumb + pairGap), y: y + titleBlock, width: thumb, maxHeight: thumbHeight)
        }
    }
}
print("wrote \(ids.count + 1) images to \(out.path)")
