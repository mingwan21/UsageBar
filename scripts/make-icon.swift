// Renders the app icon and writes Resources/AppIcon.icns.
// Usage: swift scripts/make-icon.swift Resources/AppIcon.icns
//
// The design mirrors the menu bar graphic: two groups of bars on a dark body,
// orange for Claude Code and blue for Codex, a thick bar for the 5-hour limit
// and a thin one for the weekly limit.
import AppKit

func color(_ hex: UInt32, _ alpha: CGFloat = 1) -> NSColor {
    NSColor(srgbRed: CGFloat((hex >> 16) & 0xFF) / 255, green: CGFloat((hex >> 8) & 0xFF) / 255,
            blue: CGFloat(hex & 0xFF) / 255, alpha: alpha)
}

/// Draws the icon at `pixels` square. Coordinates below are on a 1024 grid.
func render(pixels: Int) -> NSBitmapImageRep {
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: pixels, pixelsHigh: pixels, bitsPerSample: 8,
                               samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                               colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.saveGraphicsState()
    let context = NSGraphicsContext(bitmapImageRep: rep)!
    NSGraphicsContext.current = context
    let cg = context.cgContext
    let scale = CGFloat(pixels) / 1024
    cg.scaleBy(x: scale, y: scale)

    // Body on the macOS icon grid: an 824 square centered, with a soft drop shadow.
    let body = NSRect(x: 100, y: 100, width: 824, height: 824)
    let bodyPath = NSBezierPath(roundedRect: body, xRadius: 185, yRadius: 185)
    cg.saveGState()
    let shadow = NSShadow()
    shadow.shadowColor = NSColor.black.withAlphaComponent(0.35)
    shadow.shadowOffset = NSSize(width: 0, height: -12)
    shadow.shadowBlurRadius = 28
    shadow.set()
    color(0x1B1E23).setFill()
    bodyPath.fill()
    cg.restoreGState()

    NSGradient(starting: color(0x2E333B), ending: color(0x15171B))!.draw(in: bodyPath, angle: -90)
    color(0xFFFFFF, 0.08).setStroke()
    let rim = NSBezierPath(roundedRect: body.insetBy(dx: 2, dy: 2), xRadius: 183, yRadius: 183)
    rim.lineWidth = 4
    rim.stroke()

    let left: CGFloat = 220, width: CGFloat = 584
    let thick: CGFloat = 96, thin: CGFloat = 40, inner: CGFloat = 24, between: CGFloat = 96
    var top = 512 + ((thick + inner + thin) * 2 + between) / 2  // y grows upward

    func bar(top: CGFloat, height: CGFloat, fraction: CGFloat, fill: NSColor) {
        let track = NSRect(x: left, y: top - height, width: width, height: height)
        color(0xFFFFFF, 0.13).setFill()
        NSBezierPath(roundedRect: track, xRadius: height / 2, yRadius: height / 2).fill()
        var filled = track
        filled.size.width = max(height, width * fraction)
        fill.setFill()
        NSBezierPath(roundedRect: filled, xRadius: height / 2, yRadius: height / 2).fill()
    }

    for (fiveHour, weekly, hue) in [(0.68, 0.42, color(0xF47230)), (0.52, 0.26, color(0x338CED))] {
        bar(top: top, height: thick, fraction: fiveHour, fill: hue)
        bar(top: top - thick - inner, height: thin, fraction: weekly, fill: hue.withAlphaComponent(0.85))
        top -= thick + inner + thin + between
    }

    NSGraphicsContext.restoreGraphicsState()
    return rep
}

let arguments = CommandLine.arguments
guard arguments.count == 2 else {
    FileHandle.standardError.write("usage: swift scripts/make-icon.swift <output.icns>\n".data(using: .utf8)!)
    exit(2)
}
let output = URL(fileURLWithPath: arguments[1])
let iconset = FileManager.default.temporaryDirectory
    .appendingPathComponent("AppIcon-\(ProcessInfo.processInfo.processIdentifier).iconset")
try FileManager.default.createDirectory(at: iconset, withIntermediateDirectories: true)
defer { try? FileManager.default.removeItem(at: iconset) }

// Every size iconutil expects, at 1x and 2x.
for points in [16, 32, 128, 256, 512] {
    for factor in [1, 2] {
        let name = factor == 1 ? "icon_\(points)x\(points).png" : "icon_\(points)x\(points)@2x.png"
        let png = render(pixels: points * factor).representation(using: .png, properties: [:])!
        try png.write(to: iconset.appendingPathComponent(name))
    }
}

let iconutil = Process()
iconutil.executableURL = URL(fileURLWithPath: "/usr/bin/iconutil")
iconutil.arguments = ["-c", "icns", iconset.path, "-o", output.path]
try iconutil.run()
iconutil.waitUntilExit()
guard iconutil.terminationStatus == 0 else { exit(iconutil.terminationStatus) }
print("wrote \(output.path)")
