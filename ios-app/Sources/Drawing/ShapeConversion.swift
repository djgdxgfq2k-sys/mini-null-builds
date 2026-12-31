import SwiftUI
import PencilKit

/// Only ink with a matching proposal is replaced. Other lasso contents remain untouched.
struct ShapeConversion {
    private let baseline: Data
    let sourceIndices: IndexSet
    let source: PKDrawing
    let shapes: [PageShape]
    let skipped: Int

    init?(drawing: PKDrawing, selection: IndexSet) {
        let strokes = drawing.strokes
        var indices = IndexSet()
        var converted: [PageShape] = []
        for i in selection where strokes.indices.contains(i) {
            let stroke = strokes[i]
            guard !TapeInk.isTape(stroke), !TapeInk.isProbe(stroke), stroke.mask == nil else { continue }
            let points = stroke.path.map { $0.location.applying(stroke.transform) }
            guard let geometry = ShapeRecognition.recognize(points) else { continue }
            let widths = stroke.path.map(\.size.width).filter { $0.isFinite && $0 > 0 }.sorted()
            guard !widths.isEmpty else { continue }
            let t = stroke.transform
            let factor = sqrt(abs(t.a * t.d - t.b * t.c))
            guard factor.isFinite && factor > 0 else { continue }
            var settings = ToolSettings()
            let color = stroke.ink.color.resolvedColor(with: UITraitCollection(userInterfaceStyle: .light))
            settings.color = color.rgbHex
            settings.width = widths[widths.count / 2] * factor
            guard var shape = PageShape.fromRecognized(geometry, settings: settings) else { continue }
            let alpha = color.cgColor.alpha
            if stroke.ink.inkType == .marker { shape.strokeOpacity = Double(min(0.35, alpha)) }
            else if alpha < 1 { shape.strokeOpacity = Double(alpha) }
            converted.append(shape)
            indices.insert(i)
        }
        guard !converted.isEmpty else { return nil }
        baseline = drawing.dataRepresentation()
        sourceIndices = indices
        source = LassoSelection.selected(drawing, indices)
        shapes = converted
        skipped = selection.count - indices.count
    }

    /// The page can change while the preview is open, including in another window.
    func removingSource(from current: PKDrawing) -> PKDrawing? {
        guard current.dataRepresentation() == baseline else { return nil }
        return LassoSelection.removing(current, sourceIndices)
    }

    @MainActor func previews() -> (original: UIImage, result: UIImage) {
        let frame = shapes.reduce(source.bounds) { $0.union($1.bounds) }.insetBy(dx: -8, dy: -8)
        let scale = min(4, 800 / max(1, max(frame.width, frame.height)))
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let image = UIGraphicsImageRenderer(size: CGSize(width: frame.width * scale, height: frame.height * scale), format: format)
            .image { renderer in
                let context = renderer.cgContext
                context.scaleBy(x: scale, y: scale)
                context.translateBy(x: -frame.minX, y: -frame.minY)
                PageShapeDisk.draw(shapes, in: context)
            }
        return (source.paperImage(from: frame, scale: scale), image)
    }
}

extension LassoSelectionView {
    func previewGeometry() {
        guard let presenter = ShapeEditorPresentation.presenter(for: self), let drawing = drawing?() else { return }
        let selected = selection
        guard let proposal = ShapeConversion(drawing: drawing, selection: selected) else {
            let alert = UIAlertController(title: "Keine Form erkannt", message: "Wähle mit dem Lasso eine gezeichnete Linie oder eine geschlossene Form aus.", preferredStyle: .alert)
            alert.addAction(UIAlertAction(title: "OK", style: .default))
            presenter.present(alert, animated: true)
            return
        }
        let images = proposal.previews()
        let preview = ShapeConversionPreview(original: images.original, result: images.result, skipped: proposal.skipped) { [weak self] in
            guard let self, self.selection == selected else { return false }
            return self.convertGeometry?(proposal) == true
        }
        let controller = UIHostingController(rootView: preview)
        controller.modalPresentationStyle = .formSheet
        controller.preferredContentSize = CGSize(width: 520, height: 440)
        presenter.present(controller, animated: true)
    }
}

struct ShapeConversionPreview: View {
    let original: UIImage
    let result: UIImage
    let skipped: Int
    var title = "In Formen umwandeln"
    let apply: () -> Bool
    @Environment(\.dismiss) private var dismiss
    @State private var stale = false

    var body: some View {
        NavigationStack {
            VStack(spacing: 16) {
                HStack(spacing: 12) {
                    panel("Original", image: original)
                    panel("Vorschau", image: result)
                }
                if skipped > 0 { Text("Unveränderte Striche: \(skipped)").foregroundStyle(.secondary) }
                if stale { Text("Die Auswahl ist nicht mehr verfügbar. Wähle die Striche erneut aus.").foregroundStyle(.red) }
            }
            .padding()
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Abbrechen") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Anwenden") {
                        if apply() { dismiss() } else { stale = true }
                    }
                    .disabled(stale)
                }
            }
        }
    }

    private func panel(_ title: String, image: UIImage) -> some View {
        VStack {
            Text(title).font(.headline)
            Image(uiImage: image).resizable().scaledToFit().padding(10)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(.white, in: RoundedRectangle(cornerRadius: 12))
                .overlay(RoundedRectangle(cornerRadius: 12).stroke(.secondary.opacity(0.3)))
        }
    }
}
