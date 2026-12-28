import PencilKit
import SwiftUI
import UIKit

/// Layout of the calibration sheet in canvas points (y down): two ruled sentence lines and a grid of single-glyph
/// cells. The server reads slant, baseline drift, spacing, joins, pressure and speed from the lines, and letter
/// proportions + personal glyph variants from the cells (`POST /handwriting/calibrate`).
struct CalibrationSheet: Equatable {
    struct Line: Equatable { var text: String; var baseline: CGFloat; var em: CGFloat; var rect: CGRect }
    struct Cell: Equatable {
        var char: String
        var rect: CGRect
        var ascender: CGFloat, xHeight: CGFloat, baseline: CGFloat, descender: CGFloat
    }

    static let sentences = ["Die schnelle Analyse zeigt neue Werte", "Löse: 2x + 5 = 17, also ist x = 6"]
    static let glyphs = Array("aenorstildghmukbzxy0123456789+-=()/").map(String.init)

    let size: CGSize
    let lines: [Line]
    let cells: [Cell]

    init(width: CGFloat) {
        let margin: CGFloat = 28, em: CGFloat = 30
        var lines: [Line] = []
        var y: CGFloat = 70
        for text in Self.sentences {
            lines.append(Line(text: text, baseline: y, em: em,
                              rect: CGRect(x: margin, y: y - em * 1.6, width: max(200, width - 2 * margin), height: em * 2.3)))
            y += em * 2.6
        }
        let cellW: CGFloat = 64, cellH: CGFloat = 74
        let columns = max(4, Int((width - 2 * margin) / cellW))
        var cells: [Cell] = []
        let top = y + 10
        for (i, ch) in Self.glyphs.enumerated() {
            let r = CGRect(x: margin + CGFloat(i % columns) * cellW, y: top + CGFloat(i / columns) * cellH, width: cellW, height: cellH)
            let baseline = r.minY + 52, glyphEm: CGFloat = 34
            cells.append(Cell(char: ch, rect: r, ascender: baseline - glyphEm, xHeight: baseline - glyphEm * 0.55,
                              baseline: baseline, descender: baseline + glyphEm * 0.3))
        }
        self.lines = lines
        self.cells = cells
        size = CGSize(width: width, height: (cells.last?.rect.maxY ?? y) + margin)
    }

    enum Slot: Equatable { case line(Int), cell(Int) }

    /// Which part of the sheet a stroke belongs to (by the centre of its bounds). `nil` = scribble outside.
    func slot(for bounds: CGRect) -> Slot? {
        let c = CGPoint(x: bounds.midX, y: bounds.midY)
        if let i = lines.firstIndex(where: { $0.rect.contains(c) }) { return .line(i) }
        if let i = cells.firstIndex(where: { $0.rect.contains(c) }) { return .cell(i) }
        return nil
    }

    /// `[[x, y, t, f, w], …]` per stroke in canvas points. Pencil force (0 … ~4.17) is scaled to 0 … 1.
    static func points(of stroke: PKStroke) -> [[Double]] {
        let raw = stroke.path.map { $0 }
        let maxForce = raw.map(\.force).max() ?? 0
        let forceScale: CGFloat = maxForce > 1 ? 1 / 4.1667 : 1
        return raw.map { p in
            let loc = p.location.applying(stroke.transform)
            return [Double(loc.x), Double(loc.y), Double(p.timeOffset), Double(min(1, max(0, p.force * forceScale))), Double(p.size.width)]
        }
    }

    /// The JSON body for `POST /handwriting/calibrate`.
    func payload(for drawing: PKDrawing) -> [String: Any] {
        var lineStrokes = Array(repeating: [[[Double]]](), count: lines.count)
        var cellStrokes = Array(repeating: [[[Double]]](), count: cells.count)
        for stroke in drawing.strokes {
            let pts = Self.points(of: stroke)
            guard pts.count >= 2 else { continue }
            switch slot(for: stroke.renderBounds) {
            case .line(let i): lineStrokes[i].append(pts)
            case .cell(let i): cellStrokes[i].append(pts)
            case nil: continue
            }
        }
        let lineJSON: [[String: Any]] = lines.enumerated().map { i, l in
            ["text": l.text, "baseline": Double(l.baseline), "em": Double(l.em), "strokes": lineStrokes[i]]
        }
        let glyphJSON: [[String: Any]] = cells.enumerated().compactMap { i, c in
            guard !cellStrokes[i].isEmpty else { return nil }
            return ["char": c.char, "box": [c.rect.minX, c.rect.minY, c.rect.width, c.rect.height].map { Double($0) },
                    "ascender": Double(c.ascender), "x_height": Double(c.xHeight), "baseline": Double(c.baseline),
                    "descender": Double(c.descender), "strokes": cellStrokes[i]]
        }
        return ["lines": lineJSON, "glyphs": glyphJSON]
    }

    func filledCells(in drawing: PKDrawing) -> Int {
        Set(drawing.strokes.compactMap { s -> Int? in if case .cell(let i) = slot(for: s.renderBounds) { return i }; return nil }).count
    }
}

/// Full-screen sheet: write the two sentences and the glyph cells with the Pencil, then send them to the server,
/// which saves your personal style profile. Until then the server writes with its baseline profile.
@MainActor struct HandwritingCalibrationView: View {
    var onDone: () -> Void
    @State private var drawing = PKDrawing()
    @State private var sending = false
    @State private var result: String?
    @State private var failure: String?

    var body: some View {
        NavigationStack {
            GeometryReader { geo in
                let sheet = CalibrationSheet(width: max(600, geo.size.width))
                ScrollView([.vertical]) {
                    ZStack(alignment: .topLeading) {
                        CalibrationGuides(sheet: sheet)
                        CalibrationCanvas(drawing: $drawing)
                    }
                    .frame(width: sheet.size.width, height: sheet.size.height)
                }
                .safeAreaInset(edge: .bottom) { footer(sheet: sheet) }
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) { Button("Schließen", action: onDone) }
                    ToolbarItem(placement: .primaryAction) {
                        Button("Senden") { send(sheet: sheet) }.disabled(sending || drawing.strokes.isEmpty)
                    }
                    ToolbarItem(placement: .secondaryAction) { Button("Alles löschen", role: .destructive) { drawing = PKDrawing(); result = nil } }
                }
            }
            .navigationTitle("Handschrift kalibrieren")
            .navigationBarTitleDisplayMode(.inline)
        }
    }

    private func footer(sheet: CalibrationSheet) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("Schreib beide Sätze auf die Linien und je ein Zeichen pro Kästchen, so wie du normal schreibst. Mindestens die Sätze und ein paar Buchstaben-Kästchen ausfüllen.")
                .font(.footnote).foregroundStyle(.secondary)
            Text("\(sheet.filledCells(in: drawing)) von \(sheet.cells.count) Kästchen ausgefüllt").font(.footnote.weight(.semibold))
            if sending { ProgressView("Wird ausgewertet …") }
            if let result { Text(result).font(.footnote).foregroundStyle(.green) }
            if let failure { Text(failure).font(.footnote).foregroundStyle(.red) }
        }
        .padding(12).frame(maxWidth: .infinity, alignment: .leading).background(.bar)
    }

    private func send(sheet: CalibrationSheet) {
        let body = sheet.payload(for: drawing)
        sending = true; failure = nil; result = nil
        Task {
            defer { sending = false }
            do {
                let (json, _) = try await CompanionHTTP.request("/handwriting/calibrate", method: "POST", json: body, timeout: 30)
                result = Self.summary(json)
            } catch { failure = error.localizedDescription }
        }
    }

    static func summary(_ json: [String: Any]) -> String {
        let m = json["measured"] as? [String: Any] ?? [:]
        func v(_ k: String) -> Double? { (m[k] as? NSNumber)?.doubleValue }
        var parts: [String] = []
        if let s = v("slant_deg") { parts.append(String(format: "Neigung %.1f°", s)) }
        if let s = v("space_em") { parts.append(String(format: "Wortabstand %.2f em", s)) }
        if let s = v("speed_pt_s") { parts.append(String(format: "Tempo %.0f pt/s", s)) }
        if let s = v("pressure") { parts.append(String(format: "Druck %.2f", s)) }
        let glyphs = (json["glyph_files"] as? NSNumber)?.intValue ?? 0
        return "Gespeichert: " + (parts.isEmpty ? "Profil" : parts.joined(separator: " · ")) + " · \(glyphs) eigene Zeichen."
    }
}

/// Lines, cells and printed hints behind the canvas.
private struct CalibrationGuides: View {
    let sheet: CalibrationSheet
    var body: some View {
        Canvas { ctx, _ in
            for line in sheet.lines {
                var base = Path(); base.move(to: CGPoint(x: line.rect.minX, y: line.baseline)); base.addLine(to: CGPoint(x: line.rect.maxX, y: line.baseline))
                ctx.stroke(base, with: .color(.blue.opacity(0.45)), lineWidth: 1)
                var top = Path(); top.move(to: CGPoint(x: line.rect.minX, y: line.baseline - line.em)); top.addLine(to: CGPoint(x: line.rect.maxX, y: line.baseline - line.em))
                ctx.stroke(top, with: .color(.gray.opacity(0.25)), style: StrokeStyle(lineWidth: 1, dash: [4, 4]))
                ctx.draw(Text(line.text).font(.system(size: 12)).foregroundColor(.secondary),
                         at: CGPoint(x: line.rect.minX, y: line.rect.minY), anchor: .topLeading)
            }
            for cell in sheet.cells {
                ctx.stroke(Path(cell.rect.insetBy(dx: 2, dy: 2)), with: .color(.gray.opacity(0.3)), lineWidth: 1)
                var base = Path(); base.move(to: CGPoint(x: cell.rect.minX + 6, y: cell.baseline)); base.addLine(to: CGPoint(x: cell.rect.maxX - 6, y: cell.baseline))
                ctx.stroke(base, with: .color(.blue.opacity(0.4)), lineWidth: 1)
                var xh = Path(); xh.move(to: CGPoint(x: cell.rect.minX + 6, y: cell.xHeight)); xh.addLine(to: CGPoint(x: cell.rect.maxX - 6, y: cell.xHeight))
                ctx.stroke(xh, with: .color(.gray.opacity(0.2)), style: StrokeStyle(lineWidth: 1, dash: [3, 3]))
                ctx.draw(Text(cell.char).font(.system(size: 11)).foregroundColor(.secondary),
                         at: CGPoint(x: cell.rect.minX + 6, y: cell.rect.minY + 4), anchor: .topLeading)
            }
        }
    }
}

/// Transparent PencilKit canvas with a plain pen (what the user writes is measured, so no smoothing tools).
private struct CalibrationCanvas: UIViewRepresentable {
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
        // Only external change is "Alles löschen"; comparing stroke counts avoids diffing whole drawings.
        if view.drawing.strokes.count != drawing.strokes.count { view.drawing = drawing }
    }

    final class Coordinator: NSObject, PKCanvasViewDelegate {
        var drawing: Binding<PKDrawing>
        init(drawing: Binding<PKDrawing>) { self.drawing = drawing }
        func canvasViewDrawingDidChange(_ canvasView: PKCanvasView) { drawing.wrappedValue = canvasView.drawing }
    }
}
