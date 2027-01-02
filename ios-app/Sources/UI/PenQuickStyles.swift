import SwiftUI

struct PenQuickStyle: Identifiable, Codable {
    var id = UUID().uuidString
    let color: String
    let width: Double
    let style: PenStyle
    var pressure: Double?
    var sharpness: Double?
    var roundness: Double?
    var stabilization: Double?
    var pattern: StrokePattern?
    var reactToSpeed: Bool?
    var barrelRoll: Bool?
    var name: String?
    var exponent: Double?
    var grain: Double?
    var preview: ToolSettings {
        var settings = ToolSettings()
        apply(to: &settings)
        return settings
    }
    func apply(to settings: inout ToolSettings) {
        settings.tool = .pen; settings.penStyle = style; settings.color = color; settings.width = width
        settings.pressureExponent = exponent ?? 1
        settings.textureAmount = grain ?? 0
        if let pressure { settings.pressure = pressure }; if let sharpness { settings.sharpness = sharpness }
        if let roundness { settings.tipRoundness = roundness }; if let stabilization { settings.stabilization = stabilization }
        if let pattern { settings.strokePattern = pattern }; if let reactToSpeed { settings.reactToSpeed = reactToSpeed }; if let barrelRoll { settings.barrelRoll = barrelRoll }
    }
}

@MainActor final class PenQuickStyleStore: ObservableObject {
    @Published private(set) var styles: [PenQuickStyle]
    private let defaults: UserDefaults
    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        styles = defaults.data(forKey: "nullmini.penQuickStyles").flatMap { try? JSONDecoder().decode([PenQuickStyle].self, from: $0) } ?? []
    }
    func add(_ settings: ToolSettings) { put(settings, id: nil, name: nil) }
    func put(_ settings: ToolSettings, id: String?, name: String?) {
        let item = PenQuickStyle(id: id ?? UUID().uuidString, color: settings.color, width: settings.width, style: settings.penStyle, pressure: settings.pressure, sharpness: settings.sharpness, roundness: settings.tipRoundness, stabilization: settings.stabilization, pattern: settings.strokePattern, reactToSpeed: settings.reactToSpeed, barrelRoll: settings.barrelRoll, name: name, exponent: settings.pressureExponent, grain: settings.textureAmount)
        if let i = styles.firstIndex(where: { $0.id == item.id }) { styles[i] = item }
        else { styles.append(item) }
        save()
    }
    func remove(at offsets: IndexSet) { styles.remove(atOffsets: offsets); save() }
    private func save() { if let data = try? JSONEncoder().encode(styles) { defaults.set(data, forKey: "nullmini.penQuickStyles") } }
}

struct StrokeSample: View {
    var color = Color.white
    var lineWidth: CGFloat = 3.5
    var pattern = StrokePattern.solid
    var body: some View {
        Canvas { context, size in
            let inset = lineWidth / 2 + 0.5
            func p(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: inset + x * max(0, size.width - inset * 2), y: inset + y * max(0, size.height - inset * 2)) }
            // Curve measured from the original ballpoint preview in IMG_0867.
            var path = Path(); path.move(to: p(0, 0.4948))
            path.addCurve(to: p(0.1796, 0.9525), control1: p(0.076, 0.906), control2: p(0.1374, 0.9525))
            path.addCurve(to: p(0.6912, 0.0416), control1: p(0.3313, 0.9525), control2: p(0.4139, 0.0416))
            path.addCurve(to: p(1, 0.5466), control1: p(0.8723, 0.0416), control2: p(0.9995, 0.6007))
            context.stroke(path, with: .color(color), style: StrokeStyle(lineWidth: lineWidth, lineCap: .round, dash: pattern == .solid ? [] : (pattern == .dashed ? [lineWidth * 4, lineWidth * 2] : [0.01, lineWidth * 3])))
        }
    }
}

/// Dark glass capsule chrome shared by the Pen/Highlighter/Tape and Shapes floating sub-bars (gn-0008 & gn-0012).
struct FloatingSubBarGlass: ViewModifier {
    var height: CGFloat = 48

    func body(content: Content) -> some View {
        content
            .frame(height: height)
            .background {
                ZStack {
                    Capsule().fill(.ultraThinMaterial)
                    Capsule().fill(Theme.surface.opacity(0.92))
                }
            }
            .clipShape(Capsule())
            .overlay {
                Capsule()
                    .strokeBorder(Color.white.opacity(0.14), lineWidth: 0.75)
            }
            .shadow(color: .black.opacity(0.32), radius: 12, y: 4)
    }
}

extension View {
    func floatingSubBarCapsule(height: CGFloat = 48) -> some View {
        modifier(FloatingSubBarGlass(height: height))
    }
}

struct FloatingSubBarDivider: View {
    var height: CGFloat = 26
    var horizontalPadding: CGFloat = 6
    var width: CGFloat = 1

    var body: some View {
        Rectangle()
            .fill(Theme.divider)
            .frame(width: width, height: height)
            .padding(.horizontal, horizontalPadding)
    }
}

/// Row 3 for pens, pencil, highlighter, tape and Draw Shape: three tool slots, the writing-tool menu,
/// the stroke widths and the scrolling colour slots. Tapping the selected item again opens its popover.
@MainActor struct PenFloatingSubBar: View {
    @Binding var settings: ToolSettings
    var layout: InkRowLayout = InkRowLayout(narrow: false, width: InkRowLayout.fullWidth, colorsWidth: 292.5)
    /// Set from outside to open the selected tool's options (capture hook).
    var optionsRequest: Binding<Bool> = .constant(false)
    var removeAllTapes: (() -> Void)? = nil
    var openMath: (() -> Void)? = nil
    var customize: () -> Void = {}
    @State private var toolOptions = false
    @State private var writingMenu = false
    /// Options of pencil or tape, opened from the writing menu.
    @State private var menuOptions = false
    @State private var widthPopover: Int?
    @State private var strokePopover = false
    @State private var colorPopover = false
    /// A popover of this row waiting for the previous one to leave the screen.
    @State private var pending: Task<Void, Never>?
    @Environment(\.popoverEpoch) private var popoverEpoch

    private var tapeSelected: Bool { settings.tool == .marker && settings.tape }
    /// Pencil and tape have no slot of their own; the menu disc stands for them.
    private var menuToolSelected: Bool { settings.tool == .pencil || tapeSelected }

    var body: some View {
        HStack(spacing: 0) {
            Color.clear.frame(width: 4, height: 1)
            toolSlot(.pen)
            toolSlot(.marker)
            toolSlot(.shapes)
            menuButton
            Rectangle().fill(EditorColors.capsuleBorder).frame(width: 0.5, height: 24).frame(width: 8.5)
            if layout.narrow { strokeButton } else { widthGroup }
            // Each tool's colours cross-fade on the same place.
            ZStack {
                InkColorSlotRow(settings: $settings, isTape: tapeSelected, width: layout.colorsWidth, paletteOpen: $colorPopover, dismissRow: closeAll, present: present)
                    .id(InkColorSlots.key(settings.tool, tape: tapeSelected))
                    .transition(.opacity)
            }
            Spacer(minLength: 0)
        }
        .frame(width: layout.width, height: ReferenceLayout.floatingHeight)
        .foregroundStyle(.white)
        .buttonStyle(.solidPlain)
        .onChange(of: popoverEpoch) { _, _ in closeAll() }
        .onChange(of: layout.narrow) { _, _ in closeAll() }
        .onDisappear { pending?.cancel() }
    }

    /// Closes this row's popovers and opens the next one as soon as UIKit allows it: one tap, not two.
    private func present(_ show: @escaping @MainActor () -> Void) {
        closeAll()
        pending = PopoverSwitch.open(show)
    }

    private func closeAll() {
        pending?.cancel()
        toolOptions = false
        writingMenu = false
        menuOptions = false
        widthPopover = nil
        strokePopover = false
        colorPopover = false
        optionsRequest.wrappedValue = false
    }

    // MARK: Tools

    private func isSelected(_ tool: EditorTool) -> Bool {
        settings.tool == tool && !(tool == .marker && settings.tape)
    }

    private func toolAsset(_ tool: EditorTool) -> String {
        let base = "newToolbar/writing_tools/tools/"
        if tool == .marker { return base + "highlighter" }
        if tool == .shapes { return "newToolbar/pen_shapes" }
        switch settings.penStyle {
        case .fountain: return base + "fountain_pen"
        case .brush: return base + "brush_pen"
        case .ballpoint: return base + "ball_pen"
        }
    }

    private func colorLayer(_ tool: EditorTool) -> String {
        if tool == .marker { return "_selected_color_" + (settings.straightHighlighter ? "straight" : "freehand") }
        switch settings.strokePattern {
        case .dashed: return "_selected_color_dashed"
        case .dotted: return "_selected_color_dotted"
        case .solid: return "_selected_color_solid"
        }
    }

    @ViewBuilder private func toolArt(_ tool: EditorTool, selected: Bool) -> some View {
        if !selected {
            OriginalIcon(name: toolAsset(tool), size: 24)
        } else if tool == .shapes {
            if OriginalAssets.image("newToolbar/pen_shapes_selected", in: OriginalAssets.toolbar) != nil {
                OriginalIcon(name: "newToolbar/pen_shapes_selected", size: 24, original: true)
            } else {
                OriginalIcon(name: toolAsset(tool), size: 24)
            }
        } else {
            WritingToolIcon(base: toolAsset(tool), selected: true, color: settings.color, colorLayer: colorLayer(tool))
                .frame(width: 24, height: 24)
        }
    }

    private func toolSlot(_ tool: EditorTool) -> some View {
        let selected: Bool = isSelected(tool)
        return Button { tapTool(tool) } label: {
            toolLabel(tool, selected: selected)
        }
        .accessibilityLabel(tool == .shapes ? EditorChromeLabels.drawShape : tool.label)
        .accessibilityAddTraits(selected ? .isSelected : [])
        .goodnotesPopover(isPresented: optionsShown(selected)) {
            ToolOptionsView(tool: tool, settings: $settings, openMath: openMath)
        }
    }

    private func toolLabel(_ tool: EditorTool, selected: Bool) -> some View {
        HStack(spacing: 2) {
            ZStack {
                toolArt(tool, selected: selected)
                    .id(toolAsset(tool) + (selected ? "+" : ""))
                    .transition(.opacity)
            }
            if selected {
                Image(systemName: "chevron.down").font(.system(size: 9, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.7))
                    .accessibilityHidden(true)
            }
        }
        .frame(width: 46, height: 36)
        .background(selected ? EditorColors.selectedTool : Color.clear, in: RoundedRectangle(cornerRadius: 11, style: .continuous))
        .editorAnimation(EditorMotion.selection, value: selected)
        .editorAnimation(EditorMotion.selection, value: toolAsset(tool))
        .frame(width: 46, height: 44)
    }

    private func optionsShown(_ selected: Bool) -> Binding<Bool> {
        Binding(get: { selected && (toolOptions || optionsRequest.wrappedValue) },
                set: { if !$0 && selected { toolOptions = false; optionsRequest.wrappedValue = false } })
    }

    private func tapTool(_ tool: EditorTool) {
        if isSelected(tool) {
            if toolOptions || optionsRequest.wrappedValue { closeAll() } else { present { toolOptions = true } }
        } else {
            closeAll()
            if tool == .marker { settings.tape = false }
            settings.tool = tool
        }
    }

    private var menuButton: some View {
        Button {
            if writingMenu { closeAll() } else { present { writingMenu = true } }
        } label: {
            Image(systemName: "chevron.down")
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(.white.opacity(menuToolSelected ? 1 : 0.7))
                .frame(width: 24, height: 24)
                .background(menuToolSelected ? EditorColors.selectedTool : EditorColors.discCapsule, in: Circle())
                .frame(width: 44, height: 44)
        }
        .accessibilityLabel("Schreibwerkzeug")
        .goodnotesPopover(isPresented: $writingMenu) {
            WritingToolMenu(pencil: pickPencil, customize: openCustomization, tape: pickTape,
                            optionsTitle: menuToolSelected ? (tapeSelected ? "Tape-Optionen" : "Bleistift-Optionen") : nil,
                            options: { present { menuOptions = true } })
        }
        .goodnotesPopover(isPresented: $menuOptions) {
            ToolOptionsView(tool: tapeSelected ? .marker : .pencil, settings: $settings, openMath: openMath,
                            removeAllTapes: tapeSelected ? closingRemoveAllTapes : nil)
        }
    }

    private var closingRemoveAllTapes: (() -> Void)? {
        guard let removeAllTapes else { return nil }
        return {
            closeAll()
            removeAllTapes()
        }
    }

    private func pickPencil() {
        writingMenu = false
        settings.tool = .pencil
    }
    private func pickTape() {
        writingMenu = false
        settings.tape = true
        settings.tool = .marker
    }
    private func openCustomization() {
        writingMenu = false
        PopoverSwitch.afterDismissal { customize() }
    }

    // MARK: Widths

    private var widthGroup: some View {
        let presets: [CGFloat] = tapeSelected ? PenWidthModel.tapePresets : Array(settings.widthPresets.prefix(3))
        return HStack(spacing: 0) {
            ForEach(Array(presets.enumerated()), id: \.offset) { index, width in
                widthButton(index, width: width)
            }
        }
    }

    private func widthButton(_ index: Int, width: CGFloat) -> some View {
        let currentWidth: CGFloat = tapeSelected ? settings.tapeWidth : settings.width
        let selected: Bool = abs(currentWidth - width) < 0.01
        let shown = Binding<Bool>(get: { !tapeSelected && widthPopover == index }, set: { if !$0 && widthPopover == index { widthPopover = nil } })
        return Button { tapWidth(index, width: width, selected: selected) } label: {
            widthGlyph(index: index)
                .frame(width: 37, height: 37)
                .background(selected ? EditorColors.selectedWidth : Color.clear, in: RoundedRectangle(cornerRadius: 11, style: .continuous))
                .editorAnimation(EditorMotion.selection, value: selected)
                .frame(width: 44, height: 44)
        }
        .accessibilityLabel("Stärke \(PenWidthModel.label(points: width))")
        .accessibilityAddTraits(selected ? .isSelected : [])
        .goodnotesPopover(isPresented: shown) {
            StrokeOptionsPopover(settings: $settings, presetIndex: index)
        }
    }

    private func tapWidth(_ index: Int, width: CGFloat, selected: Bool) {
        if !tapeSelected && selected && widthPopover != index {
            present { widthPopover = index }
            return
        }
        closeAll()
        if tapeSelected { settings.tapeWidth = width } else { settings.width = width }
    }

    /// Narrow capsule: one button for the whole stroke style.
    private var strokeButton: some View {
        Button {
            if strokePopover { closeAll() } else { present { strokePopover = true } }
        } label: {
            StrokeStyleGlyph()
                .frame(width: 37, height: 37)
                .background(strokePopover ? EditorColors.selectedWidth : Color.clear, in: RoundedRectangle(cornerRadius: 11, style: .continuous))
                .editorAnimation(EditorMotion.selection, value: strokePopover)
                .frame(width: 44, height: 44)
        }
        .accessibilityLabel("Stricheinstellungen")
        .goodnotesPopover(isPresented: $strokePopover) { strokeContent }
    }

    @ViewBuilder private var strokeContent: some View {
        if tapeSelected {
            ToolOptionsView(tool: .marker, settings: $settings, removeAllTapes: closingRemoveAllTapes)
        } else {
            StrokeOptionsPopover(settings: $settings)
        }
    }

    /// Highlighter and tape widths are dots, pen widths bars.
    @ViewBuilder private func widthGlyph(index: Int) -> some View {
        let step: Int = min(2, max(0, index))
        if tapeSelected || settings.tool == .marker {
            let diameters: [CGFloat] = [12, 21, 29]
            Circle().fill(Color.white).frame(width: diameters[step], height: diameters[step])
        } else {
            let heights: [CGFloat] = [1.5, 2.75, 4.75]
            Capsule().fill(Color.white).frame(width: 18, height: heights[step])
        }
    }
}

@MainActor struct QuickStyleManager: View {
    @State private var editing: PenQuickStyle?
    @Environment(\.dismiss) private var dismiss
    @ObservedObject var store: PenQuickStyleStore
    @Binding var settings: ToolSettings
    var body: some View {
        NavigationStack {
            List {
                NavigationLink("Neuer Pinsel") {
                    BrushEditor(draft: settings, name: "", store: store)
                }
                ForEach(store.styles) { style in
                    Button {
                        style.apply(to: &settings); dismiss()
                    } label: { HStack(spacing: 20) { PenTipPreview(settings: style.preview).frame(width: 64, height: 24).background(Color.black); Text(style.name ?? style.style.rawValue); Spacer(); Text(String(format: "%.2f mm", style.width / 2.83464567)).foregroundStyle(Theme.secondary) } }
                    .swipeActions(edge: .leading) {
                        Button("Bearbeiten") { editing = style }
                    }
                }.onDelete(perform: store.remove)
                Button("Aktuellen Stil hinzufügen") { store.add(settings) }
            }.sheet(item: $editing) { style in
                NavigationStack { BrushEditor(draft: style.preview, name: style.name ?? style.style.rawValue, store: store, id: style.id) }
            }.goodnotesSheet().navigationTitle("Schnellzugriffsstile").navigationBarTitleDisplayMode(.inline)
                .toolbar { ToolbarItem(placement: .topBarLeading) { EditButton() }; ToolbarItem(placement: .confirmationAction) { Button("Fertig") { dismiss() } } }
        }.presentationDetents([.medium, .large])
    }
}

private struct BrushEditor: View {
    @State var draft: ToolSettings
    @State var name: String
    @ObservedObject var store: PenQuickStyleStore
    var id: String? = nil
    @Environment(\.dismiss) private var dismiss
    var body: some View {
        Form {
            TextField("Pinselname", text: $name)
            PenTipPreview(settings: draft).frame(height: 75).background(Color.black)
            Picker("Spitze", selection: $draft.penStyle) {
                ForEach(PenStyle.allCases, id: \.self) { Text($0.rawValue).tag($0) }
            }
            Text("Breite")
            Slider(value: $draft.width, in: 0.3...24)
            Text("Druckkurve")
            Slider(value: $draft.pressureExponent, in: 0.35...3)
            Text("Druckempfindlichkeit")
            Slider(value: $draft.pressure, in: 0...1)
            Text("Körnung")
            Slider(value: $draft.textureAmount, in: 0...1)
            Button("Sichern") { store.put(draft, id: id, name: name); dismiss() }
                .disabled(name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
        }.onAppear { draft.tool = .pen }.navigationTitle("Pinsel")
    }
}
