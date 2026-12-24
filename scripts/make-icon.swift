#!/usr/bin/env swift
// Renders the app icon (a note sheet inside quantum orbits) and writes Resources/AppIcon.icns.
// Usage: swift scripts/make-icon.swift
import AppKit

let iconsetSizes: [(name: String, pixels: Int)] = [
    ("icon_16x16", 16), ("icon_16x16@2x", 32), ("icon_32x32", 32), ("icon_32x32@2x", 64),
    ("icon_128x128", 128), ("icon_128x128@2x", 256), ("icon_256x256", 256), ("icon_256x256@2x", 512),
    ("icon_512x512", 512), ("icon_512x512@2x", 1024),
]

func color(_ hex: UInt32, _ alpha: CGFloat = 1) -> CGColor {
    CGColor(
        red: CGFloat((hex >> 16) & 0xFF) / 255, green: CGFloat((hex >> 8) & 0xFF) / 255,
        blue: CGFloat(hex & 0xFF) / 255, alpha: alpha
    )
}

/// Draws the icon on a 1024 x 1024 canvas scaled to `pixels`.
func render(pixels: Int) -> Data? {
    let space = CGColorSpaceCreateDeviceRGB()
    guard let ctx = CGContext(
        data: nil, width: pixels, height: pixels, bitsPerComponent: 8, bytesPerRow: 0, space: space,
        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
    ) else { return nil }
    ctx.scaleBy(x: CGFloat(pixels) / 1024, y: CGFloat(pixels) / 1024)
    ctx.setAllowsAntialiasing(true)
    ctx.interpolationQuality = .high

    // Background tile with the standard macOS margin.
    let tile = CGRect(x: 100, y: 100, width: 824, height: 824)
    let tilePath = CGPath(roundedRect: tile, cornerWidth: 186, cornerHeight: 186, transform: nil)
    ctx.saveGState()
    ctx.setShadow(offset: CGSize(width: 0, height: -14), blur: 28, color: color(0x000000, 0.35))
    ctx.addPath(tilePath)
    ctx.setFillColor(color(0x2A1B8F))
    ctx.fillPath()
    ctx.restoreGState()

    ctx.saveGState()
    ctx.addPath(tilePath)
    ctx.clip()
    let gradient = CGGradient(
        colorsSpace: space, colors: [color(0x1B1464), color(0x5B3FD9), color(0x9B5CF6)] as CFArray, locations: [0, 0.55, 1]
    )!
    ctx.drawLinearGradient(gradient, start: CGPoint(x: 140, y: 924), end: CGPoint(x: 900, y: 100), options: [])
    // Soft highlight at the top.
    let glow = CGGradient(colorsSpace: space, colors: [color(0xFFFFFF, 0.22), color(0xFFFFFF, 0)] as CFArray, locations: [0, 1])!
    ctx.drawRadialGradient(glow, startCenter: CGPoint(x: 400, y: 900), startRadius: 0, endCenter: CGPoint(x: 400, y: 900), endRadius: 520, options: [])

    drawOrbits(ctx, behindSheet: true)
    drawSheet(ctx)
    drawOrbits(ctx, behindSheet: false)
    drawLock(ctx)
    ctx.restoreGState()

    guard let image = ctx.makeImage() else { return nil }
    return NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])
}

func drawSheet(_ ctx: CGContext) {
    let sheet = CGRect(x: 322, y: 262, width: 380, height: 500)
    let path = CGPath(roundedRect: sheet, cornerWidth: 38, cornerHeight: 38, transform: nil)
    ctx.saveGState()
    ctx.setShadow(offset: CGSize(width: 0, height: -12), blur: 30, color: color(0x0A0640, 0.5))
    ctx.addPath(path)
    ctx.setFillColor(color(0xFFFFFF))
    ctx.fillPath()
    ctx.restoreGState()

    // Folded corner.
    let fold = CGMutablePath()
    fold.move(to: CGPoint(x: 612, y: 762))
    fold.addLine(to: CGPoint(x: 702, y: 672))
    fold.addLine(to: CGPoint(x: 650, y: 672))
    fold.addQuadCurve(to: CGPoint(x: 612, y: 710), control: CGPoint(x: 612, y: 672))
    fold.closeSubpath()
    ctx.addPath(fold)
    ctx.setFillColor(color(0xD9D2FA))
    ctx.fillPath()

    // Title bar and text lines.
    ctx.setFillColor(color(0x5B3FD9))
    ctx.addPath(CGPath(roundedRect: CGRect(x: 372, y: 640, width: 190, height: 30), cornerWidth: 15, cornerHeight: 15, transform: nil))
    ctx.fillPath()
    ctx.setFillColor(color(0xC9C0F2))
    for (index, width) in [280.0, 250.0, 280.0, 170.0].enumerated() {
        let y = 566 - CGFloat(index) * 62
        ctx.addPath(CGPath(roundedRect: CGRect(x: 372, y: y, width: width, height: 22), cornerWidth: 11, cornerHeight: 11, transform: nil))
        ctx.fillPath()
    }
}

/// Two tilted elliptical orbits around the sheet; each is drawn in two halves so one passes in front.
func drawOrbits(_ ctx: CGContext, behindSheet: Bool) {
    let center = CGPoint(x: 512, y: 512)
    for (angle, tint) in [(CGFloat.pi / 5, 0x7DE3FF), (-CGFloat.pi / 5, 0xC4A6FF)] as [(CGFloat, UInt32)] {
        ctx.saveGState()
        ctx.translateBy(x: center.x, y: center.y)
        ctx.rotate(by: angle)
        let radiusX: CGFloat = 330, radiusY: CGFloat = 125
        let path = CGMutablePath()
        // Lower half runs behind the sheet, upper half in front.
        let start: CGFloat = behindSheet ? .pi : 0
        let end: CGFloat = behindSheet ? 2 * .pi : .pi
        var first = true
        var t = start
        while t <= end + 0.001 {
            let point = CGPoint(x: radiusX * cos(t), y: radiusY * sin(t))
            if first { path.move(to: point); first = false } else { path.addLine(to: point) }
            t += 0.02
        }
        ctx.addPath(path)
        ctx.setStrokeColor(color(tint, behindSheet ? 0.55 : 0.95))
        ctx.setLineWidth(15)
        ctx.setLineCap(.round)
        ctx.strokePath()
        if !behindSheet, tint == 0x7DE3FF {
            // Electron.
            let electron = CGPoint(x: radiusX * cos(0.55), y: radiusY * sin(0.55))
            ctx.setShadow(offset: .zero, blur: 26, color: color(0x7DE3FF, 0.9))
            ctx.setFillColor(color(0xFFFFFF))
            ctx.fillEllipse(in: CGRect(x: electron.x - 26, y: electron.y - 26, width: 52, height: 52))
        }
        ctx.restoreGState()
    }
}

func drawLock(_ ctx: CGContext) {
    let badge = CGRect(x: 592, y: 214, width: 190, height: 190)
    ctx.saveGState()
    ctx.setShadow(offset: CGSize(width: 0, height: -8), blur: 20, color: color(0x0A0640, 0.55))
    ctx.setFillColor(color(0xFFC83D))
    ctx.fillEllipse(in: badge)
    ctx.restoreGState()
    ctx.setFillColor(color(0x3B2A00))
    // Body.
    ctx.addPath(CGPath(roundedRect: CGRect(x: 640, y: 244, width: 94, height: 74), cornerWidth: 14, cornerHeight: 14, transform: nil))
    ctx.fillPath()
    // Shackle.
    ctx.setStrokeColor(color(0x3B2A00))
    ctx.setLineWidth(15)
    ctx.setLineCap(.round)
    ctx.addArc(center: CGPoint(x: 687, y: 322), radius: 27, startAngle: 0, endAngle: .pi, clockwise: false)
    ctx.strokePath()
    // Keyhole.
    ctx.setFillColor(color(0xFFC83D))
    ctx.fillEllipse(in: CGRect(x: 678, y: 274, width: 18, height: 18))
}

let root = URL(fileURLWithPath: CommandLine.arguments[0]).resolvingSymlinksInPath().deletingLastPathComponent().deletingLastPathComponent()
let resources = root.appendingPathComponent("Resources")
let iconset = FileManager.default.temporaryDirectory.appendingPathComponent("AppIcon-\(UUID().uuidString).iconset")
try FileManager.default.createDirectory(at: iconset, withIntermediateDirectories: true)
try FileManager.default.createDirectory(at: resources, withIntermediateDirectories: true)
for item in iconsetSizes {
    guard let png = render(pixels: item.pixels) else { fatalError("render failed for \(item.name)") }
    try png.write(to: iconset.appendingPathComponent("\(item.name).png"))
}
if let preview = render(pixels: 1024) { try preview.write(to: resources.appendingPathComponent("AppIcon-preview.png")) }

let process = Process()
process.executableURL = URL(fileURLWithPath: "/usr/bin/iconutil")
process.arguments = ["-c", "icns", iconset.path, "-o", resources.appendingPathComponent("AppIcon.icns").path]
try process.run()
process.waitUntilExit()
try? FileManager.default.removeItem(at: iconset)
guard process.terminationStatus == 0 else { fatalError("iconutil failed") }
print("Wrote \(resources.appendingPathComponent("AppIcon.icns").path)")
