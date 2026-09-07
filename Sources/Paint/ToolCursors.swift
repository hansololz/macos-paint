import AppKit

/// Per-tool mouse cursors: a precise two-tone crosshair at the hotspot with the tool's
/// glyph tucked above and to the right, so the cursor itself tells you which tool is active
/// without moving the click point away from the crosshair center.
extension Tool {
    var cursor: NSCursor {
        if let c = Tool.cursorCache[self] { return c }
        let c = ToolCursors.make(for: self)
        Tool.cursorCache[self] = c
        return c
    }

    private static var cursorCache: [Tool: NSCursor] = [:]
}

enum ToolCursors {
    static let imageSize = NSSize(width: 32, height: 32)
    /// Crosshair center, in top-left-origin image coordinates. Also the cursor hotspot.
    static let hotSpot = NSPoint(x: 9, y: 22)
    static let armLength: CGFloat = 6
    static let glyphRect = NSRect(x: 14, y: 2, width: 16, height: 16)

    static func make(for tool: Tool) -> NSCursor {
        let glyph = tintedGlyph(tool.symbol)
        let image = NSImage(size: imageSize, flipped: true) { _ in
            drawCrosshair()
            glyph.draw(in: glyphRect, from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
            return true
        }
        return NSCursor(image: image, hotSpot: hotSpot)
    }

    /// A black crosshair on a white underlay, readable on any canvas color.
    private static func drawCrosshair() {
        let c = hotSpot, l = armLength
        let gap: CGFloat = 1.5
        let horizontal = [NSRect(x: c.x - l, y: c.y - 0.5, width: l - gap, height: 1),
                          NSRect(x: c.x + gap, y: c.y - 0.5, width: l - gap, height: 1)]
        let vertical = [NSRect(x: c.x - 0.5, y: c.y - l, width: 1, height: l - gap),
                        NSRect(x: c.x - 0.5, y: c.y + gap, width: 1, height: l - gap)]
        let arms = horizontal + vertical
        NSColor.white.setFill()
        for r in arms { r.insetBy(dx: -1, dy: -1).fill() }
        NSColor.black.setFill()
        for r in arms { r.fill() }
    }

    /// The SF Symbol drawn black with a one-point white halo.
    private static func tintedGlyph(_ symbolName: String) -> NSImage {
        let config = NSImage.SymbolConfiguration(pointSize: 11, weight: .bold)
        let symbol = NSImage(systemSymbolName: symbolName, accessibilityDescription: nil)?
            .withSymbolConfiguration(config) ?? NSImage(size: NSSize(width: 1, height: 1))
        let black = tinted(symbol, .black), white = tinted(symbol, .white)
        let size = glyphRect.size
        return NSImage(size: size, flipped: true) { _ in
            let base = NSRect(origin: .zero, size: size)
            for dx in [-1, 0, 1] as [CGFloat] {
                for dy in [-1, 0, 1] as [CGFloat] where dx != 0 || dy != 0 {
                    white.draw(in: base.offsetBy(dx: dx, dy: dy), from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
                }
            }
            black.draw(in: base, from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
            return true
        }
    }

    /// The symbol centered in a `glyphRect`-sized image, filled with a single color.
    private static func tinted(_ symbol: NSImage, _ color: NSColor) -> NSImage {
        let size = glyphRect.size
        let symbolSize = symbol.size
        let target = NSRect(x: ((size.width - symbolSize.width) / 2).rounded(),
                            y: ((size.height - symbolSize.height) / 2).rounded(),
                            width: symbolSize.width, height: symbolSize.height)
        return NSImage(size: size, flipped: true) { _ in
            symbol.draw(in: target, from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
            color.setFill()
            NSRect(origin: .zero, size: size).fill(using: .sourceAtop)
            return true
        }
    }
}
