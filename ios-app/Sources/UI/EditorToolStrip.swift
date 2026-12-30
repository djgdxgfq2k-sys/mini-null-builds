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
    /// The options popover of this slot: the shapes slot shows the snap settings of "Formen zeichnen".
    var optionsKind: EditorTool { self == .shapes ? .shapes : tool }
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
    var hasOptions: Bool { ![.elements, .text].contains(self) }
    /// Tools without a third row mark their popover with a chevron in the widened pill.
    var showsChevron: Bool { self == .lasso || self == .laser }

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
    var pitch: CGFloat
    var dismissPopovers: () -> Void
    /// Closes whatever is open and runs the action once it is gone.
    var openPopover: (@escaping () -> Void) -> Void
    var openMath: () -> Void
    var removeAllTapes: () -> Void

    private struct Slot {
        let label: String
        let selected: Bool
        /// Identifies the slot's popover in `optionsTool`.
        let tool: EditorTool
        let optionsKind: EditorTool
        let hasOptions: Bool
        let chevron: Bool
    }
    private struct ExtraTool {
        let tool: EditorTool
        let asset: String
        let label: String
        let colorLayer: String?
    }

    var body: some View {
        HStack(spacing: 0) {
            ForEach(ToolStripItem.visible(settings)) { item in
                itemSlot(item)
            }
            if let extra { extraSlot(extra).transition(.opacity.combined(with: .scale(scale: 0.9))) }
        }
    }

    private func itemSlot(_ item: ToolStripItem) -> some View {
        let selected = item.isSelected(settings)
        let info = Slot(label: item.label, selected: selected, tool: item.tool, optionsKind: item.optionsKind,
                        hasOptions: item.hasOptions, chevron: item.showsChevron && selected)
        return slot(info, select: { item.select(in: &settings) }) {
            artwork(item.asset(settings), selected: selected, layer: item.colorLayer(settings), color: settings.color)
        }
    }

    /// A tool picked from "Weitere Werkzeuge" shows here while it is active.
    private var extra: ExtraTool? {
        switch settings.tool {
        case .hand: return ExtraTool(tool: .hand, asset: "newToolbar/selection", label: EditorTool.hand.label, colorLayer: nil)
        case .pencil: return ExtraTool(tool: .pencil, asset: "newToolbar/writing_tools/tools/pencil", label: EditorTool.pencil.label, colorLayer: "_selected_color")
        case .shapes: return ExtraTool(tool: .shapes, asset: "newToolbar/pen_shapes", label: EditorChromeLabels.drawShape, colorLayer: nil)
        case .marker where settings.tape: return ExtraTool(tool: .marker, asset: "newToolbar/writing_tools/tools/tape", label: EditorChromeLabels.tape, colorLayer: "_selected_color")
        default: return nil
        }
    }

    private func extraSlot(_ extra: ExtraTool) -> some View {
        let info = Slot(label: extra.label, selected: true, tool: extra.tool, optionsKind: extra.tool,
                        hasOptions: extra.tool != .hand, chevron: false)
        let color = extra.tool == .marker ? settings.tapeColor : settings.color
        return slot(info, select: {}) {
            artwork(extra.asset, selected: true, layer: extra.colorLayer, color: color)
        }
    }

    private static let activeInk = Color(referenceHex: "#1D1B1B")

    @ViewBuilder private func artwork(_ asset: String, selected: Bool, layer: String?, color: String) -> some View {
        if !selected {
            OriginalIcon(name: asset, size: 24).foregroundStyle(.white)
        } else if let layer {
            WritingToolIcon(base: asset, selected: true, color: color, colorLayer: layer)
                .foregroundStyle(Self.activeInk)
        } else if OriginalAssets.image(asset + "_selected", in: OriginalAssets.toolbar) != nil {
            OriginalIcon(name: asset + "_selected", size: 24, original: true)
        } else {
            OriginalIcon(name: asset, size: 24).foregroundStyle(Self.activeInk)
        }
    }

    private func slot<Icon: View>(_ info: Slot, select: @escaping () -> Void, @ViewBuilder icon: () -> Icon) -> some View {
        Button { tap(info, select: select) } label: {
            slotLabel(info, icon: icon())
        }
        .buttonStyle(ToolbarPressStyle())
        .accessibilityLabel(info.label)
        .accessibilityAddTraits(info.selected ? .isSelected : [])
        .goodnotesPopover(isPresented: optionsShown(info), arrowEdge: popoverEdge) {
            ToolOptionsView(tool: info.optionsKind, settings: $settings, openMath: openMath,
                            removeAllTapes: info.tool == .marker && settings.tape ? removeAllTapes : nil)
        }
    }

    private func slotLabel<Icon: View>(_ info: Slot, icon: Icon) -> some View {
        HStack(spacing: 2) {
            icon
            if info.chevron {
                Image(systemName: "chevron.down").font(.system(size: 9, weight: .semibold))
                    .foregroundStyle(Self.activeInk.opacity(0.55))
                    .accessibilityHidden(true)
            }
        }
        .frame(width: info.chevron ? 46 : ReferenceLayout.selected, height: ReferenceLayout.selected)
        .background(info.selected ? Theme.activeTool : Color.clear, in: RoundedRectangle(cornerRadius: 11, style: .continuous))
        .frame(width: pitch, height: ReferenceLayout.button)
    }

    private func optionsShown(_ info: Slot) -> Binding<Bool> {
        Binding(get: { info.selected && info.hasOptions && optionsTool == info.tool },
                set: { if !$0 && optionsTool == info.tool { optionsTool = nil } })
    }

    private func tap(_ info: Slot, select: () -> Void) {
        switch ToolTap.resolve(selected: info.selected, hasOptions: info.hasOptions, optionsOpen: optionsTool == info.tool) {
        case .select:
            dismissPopovers()
            select()
        case .openOptions:
            openPopover { optionsTool = info.tool }
        case .closeOptions, .none:
            dismissPopovers()
        }
    }
}

/// Undo and redo. Observes the canvas itself, so a finished stroke redraws two buttons instead of the editor.
@MainActor struct UndoRedoCapsule: View {
    @ObservedObject var commands: CanvasCommands
    var body: some View {
        HStack(spacing: 0) {
            Button { commands.undo() } label: { OriginalIcon(name: "toolbar/tool_undo", size: 36).frame(width: 44, height: 45).opacity(commands.canUndo ? 1 : 0.42) }
                .disabled(!commands.canUndo).accessibilityLabel("Widerrufen")
            Button { commands.redo() } label: { OriginalIcon(name: "toolbar/tool_redo", size: 36).frame(width: 44, height: 45).opacity(commands.canRedo ? 1 : 0.42) }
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
    let pageIndicator = PageIndicatorState()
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
