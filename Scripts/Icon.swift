import AppKit

// Generates an original CodexBar Calendar app icon at all standard macOS .icns sizes.
// Design: deep slate-teal squircle + rolling quota ring + warm reset dot + minimal calendar bars.
let directory = URL(fileURLWithPath: CommandLine.arguments[1])
try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)

for size in [16, 32, 128, 256, 512] {
    for scale in 1...2 {
        let pixels = size * scale
        let bitmap = NSBitmapImageRep(
            bitmapDataPlanes: nil,
            pixelsWide: pixels,
            pixelsHigh: pixels,
            bitsPerSample: 8,
            samplesPerPixel: 4,
            hasAlpha: true,
            isPlanar: false,
            colorSpaceName: .deviceRGB,
            bytesPerRow: 0,
            bitsPerPixel: 0
        )!

        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: bitmap)
        let transform = NSAffineTransform()
        transform.scale(by: CGFloat(pixels) / 512.0)
        transform.concat()

        // Squircle base (deep slate -> ocean teal)
        let tile = NSBezierPath(roundedRect: NSRect(x: 44, y: 44, width: 424, height: 424), xRadius: 96, yRadius: 96)
        let gradient = NSGradient(
            starting: NSColor(srgbRed: 0.04, green: 0.13, blue: 0.17, alpha: 1.0),
            ending: NSColor(srgbRed: 0.08, green: 0.36, blue: 0.42, alpha: 1.0)
        )!
        gradient.draw(in: tile, angle: 90)

        // Subtle inner rim highlight
        let rim = NSBezierPath(roundedRect: NSRect(x: 48, y: 48, width: 416, height: 416), xRadius: 92, yRadius: 92)
        rim.lineWidth = 4
        NSColor(srgbRed: 0.55, green: 0.90, blue: 0.92, alpha: 0.22).setStroke()
        rim.stroke()

        let center = NSPoint(x: 256, y: 256)
        let radius: CGFloat = 132
        let strokeWidth: CGFloat = size <= 32 ? 40 : 30

        // Translucent full ring track
        let track = NSBezierPath()
        track.appendArc(withCenter: center, radius: radius, startAngle: 0, endAngle: 360, clockwise: false)
        track.lineWidth = strokeWidth
        NSColor.white.withAlphaComponent(0.16).setStroke()
        track.stroke()

        // Active quota window arc (~72% clockwise from top)
        let arc = NSBezierPath()
        arc.appendArc(withCenter: center, radius: radius, startAngle: 90, endAngle: -165, clockwise: true)
        arc.lineWidth = strokeWidth
        arc.lineCapStyle = .round
        NSColor(srgbRed: 0.33, green: 0.93, blue: 0.87, alpha: 1.0).setStroke()
        arc.stroke()

        // Reset marker dot at 12 o'clock
        let dotRadius: CGFloat = size <= 32 ? 32 : 24
        let dotCenter = NSPoint(x: center.x, y: center.y + radius)
        let dot = NSBezierPath(
            ovalIn: NSRect(
                x: dotCenter.x - dotRadius,
                y: dotCenter.y - dotRadius,
                width: dotRadius * 2,
                height: dotRadius * 2
            )
        )
        NSColor(srgbRed: 1.0, green: 0.78, blue: 0.28, alpha: 1.0).setFill()
        dot.fill()

        // Minimal inner calendar glyph (top bar + two clean window slots)
        let innerWidth: CGFloat = 114
        let left = center.x - innerWidth / 2
        let topBar = NSBezierPath(
            roundedRect: NSRect(x: left, y: center.y + 18, width: innerWidth, height: 22),
            xRadius: 11,
            yRadius: 11
        )
        NSColor.white.withAlphaComponent(0.95).setFill()
        topBar.fill()

        let slotA = NSBezierPath(
            roundedRect: NSRect(x: left, y: center.y - 24, width: 64, height: 20),
            xRadius: 10,
            yRadius: 10
        )
        NSColor(srgbRed: 0.33, green: 0.93, blue: 0.87, alpha: 0.85).setFill()
        slotA.fill()

        let slotB = NSBezierPath(
            roundedRect: NSRect(x: left + 76, y: center.y - 24, width: 38, height: 20),
            xRadius: 10,
            yRadius: 10
        )
        NSColor(srgbRed: 1.0, green: 0.78, blue: 0.28, alpha: 0.95).setFill()
        slotB.fill()

        let bottomBar = NSBezierPath(
            roundedRect: NSRect(x: left, y: center.y - 60, width: 88, height: 18),
            xRadius: 9,
            yRadius: 9
        )
        NSColor.white.withAlphaComponent(0.45).setFill()
        bottomBar.fill()

        NSGraphicsContext.current = nil
        let name = "icon_\(size)x\(size)" + (scale == 2 ? "@2x" : "") + ".png"
        try bitmap.representation(using: .png, properties: [:])!
            .write(to: directory.appendingPathComponent(name))
    }
}
