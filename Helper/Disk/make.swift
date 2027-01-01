// Draws the picture in the download's window: the open panel, with its light rising under both icons.
// From this folder: swift make.swift
//
// Finder writes the names black over any picture, in dark mode too. So they stand beside the icons, where the panel is black
// and they can't be seen, and the white ones underneath are part of the picture.
import AppKit

typealias Color = SIMD3<Double>
let size = CGSize(width: 700, height: 400), scale = 2.0
/// The same places as in layout.applescript.
let app = CGPoint(x: 225, y: 180), applications = CGPoint(x: 475, y: 180)
let panel = CGRect(x: 65, y: -80, width: 570, height: 360), corner = 38.0

func clamp(_ x: Double) -> Double { min(1, max(0, x)) }
func ease(_ from: Double, _ to: Double, _ x: Double) -> Double { let t = clamp((x - from) / (to - from)); return t * t * (3 - 2 * t) }
var seed: UInt64 = 88172645463325252
func random() -> Double { seed ^= seed << 13; seed ^= seed >> 7; seed ^= seed << 17; return Double(seed % 100_000) / 100_000 }
/// 0 is night, 0.7 is Notch's blue, 1 is nearly white.
func tone(_ light: Double) -> Color {
    let night = Color(0.012, 0.014, 0.024), blue = Color(0.13, 0.40, 1), white = Color(0.94, 0.97, 1)
    return night + (blue - night) * (1 - pow(1 - clamp(light / 0.7), 1.8)) + (white - blue) * pow(clamp((light - 0.5) / 0.5), 1.9)
}
/// How far a point is from the panel's edge. Negative inside.
func distance(_ x: Double, _ y: Double) -> Double {
    let dx = abs(x - panel.midX) - panel.width / 2 + corner, dy = abs(y - panel.midY) - panel.height / 2 + corner
    return hypot(max(dx, 0), max(dy, 0)) + min(max(dx, dy), 0) - corner
}
func color(_ x: Double, _ y: Double) -> Color {
    let d = distance(x, y), grain = (random() + random() - 1) * 0.02
    guard d < 0 else {
        let low = ease(120, 270, y), light = 0.032 + 0.32 * exp(-d / 22) * low + 0.85 * clamp(0.5 - d * scale) * low
        return tone(light + grain * (0.1 + light))
    }
    // Black down to below the names beside the icons, then the light. It climbs a little along the sides, clear of those names.
    let side = min(x - panel.minX, panel.maxX - x), climb = exp(-pow(side / 15, 2))
    let light = 0.57 * ease(186 - 110 * climb, 262, y) + 0.2 * ease(252, 284, y) + 0.36 * exp(d / 1.5) * ease(90, 250, y)
    return tone(light * (1 + grain)) * ease(0.004, 0.05, light)
}

let width = Int(size.width * scale), height = Int(size.height * scale)
var pixels = [UInt8](repeating: 255, count: width * height * 4)
for y in 0..<height {
    for x in 0..<width {
        let c = color((Double(x) + 0.5) / scale, (Double(y) + 0.5) / scale)
        for i in 0..<3 { pixels[(y * width + x) * 4 + i] = UInt8(clamp(c[i]) * 255 + 0.5) }
    }
}
let c = CGContext(data: &pixels, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
c.translateBy(x: 0, y: CGFloat(height))
c.scaleBy(x: scale, y: -scale)

// Where the panel leaves the top edge, it flares like the notch does.
c.setFillColor(.black)
for (x, side) in [(panel.minX, -1.0), (panel.maxX, 1.0)] {
    c.move(to: CGPoint(x: x + side * 12, y: 0))
    c.addQuadCurve(to: CGPoint(x: x, y: 12), control: CGPoint(x: x, y: 0))
    c.addLine(to: CGPoint(x: x - side, y: 12))
    c.addLine(to: CGPoint(x: x - side, y: 0))
    c.closePath()
}
c.fillPath()

// Three arrows, each brighter than the last, in the middle of the space between the two.
c.setLineWidth(2.5)
c.setLineCap(.round)
c.setLineJoin(.round)
for (i, alpha) in [0.4, 0.65, 0.95].enumerated() {
    let x = 350 + Double(i - 1) * 14
    c.setStrokeColor(CGColor(gray: 1, alpha: alpha))
    c.addLines(between: [CGPoint(x: x - 4, y: app.y - 8), CGPoint(x: x + 4, y: app.y), CGPoint(x: x - 4, y: app.y + 8)])
    c.strokePath()
}

c.textMatrix = CGAffineTransform(scaleX: 1, y: -1)
for (name, at) in [("Notch", app), ("Applications", applications)] {
    let line = CTLineCreateWithAttributedString(NSAttributedString(string: name, attributes: [.font: NSFont.systemFont(ofSize: 13, weight: .medium), .foregroundColor: NSColor.white]))
    c.textPosition = CGPoint(x: at.x - CTLineGetTypographicBounds(line, nil, nil, nil) / 2, y: at.y + 71)
    CTLineDraw(line, c)
}

let image = NSBitmapImageRep(cgImage: c.makeImage()!)
image.size = size
try image.representation(using: .jpeg, properties: [.compressionFactor: 0.92])!.write(to: URL(fileURLWithPath: "window.jpg"))
