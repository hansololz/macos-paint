import AppKit

// MARK: - Basic value types

struct RGBA: Equatable, Hashable {
    var r: UInt8
    var g: UInt8
    var b: UInt8
    var a: UInt8

    init(r: UInt8, g: UInt8, b: UInt8, a: UInt8 = 255) {
        self.r = r; self.g = g; self.b = b; self.a = a
    }

    init(hex: UInt32) {
        self.init(r: UInt8((hex >> 16) & 0xFF), g: UInt8((hex >> 8) & 0xFF), b: UInt8(hex & 0xFF))
    }

    /// 0xRRGGBBAA form, used to store colors in user defaults.
    init(packed: UInt32) {
        self.init(r: UInt8((packed >> 24) & 0xFF), g: UInt8((packed >> 16) & 0xFF),
                  b: UInt8((packed >> 8) & 0xFF), a: UInt8(packed & 0xFF))
    }
    var packed: UInt32 {
        UInt32(r) << 24 | UInt32(g) << 16 | UInt32(b) << 8 | UInt32(a)
    }

    init(nsColor: NSColor) {
        let c = nsColor.usingColorSpace(.sRGB) ?? NSColor.black.usingColorSpace(.sRGB)!
        func byte(_ v: CGFloat) -> UInt8 { UInt8(clamping: Int((max(0, min(1, v)) * 255).rounded())) }
        self.init(r: byte(c.redComponent), g: byte(c.greenComponent), b: byte(c.blueComponent), a: byte(c.alphaComponent))
    }

    static let black = RGBA(r: 0, g: 0, b: 0)
    static let white = RGBA(r: 255, g: 255, b: 255)
    static let clear = RGBA(r: 0, g: 0, b: 0, a: 0)

    var nsColor: NSColor {
        NSColor(srgbRed: CGFloat(r) / 255, green: CGFloat(g) / 255, blue: CGFloat(b) / 255, alpha: CGFloat(a) / 255)
    }

    var cgColor: CGColor { nsColor.cgColor }

    var hexString: String {
        a == 255 ? String(format: "#%02X%02X%02X", r, g, b) : String(format: "#%02X%02X%02X%02X", r, g, b, a)
    }
}

struct PixelPoint: Equatable, Hashable {
    var x: Int
    var y: Int
    init(_ x: Int, _ y: Int) { self.x = x; self.y = y }
}

struct PixelRect: Equatable {
    var x: Int
    var y: Int
    var width: Int
    var height: Int

    init(x: Int, y: Int, width: Int, height: Int) {
        self.x = x; self.y = y; self.width = width; self.height = height
    }

    /// Rectangle spanning two inclusive corner pixels.
    init(corner a: PixelPoint, corner b: PixelPoint) {
        let minX = min(a.x, b.x), minY = min(a.y, b.y)
        let maxX = max(a.x, b.x), maxY = max(a.y, b.y)
        self.init(x: minX, y: minY, width: maxX - minX + 1, height: maxY - minY + 1)
    }

    var maxX: Int { x + width }
    var maxY: Int { y + height }
    var isEmpty: Bool { width <= 0 || height <= 0 }
    var origin: PixelPoint { PixelPoint(x, y) }

    func contains(_ p: PixelPoint) -> Bool {
        p.x >= x && p.y >= y && p.x < maxX && p.y < maxY
    }

    func intersection(_ o: PixelRect) -> PixelRect {
        let nx = max(x, o.x), ny = max(y, o.y)
        let nmx = min(maxX, o.maxX), nmy = min(maxY, o.maxY)
        return PixelRect(x: nx, y: ny, width: nmx - nx, height: nmy - ny)
    }

    var cgRect: CGRect { CGRect(x: x, y: y, width: width, height: height) }

    func scaled(by z: CGFloat) -> CGRect {
        CGRect(x: CGFloat(x) * z, y: CGFloat(y) * z, width: CGFloat(width) * z, height: CGFloat(height) * z)
    }
}

// MARK: - Pixel image

/// A plain RGBA8 pixel buffer, row-major, top row first. All operations replace
/// pixels outright; nothing here blends or anti-aliases.
struct PixelImage {
    let width: Int
    let height: Int
    var data: [UInt8]

    init(width: Int, height: Int, fill: RGBA) {
        precondition(width > 0 && height > 0)
        self.width = width
        self.height = height
        data = [UInt8](repeating: 0, count: width * height * 4)
        if fill != .clear {
            var i = 0
            while i < data.count {
                data[i] = fill.r; data[i + 1] = fill.g; data[i + 2] = fill.b; data[i + 3] = fill.a
                i += 4
            }
        }
    }

    init(width: Int, height: Int, data: [UInt8]) {
        precondition(data.count == width * height * 4)
        self.width = width
        self.height = height
        self.data = data
    }

    var bounds: PixelRect { PixelRect(x: 0, y: 0, width: width, height: height) }

    /// True when every pixel has the same color, i.e. the canvas holds no drawing.
    var isBlank: Bool {
        guard data.count >= 4 else { return true }
        let r = data[0], g = data[1], b = data[2], a = data[3]
        var i = 4
        while i < data.count {
            if data[i] != r || data[i + 1] != g || data[i + 2] != b || data[i + 3] != a { return false }
            i += 4
        }
        return true
    }

    @inline(__always) func contains(_ x: Int, _ y: Int) -> Bool {
        x >= 0 && y >= 0 && x < width && y < height
    }

    func contains(_ p: PixelPoint) -> Bool { contains(p.x, p.y) }

    @inline(__always) private func index(_ x: Int, _ y: Int) -> Int { (y * width + x) * 4 }

    subscript(x: Int, y: Int) -> RGBA {
        get {
            let i = index(x, y)
            return RGBA(r: data[i], g: data[i + 1], b: data[i + 2], a: data[i + 3])
        }
        set {
            let i = index(x, y)
            data[i] = newValue.r; data[i + 1] = newValue.g; data[i + 2] = newValue.b; data[i + 3] = newValue.a
        }
    }

    func pixel(at p: PixelPoint) -> RGBA? { contains(p) ? self[p.x, p.y] : nil }

    mutating func set(_ p: PixelPoint, _ c: RGBA) {
        if contains(p) { self[p.x, p.y] = c }
    }

    mutating func fillRect(_ r: PixelRect, _ c: RGBA) {
        let r = r.intersection(bounds)
        guard !r.isEmpty else { return }
        for y in r.y..<r.maxY {
            for x in r.x..<r.maxX { self[x, y] = c }
        }
    }

    /// Replace only pixels equal to `from` inside `r` with `to`.
    mutating func replace(in r: PixelRect, from: RGBA, to: RGBA) {
        let r = r.intersection(bounds)
        guard !r.isEmpty, from != to else { return }
        for y in r.y..<r.maxY {
            for x in r.x..<r.maxX where self[x, y] == from { self[x, y] = to }
        }
    }

    /// Square stamp of `size` pixels centred on `p` (size 1 == a single pixel).
    static func stampRect(at p: PixelPoint, size: Int) -> PixelRect {
        let s = max(1, size)
        let off = s / 2
        return PixelRect(x: p.x - off, y: p.y - off, width: s, height: s)
    }

    mutating func stamp(at p: PixelPoint, size: Int, color: RGBA) {
        fillRect(PixelImage.stampRect(at: p, size: size), color)
    }

    /// Like `stamp`, but leaves pixels whose color is in `protected` untouched.
    mutating func stamp(at p: PixelPoint, size: Int, color: RGBA, protecting protected: [RGBA]) {
        guard !protected.isEmpty else { stamp(at: p, size: size, color: color); return }
        let r = PixelImage.stampRect(at: p, size: size).intersection(bounds)
        guard !r.isEmpty else { return }
        for y in r.y..<r.maxY {
            for x in r.x..<r.maxX where !protected.contains(self[x, y]) { self[x, y] = color }
        }
    }

    mutating func stampReplacing(at p: PixelPoint, size: Int, from: RGBA, to: RGBA) {
        replace(in: PixelImage.stampRect(at: p, size: size), from: from, to: to)
    }

    /// Scanline flood fill of the contiguous region of identical color at `p`.
    mutating func floodFill(at p: PixelPoint, with color: RGBA) {
        guard contains(p) else { return }
        let target = self[p.x, p.y]
        guard target != color else { return }
        var stack: [PixelPoint] = [p]
        while let s = stack.popLast() {
            guard self[s.x, s.y] == target else { continue }
            var x1 = s.x
            while x1 > 0 && self[x1 - 1, s.y] == target { x1 -= 1 }
            var spanAbove = false
            var spanBelow = false
            var x = x1
            while x < width && self[x, s.y] == target {
                self[x, s.y] = color
                if s.y > 0 {
                    let above = self[x, s.y - 1] == target
                    if above && !spanAbove { stack.append(PixelPoint(x, s.y - 1)); spanAbove = true }
                    else if !above { spanAbove = false }
                }
                if s.y < height - 1 {
                    let below = self[x, s.y + 1] == target
                    if below && !spanBelow { stack.append(PixelPoint(x, s.y + 1)); spanBelow = true }
                    else if !below { spanBelow = false }
                }
                x += 1
            }
        }
    }

    /// Boundary fill: paints the region connected to `p` with `color`, regardless of the
    /// colors inside it, stopping only at pixels of the `boundary` color (and the image edge).
    /// Clicking a boundary pixel does nothing.
    mutating func boundaryFill(at p: PixelPoint, with color: RGBA, boundary: RGBA) {
        guard contains(p), self[p.x, p.y] != boundary else { return }
        // Filled pixels may still differ from the boundary, so track visits explicitly.
        var visited = [Bool](repeating: false, count: width * height)
        @inline(__always) func inside(_ x: Int, _ y: Int) -> Bool {
            !visited[y * width + x] && self[x, y] != boundary
        }
        var stack: [PixelPoint] = [p]
        while let s = stack.popLast() {
            guard inside(s.x, s.y) else { continue }
            var x1 = s.x
            while x1 > 0 && inside(x1 - 1, s.y) { x1 -= 1 }
            var spanAbove = false
            var spanBelow = false
            var x = x1
            while x < width && inside(x, s.y) {
                self[x, s.y] = color
                visited[s.y * width + x] = true
                if s.y > 0 {
                    let above = inside(x, s.y - 1)
                    if above && !spanAbove { stack.append(PixelPoint(x, s.y - 1)); spanAbove = true }
                    else if !above { spanAbove = false }
                }
                if s.y < height - 1 {
                    let below = inside(x, s.y + 1)
                    if below && !spanBelow { stack.append(PixelPoint(x, s.y + 1)); spanBelow = true }
                    else if !below { spanBelow = false }
                }
                x += 1
            }
        }
    }

    func cropped(_ r: PixelRect) -> PixelImage? {
        let r = r.intersection(bounds)
        guard !r.isEmpty else { return nil }
        var out = PixelImage(width: r.width, height: r.height, fill: .clear)
        for row in 0..<r.height {
            let src = index(r.x, r.y + row)
            let dst = row * r.width * 4
            out.data.replaceSubrange(dst..<(dst + r.width * 4), with: data[src..<(src + r.width * 4)])
        }
        return out
    }

    /// Copy `img` on top, replacing pixels (alpha included, no blending).
    mutating func blit(_ img: PixelImage, at p: PixelPoint) {
        let dest = PixelRect(x: p.x, y: p.y, width: img.width, height: img.height).intersection(bounds)
        guard !dest.isEmpty else { return }
        for row in 0..<dest.height {
            let srcY = dest.y - p.y + row
            let srcX = dest.x - p.x
            let src = (srcY * img.width + srcX) * 4
            let dst = index(dest.x, dest.y + row)
            data.replaceSubrange(dst..<(dst + dest.width * 4), with: img.data[src..<(src + dest.width * 4)])
        }
    }

    func resizedCanvas(width w: Int, height h: Int, fill: RGBA) -> PixelImage {
        var out = PixelImage(width: w, height: h, fill: fill)
        out.blit(self, at: PixelPoint(0, 0))
        return out
    }

    func flippedHorizontally() -> PixelImage {
        var out = self
        for y in 0..<height { for x in 0..<width { out[width - 1 - x, y] = self[x, y] } }
        return out
    }

    func flippedVertically() -> PixelImage {
        var out = self
        for y in 0..<height { for x in 0..<width { out[x, height - 1 - y] = self[x, y] } }
        return out
    }

    func rotated(clockwise: Bool) -> PixelImage {
        var out = PixelImage(width: height, height: width, fill: .clear)
        for y in 0..<height {
            for x in 0..<width {
                if clockwise { out[height - 1 - y, x] = self[x, y] } else { out[y, width - 1 - x] = self[x, y] }
            }
        }
        return out
    }

    // MARK: Geometry helpers

    static func linePoints(from a: PixelPoint, to b: PixelPoint) -> [PixelPoint] {
        var pts: [PixelPoint] = []
        var x0 = a.x, y0 = a.y
        let x1 = b.x, y1 = b.y
        let dx = abs(x1 - x0), dy = -abs(y1 - y0)
        let sx = x0 < x1 ? 1 : -1, sy = y0 < y1 ? 1 : -1
        var err = dx + dy
        while true {
            pts.append(PixelPoint(x0, y0))
            if x0 == x1 && y0 == y1 { break }
            let e2 = 2 * err
            if e2 >= dy { err += dy; x0 += sx }
            if e2 <= dx { err += dx; y0 += sy }
        }
        return pts
    }

    static func rectOutlinePoints(_ r: PixelRect) -> [PixelPoint] {
        guard !r.isEmpty else { return [] }
        var pts: [PixelPoint] = []
        for x in r.x..<r.maxX { pts.append(PixelPoint(x, r.y)) }
        if r.height > 1 { for x in r.x..<r.maxX { pts.append(PixelPoint(x, r.maxY - 1)) } }
        if r.height > 2 {
            for y in (r.y + 1)..<(r.maxY - 1) {
                pts.append(PixelPoint(r.x, y))
                if r.width > 1 { pts.append(PixelPoint(r.maxX - 1, y)) }
            }
        }
        return pts
    }

    // MARK: Conversion

    static let colorSpace = CGColorSpace(name: CGColorSpace.sRGB)!

    func makeCGImage() -> CGImage? {
        let cfData = Data(data) as CFData
        guard let provider = CGDataProvider(data: cfData) else { return nil }
        let info = CGBitmapInfo(rawValue: CGImageAlphaInfo.last.rawValue | CGBitmapInfo.byteOrder32Big.rawValue)
        return CGImage(width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32,
                       bytesPerRow: width * 4, space: PixelImage.colorSpace, bitmapInfo: info,
                       provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent)
    }

    init?(cgImage: CGImage) {
        let w = cgImage.width, h = cgImage.height
        guard w > 0, h > 0 else { return nil }
        var buf = [UInt8](repeating: 0, count: w * h * 4)
        let info = CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue
        let ok: Bool = buf.withUnsafeMutableBytes { raw in
            guard let ctx = CGContext(data: raw.baseAddress, width: w, height: h, bitsPerComponent: 8,
                                      bytesPerRow: w * 4, space: PixelImage.colorSpace, bitmapInfo: info) else { return false }
            ctx.interpolationQuality = .none
            ctx.draw(cgImage, in: CGRect(x: 0, y: 0, width: w, height: h))
            return true
        }
        guard ok else { return nil }
        // Un-premultiply so stored channels are the plain colors.
        var i = 0
        while i < buf.count {
            let a = Int(buf[i + 3])
            if a != 0 && a != 255 {
                buf[i] = UInt8(clamping: (Int(buf[i]) * 255 + a / 2) / a)
                buf[i + 1] = UInt8(clamping: (Int(buf[i + 1]) * 255 + a / 2) / a)
                buf[i + 2] = UInt8(clamping: (Int(buf[i + 2]) * 255 + a / 2) / a)
            }
            i += 4
        }
        self.init(width: w, height: h, data: buf)
    }

    init?(imageData: Data) {
        guard let rep = NSBitmapImageRep(data: imageData), let cg = rep.cgImage else { return nil }
        self.init(cgImage: cg)
    }

    init?(nsImage: NSImage) {
        if let rep = nsImage.representations.compactMap({ $0 as? NSBitmapImageRep }).first, let cg = rep.cgImage {
            self.init(cgImage: cg)
            return
        }
        guard let cg = nsImage.cgImage(forProposedRect: nil, context: nil, hints: nil) else { return nil }
        self.init(cgImage: cg)
    }

    func pngData() -> Data? {
        guard let cg = makeCGImage() else { return nil }
        let rep = NSBitmapImageRep(cgImage: cg)
        return rep.representation(using: .png, properties: [:])
    }

    /// 24-bit BMP. Transparent pixels are laid over white since BMP has no alpha.
    func bmpData() -> Data? {
        guard let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: width, pixelsHigh: height,
                                         bitsPerSample: 8, samplesPerPixel: 3, hasAlpha: false, isPlanar: false,
                                         colorSpaceName: .deviceRGB, bytesPerRow: width * 3, bitsPerPixel: 24),
              let out = rep.bitmapData else { return nil }
        let rowBytes = rep.bytesPerRow
        for y in 0..<height {
            for x in 0..<width {
                let p = self[x, y]
                let a = Int(p.a)
                let o = y * rowBytes + x * 3
                out[o] = UInt8((Int(p.r) * a + 255 * (255 - a)) / 255)
                out[o + 1] = UInt8((Int(p.g) * a + 255 * (255 - a)) / 255)
                out[o + 2] = UInt8((Int(p.b) * a + 255 * (255 - a)) / 255)
            }
        }
        return rep.representation(using: .bmp, properties: [:])
    }
}
