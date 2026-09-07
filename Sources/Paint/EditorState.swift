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

    static let palette: [RGBA] = [
        0x000000, 0x7F7F7F, 0x880015, 0xED1C24, 0xFF7F27, 0xFFF200, 0x22B14C, 0x00A2E8,
        0xFFFFFF, 0xC3C3C3, 0xB97A57, 0xFFAEC9, 0xFFC90E, 0xEFE4B0, 0xB5E61D, 0x99D9EA,
        0x3F48CC, 0xA349A4, 0x1B1464, 0x0B6623, 0x8B4513, 0xFF00FF, 0x00FFFF, 0x00FF00,
        0x7092BE, 0xC8BFE7, 0xFF0000, 0x0000FF, 0xFFA500, 0x800080, 0xD2691E, 0x2F4F4F,
        0x3D3D3D, 0xE6E6E6, 0xFFDAB9, 0xF5DEB3, 0xFFE4E1, 0xADD8E6, 0x98FB98, 0xDDA0DD,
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
