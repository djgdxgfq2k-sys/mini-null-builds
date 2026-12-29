import SwiftUI

/// The tools in the middle of the blue toolbar, left to right.
enum ToolStripItem: String, CaseIterable, Identifiable {
    case fountainPen, ballpoint, highlighter, eraser, shapes, lasso, elements, text, laser
    var id: String { rawValue }

    var tool: EditorTool {
        switch self {
        case .fountainPen, .ballpoint: return .pen
        case .highlighter: return .marker
        case .eraser: return .eraser
        case .shapes: return .geometry
        case .lasso: return .lasso
        case .elements: return .elements
        case .text: return .text
        case .laser: return .laser
        }
    }
    var label: String {
        switch self {
        case .fountainPen: return PenStyle.fountain.rawValue
        case .ballpoint: return PenStyle.ballpoint.rawValue
        default: return tool.label
        }
    }
    func asset(_ settings: ToolSettings) -> String {
        switch self {
        case .fountainPen: return "newToolbar/writing_tools/tools/fountain_pen"
        case .ballpoint: return "newToolbar/writing_tools/tools/" + (settings.penStyle == .brush ? "brush_pen" : "ball_pen")
        case .highlighter: return "newToolbar/writing_tools/tools/highlighter"
        case .eraser: return "newToolbar/eraser/eraser_stroke"
        case .shapes: return "newToolbar/shapes"
        case .lasso: return settings.rectangularLasso ? "newToolbar/lasso/lasso_rectangular" : "newToolbar/lasso/lasso"
        case .elements: return "newToolbar/element"
        case .text: return "newToolbar/text"
        case .laser: return "newToolbar/laser_pointer"
        }
    }
    /// Layer that carries the current ink colour on the nib; nil for tools without ink.
    func colorLayer(_ settings: ToolSettings) -> String? {
        switch self {
        case .fountainPen, .ballpoint:
            return "_selected_color_" + (settings.strokePattern == .dashed ? "dashed" : (settings.strokePattern == .dotted ? "dotted" : "solid"))
        case .highlighter: return "_selected_color_" + (settings.straightHighlighter ? "straight" : "freehand")
        default: return nil
        }
    }
    func isSelected(_ settings: ToolSettings) -> Bool {
        guard settings.tool == tool else { return false }
        switch self {
        case .fountainPen: return settings.penStyle == .fountain
        case .ballpoint: return settings.penStyle != .fountain
        case .highlighter: return !settings.tape
        default: return true
        }
    }
    func select(in settings: inout ToolSettings) {
        switch self {
        case .fountainPen: settings.penStyle = .fountain
        case .ballpoint: if settings.penStyle == .fountain { settings.penStyle = .ballpoint }
        default: break
        }
        settings.tape = false
        settings.tool = tool
    }
    /// Tapping the active tool again opens its options, where it has any.
    var hasOptions: Bool { ![.shapes, .elements, .text].contains(self) }

    /// Respects "Werkzeugleiste anpassen".
    static func visible(_ settings: ToolSettings) -> [ToolStripItem] {
        allCases.filter { item in
            switch item {
            case .fountainPen, .ballpoint, .highlighter: return settings.toolbarTools.contains(.pen)
            case .elements: return !settings.hiddenToolbarItems.contains("elements")
            case .text: return !settings.hiddenToolbarItems.contains("text")
            default: return settings.toolbarTools.contains(item.tool)
            }
        }
    }
}

@MainActor struct EditorToolStrip: View {
    @Binding var settings: ToolSettings
    @Binding var optionsTool: EditorTool?
    var popoverEdge: Edge
    var dismissPopovers: () -> Void
    var openMath: () -> Void
    var removeAllTapes: () -> Void

    var body: some View {
        HStack(spacing: 0) {
            ForEach(ToolStripItem.visible(settings)) { item in
                let selected = item.isSelected(settings)
                slot(label: item.label, selected: selected, tool: item.tool, hasOptions: item.hasOptions) {
                    item.select(in: &settings)
                } icon: {
                    icon(item, selected: selected)
                }
            }
            if let extra { extraSlot(extra).transition(.opacity.combined(with: .scale(scale: 0.9))) }
        }
    }

    /// A tool picked from "Weitere Werkzeuge" shows here while it is active.
    private var extra: (tool: EditorTool, asset: String, label: String)? {
        switch settings.tool {
        case .hand: return (.hand, "newToolbar/selection", EditorTool.hand.label)
        case .pencil: return (.pencil, "newToolbar/writing_tools/tools/pencil", EditorTool.pencil.label)
        case .shapes: return (.shapes, "newToolbar/pen_shapes", EditorChromeLabels.drawShape)
        case .marker where settings.tape: return (.marker, "newToolbar/writing_tools/tools/tape", EditorChromeLabels.tape)
        default: return nil
        }
    }

    private func extraSlot(_ extra: (tool: EditorTool, asset: String, label: String)) -> some View {
        slot(label: extra.label, selected: true, tool: extra.tool, hasOptions: extra.tool != .hand, select: {}) {
            OriginalIcon(name: extra.asset, size: 24).foregroundStyle(Self.activeInk)
        }
    }

    private static let activeInk = Color(referenceHex: "#1D1B1B")

    @ViewBuilder private func icon(_ item: ToolStripItem, selected: Bool) -> some View {
        let asset = item.asset(settings)
        if !selected {
            OriginalIcon(name: asset, size: 24).foregroundStyle(.white)
        } else if let layer = item.colorLayer(settings) {
            ZStack {
                OriginalIcon(name: asset, size: 24).foregroundStyle(Self.activeInk)
                if OriginalAssets.image(asset + layer, in: OriginalAssets.toolbar) != nil {
                    OriginalIcon(name: asset + layer, size: 24).foregroundStyle(Color(hex: settings.color))
                }
            }
        } else if OriginalAssets.image(asset + "_selected", in: OriginalAssets.toolbar) != nil {
            OriginalIcon(name: asset + "_selected", size: 24, original: true)
        } else {
            OriginalIcon(name: asset, size: 24).foregroundStyle(Self.activeInk)
        }
    }

    private func slot<Icon: View>(label: String, selected: Bool, tool: EditorTool, hasOptions: Bool,
                                  select: @escaping () -> Void, @ViewBuilder icon: () -> Icon) -> some View {
        Button {
            let open = selected && hasOptions && optionsTool != tool
            dismissPopovers()
            if !selected { select() } else if open { optionsTool = tool }
        } label: {
            icon()
                .frame(width: 40, height: 34)
                .background(selected ? Color(hex: "#D8E6F8") : .clear, in: Capsule())
                .frame(width: 44, height: 44)
        }
        .buttonStyle(ToolbarPressStyle())
        .accessibilityLabel(label)
        .accessibilityAddTraits(selected ? .isSelected : [])
        .goodnotesPopover(isPresented: Binding(get: { selected && hasOptions && optionsTool == tool },
                                               set: { if !$0 && optionsTool == tool { optionsTool = nil } }), arrowEdge: popoverEdge) {
            ToolOptionsView(tool: tool, settings: $settings, openMath: openMath,
                            removeAllTapes: tool == .marker && settings.tape ? removeAllTapes : nil)
        }
    }
}

/// Undo and redo. Observes the canvas itself, so a finished stroke redraws two buttons instead of the editor.
@MainActor struct UndoRedoCapsule: View {
    @ObservedObject var commands: CanvasCommands
    var body: some View {
        HStack(spacing: 0) {
            Button { commands.undo() } label: { OriginalIcon(name: "toolbar/tool_undo", size: 24).frame(width: 44, height: 45).opacity(commands.canUndo ? 1 : 0.42) }
                .disabled(!commands.canUndo).accessibilityLabel("Widerrufen")
            Button { commands.redo() } label: { OriginalIcon(name: "toolbar/tool_redo", size: 24).frame(width: 44, height: 45).opacity(commands.canRedo ? 1 : 0.42) }
                .disabled(!commands.canRedo).accessibilityLabel("Wiederholen")
        }
        .buttonStyle(ToolbarPressStyle())
        .foregroundStyle(.white)
        .frame(width: ReferenceLayout.undoWidth, height: ReferenceLayout.floatingHeight)
    }
}

/// Owns what the canvas and the live assistant need without publishing anything: the editor keeps these objects
/// alive but is never re-rendered by them. Views that show their state observe them directly.
@MainActor final class EditorModels: ObservableObject {
    let commands = CanvasCommands()
    let companion = CompanionController()
    let studyTimer = StudyTimer()
}

/// The page canvas behind an equality check: chrome, popovers and live state can change around it without
/// `NotebookCanvas` being updated.
struct EditorCanvas: View, Equatable {
    struct Key: Equatable, @unchecked Sendable {
        var pages: [NotebookPage]
        var directory: URL
        var settings: ToolSettings
        var pageIndex: Int
        var isInfiniteWhiteboard: Bool
        var pullToAddPage: Bool
        var zoomVisible: Bool
        var zoomRect: CGRect
    }
    let key: Key
    let commands: CanvasCommands
    let zoom: ZoomState
    let pageIndex: Binding<Int>
    let addPage: () -> Void

    nonisolated static func == (a: EditorCanvas, b: EditorCanvas) -> Bool { a.key == b.key }

    var body: some View {
        NotebookCanvas(pages: key.pages, directory: key.directory, settings: key.settings, commands: commands,
                       pageIndex: pageIndex, zoomState: zoom, isInfiniteWhiteboard: key.isInfiniteWhiteboard,
                       onPullToAddPage: key.pullToAddPage ? addPage : nil)
    }
}

/// Overlays with their own clock or drag state (timer, ruler).
@MainActor struct StudyTimerOverlay: View {
    @ObservedObject var timer: StudyTimer
    let bottomInset: CGFloat
    var body: some View {
        ZStack { if timer.visible { StudyTimerPill(timer: timer).padding(.bottom, bottomInset) } }
            .animation(.spring(response: 0.35, dampingFraction: 0.85), value: timer.visible)
    }
}
@MainActor struct RulerHost: View {
    @ObservedObject var state: RulerState
    var body: some View {
        ZStack { if state.visible { RulerOverlay(state: state) } }
            .animation(.easeInOut(duration: 0.2), value: state.visible)
    }
}
