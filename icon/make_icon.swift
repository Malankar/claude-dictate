// Draws the ClaudeDictate app icon and writes AppIcon.icns.
//
// Usage (from the repository root):
//     swiftc -O icon/make_icon.swift -framework AppKit -o build/make_icon
//     build/make_icon icon          (red style, the app icon)
//     build/make_icon icon blue     (alternative blue style)
//
// The icon is drawn from simple shapes (no fonts or symbol sets), so it can be
// regenerated on any Mac and is free to use with the rest of the project.

import AppKit

let canvas: CGFloat = 1024

/// Alternative style, drawn in a 1024 x 1024 space.
/// Flat style: a blue circle with a white microphone.
func drawIcon() {
    let blue = NSColor(calibratedRed: 0.13, green: 0.59, blue: 0.95, alpha: 1)

    // Background circle with a soft shadow.
    let circle = NSBezierPath(ovalIn: NSRect(x: 92, y: 92, width: 840, height: 840))
    NSGraphicsContext.saveGraphicsState()
    let shadow = NSShadow()
    shadow.shadowColor = NSColor.black.withAlphaComponent(0.25)
    shadow.shadowOffset = NSSize(width: 0, height: -8)
    shadow.shadowBlurRadius = 18
    shadow.set()
    blue.setFill()
    circle.fill()
    NSGraphicsContext.restoreGraphicsState()

    let stroke: CGFloat = 38

    // Stem: a hollow rounded bar whose top joins the bottom of the holder.
    let stem = NSBezierPath(roundedRect: NSRect(x: 483, y: 196, width: 58, height: 120), xRadius: 29, yRadius: 29)
    blue.setFill()
    stem.fill()
    stem.lineWidth = stroke
    NSColor.white.setStroke()
    stem.stroke()

    // Holder: a U around the lower half of the capsule.
    let holder = NSBezierPath()
    holder.move(to: NSPoint(x: 342, y: 500))
    holder.line(to: NSPoint(x: 342, y: 486))
    holder.appendArc(withCenter: NSPoint(x: 512, y: 486), radius: 170, startAngle: 180, endAngle: 0, clockwise: false)
    holder.line(to: NSPoint(x: 682, y: 500))
    holder.lineWidth = stroke
    holder.lineCapStyle = .round
    NSColor.white.setStroke()
    holder.stroke()

    // Capsule, filled white.
    let capsule = NSBezierPath(roundedRect: NSRect(x: 382, y: 372, width: 260, height: 456), xRadius: 130, yRadius: 130)
    NSColor.white.setFill()
    capsule.fill()

    // Highlight: a short blue arc near the top right of the capsule.
    let shine = NSBezierPath()
    shine.appendArc(withCenter: NSPoint(x: 512, y: 698), radius: 72, startAngle: 88, endAngle: 8, clockwise: true)
    shine.lineWidth = stroke
    shine.lineCapStyle = .round
    blue.setStroke()
    shine.stroke()
}

/// The app icon, drawn in a 1024 x 1024 space: a red circle with a tall white microphone and a long shadow.
func drawRedIcon() {
    let red = NSColor(calibratedRed: 1.0, green: 0.27, blue: 0.27, alpha: 1)
    let shade = NSColor(calibratedRed: 0.86, green: 0.22, blue: 0.22, alpha: 1)

    let circle = NSBezierPath(ovalIn: NSRect(x: 92, y: 92, width: 840, height: 840))
    NSGraphicsContext.saveGraphicsState()
    let shadow = NSShadow()
    shadow.shadowColor = NSColor.black.withAlphaComponent(0.25)
    shadow.shadowOffset = NSSize(width: 0, height: -8)
    shadow.shadowBlurRadius = 18
    shadow.set()
    red.setFill()
    circle.fill()
    NSGraphicsContext.restoreGraphicsState()

    /// The microphone outline, moved by (dx, dy).
    func mic(_ dx: CGFloat, _ dy: CGFloat, fill: NSColor) {
        var t = AffineTransform()
        t.translate(x: dx, y: dy)
        fill.setFill()
        fill.setStroke()
        let capsule = NSBezierPath(roundedRect: NSRect(x: 407, y: 332, width: 210, height: 487), xRadius: 105, yRadius: 105)
        capsule.transform(using: t)
        capsule.fill()
        let holder = NSBezierPath()
        holder.move(to: NSPoint(x: 386, y: 495))
        holder.line(to: NSPoint(x: 386, y: 435))
        holder.appendArc(withCenter: NSPoint(x: 512, y: 435), radius: 126, startAngle: 180, endAngle: 0, clockwise: false)
        holder.line(to: NSPoint(x: 638, y: 495))
        holder.lineWidth = 20
        holder.lineCapStyle = .round
        holder.transform(using: t)
        holder.stroke()
        let stem = NSBezierPath(rect: NSRect(x: 504, y: 214, width: 16, height: 96))
        stem.transform(using: t)
        stem.fill()
        let base = NSBezierPath(roundedRect: NSRect(x: 462, y: 206, width: 100, height: 16), xRadius: 8, yRadius: 8)
        base.transform(using: t)
        base.fill()
    }

    // Long shadow towards the bottom right, kept inside the circle.
    NSGraphicsContext.saveGraphicsState()
    circle.addClip()
    for step in stride(from: CGFloat(600), through: 2, by: -2) {
        mic(step, -step, fill: shade)
    }
    NSGraphicsContext.restoreGraphicsState()

    mic(0, 0, fill: .white)

    // Grille: three red slots cut into the left side of the capsule.
    red.setFill()
    for top in [712, 681, 649] as [CGFloat] {
        NSBezierPath(roundedRect: NSRect(x: 400, y: top - 15, width: 61, height: 15), xRadius: 7.5, yRadius: 7.5).fill()
        NSRect(x: 400, y: top - 15, width: 20, height: 15).fill()
    }
}

func png(pixels: Int) -> Data {
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: pixels, pixelsHigh: pixels,
                               bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                               colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    rep.size = NSSize(width: canvas, height: canvas)
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    NSGraphicsContext.current?.imageInterpolation = .high
    if style == "blue" { drawIcon() } else { drawRedIcon() }
    NSGraphicsContext.restoreGraphicsState()
    return rep.representation(using: .png, properties: [:])!
}

let style = CommandLine.arguments.count > 2 ? CommandLine.arguments[2] : "red"
let outDir = URL(fileURLWithPath: CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : ".")
let iconset = outDir.appendingPathComponent("AppIcon.iconset")
try? FileManager.default.removeItem(at: iconset)
try FileManager.default.createDirectory(at: iconset, withIntermediateDirectories: true)
for points in [16, 32, 128, 256, 512] {
    try png(pixels: points).write(to: iconset.appendingPathComponent("icon_\(points)x\(points).png"))
    try png(pixels: points * 2).write(to: iconset.appendingPathComponent("icon_\(points)x\(points)@2x.png"))
}
try png(pixels: 1024).write(to: outDir.appendingPathComponent("AppIcon-1024.png"))

let iconutil = Process()
iconutil.executableURL = URL(fileURLWithPath: "/usr/bin/iconutil")
iconutil.arguments = ["-c", "icns", iconset.path, "-o", outDir.appendingPathComponent("AppIcon.icns").path]
try iconutil.run()
iconutil.waitUntilExit()
try? FileManager.default.removeItem(at: iconset)
print(iconutil.terminationStatus == 0 ? "Wrote \(outDir.path)/AppIcon.icns" : "iconutil failed")
