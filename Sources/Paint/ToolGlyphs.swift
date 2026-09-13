import AppKit

extension Tool {
    /// The tool's icon as a template image at the given symbol size. Most tools are a single
    /// SF Symbol; Double Fill and Double Eraser compose two copies of their base symbol,
    /// since SF Symbols has no doubled glyph for either.
    func glyph(pointSize: CGFloat, weight: NSFont.Weight) -> NSImage {
        func sf(_ name: String, _ size: CGFloat) -> NSImage {
            let config = NSImage.SymbolConfiguration(pointSize: size, weight: weight)
            return NSImage(systemSymbolName: name, accessibilityDescription: nil)?
                .withSymbolConfiguration(config) ?? NSImage(size: NSSize(width: 1, height: 1))
        }
        guard self == .doubleFill || self == .doubleEraser else { return sf(symbol, pointSize) }

        // Two copies: the second sits down and to the left, with a thin gap cut out of the
        // first so both silhouettes stay readable at small sizes.
        let drop = sf(symbol, pointSize * 0.8)
        let w = drop.size.width, h = drop.size.height
        let dx = (w * 0.62).rounded(), dy = (h * 0.32).rounded()
        let gap = max(1, (pointSize / 12).rounded())
        let first = NSRect(x: dx, y: 0, width: w, height: h)
        let second = NSRect(x: 0, y: dy, width: w, height: h)
        let image = NSImage(size: NSSize(width: w + dx, height: h + dy), flipped: true) { _ in
            drop.draw(in: first, from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
            drop.draw(in: second.insetBy(dx: -gap, dy: -gap), from: .zero, operation: .destinationOut, fraction: 1, respectFlipped: true, hints: nil)
            drop.draw(in: second, from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
            return true
        }
        image.isTemplate = true
        return image
    }
}
