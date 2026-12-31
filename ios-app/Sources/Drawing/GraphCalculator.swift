import SwiftUI

struct GraphDefinition: Codable, Equatable {
    struct Equation: Codable, Equatable {
        var a: Double = 0
        var b: Double = 1
        var c: Double = 0
        func evaluate(_ x: Double) -> Double { (a * x + b) * x + c }
    }
    var equations = [Equation()]
    var xLimit = 6
    var yLimit = 6

    func shape(page: CGSize, paper: String) -> PageShape {
        let pitch = ConstructionGuides.spacing(paper) ?? (paper == "wide" ? 25 : 16)
        let origin = CGPoint(x: 8 + ((page.width / 2 - 8) / pitch).rounded() * pitch,
                             y: 8 + ((page.height / 2 - 8) / pitch).rounded() * pitch)
        let scale = min(pitch, (page.width/2 - pitch) / CGFloat(max(1, xLimit)),
                        (page.height/2 - pitch) / CGFloat(max(1, yLimit)))
        return PageShape(kind: .freehand, vertices: [PageShapePoint(origin),
            PageShapePoint(x: origin.x + max(1, scale), y: origin.y),
            PageShapePoint(x: origin.x, y: origin.y - max(1, scale))],
            closed: false, strokeColor: "#1761A5", strokeWidth: 1.4, graph: self)
    }

    func paths(_ basis: [CGPoint]) -> [[CGPoint]] {
        guard basis.count == 3, (1...50).contains(xLimit), (1...50).contains(yLimit) else { return [] }
        let o = basis[0], u = basis[1], v = basis[2]
        func p(_ x: Double, _ y: Double) -> CGPoint {
            let tx = CGFloat(x), ty = CGFloat(y)
            return CGPoint(x: o.x + tx * (u.x-o.x) + ty * (v.x-o.x), y: o.y + tx * (u.y-o.y) + ty * (v.y-o.y))
        }
        let w = Double(xLimit), h = Double(yLimit)
        var lines = [[p(-w, 0), p(w, 0)], [p(0, -h), p(0, h)]]
        for x in -xLimit...xLimit { lines.append([p(Double(x), -0.11), p(Double(x), 0.11)]) }
        for y in -yLimit...yLimit { lines.append([p(-0.11, Double(y)), p(0.11, Double(y))]) }
        for equation in equations.prefix(4) {
            var segment: [CGPoint] = []
            let steps = max(24, 320 / xLimit)
            for index in (-xLimit * steps)...(xLimit * steps) {
                let x = Double(index) / Double(steps), y = equation.evaluate(x)
                if y.isFinite && abs(y) <= h {
                    segment.append(p(x, y))
                } else {
                    if segment.count > 1 { lines.append(segment) }
                    segment.removeAll(keepingCapacity: true)
                }
            }
            if segment.count > 1 { lines.append(segment) }
        }
        return lines
    }
}

struct GraphCalculator: View {
    @State var graph: GraphDefinition
    let apply: (GraphDefinition) -> Void
    @Environment(\.dismiss) private var dismiss
    var body: some View {
        NavigationStack {
            Form {
                Section("Vorschau") {
                    Canvas { context, size in
                        let o = CGPoint(x: size.width / 2, y: size.height / 2)
                        let unit = min(o.x / CGFloat(graph.xLimit), o.y / CGFloat(graph.yLimit))
                        let basis = [o, CGPoint(x: o.x+unit, y: o.y), CGPoint(x: o.x, y: o.y-unit)]
                        for line in graph.paths(basis) {
                            var path = Path()
                            path.addLines(line)
                            context.stroke(path, with: .color(.blue), lineWidth: 1.4)
                        }
                    }.frame(height: 190)
                }
                Section("y = ax² + bx + c") {
                    ForEach(graph.equations.indices, id: \.self) { i in
                        HStack {
                            coefficient("a", $graph.equations[i].a)
                            coefficient("b", $graph.equations[i].b)
                            coefficient("c", $graph.equations[i].c)
                            if graph.equations.count > 1 {
                                Button(role: .destructive) { graph.equations.remove(at: i) } label: { Image(systemName: "minus.circle") }.buttonStyle(.borderless)
                            }
                        }
                    }
                    Button("Funktion hinzufügen") { graph.equations.append(.init(a: 1, b: 0)) }.disabled(graph.equations.count >= 4)
                }
                Section("Achsen") {
                    Stepper("x von −\(graph.xLimit) bis \(graph.xLimit)", value: $graph.xLimit, in: 1...50)
                    Stepper("y von −\(graph.yLimit) bis \(graph.yLimit)", value: $graph.yLimit, in: 1...50)
                }
            }
            .navigationTitle("Graphen zeichnen")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Abbrechen") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) { Button("Anwenden") { apply(graph); dismiss() } }
            }
        }
    }

    private func coefficient(_ label: String, _ value: Binding<Double>) -> some View {
        HStack(spacing: 3) {
            Text(label)
            TextField(label, value: value, format: .number).textFieldStyle(.roundedBorder).keyboardType(.numbersAndPunctuation)
        }
    }
}
