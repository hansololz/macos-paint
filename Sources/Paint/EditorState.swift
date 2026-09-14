import AppKit
import Combine
import SwiftUI

enum Tool: String, CaseIterable, Identifiable {
    case pencil, fill, eraser, eyedropper, doubleFill, doubleEraser, line, rectangle, select

    var id: String { rawValue }

    /// Tools kept out of the sidebar and off the keyboard for now. They still work when
    /// chosen programmatically (paste and Select All switch to `.select`).
    static let hidden: Set<Tool> = [.line, .rectangle, .select]

    /// The tools the user can pick, in sidebar order.
    static let visible: [Tool] = allCases.filter { !hidden.contains($0) }

    var isHidden: Bool { Tool.hidden.contains(self) }

    var name: String {
        switch self {
        case .pencil: return "Pencil"
        case .eraser: return "Eraser"
        case .doubleEraser: return "Double Eraser"
        case .fill: return "Fill"
        case .eyedropper: return "Picker"
        case .doubleFill: return "Double Fill"
        case .line: return "Line"
        case .rectangle: return "Rect"
        case .select: return "Select"
        }
    }

    var symbol: String {
        switch self {
        case .pencil: return "pencil"
        case .eraser: return "eraser.fill"
        case .doubleEraser: return "eraser.fill" // composed into two erasers by Tool.glyph
        case .fill: return "drop.fill"
        case .eyedropper: return "eyedropper"
        case .doubleFill: return "drop.fill" // composed into two droplets by Tool.glyph
        case .line: return "line.diagonal"
        case .rectangle: return "rectangle"
        case .select: return "rectangle.dashed"
        }
    }

    var shortcut: String {
        switch self {
        case .pencil: return "P"
        case .eraser: return "X"
        case .doubleEraser: return "Z"
        case .fill: return "G"
        case .eyedropper: return "I"
        case .doubleFill: return "B"
        case .line: return "L"
        case .rectangle: return "R"
        case .select: return "M"
        }
    }

    var hint: String {
        switch self {
        case .pencil: return "Hard-edged square pencil, 1 px by default. Left button paints the primary color, right button the secondary. The toggles below keep it from painting over the boundary or background color."
        case .eraser: return "Left button paints over with the secondary color. Right button replaces only pixels of the primary color with the secondary color."
        case .doubleEraser: return "Replaces every pixel it passes over, except those of the boundary or background color. Left button paints the primary color, right button the secondary."
        case .fill: return "Fills the connected area of identical color. Left button uses the primary color, right button the secondary."
        case .eyedropper: return "Picks the color under the cursor, then returns to the previous tool. Left button sets the primary color, right button the secondary."
        case .doubleFill: return "Fills every connected pixel, whatever its color, until the boundary color is reached. Left button uses the primary color, right button the secondary. Double-click a swatch to set the boundary color."
        case .line: return "Drag to draw a straight line. Left button uses the primary color, right button the secondary."
        case .rectangle: return "Drag to draw a rectangle outline. Left button uses the primary color, right button the secondary."
        case .select: return "Drag to select pixels. Drag inside a selection to move it. Use ⌘C, ⌘X, ⌘V and Delete."
        }
    }

    var usesSize: Bool {
        switch self {
        case .pencil, .eraser, .doubleEraser, .line, .rectangle: return true
        default: return false
        }
    }

    /// Size the tool starts with before the user changes it.
    private var isEraser: Bool { self == .eraser || self == .doubleEraser }

    var defaultSize: Int { isEraser ? 10 : 1 }

    /// The three size presets a tool starts with; the first is the tool's default size.
    var defaultSizePresets: [Int] { isEraser ? [10, 25, 50] : [1, 4, 16] }

    var maxSize: Int { isEraser ? EditorState.maxEraserSize : EditorState.maxPencilSize }

    /// Label shown under the size slider.
    var sizeLabel: String {
        switch self {
        case .line: return "Line thickness"
        case .rectangle: return "Rectangle outline thickness"
        default: return "\(name) size"
        }
    }

    /// 1-based position in the visible tool list; typing the digit selects the tool.
    /// Hidden tools keep their position in the full list.
    var number: Int { ((Tool.visible.firstIndex(of: self) ?? Tool.allCases.firstIndex(of: self)) ?? 0) + 1 }

    /// The visible tool the digit key selects, if any.
    static func from(number n: Int) -> Tool? {
        visible.indices.contains(n - 1) ? visible[n - 1] : nil
    }

    static func from(shortcut key: String) -> Tool? {
        visible.first { $0.shortcut.lowercased() == key.lowercased() }
    }
}

enum ColorTarget: String, CaseIterable { case primary, secondary, boundary, background }

/// The three size presets of one tool plus which of them is in use. The presets are
/// edited with the sidebar sliders and cycled with the ` key.
struct ToolSizePresets: Equatable {
    static let count = 3

    /// Exactly `count` sizes, each already clamped to the tool's range.
    var sizes: [Int]
    /// Index into `sizes` of the preset currently drawn with.
    var active: Int

    var current: Int {
        get { sizes[active] }
        set { sizes[active] = newValue }
    }
}

/// Per-document editing state shared between the canvas, sidebar and status bar.
final class EditorState: ObservableObject {
    static let minZoom: CGFloat = 0.1
    static let maxZoom: CGFloat = 64
    /// Each zoom step changes the magnification by 10%.
    static let zoomStepFactor: CGFloat = 1.1

    static func clampZoom(_ z: CGFloat) -> CGFloat {
        let c = max(minZoom, min(maxZoom, z))
        return (c * 10000).rounded() / 10000
    }

    /// 12 columns (grays, then 11 hues red → magenta), 4 rows: dark, vivid, muted, soft.
    static let palette: [RGBA] = [
        0x000000, 0x751515, 0x754215, 0x756815, 0x457515, 0x157528, 0x157565, 0x155B75, 0x153275, 0x321575, 0x621575, 0x751552,
        0x595959, 0xF20D0D, 0xF2780D, 0xF2D40D, 0x80F20D, 0x0DF23B, 0x0DF2CC, 0x0DB5F2, 0x0D52F2, 0x520DF2, 0xC40DF2, 0xF20D9E,
        0xADADAD, 0xB96464, 0xB98C64, 0xB9AE64, 0x8FB964, 0x64B975, 0x64B9AB, 0x64A3B9, 0x647EB9, 0x7E64B9, 0xA864B9, 0xB9649A,
        0xFFFFFF, 0xE6B3B3, 0xE6CAB3, 0xE6DFB3, 0xCCE6B3, 0xB3E6BD, 0xB3E6DD, 0xB3D8E6, 0xB3C2E6, 0xC2B3E6, 0xDBB3E6, 0xE6B3D3,
    ].map { RGBA(hex: $0) }

    @Published var tool: Tool = .pencil {
        didSet {
            if tool == .eyedropper, oldValue != .eyedropper { toolBeforeEyedropper = oldValue }
        }
    }
    /// The tool that was active when the eyedropper was chosen; restored after a pick.
    private(set) var toolBeforeEyedropper: Tool = .pencil
    /// The four color slots are persisted to `defaults` when set.
    @Published var primary: RGBA { didSet { saveColors() } }
    @Published var secondary: RGBA { didSet { saveColors() } }
    /// Boundary color, chosen by double-clicking a palette swatch.
    @Published var boundary: RGBA { didSet { saveColors() } }
    /// Background color, chosen by Option-clicking a palette swatch.
    @Published var background: RGBA { didSet { saveColors() } }
    /// Every size-using tool keeps its own three size presets and active preset.
    /// Persisted to `defaults` when set.
    @Published private(set) var toolSizes: [Tool: ToolSizePresets] {
        didSet { defaults?.toolSizePresets = toolSizes }
    }
    /// When set, the pencil leaves pixels of the boundary color untouched.
    @Published var pencilProtectsBoundary: Bool {
        didSet { defaults?.pencilProtectsBoundary = pencilProtectsBoundary }
    }
    /// When set, the pencil leaves pixels of the background color untouched.
    @Published var pencilProtectsBackground: Bool {
        didSet { defaults?.pencilProtectsBackground = pencilProtectsBackground }
    }
    @Published var zoom: CGFloat = 1
    @Published var showGrid: Bool = true

    private let defaults: UserDefaults?
    private lazy var colorPanelBridge = ColorPanelBridge(state: self)

    static let maxPencilSize = 64
    static let maxEraserSize = 500

    /// `defaults` stores the tool sizes between launches; pass nil to keep them in memory only.
    /// The self-test runs against the standard defaults, so it never persists.
    init(defaults: UserDefaults? = ProcessInfo.processInfo.environment["PAINT_SELFTEST"] == nil ? .standard : nil) {
        self.defaults = defaults
        var sizes: [Tool: ToolSizePresets] = [:]
        let saved = defaults?.toolSizePresets ?? [:]
        // Sizes saved by versions with a single size per tool become the first preset.
        let legacy = defaults?.toolSizes ?? [:]
        for tool in Tool.allCases where tool.usesSize {
            var presets = tool.defaultSizePresets
            if let s = saved[tool] {
                for i in presets.indices where i < s.sizes.count { presets[i] = s.sizes[i] }
            } else if let single = legacy[tool] {
                presets[0] = single
            }
            let active = saved[tool]?.active ?? 0
            sizes[tool] = ToolSizePresets(sizes: presets.map { max(1, min(tool.maxSize, $0)) },
                                          active: max(0, min(ToolSizePresets.count - 1, active)))
        }
        toolSizes = sizes
        pencilProtectsBoundary = defaults?.pencilProtectsBoundary ?? false
        pencilProtectsBackground = defaults?.pencilProtectsBackground ?? false
        let colors = defaults?.colors ?? [:]
        primary = colors[.primary] ?? .black
        secondary = colors[.secondary] ?? .white
        boundary = colors[.boundary] ?? .black
        background = colors[.background] ?? .white
    }

    private func saveColors() {
        defaults?.colors = [.primary: primary, .secondary: secondary, .boundary: boundary, .background: background]
    }

    /// Colors the pencil must not paint over, per the two pencil toggles.
    var pencilProtectedColors: [RGBA] {
        var colors: [RGBA] = []
        if pencilProtectsBoundary { colors.append(boundary) }
        if pencilProtectsBackground, !colors.contains(background) { colors.append(background) }
        return colors
    }

    var maxSize: Int { tool.maxSize }

    /// Size of the tool's active preset.
    func size(for tool: Tool) -> Int { toolSizes[tool]?.current ?? tool.defaultSize }

    /// Sets the size of the tool's active preset.
    func setSize(_ size: Int, for tool: Tool) {
        setSize(size, for: tool, slot: activeSizeSlot(for: tool))
    }

    /// Size of one of the tool's presets (`slot` is 0-based).
    func size(for tool: Tool, slot: Int) -> Int {
        guard let p = toolSizes[tool], p.sizes.indices.contains(slot) else { return tool.defaultSize }
        return p.sizes[slot]
    }

    func setSize(_ size: Int, for tool: Tool, slot: Int) {
        guard tool.usesSize, var p = toolSizes[tool], p.sizes.indices.contains(slot) else { return }
        p.sizes[slot] = max(1, min(tool.maxSize, size))
        toolSizes[tool] = p
    }

    /// Which of the tool's presets is in use (0-based).
    func activeSizeSlot(for tool: Tool) -> Int { toolSizes[tool]?.active ?? 0 }

    func setActiveSizeSlot(_ slot: Int, for tool: Tool) {
        guard tool.usesSize, var p = toolSizes[tool], p.sizes.indices.contains(slot) else { return }
        p.active = slot
        toolSizes[tool] = p
    }

    /// Steps the current tool to its next (or, with `forward` false, previous) size preset, wrapping around.
    func cycleSizeSlot(forward: Bool = true) {
        guard tool.usesSize else { return }
        let n = ToolSizePresets.count
        setActiveSizeSlot((activeSizeSlot(for: tool) + (forward ? 1 : n - 1)) % n, for: tool)
    }

    /// Size of the current tool.
    var currentSize: Int {
        get { size(for: tool) }
        set { setSize(newValue, for: tool) }
    }

    func swapColors() {
        let p = primary
        primary = secondary
        secondary = p
    }

    func resetColors() {
        primary = .black
        secondary = .white
        boundary = .black
        background = .white
    }

    func setColor(_ color: RGBA, for target: ColorTarget) {
        switch target {
        case .primary: primary = color
        case .secondary: secondary = color
        case .boundary: boundary = color
        case .background: background = color
        }
    }

    func color(for target: ColorTarget) -> RGBA {
        switch target {
        case .primary: return primary
        case .secondary: return secondary
        case .boundary: return boundary
        case .background: return background
        }
    }

    func openColorPanel(for target: ColorTarget) {
        colorPanelBridge.open(for: target)
    }

    /// After picking a color, switch back to the tool that was in use before the eyedropper.
    func returnFromEyedropper() {
        guard tool == .eyedropper else { return }
        tool = toolBeforeEyedropper
    }
}

/// High-churn values (cursor position etc.) kept separate so the sidebar doesn't
/// re-render on every mouse move.
final class StatusState: ObservableObject {
    @Published var hover: PixelPoint? = nil
    @Published var selection: PixelRect? = nil
    @Published var imageWidth: Int = 0
    @Published var imageHeight: Int = 0
}

/// Routes the system color panel to a primary/secondary/boundary/background slot of an EditorState.
final class ColorPanelBridge: NSObject {
    private weak var state: EditorState?
    private var target: ColorTarget = .primary

    init(state: EditorState) {
        self.state = state
    }

    func open(for target: ColorTarget) {
        guard let state else { return }
        self.target = target
        let panel = NSColorPanel.shared
        panel.showsAlpha = true
        panel.isContinuous = true
        panel.setTarget(self)
        panel.setAction(#selector(colorChanged(_:)))
        panel.color = state.color(for: target).nsColor
        switch target {
        case .primary: panel.title = "Primary Color"
        case .secondary: panel.title = "Secondary Color"
        case .boundary: panel.title = "Boundary Color"
        case .background: panel.title = "Background Color"
        }
        panel.orderFront(nil)
    }

    @objc private func colorChanged(_ sender: NSColorPanel) {
        state?.setColor(RGBA(nsColor: sender.color), for: target)
    }
}

extension RGBA {
    var swiftUIColor: Color { Color(nsColor: nsColor) }
}
