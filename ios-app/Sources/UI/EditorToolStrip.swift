import SwiftUI

/// The tool slots in the middle of the blue toolbar, left to right.
enum ToolStripItem: String, CaseIterable, Identifiable {
    case lasso, writing, eraser, shapes, laser
    var id: String { rawValue }

    /// Distance from the centre of the group; see `ToolbarLayout`.
    var offset: CGFloat {
        switch self {
        case .lasso: return -186.5
        case .writing: return -132
        case .eraser: return -82
        case .shapes: return -32
        case .laser: return 18
        }
    }
    func tool(_ settings: ToolSettings) -> EditorTool {
        switch self {
        case .lasso: return .lasso
        case .writing: return settings.writingTool
        case .eraser: return .eraser
        case .shapes: return .geometry
        case .laser: return .laser
        }
    }
    func label(_ settings: ToolSettings) -> String {
        guard self == .writing else { return tool(settings).label }
        switch settings.writingTool {
        case .pen: return settings.penStyle.rawValue
        case .marker: return settings.tape ? EditorChromeLabels.tape : EditorTool.marker.label
        case .shapes: return EditorChromeLabels.drawShape
        default: return settings.writingTool.label
        }
    }
    func asset(_ settings: ToolSettings) -> String {
        switch self {
        case .lasso: return "newToolbar/lasso/" + (settings.rectangularLasso ? "lasso_rectangular" : "lasso_freehand")
        case .writing: return "newToolbar/writing_tools/writing_tools"
        case .eraser: return "newToolbar/eraser/eraser_stroke"
        case .shapes: return "newToolbar/shapes"
        case .laser: return "newToolbar/laser_pointer"
        }
    }
    func isSelected(_ settings: ToolSettings) -> Bool {
        if self == .writing { return ToolSettings.writingTools.contains(settings.tool) }
        return settings.tool == tool(settings)
    }
    func select(in settings: inout ToolSettings) {
        settings.tool = tool(settings)
    }
    /// The options popover of this slot: the shapes slot shows the snap settings of "Formen zeichnen".
    func optionsKind(_ settings: ToolSettings) -> EditorTool { self == .shapes ? .shapes : tool(settings) }
    /// Tools without a third row mark their popover with a chevron in the widened pill.
    var showsChevron: Bool { self == .lasso || self == .laser }

    /// Respects "Werkzeugleiste anpassen". A hidden slot leaves its place empty.
    static func visible(_ settings: ToolSettings) -> [ToolStripItem] {
        allCases.filter { item in
            switch item {
            case .writing: return settings.toolbarTools.contains(.pen)
            case .lasso: return settings.toolbarTools.contains(.lasso)
            case .eraser: return settings.toolbarTools.contains(.eraser)
            case .shapes: return settings.toolbarTools.contains(.geometry)
            case .laser: return settings.toolbarTools.contains(.laser)
            }
        }
    }
    /// A tool picked in "Werkzeuge" takes over the laser slot while it is active.
    static func borrowedAsset(_ tool: EditorTool) -> String? {
        switch tool {
        case .text: return "newToolbar/text"
        case .elements: return "newToolbar/element"
        case .hand: return "newToolbar/selection"
        default: return nil
        }
    }
}

@MainActor struct EditorToolStrip: View {
    @Binding var settings: ToolSettings
    @Binding var optionsTool: EditorTool?
    var popoverEdge: Edge
    var layout: ToolbarLayout
    var dismissPopovers: () -> Void
    /// Closes whatever is open and runs the action once it is gone.
    var openPopover: (@escaping () -> Void) -> Void
    var openMath: () -> Void
    var removeAllTapes: () -> Void
    var customize: () -> Void
    /// Shows or hides the floating third row.
    var toggleRow: () -> Void = {}

    private struct Slot {
        let label: String
        let asset: String
        let selected: Bool
        /// Identifies the slot's popover in `optionsTool`.
        let tool: EditorTool
        let optionsKind: EditorTool
        let hasOptions: Bool
        let chevron: Bool
    }

    var body: some View {
        ZStack(alignment: .topLeading) {
            ForEach(items) { item in
                slot(info(item), select: { item.select(in: &settings) })
                    .position(x: layout.x(item.offset), y: 22)
            }
            if let borrowed {
                slot(borrowed, select: {})
                    .position(x: layout.x(ToolStripItem.laser.offset), y: 22)
                    .transition(.opacity)
            }
        }
        .frame(width: layout.width, height: 44)
    }

    private var items: [ToolStripItem] {
        let all = ToolStripItem.visible(settings)
        return borrowed == nil ? all : all.filter { $0 != .laser }
    }

    private var borrowed: Slot? {
        let tool = settings.tool
        guard let asset = ToolStripItem.borrowedAsset(tool) else { return nil }
        return Slot(label: tool.label, asset: asset, selected: true, tool: tool, optionsKind: tool, hasOptions: false, chevron: false)
    }

    private func info(_ item: ToolStripItem) -> Slot {
        let selected: Bool = item.isSelected(settings)
        return Slot(label: item.label(settings), asset: item.asset(settings), selected: selected, tool: item.tool(settings),
                    optionsKind: item.optionsKind(settings), hasOptions: true, chevron: item.showsChevron && selected)
    }

    @ViewBuilder private func artwork(_ asset: String, selected: Bool) -> some View {
        if !selected {
            OriginalIcon(name: asset, size: 24).foregroundStyle(.white)
        } else if OriginalAssets.image(asset + "_selected", in: OriginalAssets.toolbar) != nil {
            OriginalIcon(name: asset + "_selected", size: 24, original: true)
        } else {
            OriginalIcon(name: asset, size: 24).foregroundStyle(EditorColors.selectedInk)
        }
    }

    private func slot(_ info: Slot, select: @escaping () -> Void) -> some View {
        // Tap and hold are exclusive gestures: a Button would also fire when a hold is released.
        ToolSlotPress(tap: { tap(info, select: select) }, hold: { openPopover(customize) }) {
            slotLabel(info)
        }
        .accessibilityLabel(info.label)
        .accessibilityAddTraits(info.selected ? [.isButton, .isSelected] : .isButton)
        .goodnotesPopover(isPresented: optionsShown(info), arrowEdge: popoverEdge) {
            ToolOptionsView(tool: info.optionsKind, settings: $settings, openMath: openMath,
                            removeAllTapes: info.tool == .marker && settings.tape ? removeAllTapes : nil)
        }
    }

    private func slotLabel(_ info: Slot) -> some View {
        let pill: CGFloat = info.chevron ? 46 : ReferenceLayout.selected
        let hit: CGFloat = max(pill, ReferenceLayout.button * layout.scale)
        return HStack(spacing: 2) {
            // The old and the new artwork lie on each other while they cross-fade.
            ZStack {
                artwork(info.asset, selected: info.selected)
                    .id(info.selected ? info.asset + "+" : info.asset)
                    .transition(.opacity)
            }
            if info.chevron {
                Image(systemName: "chevron.down").font(.system(size: 9, weight: .semibold))
                    .foregroundStyle(EditorColors.selectedInk.opacity(0.55))
                    .accessibilityHidden(true)
            }
        }
        .frame(width: pill, height: ReferenceLayout.selected)
        .background(info.selected ? EditorColors.selectedPill : Color.clear, in: RoundedRectangle(cornerRadius: 11, style: .continuous))
        .frame(width: hit, height: ReferenceLayout.button)
    }

    private func optionsShown(_ info: Slot) -> Binding<Bool> {
        Binding(get: { info.selected && info.hasOptions && optionsTool == info.tool },
                set: { if !$0 && optionsTool == info.tool { optionsTool = nil } })
    }

    private func tap(_ info: Slot, select: () -> Void) {
        let hasRow: Bool = ContextRow.resolve(tool: info.tool, readOnly: false) != nil
        switch ToolTap.resolve(selected: info.selected, hasRow: hasRow, hasOptions: info.hasOptions, optionsOpen: optionsTool == info.tool) {
        case .select:
            dismissPopovers()
            select()
        case .toggleRow:
            dismissPopovers()
            toggleRow()
        case .openOptions:
            openPopover { optionsTool = info.tool }
        case .closeOptions, .none:
            dismissPopovers()
        }
    }
}

/// A toolbar slot that taps, or on holding does something else. Never both.
private struct ToolSlotPress<Label: View>: View {
    let tap: () -> Void
    let hold: () -> Void
    let label: Label
    @State private var pressed = false

    init(tap: @escaping () -> Void, hold: @escaping () -> Void, @ViewBuilder label: () -> Label) {
        self.tap = tap
        self.hold = hold
        self.label = label()
    }

    var body: some View {
        label
            .contentShape(Rectangle())
            .opacity(pressed ? 0.55 : 1)
            .editorAnimation(.easeOut(duration: 0.12), value: pressed)
            .onTapGesture(perform: tap)
            // Holding a tool opens the toolbar's customisation, as in the original.
            .onLongPressGesture(minimumDuration: 0.7, perform: hold, onPressingChanged: { pressed = $0 })
            .accessibilityElement(children: .ignore)
            .accessibilityAction { tap() }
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
        .editorAnimation(EditorMotion.selection, value: commands.canUndo)
        .editorAnimation(EditorMotion.selection, value: commands.canRedo)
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
        ZStack { if timer.visible { StudyTimerPill(timer: timer).padding(.bottom, bottomInset).transition(.move(edge: .bottom).combined(with: .opacity)) } }
            .editorAnimation(EditorMotion.bottomBar, value: timer.visible)
            .editorAnimation(EditorMotion.bottomBar, value: bottomInset)
    }
}
@MainActor struct RulerHost: View {
    @ObservedObject var state: RulerState
    var body: some View {
        ZStack { if state.visible { RulerOverlay(state: state) } }
            .editorAnimation(.easeInOut(duration: 0.2), value: state.visible)
    }
}
