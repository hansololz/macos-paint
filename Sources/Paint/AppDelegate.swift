import AppKit

extension UserDefaults {
    static let scrollWheelZoomsKey = "scrollWheelZooms"
    var scrollWheelZooms: Bool {
        get { bool(forKey: UserDefaults.scrollWheelZoomsKey) }
        set { set(newValue, forKey: UserDefaults.scrollWheelZoomsKey) }
    }

    /// Single per-tool sizes written by earlier versions, keyed by the tool's raw value.
    /// Read only, to seed the first size preset of `toolSizePresets`.
    static let toolSizesKey = "toolSizes"
    var toolSizes: [Tool: Int] {
        var result: [Tool: Int] = [:]
        for (key, value) in dictionary(forKey: UserDefaults.toolSizesKey) ?? [:] {
            if let tool = Tool(rawValue: key), let size = value as? Int { result[tool] = size }
        }
        return result
    }

    /// Per-tool size presets, keyed by the tool's raw value: `["sizes": [Int], "active": Int]`.
    /// Tools missing from the dictionary (or unknown ones) fall back to their defaults.
    static let toolSizePresetsKey = "toolSizePresets"
    var toolSizePresets: [Tool: ToolSizePresets] {
        get {
            var result: [Tool: ToolSizePresets] = [:]
            for (key, value) in dictionary(forKey: UserDefaults.toolSizePresetsKey) ?? [:] {
                guard let tool = Tool(rawValue: key), let entry = value as? [String: Any],
                      let sizes = entry["sizes"] as? [Int], !sizes.isEmpty else { continue }
                result[tool] = ToolSizePresets(sizes: sizes, active: entry["active"] as? Int ?? 0)
            }
            return result
        }
        set {
            var dict: [String: [String: Any]] = [:]
            for (tool, presets) in newValue { dict[tool.rawValue] = ["sizes": presets.sizes, "active": presets.active] }
            set(dict, forKey: UserDefaults.toolSizePresetsKey)
        }
    }

    static let pencilProtectsBoundaryKey = "pencilProtectsBoundary"
    var pencilProtectsBoundary: Bool {
        get { bool(forKey: UserDefaults.pencilProtectsBoundaryKey) }
        set { set(newValue, forKey: UserDefaults.pencilProtectsBoundaryKey) }
    }

    static let pencilProtectsBackgroundKey = "pencilProtectsBackground"
    var pencilProtectsBackground: Bool {
        get { bool(forKey: UserDefaults.pencilProtectsBackgroundKey) }
        set { set(newValue, forKey: UserDefaults.pencilProtectsBackgroundKey) }
    }

    /// Primary, secondary, boundary and background colors, keyed by slot name and stored
    /// as packed 0xRRGGBBAA values. Missing or malformed entries fall back to the defaults.
    static let colorsKey = "colors"
    var colors: [ColorTarget: RGBA] {
        get {
            var result: [ColorTarget: RGBA] = [:]
            for (key, value) in dictionary(forKey: UserDefaults.colorsKey) ?? [:] {
                if let target = ColorTarget(rawValue: key), let packed = value as? Int,
                   packed >= 0, packed <= 0xFFFF_FFFF {
                    result[target] = RGBA(packed: UInt32(packed))
                }
            }
            return result
        }
        set {
            var dict: [String: Int] = [:]
            for (target, color) in newValue { dict[target.rawValue] = Int(color.packed) }
            set(dict, forKey: UserDefaults.colorsKey)
        }
    }

    /// File URL of the image the user most recently worked on, or nil when the
    /// front document was untitled/unsaved (in which case nothing is restored at launch).
    static let lastOpenedImageKey = "lastOpenedImage"
    var lastOpenedImageURL: URL? {
        get {
            guard let data = data(forKey: UserDefaults.lastOpenedImageKey) else { return nil }
            var stale = false
            return try? URL(resolvingBookmarkData: data, options: .withoutUI, relativeTo: nil, bookmarkDataIsStale: &stale)
        }
        set {
            guard let url = newValue, let data = try? url.bookmarkData(options: .minimalBookmark) else {
                removeObject(forKey: UserDefaults.lastOpenedImageKey)
                return
            }
            set(data, forKey: UserDefaults.lastOpenedImageKey)
        }
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationWillFinishLaunching(_ notification: Notification) {
        NSApp.mainMenu = buildMainMenu()
        _ = NSDocumentController.shared
    }

    private var escapeMonitor: Any?

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.activate(ignoringOtherApps: true)
        installEscapeToQuit()
        scheduleDebugSnapshotIfRequested()
        if ProcessInfo.processInfo.environment["PAINT_SELFTEST"] != nil {
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.0) {
                for d in NSDocumentController.shared.documents {
                    print("restored document: \(d.displayName ?? "?") url=\(d.fileURL?.path ?? "none")")
                }
                if let doc = try? NSDocumentController.shared.openUntitledDocumentAndDisplay(true) as? Document,
                   let wc = doc.windowControllers.first as? DocumentWindowController {
                    SelfTest.run(wc)
                } else { print("FAIL could not create a test document"); exit(1) }
            }
        }
    }

    func applicationShouldOpenUntitledFile(_ sender: NSApplication) -> Bool {
        // Whenever the app comes to the front with no document open (at launch, or on a Dock
        // click after the last window was closed), reopen the last image the user worked on
        // instead of a blank canvas.
        guard NSDocumentController.shared.documents.isEmpty else { return true }
        return !reopenLastImage()
    }

    /// Opens the remembered image if there is one and it still exists. Returns true when
    /// an open was started; the caller must then not create an untitled document.
    private func reopenLastImage() -> Bool {
        guard ProcessInfo.processInfo.environment["PAINT_SNAPSHOT"] == nil,
              let url = UserDefaults.standard.lastOpenedImageURL else { return false }
        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: url.path, isDirectory: &isDirectory), !isDirectory.boolValue else {
            UserDefaults.standard.lastOpenedImageURL = nil
            return false
        }
        NSDocumentController.shared.openDocument(withContentsOf: url, display: true) { document, _, error in
            if document == nil {
                // The file vanished or is no longer readable: forget it and fall back to a blank canvas.
                if error != nil { UserDefaults.standard.lastOpenedImageURL = nil }
                if NSDocumentController.shared.documents.isEmpty {
                    _ = try? NSDocumentController.shared.openUntitledDocumentAndDisplay(true)
                }
            }
        }
        return true
    }

    func applicationOpenUntitledFile(_ sender: NSApplication) -> Bool {
        _ = try? NSDocumentController.shared.openUntitledDocumentAndDisplay(true)
        return true
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }

    /// Escape quits the app from anywhere in a document window. Sheets and modal panels
    /// (Save, Open, alerts) keep their normal Escape-to-cancel behavior.
    private func installEscapeToQuit() {
        escapeMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            guard event.keyCode == 53,
                  event.modifierFlags.intersection(.deviceIndependentFlagsMask).isEmpty,
                  NSApp.modalWindow == nil,
                  let window = event.window,
                  window.attachedSheet == nil,
                  window.windowController is DocumentWindowController else { return event }
            NSApp.terminate(nil)
            return nil
        }
    }

    @objc func toggleScrollWheelZoom(_ sender: Any?) {
        UserDefaults.standard.scrollWheelZooms.toggle()
    }

    @objc func validateMenuItem(_ item: NSMenuItem) -> Bool {
        if item.action == #selector(toggleScrollWheelZoom(_:)) {
            item.state = UserDefaults.standard.scrollWheelZooms ? .on : .off
        }
        return true
    }

    // MARK: Menu

    private func buildMainMenu() -> NSMenu {
        let main = NSMenu()

        // Application
        let appMenu = NSMenu(title: "Paint")
        appMenu.addItem(withTitle: "About Paint", action: #selector(NSApplication.orderFrontStandardAboutPanel(_:)), keyEquivalent: "")
        appMenu.addItem(.separator())
        appMenu.addItem(withTitle: "Hide Paint", action: #selector(NSApplication.hide(_:)), keyEquivalent: "h")
        let hideOthers = appMenu.addItem(withTitle: "Hide Others", action: #selector(NSApplication.hideOtherApplications(_:)), keyEquivalent: "h")
        hideOthers.keyEquivalentModifierMask = [.command, .option]
        appMenu.addItem(withTitle: "Show All", action: #selector(NSApplication.unhideAllApplications(_:)), keyEquivalent: "")
        appMenu.addItem(.separator())
        appMenu.addItem(withTitle: "Quit Paint", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        main.addItem(submenu: appMenu)

        // File
        let file = NSMenu(title: "File")
        file.addItem(withTitle: "New", action: #selector(NSDocumentController.newDocument(_:)), keyEquivalent: "n")
        file.addItem(withTitle: "Open…", action: #selector(NSDocumentController.openDocument(_:)), keyEquivalent: "o")
        let recent = NSMenu(title: "Open Recent")
        recent.addItem(withTitle: "Clear Menu", action: #selector(NSDocumentController.clearRecentDocuments(_:)), keyEquivalent: "")
        let recentItem = file.addItem(withTitle: "Open Recent", action: nil, keyEquivalent: "")
        recentItem.submenu = recent
        file.addItem(.separator())
        file.addItem(withTitle: "Close", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
        file.addItem(withTitle: "Save", action: #selector(NSDocument.save(_:)), keyEquivalent: "s")
        let saveAs = file.addItem(withTitle: "Save As…", action: #selector(NSDocument.saveAs(_:)), keyEquivalent: "s")
        saveAs.keyEquivalentModifierMask = [.command, .shift]
        file.addItem(withTitle: "Revert to Saved", action: #selector(NSDocument.revertToSaved(_:)), keyEquivalent: "")
        main.addItem(submenu: file)

        // Edit
        let edit = NSMenu(title: "Edit")
        edit.addItem(withTitle: "Undo", action: Selector(("undo:")), keyEquivalent: "z")
        let redo = edit.addItem(withTitle: "Redo", action: Selector(("redo:")), keyEquivalent: "z")
        redo.keyEquivalentModifierMask = [.command, .shift]
        edit.addItem(.separator())
        edit.addItem(withTitle: "Cut", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        edit.addItem(withTitle: "Copy", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        edit.addItem(withTitle: "Paste", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        let del = edit.addItem(withTitle: "Delete", action: #selector(NSText.delete(_:)), keyEquivalent: "\u{8}")
        del.keyEquivalentModifierMask = [.command]
        edit.addItem(.separator())
        edit.addItem(withTitle: "Select All", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        edit.addItem(withTitle: "Deselect", action: #selector(DocumentWindowController.deselect(_:)), keyEquivalent: "d")
        edit.addItem(withTitle: "Place Pasted Pixels", action: #selector(DocumentWindowController.commitSelection(_:)), keyEquivalent: "\r")
        main.addItem(submenu: edit)

        // Image
        let imageMenu = NSMenu(title: "Image")
        imageMenu.addItem(withTitle: "Resize Canvas…", action: #selector(DocumentWindowController.resizeCanvas(_:)), keyEquivalent: "r")
        imageMenu.addItem(.separator())
        imageMenu.addItem(withTitle: "Flip Horizontal", action: #selector(DocumentWindowController.flipHorizontal(_:)), keyEquivalent: "")
        imageMenu.addItem(withTitle: "Flip Vertical", action: #selector(DocumentWindowController.flipVertical(_:)), keyEquivalent: "")
        imageMenu.addItem(withTitle: "Rotate 90° Clockwise", action: #selector(DocumentWindowController.rotateClockwise(_:)), keyEquivalent: "")
        imageMenu.addItem(withTitle: "Rotate 90° Counterclockwise", action: #selector(DocumentWindowController.rotateCounterclockwise(_:)), keyEquivalent: "")
        imageMenu.addItem(.separator())
        imageMenu.addItem(withTitle: "Clear Canvas", action: #selector(DocumentWindowController.clearCanvas(_:)), keyEquivalent: "")
        main.addItem(submenu: imageMenu)

        // View
        let view = NSMenu(title: "View")
        view.addItem(withTitle: "Zoom In", action: #selector(DocumentWindowController.zoomIn(_:)), keyEquivalent: "=")
        view.addItem(withTitle: "Zoom Out", action: #selector(DocumentWindowController.zoomOut(_:)), keyEquivalent: "-")
        view.addItem(withTitle: "Actual Size", action: #selector(DocumentWindowController.actualSize(_:)), keyEquivalent: "0")
        view.addItem(withTitle: "Zoom to Fit", action: #selector(DocumentWindowController.zoomToFit(_:)), keyEquivalent: "9")
        view.addItem(.separator())
        view.addItem(withTitle: "Show Pixel Grid", action: #selector(DocumentWindowController.toggleGrid(_:)), keyEquivalent: "'")
        view.addItem(withTitle: "Zoom with Scroll Wheel", action: #selector(toggleScrollWheelZoom(_:)), keyEquivalent: "")
        view.addItem(.separator())
        let sidebar = view.addItem(withTitle: "Toggle Sidebar", action: #selector(NSSplitViewController.toggleSidebar(_:)), keyEquivalent: "s")
        sidebar.keyEquivalentModifierMask = [.command, .control]
        main.addItem(submenu: view)

        // Window
        let window = NSMenu(title: "Window")
        window.addItem(withTitle: "Minimize", action: #selector(NSWindow.performMiniaturize(_:)), keyEquivalent: "m")
        window.addItem(withTitle: "Zoom", action: #selector(NSWindow.performZoom(_:)), keyEquivalent: "")
        window.addItem(.separator())
        window.addItem(withTitle: "Bring All to Front", action: #selector(NSApplication.arrangeInFront(_:)), keyEquivalent: "")
        main.addItem(submenu: window)
        NSApp.windowsMenu = window

        // Help
        let help = NSMenu(title: "Help")
        main.addItem(submenu: help)
        NSApp.helpMenu = help

        return main
    }
}

private extension NSMenu {
    func addItem(submenu: NSMenu) {
        let item = NSMenuItem(title: submenu.title, action: nil, keyEquivalent: "")
        item.submenu = submenu
        addItem(item)
    }
}

// MARK: - Debug snapshot (PAINT_SNAPSHOT=/path/out.png renders the window and quits)

extension AppDelegate {
    func scheduleDebugSnapshotIfRequested() {
        guard let path = ProcessInfo.processInfo.environment["PAINT_SNAPSHOT"] else { return }
        let demo = ProcessInfo.processInfo.environment["PAINT_DEMO"] != nil
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) {
            guard let wc = NSApp.windows.compactMap({ $0.windowController as? DocumentWindowController }).first,
                  let window = wc.window else {
                NSApp.terminate(nil); return
            }
            if demo {
                let doc = wc.paintDocument
                var img = doc.image
                for i in 0..<60 { img.set(PixelPoint(20 + i, 20 + i / 2), .black) }
                img.fillRect(PixelRect(x: 100, y: 40, width: 60, height: 40), RGBA(hex: 0xED1C24))
                img.floodFill(at: PixelPoint(300, 300), with: RGBA(hex: 0x99D9EA))
                for p in PixelImage.rectOutlinePoints(PixelRect(x: 200, y: 100, width: 80, height: 50)) { img.stamp(at: p, size: 3, color: RGBA(hex: 0x22B14C)) }
                doc.replaceImage(img, actionName: "Demo")
                wc.canvas.selection = PixelRect(x: 90, y: 30, width: 90, height: 70)
                doc.state.tool = .select
                doc.state.showGrid = true
                wc.editor.applyZoom(4, anchorInWindow: nil)
            }
            if let drop = ProcessInfo.processInfo.environment["PAINT_DROP"] {
                // Simulates dropping a file onto the window, after the demo edits have settled.
                DispatchQueue.main.async { wc.openInPlace(URL(fileURLWithPath: drop)) }
            }
            if ProcessInfo.processInfo.environment["PAINT_DUMP"] != nil, let cv = window.contentView {
                func dump(_ v: NSView, _ depth: Int) {
                    print(String(repeating: "  ", count: depth) + "\(type(of: v)) frame=\(v.frame) hidden=\(v.isHidden) layer=\(v.layer != nil)")
                    for s in v.subviews { dump(s, depth + 1) }
                }
                print("window frame: \(window.frame)")
                dump(cv, 0)
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
                if let frameView = window.contentView?.superview,
                   let rep = frameView.bitmapImageRepForCachingDisplay(in: frameView.bounds) {
                    frameView.cacheDisplay(in: frameView.bounds, to: rep)
                    try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: path))
                }
                func findSidebar(_ v: NSView) -> NSView? {
                    if String(describing: type(of: v)).hasPrefix("NSHostingView<SidebarView>") { return v }
                    for s in v.subviews { if let f = findSidebar(s) { return f } }
                    return nil
                }
                if let side = window.contentView.flatMap(findSidebar), let layer = side.layer {
                    let scale = window.backingScaleFactor
                    let w = Int(side.bounds.width * scale), h = Int(side.bounds.height * scale)
                    if let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0,
                                           space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue) {
                        ctx.setFillColor(NSColor.windowBackgroundColor.cgColor)
                        ctx.fill(CGRect(x: 0, y: 0, width: w, height: h))
                        ctx.scaleBy(x: scale, y: scale)
                        layer.render(in: ctx)
                        if let cg = ctx.makeImage() {
                            try? NSBitmapImageRep(cgImage: cg).representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: path + ".sidebar.png"))
                        }
                    }
                }
                if let frameView = window.contentView?.superview, let layer = frameView.layer {
                    let scale = window.backingScaleFactor
                    let w = Int(frameView.bounds.width * scale), h = Int(frameView.bounds.height * scale)
                    if let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0,
                                           space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue) {
                        ctx.scaleBy(x: scale, y: scale)
                        layer.render(in: ctx)
                        if let cg = ctx.makeImage() {
                            let rep = NSBitmapImageRep(cgImage: cg)
                            try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: path + ".layer.png"))
                        }
                    }
                }
                NSApp.terminate(nil)
            }
        }
    }
}
