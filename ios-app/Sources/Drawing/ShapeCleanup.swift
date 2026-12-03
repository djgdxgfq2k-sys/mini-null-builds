import CoreGraphics
import Foundation

/// Goodnotes-style tidying of a recognised hand-drawn shape: nearly horizontal / vertical lines snap exactly,
/// nearly round ellipses become circles and rough rectangles become axis-aligned.
enum ShapeCleanup {
    /// Largest deviation (radians) from an axis at which a line or rectangle edge snaps to it.
    static let axisTolerance: CGFloat = 6 * .pi / 180
    /// Largest deviation (radians) from a 45 degree diagonal at which a line snaps to it.
    static let diagonalTolerance: CGFloat = 3 * .pi / 180
    /// An ellipse whose axes differ by less than this fraction becomes a circle.
    static let circleTolerance: CGFloat = 0.12

    static func regularized(_ shape: RecognizedShape) -> RecognizedShape {
        if !shape.closed { return shape.points.count == 2 ? snappedLine(shape) : shape }
        if shape.points.count > 12 { return roundedEllipse(shape) }
        if shape.points.count == 5 { return axisAlignedRectangle(shape) }
        return shape
    }

    static func snappedLine(_ shape: RecognizedShape) -> RecognizedShape {
        guard shape.points.count == 2 else { return shape }
        let a = shape.points[0], b = shape.points[1]
        let dx = b.x - a.x, dy = b.y - a.y
        let length = hypot(dx, dy)
        guard length > 1 else { return shape }
        let angle = atan2(dy, dx)
        let quarter = CGFloat.pi / 2, eighth = CGFloat.pi / 4
        let nearestAxis = (angle / quarter).rounded() * quarter
        let nearestDiagonal = ((angle - eighth) / quarter).rounded() * quarter + eighth
        let target: CGFloat
        if abs(angle - nearestAxis) <= axisTolerance { target = nearestAxis }
        else if abs(angle - nearestDiagonal) <= diagonalTolerance { target = nearestDiagonal }
        else { return shape }
        let mid = CGPoint(x: (a.x + b.x) / 2, y: (a.y + b.y) / 2)
        let half = length / 2
        let ux = cos(target), uy = sin(target)
        return RecognizedShape(points: [CGPoint(x: mid.x - ux * half, y: mid.y - uy * half), CGPoint(x: mid.x + ux * half, y: mid.y + uy * half)], closed: false)
    }

    static func roundedEllipse(_ shape: RecognizedShape) -> RecognizedShape {
        let box = bounds(of: shape.points)
        guard box.width > 1, box.height > 1 else { return shape }
        let larger = max(box.width, box.height)
        guard abs(box.width - box.height) / larger <= circleTolerance else { return shape }
        let diameter = (box.width + box.height) / 2
        let from = CGPoint(x: box.midX - diameter / 2, y: box.midY - diameter / 2)
        let to = CGPoint(x: box.midX + diameter / 2, y: box.midY + diameter / 2)
        return RecognizedShape(points: GeometricShape.ellipse.points(from: from, to: to, samples: []), closed: true)
    }

    static func axisAlignedRectangle(_ shape: RecognizedShape) -> RecognizedShape {
        guard shape.points.count == 5 else { return shape }
        let v = Array(shape.points.prefix(4))
        for i in 0..<4 {
            let a = v[i], b = v[(i + 1) % 4]
            let angle = abs(atan2(b.y - a.y, b.x - a.x))
            let toAxis = min(angle, abs(angle - .pi / 2), abs(angle - .pi))
            if toAxis > axisTolerance * 2 { return shape }
        }
        let box = bounds(of: v)
        guard box.width > 1, box.height > 1 else { return shape }
        return RecognizedShape(points: [
            CGPoint(x: box.minX, y: box.minY), CGPoint(x: box.maxX, y: box.minY),
            CGPoint(x: box.maxX, y: box.maxY), CGPoint(x: box.minX, y: box.maxY),
            CGPoint(x: box.minX, y: box.minY)
        ], closed: true)
    }

    private static func bounds(of points: [CGPoint]) -> CGRect {
        guard let first = points.first else { return .null }
        var minX = first.x, maxX = first.x, minY = first.y, maxY = first.y
        for p in points { minX = min(minX, p.x); maxX = max(maxX, p.x); minY = min(minY, p.y); maxY = max(maxY, p.y) }
        return CGRect(x: minX, y: minY, width: maxX - minX, height: maxY - minY)
    }
}
