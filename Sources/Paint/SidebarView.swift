import SwiftUI
import AppKit

struct SidebarView: View {
    @ObservedObject var state: EditorState

    var body: some View {
        ScrollView(.vertical) {
            VStack(alignment: .leading, spacing: 20) {
                section("Colors") {
                    HStack(alignment: .top, spacing: 14) {
                        ColorWellsView(state: state)
                        VStack(alignment: .leading, spacing: 6) {
                            colorRow(label: "Primary", color: state.primary, hint: "left button")
                            colorRow(label: "Secondary", color: state.secondary, hint: "right button")
                        }
                        Spacer(minLength: 0)
                    }
                    HStack(alignment: .top, spacing: 14) {
                        VStack(spacing: 3) {
                            BoundaryWellView(state: state)
                            Text("Boundary").font(.caption.weight(.medium))
                            Text("double-click")
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                        }
                        .fixedSize()
                        VStack(spacing: 3) {
                            BackgroundWellView(state: state)
                            Text("Background").font(.caption.weight(.medium))
                            Text("option-click")
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                        }
                        .fixedSize()
                        Spacer(minLength: 0)
                    }
                    PaletteView(state: state)
                        .frame(height: PaletteNSView.preferredSize.height)
                    Text("Click a swatch for the primary color, right-click for the secondary, double-click for the boundary, Option-click for the background.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    HStack(spacing: 8) {
                        Button {
                            state.openColorPanel(for: .primary)
                        } label: {
                            Label("Color Picker…", systemImage: "paintpalette")
                        }
                        Button {
                            state.resetColors()
                        } label: {
                            Label("Reset", systemImage: "arrow.counterclockwise")
                        }
                        .help("Black on white")
                    }
                    .controlSize(.small)
                }

                section("Tools") {
                    LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 6), count: 4), spacing: 6) {
                        ForEach(Tool.allCases) { tool in
                            ToolButton(tool: tool, selected: state.tool == tool) { state.tool = tool }
                        }
                    }
                    Text(state.tool.hint)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.top, 2)
                }

                if state.tool.usesSize {
                    section("Size") {
                        ForEach(0..<ToolSizePresets.count, id: \.self) { slot in
                            sizeRow(slot: slot)
                        }
                        Text("\(state.tool.sizeLabel). Press ` to switch to the next size, or click a number.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }

                if state.tool == .pencil {
                    section("Pencil") {
                        Toggle("Don't draw over boundary color", isOn: $state.pencilProtectsBoundary)
                            .help("Pixels of the boundary color are left untouched by the pencil.")
                        Toggle("Don't draw over background color", isOn: $state.pencilProtectsBackground)
                            .help("Pixels of the background color are left untouched by the pencil.")
                        Text("Protected pixels keep their color when the pencil passes over them.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .toggleStyle(.checkbox)
                    .controlSize(.small)
                }
            }
            .padding(14)
        }
    }

    /// One size preset: a number button that makes it the active preset, its slider and the value.
    /// Dragging a slider also activates that preset, so what you just set is what you draw with.
    private func sizeRow(slot: Int) -> some View {
        let active = state.activeSizeSlot(for: state.tool) == slot
        return HStack(spacing: 8) {
            Button {
                state.setActiveSizeSlot(slot, for: state.tool)
            } label: {
                Text("\(slot + 1)")
                    .font(.system(size: 11, weight: .semibold).monospacedDigit())
                    .frame(width: 20, height: 20)
                    .background(Circle().fill(active ? Color.accentColor : Color.primary.opacity(0.07)))
                    .foregroundStyle(active ? Color.white : Color.primary)
                    .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .help(active ? "Size \(slot + 1) is in use" : "Use size \(slot + 1)")
            Slider(value: sizeBinding(slot: slot), in: 1...Double(state.maxSize), step: 1)
            Text("\(state.size(for: state.tool, slot: slot)) px")
                .font(.callout.monospacedDigit())
                .foregroundStyle(active ? Color.primary : Color.secondary)
                .frame(width: 44, alignment: .trailing)
        }
    }

    private func sizeBinding(slot: Int) -> Binding<Double> {
        Binding(
            get: { Double(state.size(for: state.tool, slot: slot)) },
            set: {
                state.setSize(Int($0.rounded()), for: state.tool, slot: slot)
                state.setActiveSizeSlot(slot, for: state.tool)
            }
        )
    }

    @ViewBuilder
    private func section<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title.uppercased())
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)
                .kerning(0.5)
            content()
        }
    }

    private func colorRow(label: String, color: RGBA, hint: String) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(label).font(.caption.weight(.medium))
            Text(hint)
                .font(.caption2)
                .foregroundStyle(.secondary)
        }
    }
}

struct ToolButton: View {
    let tool: Tool
    let selected: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            VStack(spacing: 3) {
                Image(nsImage: tool.glyph(pointSize: 15, weight: .medium))
                    .renderingMode(.template)
                    .frame(height: 18)
                Text(tool.name)
                    .font(.system(size: 9))
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
            }
            .frame(maxWidth: .infinity)
            .frame(height: 44)
            .overlay(alignment: .topTrailing) {
                Text("\(tool.number)")
                    .font(.system(size: 8, weight: .medium).monospacedDigit())
                    .opacity(0.55)
                    .padding(.top, 3)
                    .padding(.trailing, 5)
            }
            .background(
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .fill(selected ? Color.accentColor : Color.primary.opacity(0.07))
            )
            .foregroundStyle(selected ? Color.white : Color.primary)
            .contentShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
        }
        .buttonStyle(.plain)
        .help("\(tool.name) (\(tool.shortcut) or \(tool.number))")
    }
}

/// Overlapping primary/secondary wells, like classic paint apps.
struct ColorWellsView: View {
    @ObservedObject var state: EditorState

    var body: some View {
        ZStack(alignment: .topLeading) {
            ColorSwatch(color: state.secondary)
                .offset(x: 20, y: 20)
                .onTapGesture { state.openColorPanel(for: .secondary) }
                .help("Secondary color (right button). Click to edit.")
            ColorSwatch(color: state.primary)
                .onTapGesture { state.openColorPanel(for: .primary) }
                .help("Primary color (left button). Click to edit.")
        }
        .frame(width: 58, height: 58, alignment: .topLeading)
        .help("Press Tab to swap the primary and secondary colors.")
    }
}

/// The boundary color well, shown in the row below the primary/secondary wells.
struct BoundaryWellView: View {
    @ObservedObject var state: EditorState

    var body: some View {
        ColorSwatch(color: state.boundary)
            .onTapGesture { state.openColorPanel(for: .boundary) }
            .help("Boundary color (double-click a palette swatch). Click to edit.")
    }
}

/// The background color well, shown next to the boundary well.
struct BackgroundWellView: View {
    @ObservedObject var state: EditorState

    var body: some View {
        ColorSwatch(color: state.background)
            .onTapGesture { state.openColorPanel(for: .background) }
            .help("Background color (Option-click a palette swatch). Click to edit.")
    }
}

struct ColorSwatch: View {
    let color: RGBA

    var body: some View {
        ZStack {
            CheckerboardView()
            RoundedRectangle(cornerRadius: 6, style: .continuous).fill(color.swiftUIColor)
        }
        .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 6, style: .continuous).strokeBorder(Color.primary.opacity(0.25), lineWidth: 1))
        .frame(width: 38, height: 38)
        .shadow(color: .black.opacity(0.18), radius: 1.5, y: 1)
    }
}

struct CheckerboardView: View {
    var body: some View {
        Canvas { ctx, size in
            let s: CGFloat = 6
            var y: CGFloat = 0
            var row = 0
            while y < size.height {
                var x: CGFloat = 0
                var col = 0
                while x < size.width {
                    let shade = (row + col) % 2 == 0 ? 1.0 : 0.85
                    ctx.fill(Path(CGRect(x: x, y: y, width: s, height: s)), with: .color(Color(white: shade)))
                    x += s; col += 1
                }
                y += s; row += 1
            }
        }
    }
}

// MARK: - Palette (AppKit for right-click support)

final class PaletteNSView: NSView {
    static let columns = 12
    static let rows = 4
    static let cell: CGFloat = 15
    static let gap: CGFloat = 3.6
    static var preferredSize: NSSize {
        NSSize(width: CGFloat(columns) * cell + CGFloat(columns - 1) * gap,
               height: CGFloat(rows) * cell + CGFloat(rows - 1) * gap)
    }

    weak var state: EditorState?

    override var isFlipped: Bool { true }
    override var intrinsicContentSize: NSSize { PaletteNSView.preferredSize }

    private func rect(for index: Int) -> NSRect {
        let col = index % PaletteNSView.columns, row = index / PaletteNSView.columns
        let c = PaletteNSView.cell, g = PaletteNSView.gap
        return NSRect(x: CGFloat(col) * (c + g), y: CGFloat(row) * (c + g), width: c, height: c)
    }

    override func draw(_ dirtyRect: NSRect) {
        for (i, color) in EditorState.palette.enumerated() {
            let r = rect(for: i)
            let path = NSBezierPath(roundedRect: r, xRadius: 3, yRadius: 3)
            color.nsColor.setFill()
            path.fill()
            NSColor.black.withAlphaComponent(0.18).setStroke()
            path.lineWidth = 1
            NSBezierPath(roundedRect: r.insetBy(dx: 0.5, dy: 0.5), xRadius: 3, yRadius: 3).stroke()
            if let s = state {
                if color == s.primary {
                    let ring = NSBezierPath(roundedRect: r.insetBy(dx: -2, dy: -2), xRadius: 5, yRadius: 5)
                    ring.lineWidth = 2
                    NSColor.controlAccentColor.setStroke()
                    ring.stroke()
                }
                let contrast = (Int(color.r) + Int(color.g) + Int(color.b) > 600) ? NSColor.black : NSColor.white
                if color == s.secondary {
                    let ring = NSBezierPath(roundedRect: r.insetBy(dx: 2.5, dy: 2.5), xRadius: 2, yRadius: 2)
                    ring.lineWidth = 1.5
                    contrast.withAlphaComponent(0.8).setStroke()
                    ring.setLineDash([2, 2], count: 2, phase: 0)
                    ring.stroke()
                }
                if color == s.boundary {
                    // Small solid dot in the bottom-right corner marks the boundary color.
                    let d: CGFloat = 4
                    let dot = NSBezierPath(ovalIn: NSRect(x: r.maxX - d - 2, y: r.maxY - d - 2, width: d, height: d))
                    contrast.withAlphaComponent(0.9).setFill()
                    dot.fill()
                }
                if color == s.background {
                    // Small hollow ring in the top-left corner marks the background color.
                    let d: CGFloat = 4
                    let ring = NSBezierPath(ovalIn: NSRect(x: r.minX + 2, y: r.minY + 2, width: d, height: d))
                    ring.lineWidth = 1.2
                    contrast.withAlphaComponent(0.9).setStroke()
                    ring.stroke()
                }
            }
        }
    }

    private func color(at p: NSPoint) -> RGBA? {
        for i in EditorState.palette.indices where rect(for: i).contains(p) { return EditorState.palette[i] }
        return nil
    }

    /// Primary color before the first click of a possible double-click, restored when the
    /// second click turns out to be a boundary-color selection.
    private var primaryBeforeClick: RGBA?

    override func mouseDown(with event: NSEvent) {
        guard let state, let c = color(at: convert(event.locationInWindow, from: nil)) else { return }
        if event.modifierFlags.contains(.option) {
            // Option-click picks the background color and leaves the primary alone.
            state.background = c
        } else if event.clickCount == 2 {
            // Double-click picks the boundary color and undoes the primary change of the first click.
            if let previous = primaryBeforeClick { state.primary = previous }
            state.boundary = c
        } else {
            primaryBeforeClick = state.primary
            state.primary = c
        }
    }

    override func rightMouseDown(with event: NSEvent) {
        if let c = color(at: convert(event.locationInWindow, from: nil)) { state?.secondary = c }
    }

    override func menu(for event: NSEvent) -> NSMenu? { nil }
}

struct PaletteView: NSViewRepresentable {
    @ObservedObject var state: EditorState

    func makeNSView(context: Context) -> PaletteNSView {
        let v = PaletteNSView()
        v.state = state
        return v
    }

    func updateNSView(_ nsView: PaletteNSView, context: Context) {
        nsView.state = state
        nsView.needsDisplay = true
    }
}

// MARK: - Status bar

struct StatusBarView: View {
    @ObservedObject var state: EditorState
    @ObservedObject var status: StatusState
    var zoomStep: (Int) -> Void

    var body: some View {
        HStack(spacing: 14) {
            if let s = status.selection {
                Label("\(s.width) × \(s.height) at \(s.x), \(s.y)", systemImage: "rectangle.dashed")
            }
            Spacer()
            Label("\(status.imageWidth) × \(status.imageHeight) px", systemImage: "photo")
            Divider().frame(height: 12)
            Label(cursorText, systemImage: "cursorarrow")
                .frame(minWidth: 90, alignment: .leading)
            Divider().frame(height: 12)
            Button { zoomStep(-1) } label: { Image(systemName: "minus.magnifyingglass") }
                .buttonStyle(.borderless)
            Slider(value: zoomBinding, in: log(Double(EditorState.minZoom))...log(Double(EditorState.maxZoom)))
                .frame(width: 110)
            Button { zoomStep(1) } label: { Image(systemName: "plus.magnifyingglass") }
                .buttonStyle(.borderless)
            Text(zoomText)
                .frame(width: 48, alignment: .trailing)
        }
        .font(.system(size: 11).monospacedDigit())
        .foregroundStyle(.secondary)
        .padding(.horizontal, 12)
        .frame(height: 28)
        .background(.bar)
    }

    private var cursorText: String {
        if let h = status.hover { return "\(h.x), \(h.y)" }
        return "–"
    }

    private var zoomText: String {
        "\(Int((state.zoom * 100).rounded()))%"
    }

    private var zoomBinding: Binding<Double> {
        Binding(
            get: { log(Double(state.zoom)) },
            set: { state.zoom = EditorState.clampZoom(CGFloat(exp($0))) }
        )
    }
}
