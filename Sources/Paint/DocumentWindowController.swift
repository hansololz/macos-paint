import AppKit
import SwiftUI
import Combine

/// Content view: editor area on top, status bar at the bottom.
final class EditorRootView: NSView {
    let editor: EditorAreaView
    let statusBar: NSView
    static let statusHeight: CGFloat = 28

    init(editor: EditorAreaView, statusBar: NSView) {
        self.editor = editor
        self.statusBar = statusBar
        super.init(frame: .zero)
        addSubview(editor)
        addSubview(statusBar)
    }

    required init?(coder: NSCoder) { fatalError() }

    override func layout() {
        super.layout()
        let h = EditorRootView.statusHeight
        statusBar.frame = NSRect(x: 0, y: 0, width: bounds.width, height: h)
        editor.frame = NSRect(x: 0, y: h, width: bounds.width, height: max(0, bounds.height - h))
    }
}

final class DocumentWindowController: NSWindowController, NSWindowDelegate, NSToolbarDelegate {
    let paintDocument: Document
    let editor: EditorAreaView
    private let splitController = PaintSplitViewController()
    private var cancellables = Set<AnyCancellable>()

    var canvas: CanvasView { editor.canvas }
    var state: EditorState { paintDocument.state }

    init(document: Document) {
        paintDocument = document
        editor = EditorAreaView(document: document)

        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1180, height: 780),
                              styleMask: [.titled, .closable, .miniaturizable, .resizable],
                              backing: .buffered, defer: false)
        window.minSize = NSSize(width: 720, height: 420)
        window.collectionBehavior.insert(.fullScreenPrimary)
        window.toolbarStyle = .unified
        window.titlebarSeparatorStyle = .automatic
        super.init(window: window)

        // A plain split item with a classic sidebar material (no floating glass panel).
        let sidebarVC = NSViewController()
        let hosting = NSHostingView(rootView: SidebarView(state: document.state))
        hosting.sizingOptions = []
        let sidebarBackground = OpaqueBackgroundView()
        sidebarBackground.addSubview(hosting)
        hosting.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            hosting.leadingAnchor.constraint(equalTo: sidebarBackground.leadingAnchor),
            hosting.trailingAnchor.constraint(equalTo: sidebarBackground.trailingAnchor),
            hosting.topAnchor.constraint(equalTo: sidebarBackground.topAnchor),
            hosting.bottomAnchor.constraint(equalTo: sidebarBackground.bottomAnchor),
        ])
        sidebarVC.view = sidebarBackground
        let sidebarItem = NSSplitViewItem(viewController: sidebarVC)
        sidebarItem.minimumThickness = 250
        sidebarItem.maximumThickness = 250
        sidebarItem.canCollapse = true
        sidebarItem.holdingPriority = .defaultHigh

        let statusHosting = NSHostingView(rootView: StatusBarView(state: document.state, status: document.status, zoomStep: { [weak self] d in
            self?.editor.zoomStep(d, anchorInWindow: nil)
        }))
        statusHosting.sizingOptions = []
        let root = EditorRootView(editor: editor, statusBar: statusHosting)
        let contentVC = NSViewController()
        contentVC.view = root
        let contentItem = NSSplitViewItem(viewController: contentVC)
        contentItem.minimumThickness = 400

        splitController.splitView.dividerStyle = .thin
        splitController.addSplitViewItem(sidebarItem)
        splitController.addSplitViewItem(contentItem)
        window.contentViewController = splitController
        window.setContentSize(NSSize(width: 1180, height: 780))

        let toolbar = NSToolbar(identifier: "PaintToolbar")
        toolbar.delegate = self
        toolbar.displayMode = .iconOnly
        toolbar.allowsUserCustomization = false
        window.toolbar = toolbar

        window.delegate = self
        window.center()
        window.setFrameAutosaveName("PaintDocumentWindow")

        document.onImageChanged = { [weak self] in self?.imageDidChange() }
        document.status.imageWidth = document.image.width
        document.status.imageHeight = document.image.height

        document.state.$zoom
            .dropFirst()
            .removeDuplicates()
            .sink { [weak self] z in self?.editor.applyZoom(z, anchorInWindow: nil) }
            .store(in: &cancellables)
        document.state.$showGrid
            .sink { [weak self] _ in self?.window?.toolbar?.validateVisibleItems() }
            .store(in: &cancellables)

        updateSubtitle()
    }

    required init?(coder: NSCoder) { fatalError() }

    override func windowDidLoad() {
        super.windowDidLoad()
    }

    override func showWindow(_ sender: Any?) {
        // Lay the window out and pick the fit-to-display zoom *before* it goes on screen, so the
        // first frame the user sees is already at the right zoom (no visible jump afterwards).
        window?.layoutIfNeeded()
        editor.zoomToFitIfNeeded()
        super.showWindow(sender)
        window?.makeFirstResponder(canvas)
        // A newly shown document window is the front one even if the app is not active yet.
        paintDocument.rememberAsLastOpened()
    }

    func windowWillReturnUndoManager(_ window: NSWindow) -> UndoManager? {
        paintDocument.undoManager
    }

    func windowDidBecomeMain(_ notification: Notification) {
        paintDocument.rememberAsLastOpened()
    }

    private func imageDidChange() {
        editor.imageDidChange()
        updateSubtitle()
    }

    private func updateSubtitle() {
        window?.subtitle = "\(paintDocument.image.width) × \(paintDocument.image.height) px"
    }

    // MARK: - Opening a file into this window

    private var pendingOpenURL: URL?

    /// Opens `url` in this window, replacing the current canvas. If the canvas has unsaved
    /// drawing on it, the standard "save changes?" sheet is shown first; cancelling it
    /// leaves the current canvas untouched.
    func openInPlace(_ url: URL) {
        pendingOpenURL = url
        let hasUnsavedWork = paintDocument.isDocumentEdited || paintDocument.undoManager?.canUndo == true
        if hasUnsavedWork && !paintDocument.image.isBlank {
            paintDocument.canClose(withDelegate: self,
                                   shouldClose: #selector(document(_:shouldClose:contextInfo:)),
                                   contextInfo: nil)
        } else {
            loadPendingURL()
        }
    }

    @objc private func document(_ document: NSDocument, shouldClose: Bool, contextInfo: UnsafeMutableRawPointer?) {
        if shouldClose { loadPendingURL() } else { pendingOpenURL = nil }
    }

    private func loadPendingURL() {
        guard let url = pendingOpenURL else { return }
        pendingOpenURL = nil
        canvas.deselect()
        do {
            try paintDocument.load(from: url)
            editor.zoomToFitIfNeeded()
        } catch {
            if let window { presentError(error, modalFor: window, delegate: nil, didPresent: nil, contextInfo: nil) }
            else { presentError(error) }
        }
    }

    // MARK: - Toolbar

    private enum ItemID {
        static let grid = NSToolbarItem.Identifier("grid")
        static let resize = NSToolbarItem.Identifier("resize")
        static let undo = NSToolbarItem.Identifier("undo")
        static let redo = NSToolbarItem.Identifier("redo")
        static let zoomFit = NSToolbarItem.Identifier("zoomFit")
    }

    func toolbarDefaultItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] {
        [ItemID.undo, ItemID.redo, .flexibleSpace, ItemID.zoomFit, ItemID.grid, ItemID.resize]
    }

    func toolbarAllowedItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] {
        toolbarDefaultItemIdentifiers(toolbar)
    }

    func toolbar(_ toolbar: NSToolbar, itemForItemIdentifier id: NSToolbarItem.Identifier, willBeInsertedIntoToolbar flag: Bool) -> NSToolbarItem? {
        func make(_ label: String, _ symbol: String, _ action: Selector, tooltip: String) -> NSToolbarItem {
            let item = NSToolbarItem(itemIdentifier: id)
            item.label = label
            item.paletteLabel = label
            item.toolTip = tooltip
            item.image = NSImage(systemSymbolName: symbol, accessibilityDescription: label)
            item.action = action
            item.target = nil
            item.isBordered = true
            return item
        }
        switch id {
        case ItemID.undo: return make("Undo", "arrow.uturn.backward", Selector(("undo:")), tooltip: "Undo (⌘Z)")
        case ItemID.redo: return make("Redo", "arrow.uturn.forward", Selector(("redo:")), tooltip: "Redo (⇧⌘Z)")
        case ItemID.zoomFit: return make("Zoom to Fit", "arrow.down.left.and.arrow.up.right", #selector(zoomToFit(_:)), tooltip: "Zoom to Fit (⌘9)")
        case ItemID.grid: return make("Pixel Grid", "grid", #selector(toggleGrid(_:)), tooltip: "Show pixel grid when zoomed in (⌘')")
        case ItemID.resize: return make("Resize Canvas", "arrow.up.left.and.arrow.down.right", #selector(resizeCanvas(_:)), tooltip: "Resize Canvas (⌘R)")
        default: return nil
        }
    }

    // MARK: - Actions

    @objc func zoomIn(_ sender: Any?) { editor.zoomStep(1, anchorInWindow: nil) }
    @objc func zoomOut(_ sender: Any?) { editor.zoomStep(-1, anchorInWindow: nil) }
    @objc func actualSize(_ sender: Any?) { editor.applyZoom(1, anchorInWindow: nil) }
    @objc func zoomToFit(_ sender: Any?) { editor.zoomToFit() }
    @objc func toggleGrid(_ sender: Any?) { state.showGrid.toggle() }

    @objc func copy(_ sender: Any?) { canvas.copySelection() }
    @objc func cut(_ sender: Any?) { canvas.cutSelection() }
    @objc func paste(_ sender: Any?) { canvas.paste() }
    @objc func delete(_ sender: Any?) { canvas.deleteSelection() }
    override func selectAll(_ sender: Any?) { canvas.selectAll() }
    @objc func deselect(_ sender: Any?) { canvas.deselect() }
    @objc func commitSelection(_ sender: Any?) { canvas.commitFloating() }

    @objc func flipHorizontal(_ sender: Any?) {
        canvas.deselect()
        paintDocument.replaceImage(paintDocument.image.flippedHorizontally(), actionName: "Flip Horizontal")
    }

    @objc func flipVertical(_ sender: Any?) {
        canvas.deselect()
        paintDocument.replaceImage(paintDocument.image.flippedVertically(), actionName: "Flip Vertical")
    }

    @objc func rotateClockwise(_ sender: Any?) {
        canvas.deselect()
        paintDocument.replaceImage(paintDocument.image.rotated(clockwise: true), actionName: "Rotate")
    }

    @objc func rotateCounterclockwise(_ sender: Any?) {
        canvas.deselect()
        paintDocument.replaceImage(paintDocument.image.rotated(clockwise: false), actionName: "Rotate")
    }

    @objc func clearCanvas(_ sender: Any?) {
        canvas.deselect()
        let img = paintDocument.image
        paintDocument.replaceImage(PixelImage(width: img.width, height: img.height, fill: state.secondary), actionName: "Clear Canvas")
    }

    @objc func resizeCanvas(_ sender: Any?) {
        guard let window else { return }
        let alert = NSAlert()
        alert.messageText = "Resize Canvas"
        alert.informativeText = "New pixels are filled with the secondary color. Content is kept anchored at the top-left."
        alert.addButton(withTitle: "Resize")
        alert.addButton(withTitle: "Cancel")

        let formatter = NumberFormatter()
        formatter.minimum = 1
        formatter.maximum = 16384
        formatter.allowsFloats = false

        let widthField = NSTextField(string: "\(paintDocument.image.width)")
        let heightField = NSTextField(string: "\(paintDocument.image.height)")
        for f in [widthField, heightField] {
            f.formatter = formatter
            f.alignment = .right
            f.widthAnchor.constraint(equalToConstant: 80).isActive = true
        }
        let grid = NSGridView(views: [
            [NSTextField(labelWithString: "Width:"), widthField, NSTextField(labelWithString: "px")],
            [NSTextField(labelWithString: "Height:"), heightField, NSTextField(labelWithString: "px")],
        ])
        grid.rowSpacing = 8
        grid.columnSpacing = 6
        grid.column(at: 0).xPlacement = .trailing
        grid.translatesAutoresizingMaskIntoConstraints = false
        let container = NSView(frame: NSRect(x: 0, y: 0, width: 220, height: 64))
        container.addSubview(grid)
        NSLayoutConstraint.activate([
            grid.centerXAnchor.constraint(equalTo: container.centerXAnchor),
            grid.centerYAnchor.constraint(equalTo: container.centerYAnchor),
        ])
        alert.accessoryView = container
        alert.window.initialFirstResponder = widthField

        alert.beginSheetModal(for: window) { [weak self] response in
            guard let self, response == .alertFirstButtonReturn else { return }
            let w = widthField.integerValue, h = heightField.integerValue
            guard w >= 1, h >= 1, w <= 16384, h <= 16384 else { return }
            guard w != self.paintDocument.image.width || h != self.paintDocument.image.height else { return }
            self.canvas.deselect()
            let resized = self.paintDocument.image.resizedCanvas(width: w, height: h, fill: self.state.secondary)
            self.paintDocument.replaceImage(resized, actionName: "Resize Canvas")
        }
    }

    // MARK: - Validation

    @objc func validateMenuItem(_ item: NSMenuItem) -> Bool {
        switch item.action {
        case #selector(cut(_:)), #selector(delete(_:)), #selector(deselect(_:)):
            return canvas.hasSelection
        case #selector(commitSelection(_:)):
            return canvas.hasFloating
        case #selector(paste(_:)):
            return canvas.canPaste
        case #selector(toggleGrid(_:)):
            item.state = state.showGrid ? .on : .off
            return true
        default:
            return true
        }
    }

    @objc func validateToolbarItem(_ item: NSToolbarItem) -> Bool {
        if item.action == #selector(toggleGrid(_:)) {
            item.image = NSImage(systemSymbolName: state.showGrid ? "grid.circle.fill" : "grid", accessibilityDescription: "Pixel Grid")
        }
        return true
    }
}

/// Split view controller whose first item is a hand-made sidebar; toggleSidebar collapses it.
final class PaintSplitViewController: NSSplitViewController {
    override func toggleSidebar(_ sender: Any?) {
        guard let item = splitViewItems.first else { return }
        item.animator().isCollapsed.toggle()
    }
}

/// Solid, appearance-aware panel background (no vibrancy or translucency).
final class OpaqueBackgroundView: NSView {
    override var isOpaque: Bool { true }
    override func draw(_ dirtyRect: NSRect) {
        NSColor.windowBackgroundColor.setFill()
        dirtyRect.fill()
    }
}
