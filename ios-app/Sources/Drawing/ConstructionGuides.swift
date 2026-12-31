import UIKit

enum ConstructionGuides {
    static let gridKey = "nullmini.geometry.grid"
    static let angleKey = "nullmini.geometry.angle"
    static let origin: CGFloat = 8

    static func spacing(_ paper: String) -> CGFloat? {
        switch paper {
        case "grid": return 16
        case "grid5mm": return 72 * 5 / 25.4
        default: return nil
        }
    }

    static func intersection(_ p: CGPoint, paper: String, tolerance: CGFloat) -> CGPoint? {
        guard let step = spacing(paper), tolerance > 0 else { return nil }
        func roundToGrid(_ v: CGFloat) -> CGFloat { origin + ((v - origin) / step).rounded() * step }
        let target = CGPoint(x: roundToGrid(p.x), y: roundToGrid(p.y))
        guard target.x >= origin, target.y >= origin,
              hypot(target.x - p.x, target.y - p.y) <= min(tolerance, step * 0.71) else { return nil }
        return target
    }

    struct Match {
        let end: CGPoint
        let reference: [CGPoint]
        let rightAngle: Bool
    }

    static func direction(from a: CGPoint, to b: CGPoint, among shapes: [PageShape], degrees: Int, tolerance: CGFloat) -> Match? {
        let length = hypot(b.x - a.x, b.y - a.y)
        guard tolerance > 0, length > tolerance * 2 else { return nil }
        let angle = atan2(b.y - a.y, b.x - a.x)
        var best = min(tolerance, length * 0.08)
        var result: Match?
        func consider(_ candidate: CGFloat, _ reference: [CGPoint], perpendicular: Bool) {
            let end = CGPoint(x: a.x + length * cos(candidate), y: a.y + length * sin(candidate))
            let error = hypot(end.x - b.x, end.y - b.y)
            if error < best {
                result = Match(end: end, reference: reference, rightAngle: perpendicular)
                best = error
            }
        }
        for shape in shapes where shape.graph == nil && shape.vertices.count <= 16 && ![.ellipse, .curve, .roundedRectangle].contains(shape.kind) {
            let pts = shape.cgPoints
            for i in pts.indices where i + 1 < pts.count || shape.closed {
                let u = pts[i], v = pts[(i + 1) % pts.count]
                guard hypot(u.x - v.x, u.y - v.y) > tolerance,
                      CGRect(x: min(u.x, v.x), y: min(u.y, v.y), width: abs(v.x-u.x), height: abs(v.y-u.y))
                        .insetBy(dx: -12 * tolerance, dy: -12 * tolerance).contains(a) else { continue }
                let base = atan2(v.y - u.y, v.x - u.x)
                let quarter = ((angle - base) / (.pi / 2)).rounded()
                consider(base + quarter * (.pi / 2), [u, v], perpendicular: Int(quarter) % 2 != 0)
            }
        }
        if degrees > 0 {
            let step = CGFloat(degrees) * .pi / 180
            consider((angle / step).rounded() * step, [], perpendicular: false)
        }
        return result
    }
}

@MainActor final class AlignmentPreview {
    private let guide = CAShapeLayer()
    private var hide: DispatchWorkItem?

    func show(_ segments: [[CGPoint]], in view: UIView, scale: CGFloat) {
        hide?.cancel()
        let path = CGMutablePath()
        for points in segments where points.count > 1 { path.addLines(between: points) }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        guide.path = path
        guide.fillColor = nil
        guide.strokeColor = UIColor.systemTeal.withAlphaComponent(0.82).cgColor
        guide.lineWidth = 1.4 / scale
        guide.lineDashPattern = [NSNumber(value: Double(5 / scale)), NSNumber(value: Double(3 / scale))]
        if guide.superlayer !== view.layer { view.layer.addSublayer(guide) }
        CATransaction.commit()
        let work = DispatchWorkItem { [weak self] in self?.guide.removeFromSuperlayer() }
        hide = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.55, execute: work)
    }
}
