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
                    RGBInputView(state: state)
                    PaletteView(state: state)
                        .frame(height: PaletteNSView.preferredSize.height)
                    Text("Click a swatch for the primary color, right-click for the secondary.")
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
                        HStack(spacing: 8) {
                            Slider(value: sizeBinding, in: 1...Double(state.maxSize), step: 1)
                            Text("\(state.currentSize) px")
                                .font(.callout.monospacedDigit())
                                .frame(width: 44, alignment: .trailing)
                        }
                        Text(state.tool == .eraser ? "Eraser size" : "Pencil, line and rectangle thickness")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
            }
            .padding(14)
        }
    }

    private var sizeBinding: Binding<Double> {
        Binding(get: { Double(state.currentSize) }, set: { state.currentSize = Int($0.rounded()) })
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
            Text("\(color.hexString) · \(hint)")
                .font(.caption2.monospacedDigit())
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
                Image(systemName: tool.symbol)
                    .font(.system(size: 15, weight: .medium))
                    .frame(height: 18)
                Text(tool.name)
                    .font(.system(size: 9))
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

/// Numeric 0–255 entry for the channels of the primary or secondary color.
struct RGBInputView: View {
    @ObservedObject var state: EditorState
    @State private var target: ColorTarget = .primary

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Picker("", selection: $target) {
                Text("Primary").tag(ColorTarget.primary)
                Text("Secondary").tag(ColorTarget.secondary)
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .controlSize(.small)
            HStack(spacing: 6) {
                channelField("R", \.r)
                channelField("G", \.g)
                channelField("B", \.b)
                channelField("A", \.a)
            }
            Text("Type 0–255 per channel and press Return.")
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func channelField(_ label: String, _ channel: WritableKeyPath<RGBA, UInt8>) -> some View {
        HStack(spacing: 3) {
            Text(label)
                .font(.caption.weight(.medium))
                .foregroundStyle(.secondary)
            TextField("", value: binding(for: channel), format: .number)
                .textFieldStyle(.roundedBorder)
                .font(.callout.monospacedDigit())
                .multilineTextAlignment(.trailing)
                .frame(width: 42)
                .controlSize(.small)
                .help("\(label) channel, 0–255")
        }
    }

    /// Reads the channel from the selected color and writes it back clamped to 0–255.
    private func binding(for channel: WritableKeyPath<RGBA, UInt8>) -> Binding<Int> {
        Binding(
            get: { Int(state.color(for: target)[keyPath: channel]) },
            set: { value in
                var c = state.color(for: target)
                c[keyPath: channel] = UInt8(clamping: max(0, min(255, value)))
                state.setColor(c, for: target)
            }
        )
    }
}

/// Overlapping primary/secondary wells with a swap button, like classic paint apps.
struct ColorWellsView: View {
    @ObservedObject var state: EditorState

    var body: some View {
        VStack(spacing: 4) {
            ZStack(alignment: .topLeading) {
                swatch(state.secondary)
                    .offset(x: 20, y: 20)
                    .onTapGesture { state.openColorPanel(for: .secondary) }
                    .help("Secondary color (right button). Click to edit.")
                swatch(state.primary)
                    .onTapGesture { state.openColorPanel(for: .primary) }
                    .help("Primary color (left button). Click to edit.")
            }
            .frame(width: 58, height: 58, alignment: .topLeading)
            Button {
                state.swapColors()
            } label: {
                Image(systemName: "arrow.left.arrow.right")
                    .font(.system(size: 10, weight: .semibold))
            }
            .buttonStyle(.bordered)
            .controlSize(.mini)
            .help("Swap primary and secondary colors (X or Tab)")
        }
    }

    private func swatch(_ c: RGBA) -> some View {
        ZStack {
            CheckerboardView()
            RoundedRectangle(cornerRadius: 6, style: .continuous).fill(c.swiftUIColor)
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
                if color == s.secondary {
                    let ring = NSBezierPath(roundedRect: r.insetBy(dx: 2.5, dy: 2.5), xRadius: 2, yRadius: 2)
                    ring.lineWidth = 1.5
                    ((Int(color.r) + Int(color.g) + Int(color.b) > 600) ? NSColor.black : NSColor.white).withAlphaComponent(0.8).setStroke()
                    ring.setLineDash([2, 2], count: 2, phase: 0)
                    ring.stroke()
                }
            }
        }
    }

    private func color(at p: NSPoint) -> RGBA? {
        for i in EditorState.palette.indices where rect(for: i).contains(p) { return EditorState.palette[i] }
        return nil
    }

    override func mouseDown(with event: NSEvent) {
        if let c = color(at: convert(event.locationInWindow, from: nil)) { state?.primary = c }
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
            Label(cursorText, systemImage: "cursorarrow")
                .frame(minWidth: 110, alignment: .leading)
            if let s = status.selection {
                Label("\(s.width) × \(s.height) at \(s.x), \(s.y)", systemImage: "rectangle.dashed")
            }
            Spacer()
            Label("\(status.imageWidth) × \(status.imageHeight) px", systemImage: "photo")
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
