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
        case .eraser:
            switch settings.eraserStyle {
            case .stroke: return "newToolbar/eraser/eraser_stroke"
            case .standard: return "newToolbar/eraser/eraser_standard"
            case .precision: return "newToolbar/eraser/eraser_precision"
            }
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
    static func displayed(_ settings: ToolSettings) -> [ToolStripItem] {
        let slots = visible(settings)
        if borrowedAsset(settings.tool) != nil && !slots.contains(.laser) { return slots + [.laser] }
        return slots
    }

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
    @AppStorage(EditorBindings.key) private var bindingsData = Data()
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
    var editingShape = false
    var finishShapeEditing: () -> Void = {}

    private struct Slot {
        let item: ToolStripItem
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
            // Borrow the existing slot, including its pill and hit target. Only
            // the artwork changes when switching between laser, text and hand.
            ForEach(ToolStripItem.displayed(settings)) { item in
                let i = EditorBindings.read(bindingsData).slots.firstIndex(of: item) ?? 0
                let position = ToolStripItem.allCases[i]
                slot(info(item), select: { item.select(in: &settings) })
                    .position(x: layout.x(position.offset), y: 22)
                    .transition(.opacity)
            }
        }
        .frame(width: layout.width, height: 44)
    }

    private func info(_ item: ToolStripItem) -> Slot {
        if item == .laser, let asset = ToolStripItem.borrowedAsset(settings.tool) {
            let tool = settings.tool
            return Slot(item: item, label: tool.label, asset: asset, selected: true, tool: tool,
                        optionsKind: tool, hasOptions: false, chevron: false)
        }
        let selected: Bool = editingShape ? item == .lasso : item.isSelected(settings)
        return Slot(item: item, label: item.label(settings), asset: item.asset(settings), selected: selected, tool: item.tool(settings),
                    optionsKind: item.optionsKind(settings), hasOptions: true, chevron: item.showsChevron && selected)
    }

    @ViewBuilder private func artwork(_ asset: String, selected: Bool) -> some View {
        if !selected {
            OriginalIcon(name: asset, size: 24).foregroundStyle(.white)
        } else if OriginalAssets.image(asset + "_selected", in: OriginalAssets.toolbar) != nil {
            OriginalIcon(name: asset + "_selected", size: 24, original: true)
        } else if let kind = EditorGlyph.kind(for: asset) {
            EditorGlyph(kind: kind).selectedArtwork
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
        let pill = info.chevron ? ToolbarLayout.expandedPill : ReferenceLayout.selected
        return ZStack {
            // Two stable layers let a fast re-selection reverse an in-flight fade.
            // Add their weighted pixels inside the icon so the outline stays opaque.
            ZStack {
                artwork(info.asset, selected: false).opacity(info.selected ? 0 : 1)
                artwork(info.asset, selected: true).opacity(info.selected ? 1 : 0)
                    .blendMode(.plusLighter)
            }
            .compositingGroup()
            .id(info.asset)
            .transition(.opacity)
            .offset(x: info.chevron ? ToolbarLayout.expandedIconX : 0)
            ToolSlotChevron()
                .stroke(EditorColors.selectedInk.opacity(0.5), style: StrokeStyle(lineWidth: 1.5, lineCap: .round, lineJoin: .round))
                .frame(width: 10, height: 6)
                .offset(ToolbarLayout.chevronOffset)
                .opacity(info.chevron ? 1 : 0)
        }
        .frame(width: pill, height: ReferenceLayout.selected)
        .background {
            RoundedRectangle(cornerRadius: 11, style: .continuous)
                .fill(EditorColors.selectedPill)
                .opacity(info.selected ? 1 : 0)
        }
        .editorAnimation(EditorMotion.selection, value: info.selected)
        .editorAnimation(EditorMotion.selection, value: info.asset)
        .frame(width: layout.hitWidth(for: info.item), height: ReferenceLayout.button)
    }

    private func optionsShown(_ info: Slot) -> Binding<Bool> {
        Binding(get: { info.selected && info.hasOptions && optionsTool == info.tool },
                set: { if !$0 && optionsTool == info.tool { optionsTool = nil } })
    }

    private func tap(_ info: Slot, select: () -> Void) {
        if editingShape {
            finishShapeEditing()
            if info.tool != settings.tool { select() }
            return
        }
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

private struct ToolSlotChevron: Shape {
    func path(in rect: CGRect) -> Path {
        var path = Path()
        path.move(to: CGPoint(x: rect.minX + 0.75, y: rect.minY + 0.75))
        path.addLine(to: CGPoint(x: rect.midX, y: rect.maxY - 0.75))
        path.addLine(to: CGPoint(x: rect.maxX - 0.75, y: rect.minY + 0.75))
        return path
    }
}

/// A toolbar slot that taps, or on holding does something else. Never both.
private struct ToolSlotPress<Label: View>: View {
    let tap: () -> Void
    let hold: () -> Void
    let label: Label
    @State private var pressed = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    init(tap: @escaping () -> Void, hold: @escaping () -> Void, @ViewBuilder label: () -> Label) {
        self.tap = tap
        self.hold = hold
        self.label = label()
    }

    var body: some View {
        label
            .contentShape(Rectangle())
            // Keep the 0.15 s artwork cross-fade independent of the press fading out.
            .animation(EditorMotion.allowed(.easeOut(duration: 0.12), reduceMotion: reduceMotion)) {
                $0.opacity(pressed ? 0.55 : 1)
            }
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
            historyButton("toolbar/tool_undo", label: "Widerrufen", enabled: commands.canUndo) { commands.undo() }
            historyButton("toolbar/tool_redo", label: "Wiederholen", enabled: commands.canRedo) { commands.redo() }
        }
        .buttonStyle(ToolbarPressStyle())
        .foregroundStyle(.white)
        .frame(width: ReferenceLayout.undoWidth, height: ReferenceLayout.floatingHeight)
    }

    @State private var historyPulse = ""
    @State private var pulseCount = 0
    @Environment(\.accessibilityReduceMotion) private var reduceHistoryMotion
    private func historyButton(_ name: String, label: String, enabled: Bool, action: @escaping () -> Void) -> some View {
        Button {
            historyPulse = name
            pulseCount &+= 1
            action()
        } label: {
            OriginalIcon(name: name, size: 36)
                .phaseAnimator([false, true], trigger: historyPulse == name && !reduceHistoryMotion ? pulseCount : 0) { icon, active in
                    icon.scaleEffect(active && historyPulse == name ? 0.88 : 1)
                } animation: { _ in .easeOut(duration: 0.09) }
                // The system symbol is square. The catalog glyph is already 20 × 15 pt.
                .scaleEffect(x: 1, y: OriginalAssets.toolbar == nil ? 0.75 : 1)
                .frame(width: ReferenceLayout.button, height: ReferenceLayout.floatingHeight)
                // 30% white over the capsule gives the disabled grey in photos 0864 and 0890.
                .opacity(enabled ? 1 : 0.30)
                .editorAnimation(EditorMotion.selection, value: enabled)
        }
        .disabled(!enabled)
        .accessibilityLabel(label)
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
    let commands: CanvasCommands
    var body: some View {
        ZStack { if state.visible { RulerOverlay(state: state, commands: commands) } }
            .editorAnimation(.easeInOut(duration: 0.2), value: state.visible)
    }
}
