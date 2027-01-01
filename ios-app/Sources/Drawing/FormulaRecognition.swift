import SwiftUI
import PencilKit
import Vision

enum FormulaRecognition {
    static func normalize(_ raw: String) -> String {
        var result = raw.precomposedStringWithCanonicalMapping
            .replacingOccurrences(of: "−", with: "-").replacingOccurrences(of: "÷", with: "/")
            .replacingOccurrences(of: "×", with: "*").replacingOccurrences(of: "·", with: "*")
            .replacingOccurrences(of: "（", with: "(").replacingOccurrences(of: "）", with: ")")
            .replacingOccurrences(of: "⁄", with: "/").replacingOccurrences(of: "½", with: "\\frac{1}{2}")
            .replacingOccurrences(of: "¼", with: "\\frac{1}{4}").replacingOccurrences(of: "¾", with: "\\frac{3}{4}")
        for (index, c) in "⁰¹²³⁴⁵⁶⁷⁸⁹".enumerated() {
            result = result.replacingOccurrences(of: String(c), with: "^\(index)")
        }
        for (index, c) in "₀₁₂₃₄₅₆₇₈₉".enumerated() {
            result = result.replacingOccurrences(of: String(c), with: "_\(index)")
        }
        return result.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    static func read(_ drawing: PKDrawing, depth: Int = 0) -> String {
        guard !drawing.strokes.isEmpty, !drawing.bounds.isEmpty else { return "" }
        if depth < 3, let bar = drawing.strokes.indices.first(where: { i in
            let box = drawing.strokes[i].renderBounds
            return box.width > 0.62 * drawing.bounds.width && box.height < 0.12 * box.width
        }) {
            let y = drawing.strokes[bar].renderBounds.midY
            let rest = drawing.strokes.enumerated().filter { $0.offset != bar }.map(\.element)
            let top = rest.filter { $0.renderBounds.maxY <= y }
            let bottom = rest.filter { $0.renderBounds.minY >= y }
            if !top.isEmpty, !bottom.isEmpty, top.count + bottom.count == rest.count {
                let a = read(PKDrawing(strokes: top), depth: depth + 1)
                let b = read(PKDrawing(strokes: bottom), depth: depth + 1)
                if !a.isEmpty, !b.isEmpty { return "\\frac{\(a)}{\(b)}" }
            }
        }
        let rect = drawing.bounds.insetBy(dx: -6, dy: -6)
        let scale = min(5, 1800 / max(rect.width, rect.height))
        let format = UIGraphicsImageRendererFormat()
        format.scale = scale
        let image = UIGraphicsImageRenderer(size: rect.size, format: format).image { context in
            UIColor.white.setFill()
            context.fill(CGRect(origin: .zero, size: rect.size))
            drawing.paperImage(from: rect, scale: scale).draw(at: .zero)
        }
        guard let cg = image.cgImage else { return "" }
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.usesLanguageCorrection = false
        request.recognitionLanguages = ["de-DE", "en-US"]
        try? VNImageRequestHandler(cgImage: cg).perform([request])
        let fragments = (request.results ?? []).compactMap { observation -> HandwritingRecognition.Fragment? in
            guard let match = observation.topCandidates(1).first else { return nil }
            return .init(text: match.string, box: observation.boundingBox)
        }
        return normalize(HandwritingRecognition.lines(fragments).joined(separator: " "))
    }
}

extension LassoSelectionView {
    func previewFormula() {
        guard let presenter = ShapeEditorPresentation.presenter(for: self), let original = drawing?(), !selection.isEmpty else { return }
        let indices = selection
        let ink = LassoSelection.selected(original, indices)
        let box = ink.bounds
        guard !box.isEmpty, !box.isInfinite else { return }
        let apply: (String) -> Bool = { [weak self] value in
            guard let self, self.isUserInteractionEnabled, self.window != nil, self.selection == indices,
                  let commit = self.commit, let commitTexts = self.commitTexts, let boxes = self.textsProvider?(),
                  self.drawing?().dataRepresentation() == original.dataRepresentation() else { return false }
            let textWidth: CGFloat = CGFloat(value.count) * 11 + 16
            let availableWidth: CGFloat = max(40, self.bounds.width - box.minX)
            let width: CGFloat = min(max(box.width, textWidth), availableWidth)
            let rows: CGFloat = ceil(textWidth / width)
            let height: CGFloat = max(box.height, 26 * rows + 16)
            let text = TextBox(text: value, x: Double(box.minX), y: Double(box.minY), width: Double(width),
                               height: Double(height), fontSize: 17, fontName: "mono")
            self.beginUndoGroup?()
            defer { self.endUndoGroup?() }
            commitTexts(boxes + [text])
            commit(LassoSelection.removing(original, indices))
            self.clearSelection()
            return true
        }
        let view = FormulaCorrection(ink: ink, apply: apply)
        let controller = UIHostingController(rootView: view)
        controller.modalPresentationStyle = UIModalPresentationStyle.formSheet
        presenter.present(controller, animated: true)
    }
}

private struct FormulaCorrection: View {
    let ink: PKDrawing
    let apply: (String) -> Bool
    @Environment(\.dismiss) private var dismiss
    @State private var value = ""
    @State private var loading = true
    @State private var stale = false
    var body: some View {
        NavigationStack {
            VStack(spacing: 18) {
                Image(uiImage: ink.paperImage(from: ink.bounds, scale: min(4, 1200 / max(ink.bounds.width, ink.bounds.height))))
                    .resizable().scaledToFit().frame(maxHeight: 140).padding().background(.white)
                if loading { ProgressView() }
                TextField("Formel korrigieren", text: $value, axis: .vertical)
                    .font(.body.monospaced()).textInputAutocapitalization(.never).autocorrectionDisabled().textFieldStyle(.roundedBorder)
                    .disabled(loading)
                if let layout = try? MathInk.parse(value),
                   let strokes = try? layout.strokes(anchor: CGPoint(x: 8, y: 8), height: 22,
                                                      page: CGSize(width: 3000, height: 500), color: .black) {
                    let drawing = PKDrawing(strokes: strokes)
                    Image(uiImage: drawing.paperImage(from: drawing.bounds, scale: 1.5))
                        .resizable().scaledToFit().frame(maxHeight: 100).padding().background(.white)
                }
                Text(stale ? "Auswahl wurde geändert." : "Die Tinte wird durch ein bearbeitbares Textfeld mit der eingegebenen Formel ersetzt.").font(.caption)
            }
            .padding()
            .navigationTitle("Formel prüfen")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Abbrechen") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Ersetzen") { if apply(value) { dismiss() } else { stale = true } }
                        .disabled(loading || stale || value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
            .task {
                let source = ink
                value = await Task.detached(priority: .userInitiated) { FormulaRecognition.read(source) }.value
                loading = false
            }
        }
    }
}
