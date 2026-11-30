import AppKit

let destination = CommandLine.arguments[1]
try FileManager.default.createDirectory(atPath: destination, withIntermediateDirectories: true)
let icon = NSImage(size: NSSize(width: 1024, height: 1024), flipped: false) { _ in
    let bounds = NSRect(x: 64, y: 64, width: 896, height: 896)
    let shape = NSBezierPath(roundedRect: bounds, xRadius: 200, yRadius: 200)
    NSGradient(starting: NSColor(calibratedRed: 0.16, green: 0.65, blue: 0.94, alpha: 1),
               ending: NSColor(calibratedRed: 0.12, green: 0.32, blue: 0.78, alpha: 1))!.draw(in: shape, angle: -65)
    NSColor.white.withAlphaComponent(0.10).setStroke()
    for y in stride(from: 285, through: 740, by: 150) {
        let grid = NSBezierPath(); grid.move(to: NSPoint(x: 200, y: y)); grid.line(to: NSPoint(x: 824, y: y))
        grid.lineWidth = 4; grid.stroke()
    }
    let path = NSBezierPath()
    path.move(to: NSPoint(x: 190, y: 490)); path.line(to: NSPoint(x: 340, y: 490))
    path.line(to: NSPoint(x: 415, y: 700)); path.line(to: NSPoint(x: 520, y: 315))
    path.line(to: NSPoint(x: 610, y: 570)); path.line(to: NSPoint(x: 675, y: 490))
    path.line(to: NSPoint(x: 834, y: 490))
    path.lineWidth = 51; path.lineCapStyle = .round; path.lineJoinStyle = .round
    NSColor.white.setStroke(); path.stroke()
    return true
}
for size in [16, 32, 128, 256, 512] {
    for scale in [1, 2] {
        let pixels = size * scale
        let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: pixels, pixelsHigh: pixels,
            bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
            bytesPerRow: 0, bitsPerPixel: 0)!
        rep.size = NSSize(width: pixels, height: pixels)
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
        icon.draw(in: NSRect(x: 0, y: 0, width: pixels, height: pixels))
        NSGraphicsContext.restoreGraphicsState()
        let suffix = scale == 2 ? "@2x" : ""
        try rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: "\(destination)/icon_\(size)x\(size)\(suffix).png"))
    }
}
