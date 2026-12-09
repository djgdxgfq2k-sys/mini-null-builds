import PencilKit
import SwiftUI
import UIKit

/// Ruled lines for the neural handwriting style sample (canvas points, y down). Each line carries its sentence,
/// baseline and em (baseline to ascender line), so the server can normalise scale and use the ink as a priming
/// sequence for the neural engine (`POST /handwriting/style-sample`).
struct StyleSampleSheet: Equatable {
    struct Line: Equatable { var text: String; var baseline: CGFloat; var em: CGFloat; var rect: CGRect }

    /// German pangram, a natural German sentence and an English pangram.
    static let sentences = [
        "Zwölf Boxkämpfer jagen Viktor quer über den großen Sylter Deich.",
        "Heute lerne ich für die Mathearbeit am Freitag.",
        "The quick brown fox jumps over the lazy dog.",
    ]

    let size: CGSize
    let lines: [Line]

    init(width: CGFloat, sentences: [String] = Self.sentences) {
        let margin: CGFloat = 28, em: CGFloat = 30, pitch: CGFloat = em * 3.2
        var y: CGFloat = 80
        var lines: [Line] = []
        for text in sentences {
            lines.append(Line(text: text, baseline: y, em: em,
                              rect: CGRect(x: margin, y: y - em * 1.9, width: max(200, width - 2 * margin), height: em * 2.8)))
            y += pitch
        }
        self.lines = lines
        size = CGSize(width: width, height: y - pitch + em * 1.6 + margin)
    }

    /// Line a stroke belongs to (by the centre of its bounds), or nil for ink outside every line.
    func line(for bounds: CGRect) -> Int? {
        let c = CGPoint(x: bounds.midX, y: bounds.midY)
        return lines.firstIndex { $0.rect.contains(c) }
    }

    /// Strokes per line in time order (PencilKit keeps drawing order), `[[x, y, t, f, w], …]` like the calibration.
    func payload(for drawing: PKDrawing) -> [String: Any] {
        var perLine = Array(repeating: [[[Double]]](), count: lines.count)
        for stroke in drawing.strokes {
            let pts = CalibrationSheet.points(of: stroke)
            guard pts.count >= 2, let i = line(for: stroke.renderBounds) else { continue }
            perLine[i].append(pts)
        }
        let json: [[String: Any]] = lines.enumerated().compactMap { i, l in
            guard !perLine[i].isEmpty else { return nil }
            return ["text": l.text, "baseline": Double(l.baseline), "em": Double(l.em), "strokes": perLine[i]]
        }
        return ["lines": json, "language": "de,en"]
    }

    func writtenLines(in drawing: PKDrawing) -> Int {
        Set(drawing.strokes.compactMap { line(for: $0.renderBounds) }).count
    }
}

/// How tidy the neural handwriting is (0 = quick notes, 1 = neat). Sent with every `write_text` job.
enum HandwritingNeatness {
    static let key = "nullmini.companion.ink.neatness"
    static let defaultValue = 0.7
    static var current: Double {
        let v = UserDefaults.standard.object(forKey: key) as? Double ?? defaultValue
        return min(max(v, 0), 1)
    }
}

/// "Stilprobe aufnehmen": write three short sentences once; the server then writes in this style
/// (neural engine) without any retraining. Deliberately minimal: lines, one hint, one slider.
@MainActor struct StyleSampleCaptureView: View {
    var onDone: () -> Void
    @State private var drawing = PKDrawing()
    @State private var sending = false
    @State private var result: String?
    @State private var failure: String?
    @AppStorage(HandwritingNeatness.key) private var neatness = HandwritingNeatness.defaultValue

    var body: some View {
        NavigationStack {
            GeometryReader { geo in
                let sheet = StyleSampleSheet(width: max(600, geo.size.width))
                ScrollView(.vertical) {
                    ZStack(alignment: .topLeading) {
                        StyleSampleGuides(sheet: sheet)
                        StyleSampleCanvas(drawing: $drawing)
                    }
                    .frame(width: sheet.size.width, height: sheet.size.height)
                }
                .safeAreaInset(edge: .bottom) { footer(sheet: sheet) }
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) { Button("Schließen", action: onDone) }
                    ToolbarItem(placement: .primaryAction) {
                        Button("Senden") { send(sheet: sheet) }.disabled(sending || drawing.strokes.isEmpty)
                    }
                    ToolbarItem(placement: .secondaryAction) {
                        Button("Alles löschen", role: .destructive) { drawing = PKDrawing(); result = nil; failure = nil }
                    }
                }
            }
            .navigationTitle("Stilprobe aufnehmen")
            .navigationBarTitleDisplayMode(.inline)
        }
    }

    private func footer(sheet: StyleSampleSheet) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Schreib die Sätze auf die Linien, so wie du sonst schreibst. \(sheet.writtenLines(in: drawing)) von \(sheet.lines.count) Zeilen.")
                .font(.footnote).foregroundStyle(.secondary)
            HStack(spacing: 10) {
                Text("Schrift").font(.footnote.weight(.semibold))
                Text("flüchtig").font(.caption).foregroundStyle(.secondary)
                Slider(value: $neatness, in: 0...1)
                Text("ordentlich").font(.caption).foregroundStyle(.secondary)
            }
            if sending { ProgressView("Wird gespeichert …") }
            if let result { Text(result).font(.footnote).foregroundStyle(.green) }
            if let failure { Text(failure).font(.footnote).foregroundStyle(.red) }
        }
        .padding(12).frame(maxWidth: .infinity, alignment: .leading).background(.bar)
    }

    private func send(sheet: StyleSampleSheet) {
        let body = sheet.payload(for: drawing)
        sending = true; failure = nil; result = nil
        Task {
            defer { sending = false }
            do {
                let (json, _) = try await CompanionHTTP.request("/handwriting/style-sample", method: "POST", json: body, timeout: 30)
                result = Self.summary(json)
            } catch { failure = error.localizedDescription }
        }
    }

    nonisolated static func summary(_ json: [String: Any]) -> String {
        let lines = (json["lines"] as? NSNumber)?.intValue ?? 0
        let engine = json["engine"] as? [String: Any] ?? [:]
        let active = engine["active"] as? String
        let tail = active == "neural" ? "Neue Texte werden in diesem Stil geschrieben."
                                      : "Gespeichert. Die neuronale Schrift ist am Server noch nicht aktiv."
        return "Stilprobe mit \(lines) Zeile\(lines == 1 ? "" : "n") gespeichert. " + tail
    }
}

/// Baselines, dashed ascender lines and the sentence to copy, behind the canvas.
private struct StyleSampleGuides: View {
    let sheet: StyleSampleSheet
    var body: some View {
        Canvas { ctx, _ in
            for line in sheet.lines {
                var base = Path(); base.move(to: CGPoint(x: line.rect.minX, y: line.baseline)); base.addLine(to: CGPoint(x: line.rect.maxX, y: line.baseline))
                ctx.stroke(base, with: .color(.blue.opacity(0.45)), lineWidth: 1)
                var top = Path(); top.move(to: CGPoint(x: line.rect.minX, y: line.baseline - line.em)); top.addLine(to: CGPoint(x: line.rect.maxX, y: line.baseline - line.em))
                ctx.stroke(top, with: .color(.gray.opacity(0.25)), style: StrokeStyle(lineWidth: 1, dash: [4, 4]))
                ctx.draw(Text(line.text).font(.system(size: 13)).foregroundColor(.secondary),
                         at: CGPoint(x: line.rect.minX, y: line.rect.minY), anchor: .topLeading)
            }
        }
    }
}

/// Transparent PencilKit canvas with a plain pen; the raw, time-ordered points are what the server learns from.
private struct StyleSampleCanvas: UIViewRepresentable {
    @Binding var drawing: PKDrawing

    func makeCoordinator() -> Coordinator { Coordinator(drawing: $drawing) }

    func makeUIView(context: Context) -> PKCanvasView {
        let view = PKCanvasView()
        view.backgroundColor = .clear
        view.isOpaque = false
        view.drawingPolicy = .default
        view.tool = PKInkingTool(.pen, color: .label, width: 2)
        view.isScrollEnabled = false
        view.drawing = drawing
        view.delegate = context.coordinator
        return view
    }

    func updateUIView(_ view: PKCanvasView, context: Context) {
        if view.drawing.strokes.count != drawing.strokes.count { view.drawing = drawing }
    }

    final class Coordinator: NSObject, PKCanvasViewDelegate {
        var drawing: Binding<PKDrawing>
        init(drawing: Binding<PKDrawing>) { self.drawing = drawing }
        func canvasViewDrawingDidChange(_ canvasView: PKCanvasView) { drawing.wrappedValue = canvasView.drawing }
    }
}
