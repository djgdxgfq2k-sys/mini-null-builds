import SwiftUI

@MainActor struct ShapeContextToolbar: View {
    @Binding var settings: ToolSettings
    var showsChrome: Bool = true
    @State private var shapeOptions: GeometricShape?
    @State private var strokeOptions = false
    @State private var colorOptions = false
    @State private var pending: Task<Void, Never>?
    @Environment(\.popoverEpoch) private var popoverEpoch

    private static let drawModeShapes: [GeometricShape] = [.freehand, .elbow, .curve]
    private static let quickShapes: [GeometricShape] = [.rectangle, .ellipse, .triangle, .diamond, .roundedRectangle]
    private static let selectedFill = Color(referenceHex: "#484A4D")

    var body: some View {
        let content = HStack(spacing: 0) {
            // Left group: [Shape/Freehand | Elbow arrow | Curve arrow]
            shapeGroup(Self.drawModeShapes)
            FloatingSubBarDivider(height: 24, horizontalPadding: 4.5, width: 0.5)
            // Center group: the quick shapes
            shapeGroup(Self.quickShapes)
            FloatingSubBarDivider(height: 24, horizontalPadding: 4.5, width: 0.5)
            // Right group: [Line thickness/style | Colour]
            strokeButton
            colorButton
        }
        .frame(width: 459)
        .foregroundStyle(.white)
        .buttonStyle(.solidPlain)
        .onChange(of: popoverEpoch) { _, _ in closeAll() }
        .editorAnimation(EditorMotion.selection, value: settings.color)

        if showsChrome {
            content.floatingSubBarCapsule(height: 48)
        } else {
            content.frame(height: ReferenceLayout.floatingHeight)
        }
    }

    private func closeAll() {
        pending?.cancel()
        shapeOptions = nil
        strokeOptions = false
        colorOptions = false
    }

    private func present(_ show: @escaping @MainActor () -> Void) {
        closeAll()
        pending = PopoverSwitch.open(show)
    }

    private func shapeGroup(_ shapes: [GeometricShape]) -> some View {
        HStack(spacing: 0) {
            ForEach(shapes, id: \.self) { shape in
                shapeButton(shape)
            }
        }
    }

    private var strokeButton: some View {
        Button { if strokeOptions { closeAll() } else { present { strokeOptions = true } } } label: {
            VStack(spacing: 4) {
                Rectangle().fill(.white.opacity(0.45)).frame(width: 16, height: 1.5)
                Rectangle().fill(.white).frame(width: 16, height: 1.5)
                Capsule().fill(.white.opacity(0.45)).frame(width: 16, height: 5)
            }
            .modifier(ShapeSlot(selected: strokeOptions, fill: Self.selectedFill))
        }
        .accessibilityLabel("Stricheinstellungen")
        .goodnotesPopover(isPresented: $strokeOptions) { StrokeOptionsPopover(settings: $settings) }
    }

    private var colorButton: some View {
        Button { if colorOptions { closeAll() } else { present { colorOptions = true } } } label: {
            InkColorSwatch(color: settings.color, selected: false, diameter: 20, showChevron: true)
                .modifier(ShapeSlot(selected: colorOptions, fill: Self.selectedFill))
        }
        .accessibilityLabel("Farbe und Füllung")
        .goodnotesPopover(isPresented: $colorOptions) { InkColorPalette(settings: $settings) }
    }

    private func shapeButton(_ shape: GeometricShape) -> some View {
        let isSelected = settings.geometricShape == shape
        let shown = Binding<Bool>(get: { shapeOptions == shape }, set: { if !$0 && shapeOptions == shape { shapeOptions = nil } })
        return Button { tapShape(shape, selected: isSelected) } label: {
            shapeGlyph(shape)
                .modifier(ShapeSlot(selected: isSelected, fill: Self.selectedFill))
        }
        .accessibilityLabel(shape.label)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
        .goodnotesPopover(isPresented: shown) { ToolOptionsView(tool: .shapes, settings: $settings) }
    }

    private func tapShape(_ shape: GeometricShape, selected: Bool) {
        if !selected {
            closeAll()
            settings.geometricShape = shape
        } else if shapeOptions == shape {
            closeAll()
        } else {
            present { shapeOptions = shape }
        }
    }

    @ViewBuilder
    private func shapeGlyph(_ shape: GeometricShape) -> some View {
        if OriginalAssets.image(shape.asset, in: OriginalAssets.toolbar) != nil || EditorGlyph.kind(for: shape.asset) != nil {
            OriginalIcon(name: shape.asset, size: 24)
        } else {
            switch shape {
            case .freehand, .elbow, .curve:
                EmptyView()
            case .rectangle:
                Rectangle()
                    .fill(Color.white.opacity(0.22))
                    .overlay { Rectangle().stroke(Color.white, lineWidth: 1.6) }
                    .frame(width: 17, height: 17)
            case .ellipse:
                Circle()
                    .fill(Color.white.opacity(0.22))
                    .overlay { Circle().stroke(Color.white, lineWidth: 1.6) }
                    .frame(width: 18, height: 18)
            case .triangle:
                ShapeOutlineTriangle()
                    .stroke(Color.white, style: StrokeStyle(lineWidth: 1.6, lineJoin: .round))
                    .frame(width: 18, height: 16)
            case .diamond:
                ShapeOutlineDiamond()
                    .stroke(Color.white, style: StrokeStyle(lineWidth: 1.6, lineJoin: .round))
                    .frame(width: 18, height: 18)
            case .roundedRectangle:
                Capsule()
                    .stroke(Color.white, lineWidth: 1.6)
                    .frame(width: 20, height: 15)
            }
        }
    }
}

/// A 36 pt rounded square marks the selection inside the 44 pt slot.
private struct ShapeSlot: ViewModifier {
    let selected: Bool
    let fill: Color

    func body(content: Content) -> some View {
        content
            .frame(width: 36, height: 36)
            .background(selected ? fill : .clear, in: RoundedRectangle(cornerRadius: 11, style: .continuous))
            .editorAnimation(EditorMotion.selection, value: selected)
            .frame(width: 44, height: 44)
    }
}

private struct ShapeOutlineTriangle: Shape {
    func path(in rect: CGRect) -> Path {
        var path = Path()
        path.move(to: CGPoint(x: rect.midX, y: rect.minY))
        path.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY))
        path.addLine(to: CGPoint(x: rect.minX, y: rect.maxY))
        path.closeSubpath()
        return path
    }
}

private struct ShapeOutlineDiamond: Shape {
    func path(in rect: CGRect) -> Path {
        var path = Path()
        path.move(to: CGPoint(x: rect.midX, y: rect.minY))
        path.addLine(to: CGPoint(x: rect.maxX, y: rect.midY))
        path.addLine(to: CGPoint(x: rect.midX, y: rect.maxY))
        path.addLine(to: CGPoint(x: rect.minX, y: rect.midY))
        path.closeSubpath()
        return path
    }
}

struct StrokeOptionsPopover: View {
    @Binding var settings: ToolSettings
    var presetIndex: Int? = nil
    private let popoverSurface = EditorColors.popover
    private let cardSurface = EditorColors.card
    private let activeBlue = Theme.activeBlue
    private var supportsPattern: Bool { settings.tool != .marker }
    private var widthSectionTitle: String {
        switch settings.tool {
        case .marker: return "STÄRKE DES TEXTMARKERS"
        case .geometry, .shapes: return "LINIENSTÄRKE"
        default: return "STÄRKE DES STIFTES"
        }
    }
    var body: some View {
        VStack(spacing: 0) {
            header
            if supportsPattern { patternCards }
            Text(widthSectionTitle)
                .font(.system(size: 12))
                .foregroundStyle(Theme.secondary)
                .frame(maxWidth: .infinity, alignment: .leading)
                .frame(height: 16)
                .padding(.horizontal, 27.5)
                .padding(.top, supportsPattern ? 31.5 : 4)
            widthRow
        }
        .frame(width: 320)
        .foregroundStyle(.white)
        .background(popoverSurface)
        .paintsPopover(popoverSurface)
        .buttonStyle(.solidPlain)
    }

    private var header: some View {
        ZStack(alignment: .leading) {
            Text("Stricheinstellungen")
                .font(.reference(17, .semibold))
                .frame(maxWidth: .infinity)
            Menu {
                Button("Standardstärken wiederherstellen", systemImage: "arrow.counterclockwise") { resetWidths() }
            } label: {
                OriginalIcon(name: "newToolbar/tool_settings", size: 24)
                    .foregroundStyle(.white)
                    .frame(width: 44, height: 44)
                    .overlay { Circle().strokeBorder(.white.opacity(0.12), lineWidth: 0.75) }
            }
            .accessibilityLabel("Stärken zurücksetzen")
            .padding(.leading, 10)
        }
        .frame(height: 64)
    }

    private func resetWidths() {
        let presets: [CGFloat] = settings.tool == .marker ? PenWidthModel.markerPresets
            : (settings.tool == .pencil ? PenWidthModel.pencilPresets : PenWidthModel.penPresets)
        settings.widthPresets = presets
        settings.width = presets[presetIndex.map { min(2, max(0, $0)) } ?? 1]
    }

    private var patternCards: some View {
        HStack(spacing: 1.5) {
            ForEach(StrokePattern.allCases, id: \.self) { pattern in
                patternCard(pattern)
            }
        }
        .padding(.horizontal, 12.5)
        .padding(.top, 13)
    }

    private func patternCard(_ pattern: StrokePattern) -> some View {
        let selected: Bool = settings.strokePattern == pattern
        let dash: [CGFloat] = pattern == .solid ? [] : (pattern == .dashed ? [4.5, 3] : [0.5, 3.5])
        let style = StrokeStyle(lineWidth: 2, lineCap: .round, dash: dash)
        return Button { settings.strokePattern = pattern } label: {
            VStack(spacing: 28) {
                Path { path in path.move(to: CGPoint(x: 0, y: 2)); path.addLine(to: CGPoint(x: 17, y: 2)) }
                    .stroke(activeBlue, style: style)
                    .frame(width: 17, height: 4)
                Text(pattern.rawValue)
                    .font(.reference(11))
                    .foregroundStyle(.white)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
                    .frame(maxWidth: .infinity)
                    .padding(.horizontal, 3)
            }
            .frame(maxWidth: .infinity)
            .frame(height: 92.5)
            .background(selected ? cardSurface : Color.clear, in: RoundedRectangle(cornerRadius: PopoverMetrics.cardRadius, style: .continuous))
            .editorAnimation(EditorMotion.options, value: selected)
        }
        .accessibilityLabel(pattern.rawValue)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private var widthRow: some View {
        let value = Binding<Double>(get: { Double(settings.width / 2.83464567) }, set: { setWidth(millimetres: $0) })
        let range: ClosedRange<Double> = settings.tool == .marker ? 0.5...10 : 0.05...3
        return HStack(spacing: 12) {
            Text(String(format: "%.2f mm", locale: Locale(identifier: "de_DE"), value.wrappedValue))
                .font(.reference(11))
                .frame(width: 58, alignment: .leading)
            ReferenceSlider(value: value, range: range, tapered: true, dotScale: 2.83464567)
        }
        .padding(.leading, 31.5)
        .padding(.trailing, 21.5)
        .frame(height: 44)
        .padding(.top, 8)
        .padding(.bottom, 17)
    }

    private func setWidth(millimetres: Double) {
        settings.width = CGFloat(millimetres) * 2.83464567
        if let presetIndex, settings.widthPresets.indices.contains(presetIndex) { settings.widthPresets[presetIndex] = settings.width }
    }
}

struct ReferenceSlider: UIViewRepresentable {
    @Binding var value: Double
    var range: ClosedRange<Double> = 0...1
    var tapered = false
    /// Points of pen width per slider unit; when set, the knob carries a centre dot of that diameter.
    var dotScale: CGFloat? = nil
    var knobSize: CGSize? = nil
    var trackThickness: CGFloat = 1
    /// Evenly spaced dots under the track, the first and last under the knob's end positions.
    var ticks: Int = 0
    var minimumColor = UIColor(hex: "#208BC8")
    var maximumColor = UIColor(hex: "#393B3E")
    func makeCoordinator() -> Coordinator { Coordinator(self) }
    func makeUIView(context: Context) -> ReferenceUISlider {
        let slider = ReferenceUISlider(); slider.tapered = tapered; slider.trackThickness = trackThickness; slider.ticks = ticks; slider.contentMode = .redraw
        slider.addTarget(context.coordinator, action: #selector(Coordinator.changed(_:)), for: .valueChanged)
        let size = knobSize ?? (tapered ? CGSize(width: 28, height: 28) : CGSize(width: 24, height: 14))
        let image = UIGraphicsImageRenderer(size: size).image { _ in UIColor.white.setFill(); UIBezierPath(roundedRect: CGRect(origin: .zero, size: size), cornerRadius: size.height / 2).fill() }
        slider.setThumbImage(image, for: .normal); slider.setThumbImage(image, for: .highlighted)
        updateUIView(slider, context: context); return slider
    }
    func updateUIView(_ slider: ReferenceUISlider, context: Context) {
        context.coordinator.parent = self
        slider.minimumValue = Float(range.lowerBound); slider.maximumValue = Float(range.upperBound)
        slider.setValue(Float(value), animated: false)
        slider.minimumTrackTintColor = tapered ? .clear : minimumColor
        slider.maximumTrackTintColor = tapered ? .clear : maximumColor
        if let dotScale { slider.showDot(diameter: min(22, max(1.5, CGFloat(value) * dotScale))) }
    }
    final class Coordinator: NSObject {
        var parent: ReferenceSlider
        init(_ parent: ReferenceSlider) { self.parent = parent }
        @objc func changed(_ slider: UISlider) { parent.value = Double(slider.value) }
    }
}

final class ReferenceUISlider: UISlider {
    var tapered = false
    var trackThickness: CGFloat = 1
    var ticks = 0
    private var dotDiameter: CGFloat = 0
    /// Redraws the round white knob with a black dot showing the pen width.
    func showDot(diameter: CGFloat) {
        guard abs(diameter - dotDiameter) > 0.1 else { return }
        dotDiameter = diameter
        let size: CGSize = CGSize(width: 28, height: 28)
        let image = UIGraphicsImageRenderer(size: size).image { _ in
            UIColor.white.setFill()
            UIBezierPath(ovalIn: CGRect(origin: .zero, size: size)).fill()
            UIColor.black.setFill()
            UIBezierPath(ovalIn: CGRect(x: (size.width - diameter) / 2, y: (size.height - diameter) / 2, width: diameter, height: diameter)).fill()
        }
        setThumbImage(image, for: .normal)
        setThumbImage(image, for: .highlighted)
    }
    override func layoutSubviews() {
        super.layoutSubviews()
        if tapered { setNeedsDisplay() }
    }
    override func trackRect(forBounds bounds: CGRect) -> CGRect { CGRect(x: 0, y: bounds.midY - trackThickness / 2, width: bounds.width, height: trackThickness) }
    override func draw(_ rect: CGRect) {
        if tapered {
            let y = bounds.midY, w = bounds.width
            // The wedge starts under the knob at its minimum, so nothing shows to the left of it.
            let start: CGFloat = thumbRect(forBounds: bounds, trackRect: trackRect(forBounds: bounds), value: minimumValue).midX
            let path = UIBezierPath(); path.move(to: CGPoint(x: start, y: y - 0.5)); path.addLine(to: CGPoint(x: w - 5, y: y - 5)); path.addQuadCurve(to: CGPoint(x: w - 5, y: y + 5), controlPoint: CGPoint(x: w + 5, y: y)); path.addLine(to: CGPoint(x: start, y: y + 0.5)); path.close(); UIColor.white.setFill(); path.fill()
        }
        if ticks > 1 {
            let inset: CGFloat = 18
            let step: CGFloat = (bounds.width - 2 * inset) / CGFloat(ticks - 1)
            UIColor(hex: "#4A4B4F").setFill()
            for index in 0..<ticks {
                let x: CGFloat = inset + CGFloat(index) * step
                UIBezierPath(ovalIn: CGRect(x: x - 1.5, y: bounds.midY + 3, width: 3, height: 3)).fill()
            }
        }
        super.draw(rect)
    }
}
