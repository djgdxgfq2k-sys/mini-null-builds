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
    func apply(to settings: inout ToolSettings) {
        settings.tool = .pen; settings.penStyle = style; settings.color = color; settings.width = width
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
    func add(_ settings: ToolSettings) { styles.append(PenQuickStyle(color: settings.color, width: settings.width, style: settings.penStyle, pressure: settings.pressure, sharpness: settings.sharpness, roundness: settings.tipRoundness, stabilization: settings.stabilization, pattern: settings.strokePattern, reactToSpeed: settings.reactToSpeed, barrelRoll: settings.barrelRoll)); save() }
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

/// Row 3 for pens, pencil, highlighter, tape and Draw Shape: three stroke widths and three colour slots.
/// Tapping the selected one again opens its popover. The tools themselves sit in the blue toolbar.
@MainActor struct PenFloatingSubBar: View {
    static let width: CGFloat = 290
    @Binding var settings: ToolSettings
    @State private var widthPopover: Int?
    @State private var colorPopover = false
    @Environment(\.popoverEpoch) private var popoverEpoch

    private var tapeSelected: Bool { settings.tool == .marker && settings.tape }

    var body: some View {
        HStack(spacing: 0) {
            strokeWidthGroup
            FloatingSubBarDivider(height: 22, horizontalPadding: 4.5, width: 0.5)
            InkColorSlotRow(settings: $settings, isTape: tapeSelected) {
                if !tapeSelected { widthPopover = nil; colorPopover = true }
            }
            .id(InkColorSlots.key(settings.tool, tape: tapeSelected))
            .goodnotesPopover(isPresented: $colorPopover) { InkColorPalette(settings: $settings) }
        }
        .frame(width: Self.width, height: ReferenceLayout.floatingHeight)
        .foregroundStyle(.white)
        .buttonStyle(.solidPlain)
        .onChange(of: popoverEpoch) { _, _ in widthPopover = nil; colorPopover = false }
    }

    private var strokeWidthGroup: some View {
        let presets = tapeSelected ? PenWidthModel.tapePresets : Array(settings.widthPresets.prefix(3))
        let currentWidth = tapeSelected ? settings.tapeWidth : settings.width
        return HStack(spacing: 0) {
            ForEach(Array(presets.enumerated()), id: \.offset) { index, width in
                let isSelected = abs(currentWidth - width) < 0.01
                Button {
                    if tapeSelected {
                        settings.tapeWidth = width
                    } else if isSelected {
                        widthPopover = index
                    } else {
                        settings.width = width
                    }
                } label: {
                    widthGlyph(index: index)
                        .frame(width: 37, height: 37)
                        .background(isSelected ? Color(referenceHex: "#444648") : .clear, in: RoundedRectangle(cornerRadius: 11, style: .continuous))
                        .frame(width: 44, height: 44)
                }
                .accessibilityLabel("Stärke \(PenWidthModel.label(points: width))")
                .accessibilityAddTraits(isSelected ? .isSelected : [])
                .goodnotesPopover(isPresented: Binding(get: { !tapeSelected && widthPopover == index }, set: { if !$0 { widthPopover = nil } })) {
                    StrokeOptionsPopover(settings: $settings, presetIndex: index)
                }
            }
        }
    }

    /// Highlighter and tape widths are dots, pen widths bars.
    @ViewBuilder private func widthGlyph(index: Int) -> some View {
        let step = min(2, max(0, index))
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
    @Environment(\.dismiss) private var dismiss
    @ObservedObject var store: PenQuickStyleStore
    @Binding var settings: ToolSettings
    var body: some View {
        NavigationStack {
            List {
                ForEach(store.styles) { style in
                    Button {
                        style.apply(to: &settings); dismiss()
                    } label: { HStack(spacing: 20) { StrokeSample(color: Color(hex: style.color), lineWidth: 2, pattern: style.pattern ?? .solid).frame(width: 50, height: 20); Text(style.style.rawValue); Spacer(); Text(String(format: "%.2f mm", style.width / 2.83464567)).foregroundStyle(Theme.secondary) } }
                }.onDelete(perform: store.remove)
                Button("Aktuellen Stil hinzufügen") { store.add(settings) }
            }.goodnotesSheet().navigationTitle("Schnellzugriffsstile").navigationBarTitleDisplayMode(.inline)
                .toolbar { ToolbarItem(placement: .topBarLeading) { EditButton() }; ToolbarItem(placement: .confirmationAction) { Button("Fertig") { dismiss() } } }
        }.presentationDetents([.medium, .large])
    }
}
