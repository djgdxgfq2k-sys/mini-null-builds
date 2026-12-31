import SwiftUI
import PencilKit

/// Coordinates are relative to the baseline in cap-height units.
struct MathInk {
    var lines: [[CGPoint]] = []
    var width: CGFloat = 0

    mutating func place(_ part: Self, x: CGFloat, y: CGFloat, scale: CGFloat) {
        for line in part.lines {
            lines.append(line.map { CGPoint(x: x + $0.x * scale, y: y + $0.y * scale) })
        }
        width = max(width, x + part.width * scale)
    }

    var bounds: CGRect {
        lines.joined().reduce(CGRect.null) { $0.union(CGRect(origin: $1, size: .zero)) }
    }

    static func parse(_ raw: String) throws -> Self {
        guard !raw.isEmpty, raw.count <= 200 else { throw NotebookError.invalid("Bitte 1 bis 200 Zeichen eingeben.") }
        let input = raw.replacingOccurrences(of: "\\frac", with: "§")
        var cursor = input.startIndex
        let invalid = NotebookError.invalid("Klammern oder Exponenten prüfen.")
        func expression(depth: Int, single: Bool = false) throws -> MathInk {
            guard depth < 10 else { throw invalid }
            var result = MathInk()
            while cursor < input.endIndex {
                let c = input[cursor]
                cursor = input.index(after: cursor)
                if c == "}" {
                    guard depth > 0, !single, !result.lines.isEmpty else { throw invalid }
                    return result
                }
                if c == "{" {
                    let child = try expression(depth: depth + 1)
                    result.place(child, x: result.width, y: 0, scale: 1)
                } else if c == "§" {
                    let numerator = try expression(depth: depth + 1, single: true)
                    let denominator = try expression(depth: depth + 1, single: true)
                    guard !numerator.lines.isEmpty, !denominator.lines.isEmpty else { throw invalid }
                    let w = max(numerator.width, denominator.width) * 0.84 + 0.36
                    let x = result.width
                    result.place(numerator, x: x + (w - numerator.width * 0.84) / 2, y: -0.57 - numerator.bounds.maxY * 0.84, scale: 0.84)
                    result.place(denominator, x: x + (w - denominator.width * 0.84) / 2, y: -0.21 - denominator.bounds.minY * 0.84, scale: 0.84)
                    result.lines.append([CGPoint(x: x, y: -0.39), CGPoint(x: x + w, y: -0.39)])
                    result.width = x + w + 0.15
                } else if c == "^" || c == "_" {
                    let script = try expression(depth: depth + 1, single: true)
                    guard !script.lines.isEmpty else { throw invalid }
                    result.place(script, x: result.width, y: c == "^" ? -0.64 : 0.29, scale: 0.61)
                } else if c.isWhitespace {
                    result.width += 0.36
                } else {
                    let sub = Array("₀₁₂₃₄₅₆₇₈₉").firstIndex(of: c).map { Array("0123456789")[$0] }
                    let sup = StrokeFont.superscripts[c]
                    guard let glyph = StrokeFont.glyph(for: sup ?? sub ?? c) else {
                        throw NotebookError.invalid("Zeichen „\(c)“ wird noch nicht unterstützt.")
                    }
                    let shape = MathInk(lines: glyph.strokes.map { line in line.map { CGPoint(x: $0.x, y: $0.y - 1) } }, width: glyph.advance + 0.12)
                    result.place(shape, x: result.width, y: sup != nil ? -0.64 : (sub != nil ? 0.29 : 0), scale: sup == nil && sub == nil ? 1 : 0.61)
                }
                if single { return result }
            }
            guard depth == 0, !result.lines.isEmpty else { throw invalid }
            return result
        }
        return try expression(depth: 0)
    }

    func strokes(anchor: CGPoint, height: CGFloat, page: CGSize, color: UIColor) throws -> [PKStroke] {
        let box = bounds
        guard height > 0, anchor.x >= 0, anchor.y >= 0, anchor.x + box.width * height + 2 <= page.width,
              anchor.y + box.height * height + 2 <= page.height else { throw NotebookError.invalid("Formel passt nicht auf die Seite.") }
        return AssistantInk.mark(lines.filter { !$0.isEmpty }.map { line in
            let placed = line.map { CGPoint(x: anchor.x + ($0.x - box.minX) * height, y: anchor.y + ($0.y - box.minY) * height) }
            return StrokeFactory.stroke(points: GeometricInk.densified(placed), color: color, width: max(0.7, height * 0.075))
        })
    }
}

struct MathInkPanel: View {
    let commands: CanvasCommands
    let page: CGSize
    let paper: String
    let color: String
    @State private var graphEditor = false
    @State private var input = "\\frac{x^2+1}{a_1}"
    @State private var row = 4
    @State private var column = 3
    @State private var size = 1.0
    @State private var status = ""

    var body: some View {
        let grid = ConstructionGuides.spacing(paper)
        let pitch: CGFloat = grid ?? (paper == "wide" ? 25 : 16)
        let top: CGFloat = grid != nil ? 8 : (paper == "lined" || paper == "wide" ? 50 : 8)
        let anchor = CGPoint(x: 8 + CGFloat(column) * pitch, y: top + CGFloat(row) * pitch)
        VStack(alignment: .leading, spacing: 14) {
            Button("Graphen zeichnen …") { graphEditor = true }
                .sheet(isPresented: $graphEditor) {
                    GraphCalculator(graph: GraphDefinition()) { graph in commands.target?.plot(graph) }
                }
            Text("Formel als Handschrift").font(.headline)
            TextField("z. B. x^{12} + a_1", text: $input).textFieldStyle(.roundedBorder)
                .textInputAutocapitalization(.never).autocorrectionDisabled()
            Text("Bruch mit \\frac{a}{b}, Potenz mit ^ und Index mit _.").font(.caption)
            Stepper("Zeile \(row + 1)", value: $row, in: 0...max(0, Int((page.height-top)/pitch)))
            Stepper("Spalte \(column + 1)", value: $column, in: 0...max(0, Int((page.width-8)/pitch)))
            Slider(value: $size, in: 0.5...3, step: 0.25).accessibilityLabel("Zeichenhöhe")
            if let layout = try? MathInk.parse(input),
               let strokes = try? layout.strokes(anchor: anchor, height: pitch * size, page: page, color: UIColor(hex: color)) {
                let drawing = PKDrawing(strokes: strokes)
                Image(uiImage: drawing.paperImage(from: drawing.bounds.insetBy(dx: -4, dy: -4), scale: min(3, 900/max(1,drawing.bounds.width))))
                    .resizable().scaledToFit().frame(maxHeight: 150).background(.white)
            }
            Button("Formel einsetzen") {
                do {
                    let layout = try MathInk.parse(input)
                    let strokes = try layout.strokes(anchor: anchor, height: pitch * size, page: page, color: UIColor(hex: color))
                    commands.append(strokes)
                    status = "\(strokes.count) Striche eingefügt."
                } catch { status = error.localizedDescription }
            }.buttonStyle(.borderedProminent)
            Text(status).font(.caption)
        }
    }
}
