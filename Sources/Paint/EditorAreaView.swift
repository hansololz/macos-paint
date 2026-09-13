import AppKit

/// Scroll document view that surrounds the canvas with half a viewport of empty margin on every side,
/// so the canvas can be scrolled freely and zooming can keep any pixel fixed under the cursor.
final class CanvasContainerView: NSView {
    let canvas: CanvasView
    /// Empty margin on each side of the canvas.
    private(set) var padding = NSSize.zero

    init(canvas: CanvasView) {
        self.canvas = canvas
        super.init(frame: .zero)
        addSubview(canvas)
    }

    required init?(coder: NSCoder) { fatalError() }

    override var isFlipped: Bool { true }

    func relayout(clipSize: NSSize) {
        let cs = canvas.frame.size
        padding = NSSize(width: floor(clipSize.width / 2), height: floor(clipSize.height / 2))
        let newSize = NSSize(width: cs.width + 2 * padding.width, height: cs.height + 2 * padding.height)
        if frame.size != newSize { setFrameSize(newSize) }
        let origin = NSPoint(x: padding.width, y: padding.height)
        if canvas.frame.origin != origin {
            canvas.setFrameOrigin(origin)
            needsDisplay = true
        }
    }

    override func draw(_ dirtyRect: NSRect) {
        // Soft shadow + hairline around the canvas.
        let r = canvas.frame
        let shadow = NSShadow()
        shadow.shadowColor = NSColor.black.withAlphaComponent(0.25)
        shadow.shadowBlurRadius = 6
        shadow.shadowOffset = NSSize(width: 0, height: -2)
        NSGraphicsContext.current?.saveGraphicsState()
        shadow.set()
        NSColor.windowBackgroundColor.setFill()
        r.fill()
        NSGraphicsContext.current?.restoreGraphicsState()
        NSColor.separatorColor.setStroke()
        NSBezierPath(rect: r.insetBy(dx: -0.5, dy: -0.5)).stroke()
    }
}

/// A pixel ruler along one edge of the editor area.
final class RulerView: NSView {
    enum Edge { case left, right, bottom }

    let edge: Edge
    weak var editor: EditorAreaView?

    init(edge: Edge) {
        self.edge = edge
        super.init(frame: .zero)
    }

    required init?(coder: NSCoder) { fatalError() }

    override var isFlipped: Bool { true }

    private var isHorizontal: Bool { edge == .bottom }

    private static func tickSteps(zoom: CGFloat) -> (major: Int, minor: Int) {
        let candidates = [1, 2, 5, 10, 20, 25, 50, 100, 200, 250, 500, 1000, 2000, 5000, 10000]
        let major = candidates.first { CGFloat($0) * zoom >= 44 } ?? 10000
        var minor = major
        for d in [10, 5, 4, 2] where major % d == 0 {
            if CGFloat(major / d) * zoom >= 5 { minor = major / d; break }
        }
        return (major, minor)
    }

    override func draw(_ dirtyRect: NSRect) {
        NSColor.windowBackgroundColor.setFill()
        bounds.fill()

        guard let editor else { return }
        let canvas = editor.canvas
        let zoom = canvas.zoom
        let canvasFrame = convert(canvas.bounds, from: canvas)
        let thickness = isHorizontal ? bounds.height : bounds.width
        let length = isHorizontal ? bounds.width : bounds.height
        let origin = isHorizontal ? canvasFrame.minX : canvasFrame.minY
        let span = isHorizontal ? canvasFrame.width : canvasFrame.height
        let pixelCount = isHorizontal ? canvas.document.image.width : canvas.document.image.height

        // Highlight the part of the ruler covered by the image.
        NSColor.controlBackgroundColor.setFill()
        (isHorizontal ? NSRect(x: origin, y: 0, width: span, height: thickness)
                      : NSRect(x: 0, y: origin, width: thickness, height: span)).fill()

        // Cursor marker.
        if let h = canvas.hoverPixel {
            let idx = isHorizontal ? h.x : h.y
            let pos = origin + CGFloat(idx) * zoom
            NSColor.controlAccentColor.withAlphaComponent(0.35).setFill()
            (isHorizontal ? NSRect(x: pos, y: 0, width: max(zoom, 1), height: thickness)
                          : NSRect(x: 0, y: pos, width: thickness, height: max(zoom, 1))).fill()
        }

        // Ticks.
        let (major, minor) = RulerView.tickSteps(zoom: zoom)
        let first = Int(floor((0 - origin) / zoom))
        let last = Int(ceil((length - origin) / zoom))
        let tickColor = NSColor.tertiaryLabelColor
        let attrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.monospacedDigitSystemFont(ofSize: 9, weight: .regular),
            .foregroundColor: NSColor.secondaryLabelColor,
        ]
        let px = 1 / (window?.backingScaleFactor ?? 1)
        var i = Int(floor(Double(first) / Double(minor))) * minor
        while i <= last {
            let inImage = i >= 0 && i <= pixelCount
            if inImage {
                let pos = origin + CGFloat(i) * zoom
                let isMajor = i % major == 0
                let len = isMajor ? thickness * 0.45 : thickness * 0.2
                tickColor.setFill()
                switch edge {
                case .bottom: NSRect(x: pos, y: 0, width: px, height: len).fill()
                case .left: NSRect(x: thickness - len, y: pos, width: len, height: px).fill()
                case .right: NSRect(x: 0, y: pos, width: len, height: px).fill()
                }
                if isMajor && i < pixelCount {
                    let s = NSAttributedString(string: "\(i)", attributes: attrs)
                    if isHorizontal {
                        s.draw(at: NSPoint(x: pos + 3, y: thickness * 0.45 - 1))
                    } else {
                        NSGraphicsContext.current?.saveGraphicsState()
                        let t = NSAffineTransform()
                        let x = edge == .left ? thickness * 0.55 - 1 - s.size().height : thickness * 0.45 + 1
                        t.translateX(by: x, yBy: pos + 3)
                        t.rotate(byDegrees: 90)
                        t.concat()
                        // After a 90° rotation in flipped space the text runs downward along the ruler.
                        s.draw(at: NSPoint(x: 0, y: -s.size().height))
                        NSGraphicsContext.current?.restoreGraphicsState()
                    }
                }
            }
            i += minor
        }

        // Edge line next to the canvas area.
        NSColor.separatorColor.setFill()
        switch edge {
        case .bottom: NSRect(x: 0, y: 0, width: bounds.width, height: px).fill()
        case .left: NSRect(x: bounds.width - px, y: 0, width: px, height: bounds.height).fill()
        case .right: NSRect(x: 0, y: 0, width: px, height: bounds.height).fill()
        }
    }
}

/// Scroll view + three rulers (left, right, bottom).
final class EditorAreaView: NSView {
    static let rulerThickness: CGFloat = 24

    let canvas: CanvasView
    let container: CanvasContainerView
    let scrollView = NSScrollView()
    let leftRuler = RulerView(edge: .left)
    let rightRuler = RulerView(edge: .right)
    let bottomRuler = RulerView(edge: .bottom)
    private var observers: [NSObjectProtocol] = []

    var state: EditorState { canvas.state }

    init(document: Document) {
        canvas = CanvasView(document: document)
        container = CanvasContainerView(canvas: canvas)
        super.init(frame: .zero)

        scrollView.documentView = container
        scrollView.hasVerticalScroller = true
        scrollView.hasHorizontalScroller = true
        scrollView.autohidesScrollers = true
        scrollView.drawsBackground = true
        scrollView.backgroundColor = .underPageBackgroundColor
        scrollView.borderType = .noBorder
        scrollView.allowsMagnification = false
        scrollView.contentView.postsBoundsChangedNotifications = true
        scrollView.contentView.postsFrameChangedNotifications = true

        addSubview(scrollView)
        for r in [leftRuler, rightRuler, bottomRuler] {
            r.editor = self
            addSubview(r)
        }

        let nc = NotificationCenter.default
        observers.append(nc.addObserver(forName: NSView.boundsDidChangeNotification, object: scrollView.contentView, queue: .main) { [weak self] _ in
            self?.rulersNeedDisplay()
        })
        observers.append(nc.addObserver(forName: NSView.frameDidChangeNotification, object: scrollView.contentView, queue: .main) { [weak self] _ in
            self?.clipSizeChanged()
        })

        registerForDraggedTypes([.fileURL])

        canvas.onHoverChanged = { [weak self] in self?.rulersNeedDisplay() }
        canvas.onZoomStep = { [weak self] delta, anchor in self?.zoomStep(delta, anchorInWindow: anchor) }
        canvas.onZoomBy = { [weak self] factor, anchor in self?.zoomBy(factor: factor, anchorInWindow: anchor) }
    }

    required init?(coder: NSCoder) { fatalError() }

    deinit { observers.forEach { NotificationCenter.default.removeObserver($0) } }

    override var isFlipped: Bool { false }

    override func layout() {
        super.layout()
        let t = EditorAreaView.rulerThickness
        let w = bounds.width, h = bounds.height
        scrollView.frame = NSRect(x: t, y: t, width: max(0, w - 2 * t), height: max(0, h - t))
        leftRuler.frame = NSRect(x: 0, y: t, width: t, height: max(0, h - t))
        rightRuler.frame = NSRect(x: w - t, y: t, width: t, height: max(0, h - t))
        bottomRuler.frame = NSRect(x: t, y: 0, width: max(0, w - 2 * t), height: t)
        clipSizeChanged()
    }

    override func draw(_ dirtyRect: NSRect) {
        NSColor.windowBackgroundColor.setFill()
        dirtyRect.fill()
        if isDropTarget {
            NSColor.controlAccentColor.withAlphaComponent(0.12).setFill()
            bounds.fill()
            let ring = NSBezierPath(roundedRect: bounds.insetBy(dx: 3, dy: 3), xRadius: 8, yRadius: 8)
            ring.lineWidth = 3
            NSColor.controlAccentColor.setStroke()
            ring.stroke()
        }
    }

    // MARK: Drag & drop of image files

    private var isDropTarget = false {
        didSet { if isDropTarget != oldValue { needsDisplay = true } }
    }

    static let droppableExtensions: Set<String> = ["png", "bmp"]

    private func droppedImageURLs(_ info: NSDraggingInfo) -> [URL] {
        let urls = info.draggingPasteboard.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL] ?? []
        return urls.filter { EditorAreaView.droppableExtensions.contains($0.pathExtension.lowercased()) }
    }

    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
        let ok = !droppedImageURLs(sender).isEmpty
        isDropTarget = ok
        return ok ? .copy : []
    }

    override func draggingExited(_ sender: NSDraggingInfo?) { isDropTarget = false }
    override func draggingEnded(_ sender: NSDraggingInfo) { isDropTarget = false }

    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        isDropTarget = false
        let urls = droppedImageURLs(sender)
        guard let first = urls.first else { return false }
        if let wc = window?.windowController as? DocumentWindowController {
            wc.openInPlace(first)
        } else {
            NSDocumentController.shared.openDocument(withContentsOf: first, display: true) { _, _, error in
                if let error { NSApp.presentError(error) }
            }
        }
        for url in urls.dropFirst() {
            NSDocumentController.shared.openDocument(withContentsOf: url, display: true) { _, _, error in
                if let error { NSApp.presentError(error) }
            }
        }
        return true
    }

    private var hasCenteredCanvas = false

    /// Re-pads the container for the current viewport size, keeping whatever was in the middle of the
    /// viewport in the middle (or centring the canvas the first time the viewport gets a size).
    private func clipSizeChanged() {
        let clip = scrollView.contentView
        let size = clip.bounds.size
        let mid = NSPoint(x: size.width / 2, y: size.height / 2)
        let keep = hasCenteredCanvas ? canvasPoint(atViewportOffset: mid) : nil
        container.relayout(clipSize: size)
        if let keep {
            scroll(canvasPoint: keep, toViewportOffset: mid)
        } else if size.width > 0, size.height > 0 {
            // First time the viewport has a size (during the window's initial layout, before it is
            // drawn): pick the fit-to-display zoom right away so the first frame is already correct.
            zoomToFitIfNeeded()
        }
        rulersNeedDisplay()
    }

    // MARK: Scrolling helpers (canvas points are in the canvas's own zoomed coordinates)

    /// The canvas point currently displayed at `offset` from the viewport's top-left corner.
    private func canvasPoint(atViewportOffset offset: NSPoint) -> NSPoint {
        let clip = scrollView.contentView
        return NSPoint(x: clip.bounds.minX + offset.x - canvas.frame.minX,
                       y: clip.bounds.minY + offset.y - canvas.frame.minY)
    }

    /// Scrolls so that `point` on the canvas appears at `offset` from the viewport's top-left corner,
    /// as far as the container's margins allow.
    private func scroll(canvasPoint point: NSPoint, toViewportOffset offset: NSPoint) {
        let clip = scrollView.contentView
        var origin = NSPoint(x: canvas.frame.minX + point.x - offset.x, y: canvas.frame.minY + point.y - offset.y)
        origin.x = max(0, min(origin.x, container.frame.width - clip.bounds.width))
        origin.y = max(0, min(origin.y, container.frame.height - clip.bounds.height))
        clip.scroll(to: origin)
        scrollView.reflectScrolledClipView(clip)
    }

    /// Scrolls the canvas into the middle of the viewport.
    func centerCanvas() {
        let clip = scrollView.contentView.bounds.size
        scroll(canvasPoint: NSPoint(x: canvas.frame.width / 2, y: canvas.frame.height / 2),
               toViewportOffset: NSPoint(x: clip.width / 2, y: clip.height / 2))
        hasCenteredCanvas = true
        rulersNeedDisplay()
    }

    func rulersNeedDisplay() {
        leftRuler.needsDisplay = true
        rightRuler.needsDisplay = true
        bottomRuler.needsDisplay = true
    }

    func imageDidChange() {
        canvas.imageDidChange()
        clipSizeChanged()
    }

    // MARK: Zoom

    func applyZoom(_ requested: CGFloat, anchorInWindow: NSPoint?) {
        let newZoom = EditorState.clampZoom(requested)
        let clip = scrollView.contentView
        let oldZoom = canvas.zoom
        guard newZoom != oldZoom else {
            if state.zoom != newZoom { state.zoom = newZoom }
            return
        }
        // The image pixel under the anchor (or under the middle of the viewport) stays put.
        let anchorWin = anchorInWindow ?? clip.convert(NSPoint(x: clip.bounds.midX, y: clip.bounds.midY), to: nil)
        let anchorInCanvas = canvas.convert(anchorWin, from: nil)
        let pixelPt = CGPoint(x: anchorInCanvas.x / oldZoom, y: anchorInCanvas.y / oldZoom)
        let anchorInClip = clip.convert(anchorWin, from: nil)
        let offset = CGPoint(x: anchorInClip.x - clip.bounds.minX, y: anchorInClip.y - clip.bounds.minY)

        canvas.zoom = newZoom
        container.relayout(clipSize: clip.bounds.size)
        scroll(canvasPoint: NSPoint(x: pixelPt.x * newZoom, y: pixelPt.y * newZoom), toViewportOffset: offset)

        if state.zoom != newZoom { state.zoom = newZoom }
        rulersNeedDisplay()
        window?.invalidateCursorRects(for: canvas)
    }

    /// Zooms by `delta` steps of 10% (negative zooms out).
    func zoomStep(_ delta: Int, anchorInWindow: NSPoint?) {
        applyZoom(canvas.zoom * pow(EditorState.zoomStepFactor, CGFloat(delta)), anchorInWindow: anchorInWindow)
    }

    /// Multiplies the zoom by `factor` (used for continuous pinch zooming).
    func zoomBy(factor: CGFloat, anchorInWindow: NSPoint?) {
        applyZoom(canvas.zoom * factor, anchorInWindow: anchorInWindow)
    }

    func zoomToFit() {
        let clip = scrollView.contentView.bounds.size
        let img = canvas.document.image
        guard clip.width > 0, clip.height > 0 else { return }
        let fit = min((clip.width - 16) / CGFloat(img.width), (clip.height - 16) / CGFloat(img.height))
        applyZoom(floor(fit * 100) / 100, anchorInWindow: nil)
        centerCanvas()
    }

    func zoomToFitIfNeeded() {
        let clip = scrollView.contentView.bounds.size
        let img = canvas.document.image
        if CGFloat(img.width) > clip.width || CGFloat(img.height) > clip.height {
            zoomToFit()
        } else {
            applyZoom(1, anchorInWindow: nil)
            centerCanvas()
        }
    }
}
