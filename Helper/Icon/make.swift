// Draws Notch's icon: white is the screen, black is the notch, and between them is the notch's real edge.
// From this folder: swift make.swift && iconutil -c icns Notch.iconset && rm -r Notch.iconset
import SwiftUI

/// The side of the notch is 37.5 points high. It flares into the top by 8 and its corner has a radius of 10, as in `NotchShape`.
let height = 37.5, flare = 8.0, corner = 10.0

func draw(_ pixels: Int) -> CGImage {
    let size = Double(pixels), c = CGContext(data: nil, width: pixels, height: pixels, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    c.translateBy(x: 0, y: size)
    c.scaleBy(x: size / 1024, y: -size / 1024)
    // Apple's margin and outline for icons.
    let tile = CGRect(x: 100, y: 100, width: 824, height: 824), outline = RoundedRectangle(cornerRadius: 185.4, style: .continuous).path(in: tile).cgPath
    c.saveGState()
    c.setShadow(offset: CGSize(width: 0, height: -10 * size / 1024), blur: 24 * size / 1024, color: CGColor(gray: 0, alpha: 0.3))
    c.addPath(outline)
    c.setFillColor(CGColor(srgbRed: 0.965, green: 0.965, blue: 0.965, alpha: 1))
    c.fillPath()
    c.restoreGState()
    c.addPath(outline)
    c.clip()
    let unit = tile.height / height, notch = CGMutablePath()
    notch.move(to: CGPoint(x: tile.midX - flare * unit, y: tile.minY))
    notch.addArc(tangent1End: CGPoint(x: tile.midX, y: tile.minY), tangent2End: CGPoint(x: tile.midX, y: tile.maxY), radius: flare * unit)
    notch.addArc(tangent1End: CGPoint(x: tile.midX, y: tile.maxY), tangent2End: CGPoint(x: tile.maxX, y: tile.maxY), radius: corner * unit)
    notch.addLine(to: CGPoint(x: tile.maxX, y: tile.maxY))
    notch.addLine(to: CGPoint(x: tile.maxX, y: tile.minY))
    notch.closeSubpath()
    c.addPath(notch)
    c.setFillColor(CGColor(srgbRed: 0.02, green: 0.02, blue: 0.024, alpha: 1))
    c.fillPath()
    // A fine rim, so neither half disappears into what's behind it. At least a pixel, half of which is clipped.
    c.addPath(outline)
    c.setStrokeColor(CGColor(gray: 0.5, alpha: 0.5))
    c.setLineWidth(max(6, 1.6 * 1024 / size))
    c.strokePath()
    return c.makeImage()!
}

try FileManager.default.createDirectory(atPath: "Notch.iconset", withIntermediateDirectories: true)
for points in [16, 32, 128, 256, 512] {
    for scale in [1, 2] {
        let name = "Notch.iconset/icon_\(points)x\(points)\(scale == 2 ? "@2x" : "").png"
        try NSBitmapImageRep(cgImage: draw(points * scale)).representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: name))
    }
}
