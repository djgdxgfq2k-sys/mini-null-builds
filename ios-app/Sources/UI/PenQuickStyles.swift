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
                    Capsule().fill(Color(hex: "#1C1C1E").opacity(0.92))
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

    var body: some View {
        Rectangle()
            .fill(Color(hex: "#3A3A3D"))
            .frame(width: 1, height: height)
            .padding(.horizontal, horizontalPadding)
    }
}

/// Row 3 for pens, pencil, highlighter, tape and Draw Shape: three stroke widths and three colour slots.
/// Tapping the selected one again opens its popover. The tools themselves sit in the blue toolbar.
@MainActor struct PenFloatingSubBar: View {
    static let width: CGFloat = 272
    @Binding var settings: ToolSettings
    @State private var widthPopover: Int?
    @State private var colorPopover = false

    private var tapeSelected: Bool { settings.tool == .marker && settings.tape }

    var body: some View {
        HStack(spacing: 0) {
            strokeWidthGroup
            FloatingSubBarDivider(height: 22, horizontalPadding: 8)
            InkColorSlotRow(settings: $settings, isTape: tapeSelected) {
                if !tapeSelected { widthPopover = nil; colorPopover = true }
            }
            .id(InkColorSlots.key(settings.tool, tape: tapeSelected))
            .goodnotesPopover(isPresented: $colorPopover) { InkColorPalette(settings: $settings) }
        }
        .padding(.horizontal, 8)
        .frame(height: ReferenceLayout.floatingHeight)
        .foregroundStyle(.white)
        .buttonStyle(.solidPlain)
    }

    private var strokeWidthGroup: some View {
        let presets = tapeSelected ? PenWidthModel.tapePresets : Array(settings.widthPresets.prefix(3))
        let currentWidth = tapeSelected ? settings.tapeWidth : settings.width
        return HStack(spacing: 4) {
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
                    Capsule()
                        .fill(Color.white)
                        .frame(width: 18, height: strokeBarHeight(index: index, width: width))
                        .frame(width: 36, height: 34)
                        .background(isSelected ? Color.white.opacity(0.14) : .clear, in: RoundedRectangle(cornerRadius: 11, style: .continuous))
                }
                .accessibilityLabel("Stärke \(PenWidthModel.label(points: width))")
                .accessibilityAddTraits(isSelected ? .isSelected : [])
                .goodnotesPopover(isPresented: Binding(get: { !tapeSelected && widthPopover == index }, set: { if !$0 { widthPopover = nil } })) {
                    StrokeOptionsPopover(settings: $settings, presetIndex: index)
                }
            }
        }
    }

    private func strokeBarHeight(index: Int, width: CGFloat) -> CGFloat {
        if tapeSelected || settings.tool == .marker {
            return [2.25, 4.0, 6.25][min(2, max(0, index))]
        }
        let stepped: [CGFloat] = [1.5, 2.75, 4.75]
        return stepped[min(2, max(0, index))]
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

/// 1:1 Goodnotes floating dark glass contextual sub-bar for the Laserpointer (Dot vs Trail + neon colors).
@MainActor struct LaserContextToolbar: View {
    @Binding var settings: ToolSettings
    private let laserColors = ["#FF2D20", "#0A84FF", "#30D158", "#BF5AF2"]

    var body: some View {
        HStack(spacing: 4) {
            modeButton(
                title: "Punkt",
                asset: "newToolbar/laser_pointer_dot",
                fallbackSymbol: "dot.radiowaves.left.and.right",
                selected: !settings.laserTrail
            ) {
                settings.laserTrail = false
            }
            modeButton(
                title: "Linie",
                asset: "newToolbar/laser_pointer_trail",
                fallbackSymbol: "scribble.variable",
                selected: settings.laserTrail
            ) {
                settings.laserTrail = true
            }

            FloatingSubBarDivider(height: 24, horizontalPadding: 6)

            HStack(spacing: 4) {
                ForEach(laserColors, id: \.self) { hex in
                    let isSelected = settings.color.uppercased() == hex.uppercased()
                    Button {
                        settings.color = hex
                    } label: {
                        InkColorSwatch(color: hex, selected: isSelected, diameter: 22)
                            .frame(width: 32, height: 36)
                    }
                    .accessibilityLabel("Laserfarbe \(hex)")
                    .accessibilityAddTraits(isSelected ? .isSelected : [])
                }
            }
        }
        .padding(.horizontal, 8)
        .frame(height: 45)
        .foregroundStyle(.white)
        .buttonStyle(.solidPlain)
    }

    private func modeButton(
        title: String,
        asset: String,
        fallbackSymbol: String,
        selected: Bool,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            Group {
                if OriginalAssets.image(asset, in: OriginalAssets.toolbar) != nil {
                    OriginalIcon(name: asset, size: 22, original: true)
                } else {
                    Image(systemName: fallbackSymbol)
                        .font(.system(size: 16, weight: .medium))
                }
            }
            .frame(width: 38, height: 34)
            .background(selected ? Color(hex: "#484A4D") : .clear, in: RoundedRectangle(cornerRadius: 11))
            .frame(height: 45)
        }
        .accessibilityLabel(title)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}
