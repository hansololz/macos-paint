import AppKit
import Combine
import SwiftUI

enum Tool: String, CaseIterable, Identifiable {
    case pencil, eraser, fill, eyedropper, line, rectangle, select

    var id: String { rawValue }

    var name: String {
        switch self {
        case .pencil: return "Pencil"
        case .eraser: return "Eraser"
        case .fill: return "Fill"
        case .eyedropper: return "Picker"
        case .line: return "Line"
        case .rectangle: return "Rect"
        case .select: return "Select"
        }
    }

    var symbol: String {
        switch self {
        case .pencil: return "pencil"
        case .eraser: return "eraser.fill"
        case .fill: return Tool.bucketSymbol
        case .eyedropper: return "eyedropper"
        case .line: return "line.diagonal"
        case .rectangle: return "rectangle"
        case .select: return "rectangle.dashed"
        }
    }

    /// The classic paint bucket arrived with SF Symbols 7; fall back to a drop on older systems.
    static let bucketSymbol: String = {
        NSImage(systemSymbolName: "paint.bucket.classic", accessibilityDescription: nil) != nil ? "paint.bucket.classic" : "drop.fill"
    }()

    var shortcut: String {
        switch self {
        case .pencil: return "P"
        case .eraser: return "E"
        case .fill: return "F"
        case .eyedropper: return "I"
        case .line: return "L"
        case .rectangle: return "R"
        case .select: return "S"
        }
    }

    var hint: String {
        switch self {
        case .pencil: return "Hard-edged square pencil, 1 px by default. Left button paints the primary color, right button the secondary."
        case .eraser: return "Left button paints over with the secondary color. Right button replaces only pixels of the primary color with the secondary color."
        case .fill: return "Fills the connected area of identical color. Left button uses the primary color, right button the secondary."
        case .eyedropper: return "Picks the color under the cursor. Left button sets the primary color, right button the secondary."
        case .line: return "Drag to draw a straight line. Left button uses the primary color, right button the secondary."
        case .rectangle: return "Drag to draw a rectangle outline. Left button uses the primary color, right button the secondary."
        case .select: return "Drag to select pixels. Drag inside a selection to move it. Use ⌘C, ⌘X, ⌘V and Delete."
        }
    }

    var usesSize: Bool {
        switch self {
        case .pencil, .eraser, .line, .rectangle: return true
        default: return false
        }
    }

    /// 1-based position in the tool list; typing the digit selects the tool.
    var number: Int { (Tool.allCases.firstIndex(of: self) ?? 0) + 1 }

    static func from(shortcut key: String) -> Tool? {
        allCases.first { $0.shortcut.lowercased() == key.lowercased() }
    }
}

enum ColorTarget { case primary, secondary }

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

    /// 12 columns (grays, then 11 hues red → magenta), 4 rows: dark, base, light, pale.
    static let palette: [RGBA] = [
        0x000000, 0x7E0707, 0x7E3E07, 0x7E6E07, 0x427E07, 0x077E1E, 0x077E6A, 0x075E7E, 0x072A7E, 0x2A077E, 0x66077E, 0x7E0752,
        0x595959, 0xDF0C0C, 0xDF6E0C, 0xDFC30C, 0x75DF0C, 0x0CDF36, 0x0CDFBC, 0x0CA7DF, 0x0C4BDF, 0x4B0CDF, 0xB50CDF, 0xDF0C91,
        0xB8B8B8, 0xF65151, 0xF69E51, 0xF6E051, 0xA3F651, 0x51F672, 0x51F6DA, 0x51CAF6, 0x5182F6, 0x8251F6, 0xD551F6, 0xF651B9,
        0xFFFFFF, 0xF8AFAF, 0xF8D1AF, 0xF8EFAF, 0xD4F8AF, 0xAFF8BE, 0xAFF8EC, 0xAFE5F8, 0xAFC5F8, 0xC5AFF8, 0xEAAFF8, 0xF8AFDD,
    ].map { RGBA(hex: $0) }

    @Published var tool: Tool = .pencil
    @Published var primary: RGBA = .black
    @Published var secondary: RGBA = .white
    @Published var brushSize: Int = 1
    @Published var eraserSize: Int = 10
    @Published var zoom: CGFloat = 1
    @Published var showGrid: Bool = false

    private lazy var colorPanelBridge = ColorPanelBridge(state: self)

    static let maxPencilSize = 64
    static let maxEraserSize = 500

    var maxSize: Int { tool == .eraser ? EditorState.maxEraserSize : EditorState.maxPencilSize }

    var currentSize: Int {
        get { tool == .eraser ? eraserSize : brushSize }
        set {
            let v = max(1, min(maxSize, newValue))
            if tool == .eraser { eraserSize = v } else { brushSize = v }
        }
    }

    func swapColors() {
        let p = primary
        primary = secondary
        secondary = p
    }

    func resetColors() {
        primary = .black
        secondary = .white
    }

    func setColor(_ color: RGBA, for target: ColorTarget) {
        switch target {
        case .primary: primary = color
        case .secondary: secondary = color
        }
    }

    func color(for target: ColorTarget) -> RGBA {
        target == .primary ? primary : secondary
    }

    func openColorPanel(for target: ColorTarget) {
        colorPanelBridge.open(for: target)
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

/// Routes the system color panel to a primary/secondary slot of an EditorState.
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
        panel.title = target == .primary ? "Primary Color" : "Secondary Color"
        panel.orderFront(nil)
    }

    @objc private func colorChanged(_ sender: NSColorPanel) {
        state?.setColor(RGBA(nsColor: sender.color), for: target)
    }
}

extension RGBA {
    var swiftUIColor: Color { Color(nsColor: nsColor) }
}
