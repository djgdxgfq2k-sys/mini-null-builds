import CoreGraphics
import Foundation

/// Goodnotes-style tidying of a recognised line: nearly horizontal, vertical and diagonal lines snap exactly.
enum ShapeCleanup {
    /// Largest deviation (radians) from an axis at which a line snaps to it.
    static let axisTolerance: CGFloat = 6 * .pi / 180
    /// Largest deviation (radians) from a 45 degree diagonal at which a line snaps to it.
    static let diagonalTolerance: CGFloat = 3 * .pi / 180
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
        return RecognizedShape(points: [CGPoint(x: mid.x - ux * half, y: mid.y - uy * half),
                                        CGPoint(x: mid.x + ux * half, y: mid.y + uy * half)],
                               closed: false, kind: shape.kind, originalLineEnds: shape.points)
    }
}
