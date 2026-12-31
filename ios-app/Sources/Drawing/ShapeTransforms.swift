import UIKit

/// Measurements exclude stroke padding, so changing a pen width does not change a length.
enum ShapeMeasure: Equatable {
    case angle, width, height, side(Int)

    var title: String {
        switch self {
        case .angle: return "Drehen um"
        case .width: return "Breite"
        case .height: return "Höhe"
        case .side(let i): return "Seite \(i + 1)"
        }
    }

    var unit: String { self == .angle ? "°" : "mm" }

    func value(in shape: PageShape) -> CGFloat? {
        switch self {
        case .angle: return 0
        case .width, .height:
            let rect = shape.renderPoints.reduce(CGRect.null) { $0.union(CGRect(origin: $1, size: .zero)) }
            let length = self == .width ? rect.width : rect.height
            return length.isFinite && length > 0.001 ? PenWidthModel.mm(points: length) : nil
        case .side(let i):
            let points = shape.cgPoints
            guard points.indices.contains(i), i + 1 < points.count || shape.closed,
                  ![.curve, .ellipse, .roundedRectangle].contains(shape.kind) else { return nil }
            let a = points[i], b = points[(i + 1) % points.count]
            let length = hypot(a.x - b.x, a.y - b.y)
            return length.isFinite && length > 0.001 ? PenWidthModel.mm(points: length) : nil
        }
    }

    static func choices(for shape: PageShape) -> [Self] {
        var items: [Self] = [.angle, .width, .height]
        if shape.graph == nil, shape.compass == nil, shape.vertices.count <= 12 {
            items += shape.vertices.indices.map { .side($0) }
        }
        return items.filter { $0.value(in: shape) != nil }
    }

    func parse(_ text: String?) -> CGFloat? {
        guard let raw = text?.trimmingCharacters(in: .whitespacesAndNewlines),
              let number = Double(raw.replacingOccurrences(of: ",", with: ".")), number.isFinite else { return nil }
        if self == .angle { return abs(number) <= 360 ? CGFloat(number) : nil }
        return number >= 0.1 && number <= 3000 ? CGFloat(number) : nil
    }
}

extension ShapeConnections {
    var transformCenter: CGPoint {
        let box = bounds
        return box.isNull ? .zero : CGPoint(x: box.midX, y: box.midY)
    }

    /// All coordinates go through the same matrix. Shared endpoints must remain bit-identical.
    func transformed(scale: CGFloat = 1, angle: CGFloat = 0) -> Self {
        guard scale.isFinite, scale > 0, angle.isFinite, scale != 1 || angle != 0 else { return self }
        let center = transformCenter
        let t = CGAffineTransform(translationX: center.x, y: center.y)
            .rotated(by: angle).scaledBy(x: scale, y: scale)
            .translatedBy(x: -center.x, y: -center.y)
        var result = self
        result.members = members.map { $0.transformed(t) }
        return result
    }

    func setting(_ measure: ShapeMeasure, to value: CGFloat, on id: String) -> Self {
        guard let shape = members.first(where: { $0.id == id }), value.isFinite else { return self }
        if measure == .angle { return transformed(angle: value * .pi / 180) }
        guard let length = measure.value(in: shape), length > 0, value > 0 else { return self }
        return transformed(scale: value / length)
    }

    func dragged(from start: CGPoint, to end: CGPoint, rotating: Bool) -> Self {
        let c = transformCenter
        let dx = start.x - c.x, dy = start.y - c.y
        let x = end.x - c.x, y = end.y - c.y
        guard hypot(dx, dy) > 0.001 else { return self }
        if rotating {
            guard hypot(x, y) > 0.001 else { return self }
            var angle = atan2(y, x) - atan2(dy, dx)
            let quarter = (angle / (.pi / 2)).rounded() * (.pi / 2)
            if abs(angle - quarter) < 0.035 { angle = quarter }
            return transformed(angle: angle)
        }
        return transformed(scale: min(20, max(0.05, hypot(x, y) / hypot(dx, dy))))
    }
}

extension PageShape {
    /// Build in local coordinates so drawing, export and hit-testing agree after rotation.
    static func roundedOutline(_ points: [CGPoint]) -> [CGPoint]? {
        guard points.count == 4 else { return nil }
        let a = points[0], b = points[1], d = points[3]
        let w = hypot(b.x - a.x, b.y - a.y), h = hypot(d.x - a.x, d.y - a.y)
        guard w > 0.5, h > 0.5 else { return nil }
        let t = CGAffineTransform(a: (b.x - a.x) / w, b: (b.y - a.y) / w,
                                  c: (d.x - a.x) / h, d: (d.y - a.y) / h, tx: a.x, ty: a.y)
        return GeometricShape.roundedRectangle.points(from: .zero, to: CGPoint(x: w, y: h), samples: [])
            .map { $0.applying(t) }
    }
}

@MainActor enum ShapeEditorPresentation {
    static func presenter(for view: UIView) -> UIViewController? {
        var current = view.window?.rootViewController
        while let presented = current?.presentedViewController { current = presented }
        return current
    }

    static func prompt(_ measure: ShapeMeasure, current: CGFloat, in view: UIView, apply: @escaping (CGFloat) -> Void) {
        let message = measure == .angle
            ? "Winkel von −360° bis 360°. Positive Werte drehen im Uhrzeigersinn."
            : "0,1 bis 3000 mm. Die gesamte Auswahl wird proportional skaliert."
        let alert = UIAlertController(title: "\(measure.title) (\(measure.unit))", message: message, preferredStyle: .alert)
        let accept = UIAlertAction(title: "Anwenden", style: .default) { [weak alert] _ in
            if let value = measure.parse(alert?.textFields?.first?.text) { apply(value) }
        }
        accept.isEnabled = false
        alert.addTextField { field in
            field.placeholder = String(format: "%.2f", current)
            field.keyboardType = measure == .angle ? .numbersAndPunctuation : .decimalPad
            field.addAction(UIAction { [weak field, weak accept] _ in
                accept?.isEnabled = measure.parse(field?.text) != nil
            }, for: .editingChanged)
        }
        alert.addAction(UIAlertAction(title: "Abbrechen", style: .cancel))
        alert.addAction(accept)
        presenter(for: view)?.present(alert, animated: true)
    }
}
