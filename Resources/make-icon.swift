import AppKit

// Draws a pixel-art style app icon: rounded gradient tile with a small pixel canvas and pencil.
func render(size: Int) -> Data {
    let s = CGFloat(size)
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: size, pixelsHigh: size, bitsPerSample: 8, samplesPerPixel: 4,
                               hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    let inset = s * 0.08
    let tile = NSRect(x: inset, y: inset, width: s - 2 * inset, height: s - 2 * inset)
    let path = NSBezierPath(roundedRect: tile, xRadius: s * 0.2, yRadius: s * 0.2)
    let grad = NSGradient(colors: [NSColor(srgbRed: 0.18, green: 0.53, blue: 0.98, alpha: 1), NSColor(srgbRed: 0.05, green: 0.30, blue: 0.80, alpha: 1)])!
    grad.draw(in: path, angle: -90)

    // Pixel canvas (white sheet with a pixel-art smiley).
    let sheet = NSRect(x: s * 0.22, y: s * 0.22, width: s * 0.56, height: s * 0.56)
    let shadow = NSShadow(); shadow.shadowColor = NSColor.black.withAlphaComponent(0.3); shadow.shadowBlurRadius = s * 0.03; shadow.shadowOffset = NSSize(width: 0, height: -s * 0.015)
    NSGraphicsContext.current?.saveGraphicsState(); shadow.set()
    NSColor.white.setFill(); NSBezierPath(roundedRect: sheet, xRadius: s * 0.04, yRadius: s * 0.04).fill()
    NSGraphicsContext.current?.restoreGraphicsState()
    let grid = 8
    let cell = sheet.width / CGFloat(grid)
    let art: [String] = [
        "........",
        "..RR.RR.",
        "..RR.RR.",
        "........",
        ".Y....Y.",
        "..YYYY..",
        "...GG...",
        "........",
    ]
    let colors: [Character: NSColor] = ["R": NSColor(srgbRed: 0.93, green: 0.11, blue: 0.14, alpha: 1), "Y": NSColor(srgbRed: 1.0, green: 0.79, blue: 0.05, alpha: 1), "G": NSColor(srgbRed: 0.13, green: 0.69, blue: 0.30, alpha: 1)]
    for (row, line) in art.enumerated() {
        for (col, ch) in line.enumerated() {
            guard let c = colors[ch] else { continue }
            c.setFill()
            NSRect(x: sheet.minX + CGFloat(col) * cell, y: sheet.maxY - CGFloat(row + 1) * cell, width: cell, height: cell).fill()
        }
    }
    // faint grid lines
    NSColor.black.withAlphaComponent(0.06).setStroke()
    for i in 1..<grid {
        let p = NSBezierPath(); p.lineWidth = max(1, s * 0.004)
        p.move(to: NSPoint(x: sheet.minX + CGFloat(i) * cell, y: sheet.minY)); p.line(to: NSPoint(x: sheet.minX + CGFloat(i) * cell, y: sheet.maxY)); p.stroke()
        let q = NSBezierPath(); q.lineWidth = max(1, s * 0.004)
        q.move(to: NSPoint(x: sheet.minX, y: sheet.minY + CGFloat(i) * cell)); q.line(to: NSPoint(x: sheet.maxX, y: sheet.minY + CGFloat(i) * cell)); q.stroke()
    }
    NSGraphicsContext.restoreGraphicsState()
    return rep.representation(using: .png, properties: [:])!
}

let out = CommandLine.arguments[1]
try? FileManager.default.createDirectory(atPath: out, withIntermediateDirectories: true)
for (name, size) in [("icon_16x16", 16), ("icon_16x16@2x", 32), ("icon_32x32", 32), ("icon_32x32@2x", 64), ("icon_128x128", 128), ("icon_128x128@2x", 256), ("icon_256x256", 256), ("icon_256x256@2x", 512), ("icon_512x512", 512), ("icon_512x512@2x", 1024)] {
    try! render(size: size).write(to: URL(fileURLWithPath: "\(out)/\(name).png"))
}
print("ok")
