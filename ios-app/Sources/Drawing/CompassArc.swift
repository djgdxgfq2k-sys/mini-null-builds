import UIKit

/// Page-space construction. A sampled outline is stored alongside it for older readers.
struct CompassArc: Codable, Equatable {
    var pivot: CGPoint
    var radius: CGFloat
    var start: CGFloat
    var sweep: CGFloat
    var full: Bool { abs(sweep) >= 2 * .pi - 0.00001 }

    func point(at fraction: CGFloat) -> CGPoint {
        let angle = start + fraction * sweep
        return CGPoint(x: pivot.x + radius * cos(angle), y: pivot.y + radius * sin(angle))
    }

    var outline: [PageShapePoint] {
        (0...128).map { PageShapePoint(point(at: CGFloat($0) / 128)) }
    }
    var handles: [CGPoint] {
        full ? [pivot, point(at: 0)] : [pivot, point(at: 0.5), point(at: 0), point(at: 1)]
    }

    func moving(_ index: Int, to p: CGPoint) -> Self {
        var copy = self
        let distance = hypot(p.x - pivot.x, p.y - pivot.y)
        let angle = atan2(p.y - pivot.y, p.x - pivot.x)
        func positive(_ value: CGFloat) -> CGFloat {
            let period = 2 * CGFloat.pi
            let remainder = value.truncatingRemainder(dividingBy: period)
            return min(period - 0.02, max(0.02, remainder < 0 ? remainder + period : remainder))
        }
        switch index {
        case 0: copy.pivot = p
        case 1:
            copy.radius = max(2, distance)
            if full { copy.start = angle }
        case 2 where !full && distance > 1:
            let end = start + sweep
            copy.sweep = positive(end - angle)
            copy.start = end - copy.sweep
        case 3 where !full && distance > 1: copy.sweep = positive(angle - start)
        default: break
        }
        return copy
    }

    func transformed(_ t: CGAffineTransform) -> Self? {
        let scale = hypot(t.a, t.b)
        guard scale > 0, abs(scale - hypot(t.c, t.d)) < 0.00001,
              abs(t.a * t.c + t.b * t.d) < 0.00001 else { return nil }
        let center = pivot.applying(t)
        let edge = point(at: t.a * t.d < t.b * t.c ? 1 : 0).applying(t)
        return Self(pivot: center, radius: radius * scale, start: atan2(edge.y - center.y, edge.x - center.x), sweep: sweep)
    }

    func shape(settings: ToolSettings) -> PageShape {
        PageShape(kind: .freehand, vertices: outline, closed: full, strokeColor: settings.color,
                  strokeWidth: Double(max(0.5, settings.width)), strokePattern: settings.strokePattern,
                  fillColor: full && settings.fillsShapes ? settings.color : nil,
                  fillOpacity: full && settings.fillsShapes ? settings.fillOpacity : 0, compass: self)
    }
}
