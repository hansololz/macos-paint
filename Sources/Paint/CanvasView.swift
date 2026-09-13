import AppKit
import Combine

struct FloatingSelection {
    var image: PixelImage
    var x: Int
    var y: Int
    var rect: PixelRect { PixelRect(x: x, y: y, width: image.width, height: image.height) }
}

enum MouseButton { case left, right }

/// The pixel canvas. Its bounds are always imageSize * zoom; coordinates are flipped
/// so that view y grows downward like pixel rows.
final class CanvasView: NSView {
    unowned let document: Document
    var state: EditorState { document.state }
    var status: StatusState { document.status }

    var zoom: CGFloat = 1 {
        didSet {
            updateFrameSize()
            needsDisplay = true
        }
    }

    var selection: PixelRect? {
        didSet { selectionChanged() }
    }

    var floating: FloatingSelection? {
        didSet {
            floatingCache = nil
            needsDisplay = true
        }
    }

    private(set) var hoverPixel: PixelPoint? {
        didSet { if hoverPixel != oldValue { hoverChanged(old: oldValue) } }
    }

    var onHoverChanged: (() -> Void)?
    /// (+1 / -1 zoom level, anchor point in window coordinates)
    var onZoomStep: ((Int, NSPoint) -> Void)?
    /// (multiplicative factor, anchor point in window coordinates)
    var onZoomBy: ((CGFloat, NSPoint) -> Void)?

    private enum DragState {
        case none
        case stroke(last: PixelPoint, button: MouseButton)
        case shape(start: PixelPoint, current: PixelPoint, button: MouseButton)
        case selecting(start: PixelPoint, current: PixelPoint)
        case pendingLift(grab: PixelPoint)
        case movingFloating(grab: PixelPoint)
    }

    private var drag: DragState = .none {
        didSet { if state.tool == .select { updateCursor() } }
    }
    private var didDrag = false
    private var strokeBefore: PixelImage?
    private var cachedImage: CGImage?
    private var floatingCache: CGImage?
    private var antsPhase: CGFloat = 0
    private var antsTimer: Timer?
    private var wheelAccumulator: CGFloat = 0
    private var sizeWheelAccumulator: CGFloat = 0
    private var cancellables = Set<AnyCancellable>()
    private var trackingArea: NSTrackingArea?

    private static let checkerboard: NSColor = {
        let size: CGFloat = 16
        let img = NSImage(size: NSSize(width: size, height: size), flipped: false) { rect in
            NSColor(white: 1, alpha: 1).setFill()
            rect.fill()
            NSColor(white: 0.85, alpha: 1).setFill()
            NSRect(x: 0, y: 0, width: size / 2, height: size / 2).fill()
            NSRect(x: size / 2, y: size / 2, width: size / 2, height: size / 2).fill()
            return true
        }
        return NSColor(patternImage: img)
    }()

    init(document: Document) {
        self.document = document
        super.init(frame: .zero)
        focusRingType = .none
        clipsToBounds = true
        updateFrameSize()

        state.$tool
            .sink { [weak self] tool in self?.toolWillChange(to: tool) }
            .store(in: &cancellables)
        state.$showGrid
            .sink { [weak self] _ in self?.needsDisplay = true }
            .store(in: &cancellables)
        state.$toolSizes
            .sink { [weak self] _ in self?.needsDisplay = true }
            .store(in: &cancellables)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    deinit { antsTimer?.invalidate() }

    override var isFlipped: Bool { true }
    override var acceptsFirstResponder: Bool { true }
    /// The click that brings an unfocused window to the front only activates it; it doesn't paint.
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { false }
    override func menu(for event: NSEvent) -> NSMenu? { nil }

    // MARK: - Image plumbing

    private func mutate(_ body: (inout PixelImage) -> Void) {
        body(&document.image)
        cachedImage = nil
    }

    func updateFrameSize() {
        let w = CGFloat(document.image.width) * zoom
        let h = CGFloat(document.image.height) * zoom
        if frame.size != NSSize(width: w, height: h) {
            setFrameSize(NSSize(width: w, height: h))
        }
    }

    /// Called when the document image was replaced (open, undo, resize...).
    func imageDidChange() {
        cachedImage = nil
        updateFrameSize()
        if let s = selection {
            let c = s.intersection(document.image.bounds)
            selection = c.isEmpty ? nil : c
        }
        status.imageWidth = document.image.width
        status.imageHeight = document.image.height
        needsDisplay = true
    }

    private func color(for button: MouseButton) -> RGBA {
        button == .left ? state.primary : state.secondary
    }

    private var toolSize: Int { state.tool.usesSize ? state.currentSize : 1 }

    // MARK: - Coordinates

    private func pixelPoint(for event: NSEvent) -> PixelPoint {
        let p = convert(event.locationInWindow, from: nil)
        return PixelPoint(Int(floor(p.x / zoom)), Int(floor(p.y / zoom)))
    }

    private func clampedToImage(_ p: PixelPoint) -> PixelPoint {
        PixelPoint(max(0, min(document.image.width - 1, p.x)), max(0, min(document.image.height - 1, p.y)))
    }

    /// Keeps stroke coordinates within a margin of the image so lines stay bounded.
    private func clampedNear(_ p: PixelPoint) -> PixelPoint {
        let m = 64
        return PixelPoint(max(-m, min(document.image.width + m, p.x)), max(-m, min(document.image.height + m, p.y)))
    }

    private func invalidate(pixels r: PixelRect) {
        setNeedsDisplay(r.scaled(by: zoom).insetBy(dx: -3, dy: -3))
    }

    // MARK: - Drawing

    private func drawImage(_ cg: CGImage, in rect: CGRect, _ ctx: CGContext) {
        ctx.saveGState()
        ctx.interpolationQuality = .none
        ctx.translateBy(x: rect.minX, y: rect.maxY)
        ctx.scaleBy(x: 1, y: -1)
        ctx.draw(cg, in: CGRect(x: 0, y: 0, width: rect.width, height: rect.height))
        ctx.restoreGState()
    }

    override func draw(_ dirtyRect: NSRect) {
        guard let gc = NSGraphicsContext.current else { return }
        let ctx = gc.cgContext

        // Transparency checkerboard, anchored to the canvas origin.
        gc.saveGraphicsState()
        gc.patternPhase = convert(NSPoint(x: 0, y: bounds.height), to: nil)
        CanvasView.checkerboard.setFill()
        dirtyRect.fill()
        gc.restoreGraphicsState()

        if cachedImage == nil { cachedImage = document.image.makeCGImage() }
        if let cg = cachedImage { drawImage(cg, in: bounds, ctx) }

        if let f = floating {
            if floatingCache == nil { floatingCache = f.image.makeCGImage() }
            if let cg = floatingCache { drawImage(cg, in: f.rect.scaled(by: zoom), ctx) }
        }

        drawShapePreview(ctx)
        drawGrid(in: dirtyRect, ctx)
        drawSelectionOutline()
        drawHoverOutline()
    }

    private func drawShapePreview(_ ctx: CGContext) {
        guard case let .shape(start, current, button) = drag else { return }
        let pts = shapePoints(start, current)
        guard !pts.isEmpty else { return }
        ctx.setFillColor(color(for: button).cgColor)
        let size = toolSize
        for p in pts {
            ctx.fill(PixelImage.stampRect(at: p, size: size).scaled(by: zoom))
        }
    }

    private func shapePoints(_ a: PixelPoint, _ b: PixelPoint) -> [PixelPoint] {
        switch state.tool {
        case .line: return PixelImage.linePoints(from: a, to: b)
        case .rectangle: return PixelImage.rectOutlinePoints(PixelRect(corner: a, corner: b))
        default: return []
        }
    }

    private func drawGrid(in dirty: NSRect, _ ctx: CGContext) {
        guard state.showGrid, zoom >= 4 else { return }
        let px = 1 / (window?.backingScaleFactor ?? 1)
        ctx.setFillColor(CGColor(gray: 0, alpha: 0.18))
        var x = floor(dirty.minX / zoom) * zoom
        while x <= dirty.maxX {
            ctx.fill(CGRect(x: x, y: dirty.minY, width: px, height: dirty.height))
            x += zoom
        }
        var y = floor(dirty.minY / zoom) * zoom
        while y <= dirty.maxY {
            ctx.fill(CGRect(x: dirty.minX, y: y, width: dirty.width, height: px))
            y += zoom
        }
    }

    private func drawSelectionOutline() {
        guard let rect = selection?.scaled(by: zoom) else { return }
        let path = NSBezierPath(rect: rect.insetBy(dx: 0.5, dy: 0.5))
        path.lineWidth = 1
        NSColor.white.setStroke()
        path.stroke()
        path.setLineDash([4, 4], count: 2, phase: antsPhase)
        NSColor.black.setStroke()
        path.stroke()
    }

    private func drawHoverOutline() {
        guard let h = hoverPixel else { return }
        switch state.tool {
        case .pencil, .eraser, .doubleEraser, .line, .rectangle, .fill, .doubleFill, .eyedropper: break
        default: return
        }
        if case .selecting = drag { return }
        let rect = PixelImage.stampRect(at: h, size: toolSize).scaled(by: zoom)
        guard rect.width >= 3 else { return }
        let outer = NSBezierPath(rect: rect.insetBy(dx: 0.5, dy: 0.5))
        outer.lineWidth = 1
        NSColor(white: 0, alpha: 0.8).setStroke()
        outer.stroke()
        let inner = NSBezierPath(rect: rect.insetBy(dx: 1.5, dy: 1.5))
        inner.lineWidth = 1
        NSColor(white: 1, alpha: 0.8).setStroke()
        inner.stroke()
    }

    // MARK: - Tracking & cursor

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let t = trackingArea { removeTrackingArea(t) }
        // `.activeAlways` so hover and the tool cursor keep working when the window isn't key
        // (e.g. after switching to another app and mousing back over the canvas). Cursor rects
        // only apply in the key window, so `.cursorUpdate` carries the cursor in that case.
        let t = NSTrackingArea(rect: .zero,
                               options: [.mouseMoved, .mouseEnteredAndExited, .cursorUpdate, .activeAlways, .inVisibleRect],
                               owner: self, userInfo: nil)
        addTrackingArea(t)
        trackingArea = t
    }

    override func resetCursorRects() {
        addCursorRect(visibleRect, cursor: state.tool.cursor)
        // Inside a selection the Select tool moves pixels rather than selecting: show a hand.
        if state.tool == .select, let r = (floating?.rect ?? selection)?.scaled(by: zoom) {
            let clipped = r.intersection(visibleRect)
            if !clipped.isEmpty { addCursorRect(clipped, cursor: .openHand) }
        }
    }

    /// The cursor that belongs at the current hover point for the current tool and drag.
    private var desiredCursor: NSCursor {
        switch drag {
        case .pendingLift, .movingFloating: return .closedHand
        default: break
        }
        if state.tool == .select, let h = hoverPixel, (floating?.rect ?? selection)?.contains(h) == true {
            return .openHand
        }
        return state.tool.cursor
    }

    /// Cursor rects only fire on crossing their edges, so refresh the cursor explicitly
    /// whenever the hover point, tool, selection or drag changes under a stationary mouse.
    private func updateCursor() {
        guard hoverPixel != nil || floating != nil || selection != nil else { return }
        window?.invalidateCursorRects(for: self)
        if hoverPixel != nil { desiredCursor.set() }
    }

    private func updateHover(_ event: NSEvent) {
        let p = pixelPoint(for: event)
        hoverPixel = document.image.contains(p) ? p : nil
    }

    private func hoverChanged(old: PixelPoint?) {
        status.hover = hoverPixel
        onHoverChanged?()
        if hoverPixel != nil { desiredCursor.set() }
        let size = max(toolSize, 1)
        if let o = old { invalidate(pixels: PixelImage.stampRect(at: o, size: size)) }
        if let n = hoverPixel { invalidate(pixels: PixelImage.stampRect(at: n, size: size)) }
    }

    override func mouseMoved(with event: NSEvent) { updateHover(event) }
    override func mouseEntered(with event: NSEvent) {
        updateHover(event)
        if hoverPixel != nil { desiredCursor.set() }
    }
    override func mouseExited(with event: NSEvent) { hoverPixel = nil }

    /// Sent when the mouse enters the tracking area and whenever AppKit re-evaluates the cursor
    /// (window becoming key, tracking areas rebuilt). Unlike cursor rects this also fires for
    /// non-key windows, which is what keeps the tool cursor correct after the app was unfocused.
    override func cursorUpdate(with event: NSEvent) {
        updateHover(event)
        if hoverPixel != nil { desiredCursor.set() } else { super.cursorUpdate(with: event) }
    }

    // MARK: - Mouse interaction

    override func mouseDown(with event: NSEvent) { beginInteraction(event, .left) }
    override func mouseDragged(with event: NSEvent) { continueInteraction(event) }
    override func mouseUp(with event: NSEvent) { endInteraction(event) }
    override func rightMouseDown(with event: NSEvent) { beginInteraction(event, .right) }
    override func rightMouseDragged(with event: NSEvent) { continueInteraction(event) }
    override func rightMouseUp(with event: NSEvent) { endInteraction(event) }

    private func beginInteraction(_ event: NSEvent, _ button: MouseButton) {
        window?.makeFirstResponder(self)
        let raw = pixelPoint(for: event)
        didDrag = false
        updateHover(event)
        // A click on a non-key window makes it key; make sure the cursor matches the tool right away.
        if hoverPixel != nil { desiredCursor.set() }

        switch state.tool {
        case .pencil, .eraser, .doubleEraser:
            let p = clampedNear(raw)
            strokeBefore = document.image
            applyStamp(at: p, button: button)
            invalidate(pixels: PixelImage.stampRect(at: p, size: toolSize))
            drag = .stroke(last: p, button: button)

        case .fill:
            guard document.image.contains(raw) else { return }
            let before = document.image
            let c = color(for: button)
            mutate { $0.floodFill(at: raw, with: c) }
            document.registerUndo(restoring: before, actionName: "Fill")
            needsDisplay = true

        case .doubleFill:
            guard document.image.contains(raw) else { return }
            let before = document.image
            let c = color(for: button)
            let boundary = state.boundary
            mutate { $0.boundaryFill(at: raw, with: c, boundary: boundary) }
            document.registerUndo(restoring: before, actionName: "Double Fill")
            needsDisplay = true

        case .eyedropper:
            if let c = document.image.pixel(at: raw) {
                state.setColor(c, for: button == .left ? .primary : .secondary)
                state.returnFromEyedropper()
                needsDisplay = true
            }

        case .line, .rectangle:
            let p = clampedNear(raw)
            drag = .shape(start: p, current: p, button: button)
            needsDisplay = true

        case .select:
            if let f = floating, f.rect.contains(raw) {
                drag = .movingFloating(grab: PixelPoint(raw.x - f.x, raw.y - f.y))
            } else if floating == nil, let s = selection, s.contains(raw) {
                drag = .pendingLift(grab: PixelPoint(raw.x - s.x, raw.y - s.y))
            } else {
                commitFloating()
                selection = nil
                let p = clampedToImage(raw)
                drag = .selecting(start: p, current: p)
            }
        }
    }

    private func continueInteraction(_ event: NSEvent) {
        let raw = pixelPoint(for: event)
        updateHover(event)
        didDrag = true

        switch drag {
        case let .stroke(last, button):
            let p = clampedNear(raw)
            guard p != last else { return }
            for pt in PixelImage.linePoints(from: last, to: p).dropFirst() {
                applyStamp(at: pt, button: button)
            }
            let size = toolSize
            let a = PixelImage.stampRect(at: last, size: size)
            let b = PixelImage.stampRect(at: p, size: size)
            let minX = min(a.x, b.x), minY = min(a.y, b.y)
            invalidate(pixels: PixelRect(x: minX, y: minY, width: max(a.maxX, b.maxX) - minX, height: max(a.maxY, b.maxY) - minY))
            drag = .stroke(last: p, button: button)

        case let .shape(start, _, button):
            drag = .shape(start: start, current: clampedNear(raw), button: button)
            needsDisplay = true

        case let .selecting(start, _):
            let c = clampedToImage(raw)
            drag = .selecting(start: start, current: c)
            selection = PixelRect(corner: start, corner: c)

        case let .pendingLift(grab):
            liftSelection()
            if floating != nil {
                drag = .movingFloating(grab: grab)
                moveFloating(to: raw, grab: grab)
            } else {
                drag = .none
            }

        case let .movingFloating(grab):
            moveFloating(to: raw, grab: grab)

        case .none:
            break
        }
    }

    private func endInteraction(_ event: NSEvent) {
        switch drag {
        case .stroke:
            if let before = strokeBefore {
                document.registerUndo(restoring: before, actionName: strokeActionName)
            }
            strokeBefore = nil
        case let .shape(start, current, button):
            commitShape(start, current, button)
        case .selecting:
            if !didDrag { selection = nil }
        case .pendingLift, .movingFloating, .none:
            break
        }
        drag = .none
        needsDisplay = true
    }

    private var strokeActionName: String {
        switch state.tool {
        case .pencil: return "Pencil"
        case .eraser: return "Erase"
        case .doubleEraser: return "Double Erase"
        default: return "Draw"
        }
    }

    private func applyStamp(at p: PixelPoint, button: MouseButton) {
        switch state.tool {
        case .pencil:
            let c = color(for: button), s = state.size(for: .pencil)
            let protected = state.pencilProtectedColors
            mutate { $0.stamp(at: p, size: s, color: c, protecting: protected) }
        case .eraser:
            let s = state.size(for: .eraser)
            let primary = state.primary, secondary = state.secondary
            if button == .left {
                mutate { $0.stamp(at: p, size: s, color: secondary) }
            } else {
                mutate { $0.stampReplacing(at: p, size: s, from: primary, to: secondary) }
            }
        case .doubleEraser:
            // Paints over everything except the boundary and background colors.
            let c = color(for: button), s = state.size(for: .doubleEraser)
            let protected = [state.boundary, state.background]
            mutate { $0.stamp(at: p, size: s, color: c, protecting: protected) }
        default:
            break
        }
    }

    private func commitShape(_ start: PixelPoint, _ current: PixelPoint, _ button: MouseButton) {
        let pts = shapePoints(start, current)
        guard !pts.isEmpty else { return }
        let before = document.image
        let c = color(for: button), s = toolSize
        mutate { img in
            for p in pts { img.stamp(at: p, size: s, color: c) }
        }
        document.registerUndo(restoring: before, actionName: state.tool == .line ? "Line" : "Rectangle")
    }

    private func moveFloating(to raw: PixelPoint, grab: PixelPoint) {
        guard var f = floating else { return }
        f.x = raw.x - grab.x
        f.y = raw.y - grab.y
        floating = f
        selection = f.rect
    }

    // MARK: - Selection & clipboard

    var hasSelection: Bool { selection != nil || floating != nil }
    var hasFloating: Bool { floating != nil }

    var canPaste: Bool {
        NSPasteboard.general.canReadObject(forClasses: [NSImage.self], options: nil)
    }

    private func selectionChanged() {
        status.selection = selection
        updateCursor()
        if selection != nil {
            if antsTimer == nil {
                let t = Timer(timeInterval: 0.12, repeats: true) { [weak self] _ in
                    guard let self else { return }
                    self.antsPhase = (self.antsPhase + 1).truncatingRemainder(dividingBy: 8)
                    if let s = self.selection { self.setNeedsDisplay(s.scaled(by: self.zoom).insetBy(dx: -2, dy: -2)) }
                }
                RunLoop.main.add(t, forMode: .common)
                antsTimer = t
            }
        } else {
            antsTimer?.invalidate()
            antsTimer = nil
        }
        needsDisplay = true
    }

    private func toolWillChange(to tool: Tool) {
        if tool != .select {
            commitFloating()
            selection = nil
        }
        needsDisplay = true
        DispatchQueue.main.async { [weak self] in
            guard let self, let window = self.window else { return }
            window.invalidateCursorRects(for: self)
            if self.hoverPixel != nil { self.desiredCursor.set() }
        }
    }

    private func liftSelection() {
        guard floating == nil, let s = selection, let cropped = document.image.cropped(s) else { return }
        let before = document.image
        let bg = state.secondary
        mutate { $0.fillRect(s, bg) }
        document.registerUndo(restoring: before, actionName: "Move Selection")
        floating = FloatingSelection(image: cropped, x: s.x, y: s.y)
    }

    func commitFloating() {
        guard let f = floating else { return }
        let before = document.image
        mutate { $0.blit(f.image, at: PixelPoint(f.x, f.y)) }
        document.registerUndo(restoring: before, actionName: "Place Selection")
        floating = nil
        let r = f.rect.intersection(document.image.bounds)
        selection = r.isEmpty ? nil : r
    }

    func copySelection() {
        let img: PixelImage
        if let f = floating {
            img = f.image
        } else if let s = selection, let c = document.image.cropped(s) {
            img = c
        } else {
            img = document.image
        }
        guard let png = img.pngData(), let cg = img.makeCGImage() else { return }
        let pb = NSPasteboard.general
        pb.clearContents()
        pb.setData(png, forType: .png)
        if let tiff = NSBitmapImageRep(cgImage: cg).tiffRepresentation {
            pb.setData(tiff, forType: .tiff)
        }
    }

    func cutSelection() {
        guard hasSelection else { return }
        copySelection()
        deleteSelection()
    }

    func deleteSelection() {
        if floating != nil {
            floating = nil
            selection = nil
            return
        }
        guard let s = selection else { return }
        let before = document.image
        let bg = state.secondary
        mutate { $0.fillRect(s, bg) }
        document.registerUndo(restoring: before, actionName: "Delete")
        needsDisplay = true
    }

    private func readPasteboardImage() -> PixelImage? {
        let pb = NSPasteboard.general
        if let d = pb.data(forType: .png), let img = PixelImage(imageData: d) { return img }
        if let d = pb.data(forType: .tiff), let img = PixelImage(imageData: d) { return img }
        if let objs = pb.readObjects(forClasses: [NSImage.self], options: nil) as? [NSImage],
           let n = objs.first { return PixelImage(nsImage: n) }
        return nil
    }

    func paste() {
        guard let img = readPasteboardImage() else { return }
        commitFloating()

        // Grow the canvas if the pasted image is larger than it (anchored top-left,
        // new pixels take the secondary color).
        let cur = document.image
        if img.width > cur.width || img.height > cur.height {
            let grown = cur.resizedCanvas(width: max(cur.width, img.width), height: max(cur.height, img.height), fill: state.secondary)
            document.replaceImage(grown, actionName: "Paste")
        }

        // Place at the top-left of the visible area, pulled back so the whole image fits.
        let vis = visibleRect
        var x = Int(floor(vis.minX / zoom)) + 1
        var y = Int(floor(vis.minY / zoom)) + 1
        x = max(0, min(x, document.image.width - img.width))
        y = max(0, min(y, document.image.height - img.height))
        floating = FloatingSelection(image: img, x: x, y: y)
        selection = floating?.rect
        if state.tool != .select { state.tool = .select }
        window?.makeFirstResponder(self)
    }

    func selectAll() {
        commitFloating()
        if state.tool != .select { state.tool = .select }
        selection = document.image.bounds
    }

    func deselect() {
        commitFloating()
        selection = nil
    }

    private func nudgeFloating(dx: Int, dy: Int) {
        guard var f = floating else { return }
        f.x += dx
        f.y += dy
        floating = f
        selection = f.rect
    }

    // MARK: - Keyboard

    /// Movement keys currently held down, so that two held keys move diagonally: macOS only
    /// auto-repeats the most recently pressed key, so every repeat combines the whole held set.
    private var heldMoveKeys: Set<String> = []

    private static func moveKeyName(_ event: NSEvent) -> String? {
        switch event.keyCode {
        case 123: return "left"
        case 124: return "right"
        case 125: return "down"
        case 126: return "up"
        default:
            guard let c = event.charactersIgnoringModifiers?.lowercased(), "wasd".contains(c), c.count == 1 else { return nil }
            return c
        }
    }

    /// Combined direction of the held keys in `keys` (x: right positive, y: down positive).
    private func heldDirection(left: String, right: String, up: String, down: String) -> (dx: Int, dy: Int) {
        ((heldMoveKeys.contains(right) ? 1 : 0) - (heldMoveKeys.contains(left) ? 1 : 0),
         (heldMoveKeys.contains(down) ? 1 : 0) - (heldMoveKeys.contains(up) ? 1 : 0))
    }

    override func keyUp(with event: NSEvent) {
        if let k = CanvasView.moveKeyName(event) { heldMoveKeys.remove(k) }
        super.keyUp(with: event)
    }

    override func resignFirstResponder() -> Bool {
        heldMoveKeys.removeAll()
        return super.resignFirstResponder()
    }

    /// Scrolls the visible area by `dx` / `dy` points (positive = right / down), clamped to the content.
    private func scrollView(dx: CGFloat, dy: CGFloat) {
        guard let scrollView = enclosingScrollView else { return }
        let clip = scrollView.contentView
        var origin = clip.bounds.origin
        origin.x += dx
        origin.y += dy
        let constrained = clip.constrainBoundsRect(NSRect(origin: origin, size: clip.bounds.size)).origin
        clip.scroll(to: constrained)
        scrollView.reflectScrolledClipView(clip)
    }

    override func keyDown(with event: NSEvent) {
        let mods = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        let step = mods.contains(.shift) ? 10 : 1
        switch event.keyCode {
        case 36, 76: // return / enter
            commitFloating(); return
        case 48: // tab
            state.swapColors(); return
        case 51, 117: // delete / forward delete
            deleteSelection(); return
        case 123...126: // arrow keys
            if floating != nil {
                // Nudge the floating selection; held arrows combine so two of them move diagonally.
                heldMoveKeys.insert(CanvasView.moveKeyName(event)!)
                let d = heldDirection(left: "left", right: "right", up: "up", down: "down")
                nudgeFloating(dx: d.dx * step, dy: d.dy * step)
                return
            }
            if state.tool.usesSize {
                if event.keyCode == 123 { state.currentSize -= step; return }
                if event.keyCode == 124 { state.currentSize += step; return }
            }
        default: break
        }

        if mods.isSubset(of: [.shift]), let chars = event.charactersIgnoringModifiers, chars.count == 1 {
            let scrollStep: CGFloat = mods.contains(.shift) ? 400 : 100
            if let t = Tool.from(shortcut: chars) { state.tool = t; return }
            if let n = Int(chars), n >= 1, n <= Tool.allCases.count { state.tool = Tool.allCases[n - 1]; return }
            switch chars {
            case "f": window?.toggleFullScreen(nil); return
            // W / A / S / D scroll the view up / left / down / right; two held keys scroll diagonally
            // and Shift scrolls by a larger amount.
            case "w", "a", "s", "d":
                heldMoveKeys.insert(chars.lowercased())
                let d = heldDirection(left: "a", right: "d", up: "w", down: "s")
                scrollView(dx: CGFloat(d.dx) * scrollStep, dy: CGFloat(d.dy) * scrollStep)
                return
            // Q / E (or [ / ]) shrink / grow the tool size; Shift steps by 10.
            case "q", "[": state.currentSize -= step; return
            case "e", "]": state.currentSize += step; return
            // ` switches to the tool's next size preset, Shift-` (~) to the previous one.
            case "`": state.cycleSizeSlot(); return
            case "~": state.cycleSizeSlot(forward: false); return
            default: break
            }
        }
        super.keyDown(with: event)
    }

    // MARK: - Zoom gestures

    override func scrollWheel(with event: NSEvent) {
        let mods = event.modifierFlags.intersection(.deviceIndependentFlagsMask)

        // Control + wheel adjusts the tool size: up shrinks it, down grows it.
        if mods.contains(.control), !mods.contains(.command) {
            guard state.tool.usesSize else { return }
            var dy = event.scrollingDeltaY
            if event.isDirectionInvertedFromDevice { dy = -dy }
            let threshold: CGFloat = event.hasPreciseScrollingDeltas ? 10 : 1
            sizeWheelAccumulator += dy
            while sizeWheelAccumulator >= threshold {
                sizeWheelAccumulator -= threshold
                state.currentSize -= 1
            }
            while sizeWheelAccumulator <= -threshold {
                sizeWheelAccumulator += threshold
                state.currentSize += 1
            }
            if event.phase == .ended || event.momentumPhase == .ended { sizeWheelAccumulator = 0 }
            return
        }

        let zoomMode = mods.contains(.command) || UserDefaults.standard.scrollWheelZooms
        guard zoomMode else {
            super.scrollWheel(with: event)
            return
        }
        var dy = event.scrollingDeltaY
        if event.isDirectionInvertedFromDevice { dy = -dy }
        let threshold: CGFloat = event.hasPreciseScrollingDeltas ? 10 : 1
        wheelAccumulator += dy
        while wheelAccumulator >= threshold {
            wheelAccumulator -= threshold
            onZoomStep?(1, event.locationInWindow)
        }
        while wheelAccumulator <= -threshold {
            wheelAccumulator += threshold
            onZoomStep?(-1, event.locationInWindow)
        }
        if event.phase == .ended || event.momentumPhase == .ended { wheelAccumulator = 0 }
    }

    override func magnify(with event: NSEvent) {
        onZoomBy?(1 + event.magnification, event.locationInWindow)
    }
}
