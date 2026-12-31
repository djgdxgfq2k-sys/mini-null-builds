import UIKit

struct RecognizedShape {
    /// The standard shape the drawing was read as; nil for shapes built from plain points.
    enum Kind: Equatable {
        case line, circle, ellipse, triangle, square, rectangle, diamond, pentagon, hexagon, parabola, axes2D, axes3D
    }
    var points: [CGPoint]
    var closed: Bool
    var kind: Kind? = nil
    // Axis cleanup rotates about the midpoint and can move a long line's ends
    // beyond the snap radius. Keep the two Pencil contacts until the first edit.
    var originalLineEnds: [CGPoint]? = nil

    /// Indices of `points` that end in an arrowhead (the free ends of coordinate axes).
    var arrowTips: [Int] {
        switch kind {
        case .axes2D?: return points.count == 3 ? [0, 2] : []
        case .axes3D?: return points.count == 5 ? [0, 2, 4] : []
        default: return []
        }
    }
    var anchor: CGPoint {
        if (kind == .axes2D || kind == .axes3D), points.count > 1 { return points[1] }
        if kind == .parabola, !points.isEmpty { return points[points.count / 2] }
        guard closed else { return points.first ?? .zero }
        let xs = points.map(\.x), ys = points.map(\.y)
        return CGPoint(x: ((xs.min() ?? 0) + (xs.max() ?? 0)) / 2, y: ((ys.min() ?? 0) + (ys.max() ?? 0)) / 2)
    }
    func adjusted(from handle: CGPoint, to point: CGPoint) -> RecognizedShape {
        let origin: CGPoint = anchor
        let before: CGFloat = hypot(handle.x - origin.x, handle.y - origin.y)
        guard before > 2 else { return self }
        var scale: CGFloat = min(10, max(0.1, hypot(point.x - origin.x, point.y - origin.y) / before))
        var angle: CGFloat = atan2(point.y - origin.y, point.x - origin.x) - atan2(handle.y - origin.y, handle.x - origin.x)
        angle = atan2(sin(angle), cos(angle))
        // The tremor of a resting Pencil must not tilt a shape that just snapped upright.
        if abs(angle) < 0.05 { angle = 0 }
        if abs(scale - 1) < 0.03 { scale = 1 }
        let c: CGFloat = cos(angle), s: CGFloat = sin(angle)
        var copy = self
        if angle != 0 || scale != 1 { copy.originalLineEnds = nil }
        copy.points = points.map { p -> CGPoint in
            let x: CGFloat = (p.x - origin.x) * scale, y: CGFloat = (p.y - origin.y) * scale
            return CGPoint(x: origin.x + x * c - y * s, y: origin.y + x * s + y * c)
        }
        return copy
    }
    /// The points another shape may meet: true corners and the centre; circles and ellipses offer their centre
    /// and four extreme points, not their outline.
    var snapPoints: [CGPoint] {
        guard let first = points.first else { return [] }
        let xs = points.map(\.x), ys = points.map(\.y)
        let minX = xs.min() ?? 0, maxX = xs.max() ?? 0, minY = ys.min() ?? 0, maxY = ys.max() ?? 0
        let middle = CGPoint(x: (minX + maxX) / 2, y: (minY + maxY) / 2)
        let extremes = [CGPoint(x: middle.x, y: minY), CGPoint(x: maxX, y: middle.y), CGPoint(x: middle.x, y: maxY), CGPoint(x: minX, y: middle.y)]
        switch kind {
        case .circle?: return [middle] + extremes
        case .ellipse?: return points.count == 97 ? [middle, points[0], points[24], points[48], points[72]] : [middle] + extremes
        case .parabola?: return [first, points[points.count / 2], points[points.count - 1]]
        case .axes2D?, .axes3D?, .line?: return points
        case nil where !closed: return [first, points[points.count - 1]]
        case nil where points.count > 12: return [middle] + extremes
        default: return points + [middle]
        }
    }
    /// Aligns with what is on the page. Lines bend their ends to `corners` and `strokeEnds`. Every other shape
    /// moves as a whole and only meets `corners` and `centres` of other shapes, never handwriting.
    func snapped(to corners: [CGPoint], centres: [CGPoint] = [], strokeEnds: [CGPoint] = [], tolerance: CGFloat = 8) -> RecognizedShape {
        guard !points.isEmpty else { return self }
        var copy = self
        if closed || (kind != nil && kind != .line) {
            let targets: [CGPoint] = corners + centres
            var best: (distance: CGFloat, dx: CGFloat, dy: CGFloat)?
            for point in snapPoints {
                for other in targets {
                    let d: CGFloat = hypot(other.x - point.x, other.y - point.y)
                    if d <= tolerance, d < (best?.distance ?? .infinity) { best = (d, other.x - point.x, other.y - point.y) }
                }
            }
            guard let best else { return self }
            copy.points = points.map { CGPoint(x: $0.x + best.dx, y: $0.y + best.dy) }
            return copy
        }
        func nearest(_ p: CGPoint, in candidates: [CGPoint], radius: CGFloat) -> CGPoint? {
            var best = radius
            var answer: CGPoint?
            for candidate in candidates {
                let d = hypot(candidate.x - p.x, candidate.y - p.y)
                if d <= best { answer = candidate; best = d }
            }
            return answer
        }
        func target(_ p: CGPoint, contact: CGPoint?) -> CGPoint {
            if let contact, let corner = nearest(contact, in: corners, radius: tolerance) { return corner }
            return nearest(p, in: corners, radius: tolerance)
                ?? nearest(p, in: strokeEnds, radius: min(8, tolerance)) ?? p
        }
        let first = points[0], last = points[points.count - 1]
        var start = target(first, contact: originalLineEnds?.first)
        var end = target(last, contact: originalLineEnds?.last)
        // A short segment must not collapse when both ends fall in the same capture radius.
        if start == end, first != last {
            if hypot(first.x - start.x, first.y - start.y) <= hypot(last.x - end.x, last.y - end.y) {
                end = last
            } else { start = first }
        }
        copy.points = points.enumerated().map { i, point -> CGPoint in
            if i == 0 { return start }
            if i == points.count - 1 { return end }
            let t: CGFloat = CGFloat(i) / CGFloat(max(1, points.count - 1))
            let x: CGFloat = point.x + (start.x - first.x) * (1 - t) + (end.x - last.x) * t
            let y: CGFloat = point.y + (start.y - first.y) * (1 - t) + (end.y - last.y) * t
            return CGPoint(x: x, y: y)
        }
        return copy
    }
}

/// Reads a held stroke as the nearest standard shape and returns its ideal geometry: regular polygons,
/// circles, upright unless clearly drawn rotated, straight lines, true parabolas and coordinate axes.
/// Returns nil for anything that is not reasonably shape-like, such as handwriting.
enum ShapeRecognition {
    static func recognize(_ input: [CGPoint]) -> RecognizedShape? {
        let valid = input.filter { $0.x.isFinite && $0.y.isFinite }
        var points: [CGPoint] = []
        points.reserveCapacity(valid.count)
        for p in valid {
            if let last = points.last, hypot(p.x - last.x, p.y - last.y) <= 0.01 { continue }
            points.append(p)
        }
        guard points.count >= 2 else { return nil }
        let box = bounds(points)
        let diagonal: CGFloat = hypot(box.width, box.height)
        guard diagonal > 8 else { return nil }
        let samples = resample(points, count: 96)
        let total = length(points)
        let first = samples[0], last = samples[samples.count - 1]
        let chord: CGFloat = hypot(last.x - first.x, last.y - first.y)
        if chord > 5, chord / max(1, total) > 0.8, samples.allSatisfy({ distance($0, first, last) < chord * 0.07 }) {
            return ShapeCleanup.snappedLine(RecognizedShape(points: [points[0], points[points.count - 1]], closed: false, kind: .line))
        }
        if total > diagonal * 1.6, let axes = spatialAxes(samples, diagonal: diagonal) { return axes }

        // A closed stroke may stop short of its start or run past it; keep the part that forms the loop.
        var gap: CGFloat = chord
        var from = 0, to = samples.count - 1
        let head = samples.count * 3 / 10, tail = samples.count * 7 / 10
        for i in 0..<head {
            for j in tail..<samples.count {
                let d: CGFloat = hypot(samples[i].x - samples[j].x, samples[i].y - samples[j].y)
                if d < gap - diagonal * 0.02 { gap = d; from = i; to = j }
            }
        }
        if gap > diagonal * 0.08 { gap = chord; from = 0; to = samples.count - 1 }
        let loop = Array(samples[from...to])
        if gap <= diagonal * 0.25, length(loop) + gap > diagonal * 1.8 { return closedShape(loop) }

        let corner = planeAxes(samples, diagonal: diagonal)
        let curve = parabola(samples, diagonal: diagonal)
        if let corner, corner.error < (curve?.error ?? .infinity) { return corner.shape }
        if let curve, curve.error < 0.04 { return curve.shape }
        return corner?.shape
    }

    // MARK: Closed shapes

    private struct Candidate {
        var score: CGFloat
        var error: CGFloat
        var shape: () -> RecognizedShape
    }

    private static func closedShape(_ raw: [CGPoint]) -> RecognizedShape? {
        guard let start = raw.first else { return nil }
        let loop = Array(resample(raw + [start], count: 65).dropLast())
        let count = CGFloat(loop.count)
        let center = CGPoint(x: loop.reduce(CGFloat(0)) { $0 + $1.x } / count, y: loop.reduce(CGFloat(0)) { $0 + $1.y } / count)
        let box = orientedBox(loop)
        let size: CGFloat = sqrt(box.width * box.height)
        // A thin sliver is a scribble or a retraced line, not a shape.
        guard size >= 4, min(box.width, box.height) >= max(box.width, box.height) * 0.12 else { return nil }
        let corners = cornerCount(loop)
        let closedLoop = loop + [loop[0]]
        func error(_ outline: [CGPoint]) -> CGFloat {
            let there: CGFloat = loop.reduce(CGFloat(0)) { $0 + distance($1, outline) } / CGFloat(loop.count)
            let dense = resample(outline, count: 64)
            let back: CGFloat = dense.reduce(CGFloat(0)) { $0 + distance($1, closedLoop) } / CGFloat(dense.count)
            return (there + back) / 2 / size
        }
        func candidate(_ outline: [CGPoint], _ expected: Int, _ bias: CGFloat, _ make: @escaping () -> RecognizedShape) -> Candidate {
            let value = error(outline)
            let mismatch: Int = expected == 0 ? (corners >= 3 ? corners : 0) : abs(corners - expected)
            return Candidate(score: value + bias + 0.006 * CGFloat(mismatch), error: value, shape: make)
        }
        var candidates: [Candidate] = []

        // Circle or clearly elongated ellipse.
        var xx: CGFloat = 0, yy: CGFloat = 0, xy: CGFloat = 0
        for p in loop {
            let x: CGFloat = p.x - center.x, y: CGFloat = p.y - center.y
            xx += x * x; yy += y * y; xy += x * y
        }
        let tilt: CGFloat = atan2(2 * xy, xx - yy) / 2
        let turned = loop.map { rotate($0, by: -tilt) }
        let extent = bounds(turned)
        let middle = rotate(CGPoint(x: extent.midX, y: extent.midY), by: tilt)
        var a: CGFloat = max(0.5, extent.width / 2), b: CGFloat = max(0.5, extent.height / 2)
        for _ in 0..<3 {
            var sum: CGFloat = 0
            for p in loop {
                let q = rotate(CGPoint(x: p.x - middle.x, y: p.y - middle.y), by: -tilt)
                sum += hypot(q.x / a, q.y / b)
            }
            let k: CGFloat = sum / count
            a *= k; b *= k
        }
        if max(a, b) / max(0.001, min(a, b)) < 1.3 {
            let radius: CGFloat = loop.reduce(CGFloat(0)) { $0 + hypot($1.x - center.x, $1.y - center.y) } / count
            candidates.append(candidate(ellipsePoints(center, radius, radius, 0, steps: 64), 0, 0) {
                RecognizedShape(points: ellipsePoints(center, radius, radius, 0, steps: 96), closed: true, kind: .circle)
            })
        } else {
            candidates.append(candidate(ellipsePoints(middle, a, b, tilt, steps: 64), 0, 0.002) {
                RecognizedShape(points: ellipsePoints(middle, a, b, uprightRightAngle(tilt), steps: 96), closed: true, kind: .ellipse)
            })
        }

        // Square or clearly elongated rectangle.
        candidates.append(candidate(rectanglePoints(box.center, box.width, box.height, box.angle), 4, 0.001) {
            var width: CGFloat = box.width, height: CGFloat = box.height
            var deviation: CGFloat = box.angle.truncatingRemainder(dividingBy: .pi / 2)
            if deviation > .pi / 4 { deviation -= .pi / 2 }
            if Int(((box.angle - deviation) / (.pi / 2)).rounded()) % 2 != 0 { swap(&width, &height) }
            let elongated = max(width, height) / max(0.001, min(width, height)) >= 1.22
            if !elongated { let side = (width + height) / 2; width = side; height = side }
            var turn: CGFloat = snappedTilt(deviation)
            // A square turned either way by 45 degrees is the same diamond; give it one vertex order.
            if !elongated, abs(abs(turn) - .pi / 4) < 0.001 { turn = .pi / 4 }
            return RecognizedShape(points: rectanglePoints(box.center, width, height, turn), closed: true, kind: elongated ? .rectangle : .square)
        })

        let triangle = fittedTriangle(loop)
        candidates.append(candidate(triangle + [triangle[0]], 3, 0.001) {
            let ideal = idealTriangle(triangle)
            return RecognizedShape(points: ideal + [ideal[0]], closed: true, kind: .triangle)
        })

        for (sides, bias) in [(5, CGFloat(0.005)), (6, CGFloat(0.007))] {
            let fit = fittedPolygon(loop, center: center, sides: sides)
            candidates.append(candidate(polygonPoints(center, fit.radius, fit.phase, sides: sides), sides, bias) {
                let phase: CGFloat
                if sides == 5 {
                    var deviation: CGFloat = (fit.phase + .pi / 2).truncatingRemainder(dividingBy: .pi * 2 / 5)
                    if deviation > .pi / 5 { deviation -= .pi * 2 / 5 }
                    if deviation < -.pi / 5 { deviation += .pi * 2 / 5 }
                    phase = -.pi / 2 + snappedTilt(deviation)
                } else {
                    // Flat top or pointed top, whichever is nearer.
                    phase = (fit.phase / (.pi / 6)).rounded() * (.pi / 6)
                }
                return RecognizedShape(points: polygonPoints(center, fit.radius, phase, sides: sides), closed: true, kind: sides == 5 ? .pentagon : .hexagon)
            })
        }

        // A rhombus on its corners, also when drawn a little askew; the result stands upright.
        var rhombus: (error: CGFloat, outline: [CGPoint])?
        for step in -3...3 {
            let askew: CGFloat = CGFloat(step) * .pi / 30
            let level = loop.map { rotate($0, by: -askew) }
            let frame = bounds(level)
            guard min(frame.width, frame.height) > 4, max(frame.width, frame.height) / min(frame.width, frame.height) > 1.22 else { continue }
            var a: CGFloat = frame.width / 2, b: CGFloat = frame.height / 2
            for _ in 0..<3 {
                var sum: CGFloat = 0
                for p in level { sum += abs(p.x - frame.midX) / a + abs(p.y - frame.midY) / b }
                let k: CGFloat = sum / count
                a *= k; b *= k
            }
            let middle = rotate(CGPoint(x: frame.midX, y: frame.midY), by: askew)
            let value: CGFloat = error(diamondPoints(middle, a, b, askew))
            if value < (rhombus?.error ?? .infinity) { rhombus = (value, diamondPoints(middle, a, b, 0)) }
        }
        if let rhombus {
            // Scored by the askew fit; the upright outline is what the page gets.
            let score: CGFloat = rhombus.error + 0.003 + 0.006 * CGFloat(abs(corners - 4))
            candidates.append(Candidate(score: score, error: rhombus.error, shape: { RecognizedShape(points: rhombus.outline, closed: true, kind: .diamond) }))
        }

        guard let best = candidates.min(by: { $0.score < $1.score }), best.error <= 0.085 else { return nil }
        return best.shape()
    }

    /// Sharp direction changes around the loop; rounded corners still count, a circle has none.
    private static func cornerCount(_ loop: [CGPoint]) -> Int {
        let n = loop.count
        let smooth: [CGPoint] = (0..<n).map { i in
            let a = loop[(i + n - 1) % n], b = loop[i], c = loop[(i + 1) % n]
            return CGPoint(x: (a.x + b.x * 2 + c.x) / 4, y: (a.y + b.y * 2 + c.y) / 4)
        }
        let turns: [CGFloat] = (0..<n).map { i in
            let a = smooth[(i + n - 4) % n], b = smooth[i], c = smooth[(i + 4) % n]
            let turn: CGFloat = atan2(c.y - b.y, c.x - b.x) - atan2(b.y - a.y, b.x - a.x)
            return abs(atan2(sin(turn), cos(turn)))
        }
        var peaks: [Int] = []
        for i in (0..<n).sorted(by: { turns[$0] > turns[$1] }) {
            if turns[i] < 42 * .pi / 180 { break }
            if peaks.allSatisfy({ min((i - $0 + n) % n, ($0 - i + n) % n) > 5 }) { peaks.append(i) }
        }
        return peaks.count
    }

    /// The smallest box around the loop at any angle, with its sides then averaged over the points near them.
    private static func orientedBox(_ loop: [CGPoint]) -> (center: CGPoint, width: CGFloat, height: CGFloat, angle: CGFloat) {
        var bestArea = CGFloat.infinity, angle: CGFloat = 0
        for step in 0..<45 {
            let candidate: CGFloat = CGFloat(step) * 2 * .pi / 180
            let box = bounds(loop.map { rotate($0, by: -candidate) })
            if box.width * box.height < bestArea { bestArea = box.width * box.height; angle = candidate }
        }
        let turned = loop.map { rotate($0, by: -angle) }
        let box = bounds(turned)
        var sides: [CGFloat] = [box.minX, box.maxX, box.minY, box.maxY]
        for _ in 0..<3 {
            var sums: [CGFloat] = [0, 0, 0, 0]
            var counts: [Int] = [0, 0, 0, 0]
            for p in turned {
                let distances: [CGFloat] = [abs(p.x - sides[0]), abs(p.x - sides[1]), abs(p.y - sides[2]), abs(p.y - sides[3])]
                var side = 0
                for i in 1..<4 where distances[i] < distances[side] { side = i }
                sums[side] += side < 2 ? p.x : p.y
                counts[side] += 1
            }
            for i in 0..<4 where counts[i] > 0 { sides[i] = sums[i] / CGFloat(counts[i]) }
        }
        let center = rotate(CGPoint(x: (sides[0] + sides[1]) / 2, y: (sides[2] + sides[3]) / 2), by: angle)
        return (center, max(0.001, sides[1] - sides[0]), max(0.001, sides[3] - sides[2]), angle)
    }

    /// The largest triangle inside the loop, its corners then sharpened by fitting a line along each side.
    private static func fittedTriangle(_ loop: [CGPoint]) -> [CGPoint] {
        let n = loop.count
        var area: CGFloat = -1
        var index = [0, n / 3, n * 2 / 3]
        for i in 0..<n {
            for j in (i + 1)..<max(i + 1, n) {
                let bx: CGFloat = loop[j].x - loop[i].x, by: CGFloat = loop[j].y - loop[i].y
                for k in (j + 1)..<max(j + 1, n) {
                    let value: CGFloat = abs(bx * (loop[k].y - loop[i].y) - by * (loop[k].x - loop[i].x))
                    if value > area { area = value; index = [i, j, k] }
                }
            }
        }
        var lines: [(point: CGPoint, direction: CGPoint)] = []
        for side in 0..<3 {
            let i = index[side], j = index[(side + 1) % 3]
            let span = (j - i + n) % n
            var along: [CGPoint] = []
            for t in 0...span where Double(t) >= Double(span) * 0.18 && Double(t) <= Double(span) * 0.82 { along.append(loop[(i + t) % n]) }
            if along.count < 3 { along = [loop[i], loop[j]] }
            let mx: CGFloat = along.reduce(CGFloat(0)) { $0 + $1.x } / CGFloat(along.count)
            let my: CGFloat = along.reduce(CGFloat(0)) { $0 + $1.y } / CGFloat(along.count)
            var xx: CGFloat = 0, yy: CGFloat = 0, xy: CGFloat = 0
            for p in along { xx += (p.x - mx) * (p.x - mx); yy += (p.y - my) * (p.y - my); xy += (p.x - mx) * (p.y - my) }
            let angle: CGFloat = atan2(2 * xy, xx - yy) / 2
            lines.append((point: CGPoint(x: mx, y: my), direction: CGPoint(x: cos(angle), y: sin(angle))))
        }
        let box = bounds(loop)
        let reach: CGFloat = hypot(box.width, box.height) * 0.2
        return (0..<3).map { side -> CGPoint in
            let a = lines[(side + 2) % 3], b = lines[side]
            let raw = loop[index[side]]
            let denominator: CGFloat = a.direction.x * b.direction.y - a.direction.y * b.direction.x
            guard abs(denominator) >= 0.2 else { return raw }
            let t: CGFloat = ((b.point.x - a.point.x) * b.direction.y - (b.point.y - a.point.y) * b.direction.x) / denominator
            let crossing = CGPoint(x: a.point.x + a.direction.x * t, y: a.point.y + a.direction.y * t)
            return hypot(crossing.x - raw.x, crossing.y - raw.y) < reach ? crossing : raw
        }
    }

    /// Right triangle on the axes, or a level base (equilateral, isosceles, general), else the clean triangle.
    private static func idealTriangle(_ v: [CGPoint]) -> [CGPoint] {
        func axisDeviation(_ a: CGPoint, _ b: CGPoint) -> CGFloat {
            let angle: CGFloat = atan2(b.y - a.y, b.x - a.x)
            return abs(angle - (angle / (.pi / 2)).rounded() * (.pi / 2))
        }
        for i in 0..<3 {
            let corner = v[i], p = v[(i + 1) % 3], q = v[(i + 2) % 3]
            var between: CGFloat = atan2(q.y - corner.y, q.x - corner.x) - atan2(p.y - corner.y, p.x - corner.x)
            between = abs(atan2(sin(between), cos(between)))
            guard abs(between - .pi / 2) < 12 * .pi / 180, axisDeviation(corner, p) < 18 * .pi / 180, axisDeviation(corner, q) < 18 * .pi / 180 else { continue }
            let pIsLevel = abs(p.x - corner.x) > abs(p.y - corner.y)
            let level = pIsLevel ? p : q, plumb = pIsLevel ? q : p
            let x: CGFloat = (corner.x + plumb.x) / 2, y: CGFloat = (corner.y + level.y) / 2
            return [CGPoint(x: x, y: y), CGPoint(x: level.x, y: y), CGPoint(x: x, y: plumb.y)]
        }
        var base = 0, smallest = CGFloat.infinity, baseAngle: CGFloat = 0
        for i in 0..<3 {
            let a = v[i], b = v[(i + 1) % 3]
            var angle: CGFloat = atan2(b.y - a.y, b.x - a.x)
            if angle > .pi / 2 { angle -= .pi }
            if angle <= -.pi / 2 { angle += .pi }
            if abs(angle) < smallest { smallest = abs(angle); base = i; baseAngle = angle }
        }
        let a = v[base], b = v[(base + 1) % 3], apex = v[(base + 2) % 3]
        if smallest > 20 * .pi / 180 {
            // Clearly rotated: keep the triangle and turn its flattest side to a multiple of 15 degrees.
            let center = CGPoint(x: (a.x + b.x + apex.x) / 3, y: (a.y + b.y + apex.y) / 3)
            let step: CGFloat = .pi / 12
            let turn: CGFloat = (baseAngle / step).rounded() * step - baseAngle
            return v.map { p -> CGPoint in
                let r = rotate(CGPoint(x: p.x - center.x, y: p.y - center.y), by: turn)
                return CGPoint(x: center.x + r.x, y: center.y + r.y)
            }
        }
        var y: CGFloat = (a.y + b.y) / 2
        var left: CGFloat = min(a.x, b.x), right: CGFloat = max(a.x, b.x)
        var width: CGFloat = right - left
        let middle: CGFloat = (left + right) / 2
        var top = apex
        if abs(apex.x - middle) < width * 0.12 {
            top.x = middle
            let height: CGFloat = abs(y - apex.y)
            let ratio: CGFloat = height / max(0.001, width * 0.866)
            if ratio > 0.88, ratio < 1.12 {
                width = (width + height / 0.866) / 2
                left = middle - width / 2; right = middle + width / 2
                let direction: CGFloat = apex.y < y ? -1 : 1
                let centroid: CGFloat = (2 * y + apex.y) / 3
                y = centroid - direction * width * 0.866 / 3
                top.y = y + direction * width * 0.866
            }
        }
        return [top, CGPoint(x: right, y: y), CGPoint(x: left, y: y)]
    }

    private static func fittedPolygon(_ loop: [CGPoint], center: CGPoint, sides: Int) -> (radius: CGFloat, phase: CGFloat) {
        let n = CGFloat(sides)
        let radii: [CGFloat] = loop.map { hypot($0.x - center.x, $0.y - center.y) }
        let angles: [CGFloat] = loop.map { atan2($0.y - center.y, $0.x - center.x) }
        let mean: CGFloat = radii.reduce(CGFloat(0), +) / CGFloat(radii.count)
        var real: CGFloat = 0, imaginary: CGFloat = 0
        for (r, angle) in zip(radii, angles) { real += (r - mean) * cos(n * angle); imaginary += (r - mean) * sin(n * angle) }
        let phase: CGFloat = atan2(imaginary, real) / n
        let sector: CGFloat = .pi * 2 / n
        var numerator: CGFloat = 0, denominator: CGFloat = 0
        for (r, angle) in zip(radii, angles) {
            var x: CGFloat = (angle - phase).truncatingRemainder(dividingBy: sector)
            if x < 0 { x += sector }
            let unit: CGFloat = cos(.pi / n) / cos(x - .pi / n)
            numerator += r * unit; denominator += unit * unit
        }
        return (numerator / max(0.001, denominator), phase)
    }

    /// Upright up to 20 degrees of tilt, beyond that the nearest multiple of 15 degrees.
    private static func snappedTilt(_ deviation: CGFloat) -> CGFloat {
        guard abs(deviation) > 20 * .pi / 180 else { return 0 }
        let step: CGFloat = .pi / 12
        return (deviation / step).rounded() * step
    }
    private static func uprightRightAngle(_ angle: CGFloat) -> CGFloat {
        let quarter: CGFloat = .pi / 2
        let nearest: CGFloat = (angle / quarter).rounded() * quarter
        return nearest + snappedTilt(angle - nearest)
    }

    // MARK: Axes and parabolas

    /// Three arms from one origin (up, right, down-left), drawn in one stroke by retracing through it.
    private static func spatialAxes(_ samples: [CGPoint], diagonal: CGFloat) -> RecognizedShape? {
        let directions: [CGFloat] = [-.pi / 2, 0, .pi * 3 / 4]
        let window: CGFloat = 24 * .pi / 180
        var best: (error: CGFloat, worst: CGFloat, origin: CGPoint, arms: [CGFloat])?
        for origin in samples {
            var arms: [CGFloat] = [0, 0, 0]
            var counts: [Int] = [0, 0, 0]
            var sums: [CGPoint] = [.zero, .zero, .zero]
            for p in samples {
                let dx: CGFloat = p.x - origin.x, dy: CGFloat = p.y - origin.y
                let r: CGFloat = hypot(dx, dy)
                if r < diagonal * 0.08 { continue }
                let angle: CGFloat = atan2(dy, dx)
                for i in 0..<3 where abs(atan2(sin(angle - directions[i]), cos(angle - directions[i]))) < window {
                    arms[i] = max(arms[i], r); counts[i] += 1
                    sums[i] = CGPoint(x: sums[i].x + dx, y: sums[i].y + dy)
                }
            }
            guard arms.allSatisfy({ $0 >= diagonal * 0.2 }), counts.allSatisfy({ $0 >= 6 }) else { continue }
            let tips: [CGPoint] = (0..<3).map { i in
                let angle: CGFloat = atan2(sums[i].y, sums[i].x)
                return CGPoint(x: origin.x + arms[i] * cos(angle), y: origin.y + arms[i] * sin(angle))
            }
            var total: CGFloat = 0, worst: CGFloat = 0
            for p in samples {
                let d: CGFloat = min(distance(p, origin, tips[0]), distance(p, origin, tips[1]), distance(p, origin, tips[2]))
                total += d; worst = max(worst, d)
            }
            let error: CGFloat = total / CGFloat(samples.count)
            if error < (best?.error ?? .infinity) { best = (error, worst, origin, arms) }
        }
        guard let found = best, found.error < diagonal * 0.025, found.worst < diagonal * 0.09 else { return nil }
        let o = found.origin
        let diagonalArm: CGFloat = found.arms[2] * CGFloat(0.5).squareRoot()
        let z = CGPoint(x: o.x, y: o.y - found.arms[0])
        let y = CGPoint(x: o.x + found.arms[1], y: o.y)
        let x = CGPoint(x: o.x - diagonalArm, y: o.y + diagonalArm)
        return RecognizedShape(points: [z, o, y, o, x], closed: false, kind: .axes3D)
    }

    /// An L of two straight legs at about a right angle, each near an axis.
    private static func planeAxes(_ samples: [CGPoint], diagonal: CGFloat) -> (error: CGFloat, shape: RecognizedShape)? {
        let vertices = simplify(samples, tolerance: diagonal * 0.07)
        guard vertices.count == 3, let split = samples.firstIndex(of: vertices[1]) else { return nil }
        let a = vertices[0], o = vertices[1], b = vertices[2]
        for (leg, start, end) in [(Array(samples[...split]), a, o), (Array(samples[split...]), o, b)] {
            let size: CGFloat = hypot(end.x - start.x, end.y - start.y)
            guard size >= diagonal * 0.22, leg.allSatisfy({ distance($0, start, end) < size * 0.08 }) else { return nil }
        }
        let u = CGPoint(x: a.x - o.x, y: a.y - o.y), w = CGPoint(x: b.x - o.x, y: b.y - o.y)
        let between: CGFloat = abs(atan2(u.x * w.y - u.y * w.x, u.x * w.x + u.y * w.y))
        let uLevel = abs(u.x) > abs(u.y), wLevel = abs(w.x) > abs(w.y)
        func tilt(_ v: CGPoint) -> CGFloat { atan2(min(abs(v.x), abs(v.y)), max(abs(v.x), abs(v.y))) }
        guard between >= 65 * .pi / 180, between <= 115 * .pi / 180, uLevel != wLevel, tilt(u) < 22 * .pi / 180, tilt(w) < 22 * .pi / 180 else { return nil }
        let level = uLevel ? a : b, plumb = uLevel ? b : a
        let origin = CGPoint(x: (o.x + plumb.x) / 2, y: (o.y + level.y) / 2)
        let levelTip = CGPoint(x: level.x, y: origin.y), plumbTip = CGPoint(x: origin.x, y: plumb.y)
        let points = uLevel ? [levelTip, origin, plumbTip] : [plumbTip, origin, levelTip]
        let error: CGFloat = samples.reduce(CGFloat(0)) { $0 + distance($1, vertices) } / CGFloat(samples.count) / diagonal
        return (error, RecognizedShape(points: points, closed: false, kind: .axes2D))
    }

    /// Least-squares parabola with a (nearly) vertical or horizontal axis, returned symmetric about its vertex.
    private static func parabola(_ samples: [CGPoint], diagonal: CGFloat) -> (error: CGFloat, shape: RecognizedShape)? {
        var best: (error: CGFloat, shape: RecognizedShape)?
        let count = CGFloat(samples.count)
        let center = CGPoint(x: samples.reduce(CGFloat(0)) { $0 + $1.x } / count, y: samples.reduce(CGFloat(0)) { $0 + $1.y } / count)
        // A curve drawn a little askew is fitted level and returned upright.
        for step in [0, -1, 1, -2, 2, -3, 3] {
            let askew: CGFloat = CGFloat(step) * .pi / 30
            let level: [CGPoint] = step == 0 ? samples : samples.map { p -> CGPoint in
                let q = rotate(CGPoint(x: p.x - center.x, y: p.y - center.y), by: -askew)
                return CGPoint(x: center.x + q.x, y: center.y + q.y)
            }
            for horizontal in [false, true] {
                let points: [CGPoint] = horizontal ? level.map { CGPoint(x: $0.y, y: $0.x) } : level
                let box = bounds(points)
                let width = box.width
                guard width >= diagonal * 0.15, let first = points.first, let last = points.last else { continue }
                let sign: CGFloat = last.x >= first.x ? 1 : -1
                var backwards: CGFloat = 0
                for i in 1..<points.count { backwards += max(0, (points[i - 1].x - points[i].x) * sign) }
                guard backwards <= width * 0.08 else { continue }
                var s: [CGFloat] = [0, 0, 0, 0, 0]
                var t: [CGFloat] = [0, 0, 0]
                for p in points {
                    let x: CGFloat = (p.x - box.midX) / width
                    let squared: CGFloat = x * x
                    s[0] += 1; s[1] += x; s[2] += squared; s[3] += squared * x; s[4] += squared * squared
                    t[0] += p.y; t[1] += p.y * x; t[2] += p.y * squared
                }
                var m: [[CGFloat]] = [[s[4], s[3], s[2], t[2]], [s[3], s[2], s[1], t[1]], [s[2], s[1], s[0], t[0]]]
                for i in 0..<2 {
                    for j in (i + 1)..<3 {
                        let factor: CGFloat = m[j][i] / m[i][i]
                        for k in 0..<4 { m[j][k] -= factor * m[i][k] }
                    }
                }
                let c: CGFloat = m[2][3] / m[2][2]
                let b: CGFloat = (m[1][3] - m[1][2] * c) / m[1][1]
                let a: CGFloat = (m[0][3] - m[0][1] * b - m[0][2] * c) / m[0][0]
                guard a.isFinite, b.isFinite, c.isFinite, abs(a) > 1e-9 else { continue }
                let vertex: CGFloat = box.midX - b / (2 * a) * width
                // The vertex has to be part of the drawing, otherwise it was an arc running one way.
                guard vertex >= box.minX + width * 0.18, vertex <= box.maxX - width * 0.18 else { continue }
                let half: CGFloat = ((vertex - box.minX) + (box.maxX - vertex)) / 2
                let curvature: CGFloat = a / (width * width)
                let apex: CGFloat = c - b * b / (4 * a)
                guard abs(curvature) * half * half >= diagonal * 0.13 else { continue }
                func value(_ u: CGFloat) -> CGPoint { CGPoint(x: u, y: apex + curvature * (u - vertex) * (u - vertex)) }
                let drawn: [CGPoint] = (0...64).map { value(box.minX + width * CGFloat($0) / 64) }
                let error: CGFloat = points.reduce(CGFloat(0)) { $0 + distance($1, drawn) } / CGFloat(points.count) / diagonal
                guard error < (best?.error ?? .infinity) else { continue }
                var ideal: [CGPoint] = (0...48).map { value(vertex - half + 2 * half * CGFloat($0) / 48) }
                if sign < 0 { ideal.reverse() }
                if horizontal { ideal = ideal.map { CGPoint(x: $0.y, y: $0.x) } }
                best = (error, RecognizedShape(points: ideal, closed: false, kind: .parabola))
            }
        }
        return best
    }

    // MARK: Geometry

    private static func bounds(_ points: [CGPoint]) -> CGRect {
        guard let first = points.first else { return .zero }
        var minX = first.x, maxX = first.x, minY = first.y, maxY = first.y
        for p in points { minX = min(minX, p.x); maxX = max(maxX, p.x); minY = min(minY, p.y); maxY = max(maxY, p.y) }
        return CGRect(x: minX, y: minY, width: maxX - minX, height: maxY - minY)
    }
    private static func length(_ points: [CGPoint]) -> CGFloat {
        var total: CGFloat = 0
        for i in points.indices.dropFirst() { total += hypot(points[i].x - points[i - 1].x, points[i].y - points[i - 1].y) }
        return total
    }
    /// `count` points spaced evenly along the polyline.
    private static func resample(_ points: [CGPoint], count: Int) -> [CGPoint] {
        guard let first = points.first, let last = points.last else { return [] }
        let step: CGFloat = length(points) / CGFloat(count - 1)
        guard step > 0 else { return [CGPoint](repeating: first, count: count) }
        var result = [first]
        var previous = first, walked: CGFloat = 0, i = 1
        while i < points.count, result.count < count {
            let next = points[i]
            let d: CGFloat = hypot(next.x - previous.x, next.y - previous.y)
            if walked + d >= step, d > 0 {
                let t: CGFloat = (step - walked) / d
                previous = CGPoint(x: previous.x + (next.x - previous.x) * t, y: previous.y + (next.y - previous.y) * t)
                result.append(previous); walked = 0
            } else {
                walked += d; previous = next; i += 1
            }
        }
        while result.count < count { result.append(last) }
        return result
    }
    private static func distance(_ p: CGPoint, _ a: CGPoint, _ b: CGPoint) -> CGFloat {
        let dx: CGFloat = b.x - a.x, dy: CGFloat = b.y - a.y
        let squared: CGFloat = dx * dx + dy * dy
        let t: CGFloat = squared > 0 ? min(1, max(0, ((p.x - a.x) * dx + (p.y - a.y) * dy) / squared)) : 0
        return hypot(p.x - a.x - t * dx, p.y - a.y - t * dy)
    }
    private static func distance(_ p: CGPoint, _ polyline: [CGPoint]) -> CGFloat {
        var nearest = CGFloat.infinity
        for i in polyline.indices.dropFirst() { nearest = min(nearest, distance(p, polyline[i - 1], polyline[i])) }
        return nearest
    }
    private static func rotate(_ p: CGPoint, by angle: CGFloat) -> CGPoint {
        let c: CGFloat = cos(angle), s: CGFloat = sin(angle)
        return CGPoint(x: p.x * c - p.y * s, y: p.x * s + p.y * c)
    }
    private static func ellipsePoints(_ center: CGPoint, _ a: CGFloat, _ b: CGFloat, _ angle: CGFloat, steps: Int) -> [CGPoint] {
        (0...steps).map { i -> CGPoint in
            let t: CGFloat = CGFloat(i) * 2 * .pi / CGFloat(steps)
            let p = rotate(CGPoint(x: a * cos(t), y: b * sin(t)), by: angle)
            return CGPoint(x: center.x + p.x, y: center.y + p.y)
        }
    }
    private static func rectanglePoints(_ center: CGPoint, _ width: CGFloat, _ height: CGFloat, _ angle: CGFloat) -> [CGPoint] {
        let x: CGFloat = width / 2, y: CGFloat = height / 2
        let corners = [CGPoint(x: -x, y: -y), CGPoint(x: x, y: -y), CGPoint(x: x, y: y), CGPoint(x: -x, y: y), CGPoint(x: -x, y: -y)]
        return corners.map { corner -> CGPoint in
            let p = rotate(corner, by: angle)
            return CGPoint(x: center.x + p.x, y: center.y + p.y)
        }
    }
    private static func diamondPoints(_ center: CGPoint, _ a: CGFloat, _ b: CGFloat, _ angle: CGFloat) -> [CGPoint] {
        let corners = [CGPoint(x: 0, y: -b), CGPoint(x: a, y: 0), CGPoint(x: 0, y: b), CGPoint(x: -a, y: 0), CGPoint(x: 0, y: -b)]
        return corners.map { corner -> CGPoint in
            let p = rotate(corner, by: angle)
            return CGPoint(x: center.x + p.x, y: center.y + p.y)
        }
    }
    private static func polygonPoints(_ center: CGPoint, _ radius: CGFloat, _ phase: CGFloat, sides: Int) -> [CGPoint] {
        (0...sides).map { i -> CGPoint in
            let angle: CGFloat = phase + CGFloat(i % sides) * 2 * .pi / CGFloat(sides)
            return CGPoint(x: center.x + radius * cos(angle), y: center.y + radius * sin(angle))
        }
    }
    private static func simplify(_ points: [CGPoint], tolerance: CGFloat) -> [CGPoint] {
        guard points.count > 2, let a = points.first, let b = points.last else { return points }
        var maximum: CGFloat = 0, index = 0
        for i in 1..<(points.count - 1) {
            let d = distance(points[i], a, b)
            if d > maximum { maximum = d; index = i }
        }
        guard maximum > tolerance else { return [a, b] }
        return Array(simplify(Array(points[...index]), tolerance: tolerance).dropLast()) + simplify(Array(points[index...]), tolerance: tolerance)
    }
}
