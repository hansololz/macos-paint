import AppKit

/// PAINT_SELFTEST=1 drives the canvas with synthetic events and checks pixel results.
enum SelfTest {
    static var failures = 0

    static func check(_ cond: Bool, _ name: String) {
        print((cond ? "PASS " : "FAIL ") + name)
        if !cond { failures += 1 }
    }

    static func run(_ wc: DocumentWindowController) {
        let canvas = wc.canvas
        let doc = wc.paintDocument
        let state = doc.state
        guard let window = wc.window else { print("FAIL no window"); exit(1) }
        wc.editor.applyZoom(1, anchorInWindow: nil)
        wc.editor.centerCanvas()
        window.makeFirstResponder(canvas)

        func winPoint(_ x: Int, _ y: Int) -> NSPoint {
            let p = NSPoint(x: (CGFloat(x) + 0.5) * canvas.zoom, y: (CGFloat(y) + 0.5) * canvas.zoom)
            return canvas.convert(p, to: nil)
        }
        func event(_ type: NSEvent.EventType, _ x: Int, _ y: Int) -> NSEvent {
            NSEvent.mouseEvent(with: type, location: winPoint(x, y), modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                               windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!
        }
        func drag(_ button: MouseButton, from a: (Int, Int), via: [(Int, Int)] = [], to b: (Int, Int)) {
            if button == .left {
                canvas.mouseDown(with: event(.leftMouseDown, a.0, a.1))
                for v in via { canvas.mouseDragged(with: event(.leftMouseDragged, v.0, v.1)) }
                canvas.mouseDragged(with: event(.leftMouseDragged, b.0, b.1))
                canvas.mouseUp(with: event(.leftMouseUp, b.0, b.1))
            } else {
                canvas.rightMouseDown(with: event(.rightMouseDown, a.0, a.1))
                for v in via { canvas.rightMouseDragged(with: event(.rightMouseDragged, v.0, v.1)) }
                canvas.rightMouseDragged(with: event(.rightMouseDragged, b.0, b.1))
                canvas.rightMouseUp(with: event(.rightMouseUp, b.0, b.1))
            }
        }
        func click(_ button: MouseButton, _ x: Int, _ y: Int) {
            if button == .left {
                canvas.mouseDown(with: event(.leftMouseDown, x, y))
                canvas.mouseUp(with: event(.leftMouseUp, x, y))
            } else {
                canvas.rightMouseDown(with: event(.rightMouseDown, x, y))
                canvas.rightMouseUp(with: event(.rightMouseUp, x, y))
            }
        }
        func px(_ x: Int, _ y: Int) -> RGBA { doc.image[x, y] }

        let black = RGBA.black, white = RGBA.white
        let red = RGBA(hex: 0xFF0000), blue = RGBA(hex: 0x0000FF), green = RGBA(hex: 0x00FF00)

        // Pencil: left = primary, right = secondary, exactly one pixel.
        state.primary = black; state.secondary = red
        state.tool = .pencil
        click(.left, 10, 10)
        click(.right, 12, 10)
        check(px(10, 10) == black && px(11, 10) == white && px(12, 10) == red, "pencil left/right colors, 1px")
        drag(.left, from: (20, 20), to: (30, 25))
        let linePts = PixelImage.linePoints(from: PixelPoint(20, 20), to: PixelPoint(30, 25))
        check(linePts.allSatisfy { px($0.x, $0.y) == black } && linePts.count == 11, "pencil drag draws a connected line")
        check(px(25, 24) == white, "pencil line does not smear neighbours")

        // Pencil with size: hard square, no blending.
        state.setSize(4, for: .pencil)
        click(.left, 50, 50)
        check(px(48, 48) == black && px(51, 51) == black && px(47, 47) == white && px(52, 52) == white, "pencil 4px square stamp")
        state.setSize(1, for: .pencil)

        // Pencil protection toggles: boundary / background pixels survive a pencil pass.
        state.tool = .pencil; state.primary = blue
        click(.left, 70, 70)                                // blue pixel (boundary color)
        state.primary = green
        click(.left, 72, 70)                                // green pixel (background color)
        state.primary = black; state.boundary = blue; state.background = green
        state.setSize(5, for: .pencil)
        state.pencilProtectsBoundary = true; state.pencilProtectsBackground = false
        drag(.left, from: (68, 70), to: (74, 70))
        check(px(70, 70) == blue && px(72, 70) == black && px(69, 70) == black && px(71, 72) == black,
              "pencil skips boundary pixels when that toggle is on")
        click(.left, 70, 70); click(.left, 72, 70)          // put both markers back
        state.primary = blue; state.pencilProtectsBoundary = false; state.setSize(1, for: .pencil); click(.left, 70, 70)
        state.primary = green; click(.left, 72, 70)
        state.primary = black; state.setSize(5, for: .pencil)
        state.pencilProtectsBoundary = false; state.pencilProtectsBackground = true
        drag(.left, from: (68, 70), to: (74, 70))
        check(px(72, 70) == green && px(70, 70) == black, "pencil skips background pixels when that toggle is on")
        state.primary = blue; state.setSize(1, for: .pencil); click(.left, 70, 70)
        state.primary = green; click(.left, 72, 70)
        state.primary = black; state.setSize(5, for: .pencil)
        state.pencilProtectsBoundary = true; state.pencilProtectsBackground = true
        drag(.left, from: (68, 70), to: (74, 70))
        check(px(70, 70) == blue && px(72, 70) == green && px(71, 70) == black, "both pencil toggles protect both colors")
        state.pencilProtectsBoundary = false; state.pencilProtectsBackground = false
        drag(.left, from: (68, 70), to: (74, 70))
        check(px(70, 70) == black && px(72, 70) == black, "pencil paints over everything with the toggles off")
        state.setSize(1, for: .pencil); state.boundary = black; state.background = white

        // Eraser: left paints secondary; right replaces only primary with secondary.
        state.tool = .pencil; state.primary = blue
        click(.left, 60, 60)             // blue pixel
        state.primary = black
        click(.left, 61, 60)             // black pixel
        state.tool = .eraser; state.setSize(6, for: .eraser)
        drag(.right, from: (58, 60), to: (63, 60))
        check(px(61, 60) == red && px(60, 60) == blue, "right eraser replaces only primary color")
        drag(.left, from: (58, 60), to: (63, 60))
        check(px(60, 60) == red && px(61, 60) == red && px(58, 58) == red, "left eraser paints secondary color")

        // Double eraser: paints over every color except the boundary and background colors.
        state.tool = .pencil; state.setSize(1, for: .pencil)
        state.primary = blue; click(.left, 80, 80)          // boundary-colored pixel
        state.primary = green; click(.left, 82, 80)         // background-colored pixel
        state.primary = black; click(.left, 84, 80)         // ordinary pixel
        state.boundary = blue; state.background = green; state.secondary = red
        state.tool = .doubleEraser; state.setSize(5, for: .doubleEraser)
        drag(.left, from: (78, 80), to: (86, 80))
        check(px(80, 80) == blue && px(82, 80) == green && px(84, 80) == black && px(81, 80) == black && px(85, 82) == black,
              "left double eraser paints primary over all but boundary and background")
        drag(.right, from: (78, 80), to: (86, 80))
        check(px(80, 80) == blue && px(82, 80) == green && px(84, 80) == red && px(81, 80) == red,
              "right double eraser paints secondary over all but boundary and background")
        check(Tool.allCases[5] == .doubleEraser && Tool.doubleEraser.number == 6, "double eraser is tool number 6")
        state.boundary = black; state.background = white; state.tool = .pencil; state.setSize(1, for: .pencil)

        // Fill.
        state.tool = .fill; state.primary = green
        click(.left, 400, 400)
        check(px(400, 400) == green && px(799, 599) == green && px(10, 10) == black, "fill replaces connected white region only")
        click(.right, 401, 401)
        check(px(401, 401) == red, "right fill uses secondary")

        // Double fill: crosses any color, stops only at the boundary color. Canvas is red here.
        state.tool = .rectangle; state.primary = blue; state.setSize(1, for: .rectangle)
        drag(.left, from: (500, 100), to: (540, 130))      // blue box on red
        state.tool = .pencil; state.primary = black
        click(.left, 520, 115)                              // stray black pixel inside the box
        state.tool = .doubleFill; state.primary = green; state.secondary = white; state.boundary = blue
        click(.left, 510, 110)
        check(px(510, 110) == green && px(520, 115) == green && px(539, 129) == green, "double fill paints over any color inside the boundary")
        check(px(500, 100) == blue && px(540, 130) == blue, "double fill leaves the boundary color alone")
        check(px(495, 115) == red && px(545, 115) == red, "double fill does not cross the boundary")
        click(.right, 510, 110)
        check(px(510, 110) == white && px(520, 115) == white, "right double fill uses the secondary color")
        click(.left, 500, 100)
        check(px(500, 100) == blue && px(510, 110) == white, "double fill on a boundary pixel does nothing")
        state.boundary = black; state.primary = black; state.secondary = red; state.tool = .fill

        // Eyedropper: picks a color, then returns to the tool used before it.
        state.tool = .eyedropper
        click(.left, 10, 10)
        check(state.primary == black && state.tool == .fill, "eyedropper sets primary and returns to previous tool")
        state.tool = .eyedropper
        click(.right, 60, 60)
        check(state.secondary == red && state.tool == .fill, "eyedropper sets secondary and returns to previous tool")
        state.tool = .eyedropper
        click(.left, 5000, 5000)
        check(state.tool == .eyedropper, "eyedropper stays active when clicking outside the image")

        // Line and rectangle (1px with size 1).
        state.setSize(1, for: .line); state.setSize(1, for: .rectangle)
        state.tool = .line
        drag(.left, from: (100, 100), to: (120, 110))
        check(px(100, 100) == black && px(120, 110) == black && px(110, 105) == black, "line tool endpoints and midpoint")
        state.tool = .rectangle
        drag(.left, from: (200, 200), to: (210, 208))
        check(px(200, 200) == black && px(210, 208) == black && px(205, 200) == black && px(205, 204) == red, "rectangle outline only")

        // Selection: copy, paste, place.
        state.tool = .select
        drag(.left, from: (198, 198), to: (212, 210))
        check(canvas.selection == PixelRect(x: 198, y: 198, width: 15, height: 13), "drag selects a pixel rect")
        canvas.copySelection()
        canvas.deselect()
        canvas.paste()
        check(canvas.hasFloating, "paste creates floating pixels")
        if var f = canvas.floating { f.x = 300; f.y = 300; canvas.floating = f; canvas.selection = f.rect }
        canvas.commitFloating()
        check(px(302, 302) == black && px(312, 310) == black && px(307, 306) == red, "pasted pixels placed exactly")

        // Move selection: source is filled with secondary color.
        canvas.deselect()
        drag(.left, from: (300, 300), to: (314, 312))
        drag(.left, from: (305, 305), to: (405, 405))
        canvas.commitFloating()
        check(px(402, 402) == black && px(302, 302) == red, "moving a selection lifts pixels and fills source with secondary")

        // Cut fills with secondary.
        drag(.left, from: (400, 400), to: (414, 412))
        canvas.cutSelection()
        check(px(402, 402) == red && canvas.canPaste, "cut clears to secondary and fills pasteboard")

        // Pasting an image larger than the canvas grows the canvas to fit.
        let big = PixelImage(width: 900, height: 650, fill: blue)
        let pb = NSPasteboard.general
        pb.clearContents()
        pb.setData(big.pngData()!, forType: .png)
        canvas.paste()
        check(doc.image.width == 900 && doc.image.height == 650, "canvas grows to fit a large pasted image")
        check(canvas.floating?.x == 0 && canvas.floating?.y == 0, "large paste is placed at the origin")
        check(px(850, 620) == red, "grown area is filled with the secondary color before placing")
        canvas.commitFloating()
        check(px(850, 620) == blue && px(899, 649) == blue, "pasted image fully placed after growing")
        canvas.deselect()

        // Undo / redo. AppKit closes undo groups after dispatching an event, so run an event cycle between steps.
        state.tool = .pencil
        func afterEventCycle(_ body: @escaping () -> Void) {
            let e = NSEvent.otherEvent(with: .applicationDefined, location: .zero, modifierFlags: [], timestamp: 0,
                                       windowNumber: 0, context: nil, subtype: 0, data1: 0, data2: 0)!
            NSApp.postEvent(e, atStart: false)
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.2, execute: body)
        }
        afterEventCycle {
            let before = doc.image.data
            click(.left, 500, 500)
            check(px(500, 500) == black, "pencil before undo")
            afterEventCycle {
                check(doc.undoManager?.groupingLevel == 0, "undo group closed after event cycle")
                // Target the test document's window: at launch the app may have opened another
                // untitled document, and whichever window is key would otherwise receive the action.
                let sent = NSApp.sendAction(Selector(("undo:")), to: canvas.window, from: nil)
                print("sendAction undo: \(sent) keyWindow=\(NSApp.keyWindow != nil) undoName=\(doc.undoManager?.undoActionName ?? "nil")")
                if !sent { doc.undoManager?.undo() }
                afterEventCycle {
                    print("after undo px500=\(px(500, 500)) diff=\(zip(doc.image.data, before).filter { $0 != $1 }.count) canRedo=\(doc.undoManager?.canRedo ?? false)")
                    check(doc.image.data == before, "undo restores previous pixels")
                    if !NSApp.sendAction(Selector(("redo:")), to: canvas.window, from: nil) { doc.undoManager?.redo() }
                    afterEventCycle {
                        check(px(500, 500) == black, "redo re-applies stroke")
                        finish()
                    }
                }
            }
        }

        func finish() {
            // PNG / BMP round trip.
            if let png = try? doc.data(ofType: "public.png"), let back = PixelImage(imageData: png) {
                check(back.data == doc.image.data, "PNG round trip is lossless")
            } else { check(false, "PNG encode") }
            if let bmp = try? doc.data(ofType: "com.microsoft.bmp"), let back = PixelImage(imageData: bmp) {
                check(back.width == doc.image.width && back.height == doc.image.height && back.data == doc.image.data, "BMP round trip is lossless for opaque image")
            } else { check(false, "BMP encode") }

            // Opening a file in place replaces the canvas without a new window.
            check(!doc.image.isBlank, "drawn canvas is not blank")
            check(PixelImage(width: 3, height: 2, fill: .white).isBlank, "uniform canvas is blank")
            var small = PixelImage(width: 5, height: 4, fill: green)
            small.set(PixelPoint(1, 2), blue)
            let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("paint-selftest-\(getpid()).png")
            let docsBefore = NSDocumentController.shared.documents.count
            if let data = small.pngData(), (try? data.write(to: tmp)) != nil {
                doc.updateChangeCount(.changeCleared)   // no sheet: nothing unsaved
                wc.openInPlace(tmp)
                check(doc.image.width == 5 && doc.image.height == 4 && px(1, 2) == blue && px(0, 0) == green, "open in place loads pixels")
                check(doc.fileURL == tmp && !doc.isDocumentEdited && doc.undoManager?.canUndo == false, "open in place sets file and resets state")
                check(NSDocumentController.shared.documents.count == docsBefore, "open in place opens no new window")
                try? FileManager.default.removeItem(at: tmp)
            } else { check(false, "write temp PNG for open in place") }
            doc.replaceImage(PixelImage(width: 800, height: 600, fill: white), actionName: "Reset")
            wc.editor.applyZoom(1, anchorInWindow: nil)

            // Zoom anchoring keeps the anchor pixel under the cursor.
            let anchorBefore = winPoint(100, 100)
            wc.editor.applyZoom(8, anchorInWindow: anchorBefore)
            let anchorAfter = winPoint(100, 100)
            check(abs(anchorAfter.x - anchorBefore.x) < 0.01 && abs(anchorAfter.y - anchorBefore.y) < 0.01, "zoom anchor stays under cursor")
            wc.editor.applyZoom(1, anchorInWindow: nil)

            // ...even when the canvas is smaller than the viewport and near its corner.
            doc.replaceImage(PixelImage(width: 64, height: 48, fill: white), actionName: "Reset")
            wc.editor.applyZoom(1, anchorInWindow: nil)
            wc.editor.centerCanvas()
            let cornerBefore = winPoint(2, 45)
            wc.editor.applyZoom(6, anchorInWindow: cornerBefore)
            let cornerAfter = winPoint(2, 45)
            check(abs(cornerAfter.x - cornerBefore.x) < 0.01 && abs(cornerAfter.y - cornerBefore.y) < 0.01, "zoom anchor stays under cursor for small canvas")
            wc.editor.applyZoom(1, anchorInWindow: nil)
            doc.replaceImage(PixelImage(width: 800, height: 600, fill: white), actionName: "Reset")
            wc.editor.applyZoom(1, anchorInWindow: nil)

            // Every tool has a cursor whose hotspot lies inside the image and whose glyph area is drawn.
            for tool in Tool.allCases {
                let cursor = tool.cursor
                let img = cursor.image
                let hs = cursor.hotSpot
                let inside = hs.x >= 0 && hs.y >= 0 && hs.x < img.size.width && hs.y < img.size.height
                var glyphPixels = 0
                if let cg = img.cgImage(forProposedRect: nil, context: nil, hints: nil) {
                    let rep = NSBitmapImageRep(cgImage: cg)
                    let sx = CGFloat(rep.pixelsWide) / img.size.width, sy = CGFloat(rep.pixelsHigh) / img.size.height
                    let g = ToolCursors.glyphRect
                    for y in Int(g.minY * sy)..<Int(g.maxY * sy) {
                        for x in Int(g.minX * sx)..<Int(g.maxX * sx) where (rep.colorAt(x: x, y: y)?.alphaComponent ?? 0) > 0.5 {
                            glyphPixels += 1
                        }
                    }
                }
                check(inside && glyphPixels > 20, "\(tool.name) cursor has hotspot inside image and a visible glyph")
            }

            // Tool sizes: each tool keeps its own, clamped to its range, and they survive a relaunch
            // through UserDefaults.
            do {
                state.tool = .pencil; state.currentSize = 7
                state.tool = .line
                check(state.currentSize == 1 && state.size(for: .pencil) == 7, "changing the pencil size leaves the line size alone")
                state.currentSize = 3
                state.tool = .eraser; state.currentSize = 9999
                check(state.currentSize == EditorState.maxEraserSize && state.size(for: .line) == 3 && state.size(for: .pencil) == 7,
                      "each tool has its own size and sizes clamp to the tool's maximum")
                state.tool = .fill
                check(state.currentSize == 1, "tools without a size report 1")

                // Three presets per tool; ` cycles them, Q/E etc. edit the active one only.
                state.tool = .pencil
                check(state.activeSizeSlot(for: .pencil) == 0 && state.size(for: .pencil, slot: 1) == 4 && state.size(for: .pencil, slot: 2) == 16,
                      "pencil starts on preset 1 with default presets 2 and 3")
                state.setSize(20, for: .pencil, slot: 2)
                check(state.currentSize == 7 && state.size(for: .pencil, slot: 2) == 20, "setting another preset leaves the active size alone")
                state.cycleSizeSlot()
                check(state.activeSizeSlot(for: .pencil) == 1 && state.currentSize == 4, "` moves to preset 2")
                state.currentSize = 9
                state.cycleSizeSlot(); state.cycleSizeSlot()
                check(state.activeSizeSlot(for: .pencil) == 0 && state.currentSize == 7 && state.size(for: .pencil, slot: 1) == 9,
                      "` wraps around and each preset keeps its own size")
                state.cycleSizeSlot(forward: false)
                check(state.activeSizeSlot(for: .pencil) == 2 && state.currentSize == 20, "Shift-` moves backwards")
                state.setActiveSizeSlot(0, for: .pencil)
                state.tool = .eraser
                check(state.activeSizeSlot(for: .eraser) == 0, "presets are chosen per tool")
                state.tool = .fill
                let before = state.toolSizes
                state.cycleSizeSlot()
                check(state.toolSizes == before, "` does nothing for tools without a size")

                let suiteName = "PaintSelfTest.\(ProcessInfo.processInfo.processIdentifier)"
                let suite = UserDefaults(suiteName: suiteName)!
                suite.removePersistentDomain(forName: suiteName)
                let first = EditorState(defaults: suite)
                check(first.size(for: .pencil) == 1 && first.size(for: .eraser) == 10, "fresh state uses the default sizes")
                first.setSize(12, for: .pencil); first.setSize(40, for: .eraser); first.setSize(5, for: .rectangle)
                first.setSize(33, for: .line, slot: 2); first.setActiveSizeSlot(2, for: .line)
                first.pencilProtectsBoundary = true; first.pencilProtectsBackground = true
                check(first.primary == .black && first.secondary == .white && first.boundary == .black && first.background == .white,
                      "fresh state uses the default colors")
                first.primary = RGBA(hex: 0x123456); first.secondary = RGBA(r: 1, g: 2, b: 3, a: 4)
                first.boundary = RGBA(hex: 0xABCDEF); first.background = RGBA(hex: 0x00FF00)
                let second = EditorState(defaults: suite)
                check(second.primary == RGBA(hex: 0x123456) && second.secondary == RGBA(r: 1, g: 2, b: 3, a: 4)
                      && second.boundary == RGBA(hex: 0xABCDEF) && second.background == RGBA(hex: 0x00FF00),
                      "colors are restored from defaults")
                check(second.size(for: .pencil) == 12 && second.size(for: .eraser) == 40 && second.size(for: .rectangle) == 5
                      && second.size(for: .line, slot: 0) == 1, "tool sizes are restored from defaults")
                check(second.activeSizeSlot(for: .line) == 2 && second.size(for: .line) == 33 && second.size(for: .rectangle, slot: 1) == 4,
                      "size presets and the active preset are restored from defaults")
                suite.removePersistentDomain(forName: suiteName)
                suite.set(["pencil": 21], forKey: UserDefaults.toolSizesKey)
                let migrated = EditorState(defaults: suite)
                check(migrated.size(for: .pencil) == 21 && migrated.size(for: .pencil, slot: 1) == 4,
                      "a single size saved by an older version becomes preset 1")
                check(second.pencilProtectsBoundary && second.pencilProtectsBackground && !state.pencilProtectsBoundary,
                      "pencil protection toggles are restored from defaults")
                suite.removePersistentDomain(forName: suiteName)
                state.tool = .pencil; state.currentSize = 1
                state.setSize(1, for: .line); state.setSize(1, for: .rectangle); state.setSize(10, for: .eraser)
                for tool in Tool.allCases where tool.usesSize { state.setActiveSizeSlot(0, for: tool) }
            }

            // Palette: single click sets primary, double-click sets boundary and keeps the primary,
            // Option-click sets background and keeps the primary.
            do {
                let palette = PaletteNSView(frame: NSRect(origin: .zero, size: PaletteNSView.preferredSize))
                palette.state = state
                state.primary = black; state.boundary = black; state.background = white
                func paletteEvent(index: Int, clickCount: Int, modifiers: NSEvent.ModifierFlags = []) -> NSEvent {
                    let col = index % PaletteNSView.columns, row = index / PaletteNSView.columns
                    let c = PaletteNSView.cell, g = PaletteNSView.gap
                    let p = NSPoint(x: CGFloat(col) * (c + g) + c / 2, y: CGFloat(row) * (c + g) + c / 2)
                    return NSEvent.mouseEvent(with: .leftMouseDown, location: palette.convert(p, to: nil), modifierFlags: modifiers,
                                              timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: 0, context: nil,
                                              eventNumber: 0, clickCount: clickCount, pressure: 1)!
                }
                palette.mouseDown(with: paletteEvent(index: 13, clickCount: 1))
                check(state.primary == EditorState.palette[13] && state.boundary == black, "palette click sets the primary color")
                palette.mouseDown(with: paletteEvent(index: 20, clickCount: 1))
                palette.mouseDown(with: paletteEvent(index: 20, clickCount: 2))
                check(state.boundary == EditorState.palette[20] && state.primary == EditorState.palette[13],
                      "palette double-click sets the boundary color and restores the primary")
                palette.mouseDown(with: paletteEvent(index: 30, clickCount: 1, modifiers: .option))
                check(state.background == EditorState.palette[30] && state.primary == EditorState.palette[13]
                      && state.boundary == EditorState.palette[20],
                      "palette option-click sets the background color and keeps the primary and boundary")
                state.resetColors()
                check(state.background == white, "reset restores the background color")
            }

            print(failures == 0 ? "ALL TESTS PASSED" : "\(failures) FAILURES")
            exit(failures == 0 ? 0 : 1)
        }
    }
}
