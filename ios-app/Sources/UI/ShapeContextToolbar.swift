import SwiftUI

struct ShapeContextToolbar: View {
    @Binding var settings: ToolSettings
    var showsChrome: Bool = true
    @State private var strokeOptions = false
    @State private var colorOptions = false

    private static let drawModeShapes: [GeometricShape] = [.freehand, .elbow, .curve]
    private static let quickShapes: [GeometricShape] = [.rectangle, .ellipse, .triangle, .diamond, .roundedRectangle]

    var body: some View {
        let content = HStack(spacing: 2) {
            // Left group: [Shape/Freehand | Elbow arrow | Curve arrow]
            HStack(spacing: 2) {
                ForEach(Self.drawModeShapes, id: \.self) { shape in
                    shapeButton(shape)
                }
            }

            FloatingSubBarDivider(height: 24, horizontalPadding: 4)

            // Center group: 5 crisp white outline quick-shape buttons
            HStack(spacing: 2) {
                ForEach(Self.quickShapes, id: \.self) { shape in
                    shapeButton(shape)
                }
            }

            FloatingSubBarDivider(height: 24, horizontalPadding: 4)

            // Right group: [Line thickness/style | Color dot + chevron.down]
            HStack(spacing: 2) {
                Button { colorOptions = false; strokeOptions.toggle() } label: {
                    VStack(spacing: 4) {
                        Capsule().fill(.white).frame(width: 16, height: 1.5)
                        Capsule().fill(.white).frame(width: 16, height: 2.5)
                        Capsule().fill(.white).frame(width: 13, height: 3.5)
                    }
                    .frame(width: 36, height: 36)
                    .background {
                        if strokeOptions {
                            Circle()
                                .fill(Color(hex: "#3A3A3D"))
                                .overlay {
                                    Circle().strokeBorder(Color.white.opacity(0.12), lineWidth: 0.5)
                                }
                        }
                    }
                    .frame(width: 38, height: 40)
                }
                .accessibilityLabel("Stricheinstellungen")
                .goodnotesPopover(isPresented: $strokeOptions) { StrokeOptionsPopover(settings: $settings) }

                Button { strokeOptions = false; colorOptions.toggle() } label: {
                    InkColorSwatch(
                        color: settings.color,
                        selected: colorOptions,
                        diameter: 24,
                        showChevron: true
                    )
                    .frame(width: 38, height: 40)
                }
                .accessibilityLabel("Farbe und Füllung")
                .goodnotesPopover(isPresented: $colorOptions) { InkColorPalette(settings: $settings) }
            }
        }
        .padding(.horizontal, 8)
        .foregroundStyle(.white)
        .buttonStyle(.solidPlain)

        if showsChrome {
            content.floatingSubBarCapsule(height: 48)
        } else {
            content.frame(height: 48)
        }
    }

    private func shapeButton(_ shape: GeometricShape) -> some View {
        let isSelected = settings.geometricShape == shape
        return Button { settings.geometricShape = shape } label: {
            shapeGlyph(shape)
                .frame(width: 36, height: 36)
                .background {
                    if isSelected {
                        Circle()
                            .fill(Color(hex: "#3A3A3D"))
                            .overlay {
                                Circle().strokeBorder(Color.white.opacity(0.12), lineWidth: 0.5)
                            }
                    }
                }
                .frame(width: 38, height: 40)
        }
        .accessibilityLabel(shape.label)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    @ViewBuilder
    private func shapeGlyph(_ shape: GeometricShape) -> some View {
        if OriginalAssets.image(shape.asset, in: OriginalAssets.toolbar) != nil {
            OriginalIcon(name: shape.asset, size: 22)
        } else {
            switch shape {
            case .freehand:
                Image(systemName: "square.on.circle")
                    .font(.system(size: 16, weight: .regular))
            case .elbow:
                Image(systemName: "arrow.turn.down.right")
                    .font(.system(size: 15, weight: .medium))
            case .curve:
                Image(systemName: "scribble")
                    .font(.system(size: 16, weight: .medium))
            case .rectangle:
                Rectangle()
                    .stroke(Color.white, lineWidth: 1.6)
                    .frame(width: 17, height: 17)
            case .ellipse:
                Circle()
                    .stroke(Color.white, lineWidth: 1.6)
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
    private let popoverSurface = Color(hex: "#1C1C1E")
    private let cardSurface = Color(hex: "#2A2A2D")
    private let activeBlue = Color(hex: "#3DA6FF")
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
            Text("Stricheinstellungen")
                .font(.system(size: 17, weight: .semibold))
                .frame(maxWidth: .infinity)
                .frame(height: 54)
            if supportsPattern {
                HStack(spacing: 8) {
                    ForEach(StrokePattern.allCases, id: \.self) { pattern in
                        let selected = settings.strokePattern == pattern
                        Button { settings.strokePattern = pattern } label: {
                            VStack(spacing: 18) {
                                Path { path in path.move(to: CGPoint(x: 0, y: 2)); path.addLine(to: CGPoint(x: 24, y: 2)) }
                                    .stroke(selected ? activeBlue : Color.white, style: StrokeStyle(lineWidth: 2, lineCap: .round, dash: pattern == .solid ? [] : (pattern == .dashed ? [4.5, 3] : [0.5, 3.5])))
                                    .frame(width: 24, height: 4)
                                Text(pattern.rawValue)
                                    .font(.system(size: 11, weight: selected ? .medium : .regular))
                                    .foregroundStyle(selected ? .white : Theme.secondary)
                                    .lineLimit(1)
                                    .minimumScaleFactor(0.85)
                            }
                            .frame(maxWidth: .infinity)
                            .frame(height: 78)
                            .background(selected ? cardSurface : Color.clear, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                            .overlay {
                                if selected {
                                    RoundedRectangle(cornerRadius: 18, style: .continuous)
                                        .strokeBorder(activeBlue, lineWidth: 1.5)
                                }
                            }
                        }
                        .accessibilityAddTraits(selected ? .isSelected : [])
                    }
                }
                .padding(.horizontal, 16)
                .padding(.top, 4)
            }
            Text(widthSectionTitle)
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(Theme.secondary)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 24)
                .padding(.top, supportsPattern ? 22 : 8)
            HStack(spacing: 14) {
                Text(String(format: "%.2f mm", locale: Locale(identifier: "de_DE"), Double(settings.width / 2.83464567)))
                    .font(.system(size: 13, weight: .medium).monospacedDigit())
                    .frame(width: 62, alignment: .leading)
                ReferenceSlider(value: Binding(get: { Double(settings.width / 2.83464567) }, set: { value in settings.width = CGFloat(value) * 2.83464567; if let presetIndex, settings.widthPresets.indices.contains(presetIndex) { settings.widthPresets[presetIndex] = settings.width } }), range: settings.tool == .marker ? 0.5...10 : 0.05...3, tapered: true)
            }
            .padding(.horizontal, 18)
            .frame(height: 54)
            .background(cardSurface, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
            .padding(.horizontal, 16)
            .padding(.top, 10)
            .padding(.bottom, 18)
        }
        .frame(width: 328)
        .foregroundStyle(.white)
        .background(popoverSurface)
        .presentationBackground(popoverSurface)
        .presentationCompactAdaptation(.popover)
        .buttonStyle(.solidPlain)
    }
}

struct ReferenceSlider: UIViewRepresentable {
    @Binding var value: Double
    var range: ClosedRange<Double> = 0...1
    var tapered = false
    var knobSize: CGSize? = nil
    var trackThickness: CGFloat = 1
    var minimumColor = UIColor(hex: "#208BC8")
    var maximumColor = UIColor(hex: "#393B3E")
    func makeCoordinator() -> Coordinator { Coordinator(self) }
    func makeUIView(context: Context) -> ReferenceUISlider {
        let slider = ReferenceUISlider(); slider.tapered = tapered; slider.trackThickness = trackThickness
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
    override func trackRect(forBounds bounds: CGRect) -> CGRect { CGRect(x: 0, y: bounds.midY - trackThickness / 2, width: bounds.width, height: trackThickness) }
    override func draw(_ rect: CGRect) {
        if tapered {
            let y = bounds.midY, w = bounds.width
            let path = UIBezierPath(); path.move(to: CGPoint(x: 0, y: y - 0.5)); path.addLine(to: CGPoint(x: w - 5, y: y - 5)); path.addQuadCurve(to: CGPoint(x: w - 5, y: y + 5), controlPoint: CGPoint(x: w + 5, y: y)); path.addLine(to: CGPoint(x: 0, y: y + 0.5)); path.close(); UIColor.white.setFill(); path.fill()
        }
        super.draw(rect)
    }
}
