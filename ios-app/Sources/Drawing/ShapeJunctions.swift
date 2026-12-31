import UIKit

extension PageShape {
    var isSampledPath: Bool {
        kind == .freehand && !closed && arrowTips == nil && vertices.count > 6 && junctionPolyline != true
    }

    /// The indices belong to stored vertices, not to the reduced list of visible handles.
    var linkableIndices: [Int] {
        guard graph == nil, compass == nil, connectorAnchors == nil, !vertices.isEmpty, kind != .ellipse, kind != .roundedRectangle else { return [] }
        let indices = kind == .curve || isSampledPath ? [0, vertices.count - 1] : Array(vertices.indices)
        let cuts = erasedAreas?.map(\.path) ?? []
        return indices.filter { i in
            detachedVertices?.contains(i) != true &&
                !cuts.contains { $0.contains(vertices[i].cgPoint, using: .winding) }
        }
    }

    /// Keep the full handle ordering for edits, but never attract ink to erased corners.
    var visibleSnapCorners: [CGPoint] {
        let cuts = erasedAreas?.map(\.path) ?? []
        return snapCorners.filter { point in !cuts.contains { $0.contains(point, using: .winding) } }
    }

    var junctions: [PageShapePoint] { linkableIndices.map { vertices[$0] } }

    mutating func detach(at index: Int) {
        guard vertices.indices.contains(index) else { return }
        let detached = vertices.indices.filter { vertices[$0] == vertices[index] }
        detachedVertices = Array(Set((detachedVertices ?? []) + detached)).sorted()
        connectorAnchors?.removeAll { detached.contains($0.endpoint) }
        if connectorAnchors?.isEmpty == true { connectorAnchors = nil }
    }

    mutating func insertJunction(_ point: CGPoint, after index: Int) {
        let insertion = index + 1
        guard insertion > 0, insertion <= vertices.count else { return }
        vertices.insert(PageShapePoint(point), at: insertion)
        detachedVertices = detachedVertices?.map { $0 >= insertion ? $0 + 1 : $0 }
        arrowTips = arrowTips?.map { $0 >= insertion ? $0 + 1 : $0 }
        if kind == .freehand { junctionPolyline = true }
    }
}

/// Straight segments only. An ellipse's control box and a curve's control polygon are invisible.
struct ShapeSegment {
    let index: Int
    let a: CGPoint
    let b: CGPoint
    private let cuts: [CGPath]

    static func edges(_ shape: PageShape) -> [Self] {
        guard shape.kind != .curve, shape.kind != .ellipse, shape.kind != .roundedRectangle,
              shape.graph == nil, shape.compass == nil, !shape.isSampledPath, shape.connectorAnchors == nil, shape.vertices.count >= 2 else { return [] }
        let points = shape.cgPoints
        let close = shape.closed && points.first != points.last
        let cuts = shape.erasedAreas?.map(\.path) ?? []
        return (0..<(close ? points.count : points.count - 1)).map {
            Self(index: $0, a: points[$0], b: points[($0 + 1) % points.count], cuts: cuts)
        }
    }

    private func interior(_ t: CGFloat, margin: CGFloat) -> CGPoint? {
        let dx = b.x - a.x, dy = b.y - a.y
        guard t > 0, t < 1, min(t, 1 - t) * hypot(dx, dy) > margin else { return nil }
        // Check the actual projected contact. At a crossing both segments
        // pass through this method, so either shape's erasure excludes it.
        let hit = CGPoint(x: a.x + t * dx, y: a.y + t * dy)
        return cuts.contains { $0.contains(hit, using: .winding) } ? nil : hit
    }

    func projection(_ p: CGPoint) -> CGPoint? {
        let dx = b.x - a.x, dy = b.y - a.y
        let lengthSquared = dx * dx + dy * dy
        guard lengthSquared > 0 else { return nil }
        let t = ((p.x - a.x) * dx + (p.y - a.y) * dy) / lengthSquared
        // Leave the two-point corner zone to existing vertex snapping. A near miss
        // beside an endpoint in an older drawing must not silently become a join.
        return interior(t, margin: 2)
    }

    func crossing(_ other: Self) -> CGPoint? {
        let dx = b.x - a.x, dy = b.y - a.y
        let ux = other.b.x - other.a.x, uy = other.b.y - other.a.y
        let denominator = dx * uy - dy * ux
        guard abs(denominator) > 1e-8 else { return nil }
        let x = other.a.x - a.x, y = other.a.y - a.y
        guard other.interior((x * dy - y * dx) / denominator, margin: 1e-6) != nil else { return nil }
        return interior((x * uy - y * ux) / denominator, margin: 1e-6)
    }
}

enum ShapeJunctions {
    static func nearest(_ point: CGPoint, in shapes: [PageShape], tolerance: CGFloat) -> CGPoint? {
        var best = tolerance
        var result: CGPoint?
        for shape in shapes {
            for edge in ShapeSegment.edges(shape) {
                guard let p = edge.projection(point) else { continue }
                let distance = hypot(p.x - point.x, p.y - point.y)
                if distance <= best { result = p; best = distance }
            }
        }
        return result
    }

    /// Insert the branch endpoint itself, preserving bit-identical coordinates through
    /// subsequent transforms. Only open ends participate, never two segment interiors.
    static func insertingBranches(in page: [PageShape]) -> [PageShape] {
        guard page.count > 1 else { return page }
        var ends: [(id: String, p: CGPoint)] = []
        for shape in page where !shape.closed && shape.connectorAnchors == nil && shape.vertices.count >= 2 {
            let linkable = shape.linkableIndices
            for i in [0, shape.vertices.count - 1] where linkable.contains(i) {
                ends.append((shape.id, shape.vertices[i].cgPoint))
            }
        }
        guard !ends.isEmpty else { return page }
        ends.sort { $0.p.x < $1.p.x }
        let epsilon: CGFloat = 0.000001
        var result = page
        for (i, shape) in page.enumerated() {
            for segment in ShapeSegment.edges(shape).reversed() {
                let left = min(segment.a.x, segment.b.x) - epsilon
                let right = max(segment.a.x, segment.b.x) + epsilon
                let low = min(segment.a.y, segment.b.y) - epsilon
                let high = max(segment.a.y, segment.b.y) + epsilon
                var start = 0, end = ends.count
                while start < end {
                    let mid = (start + end) / 2
                    if ends[mid].p.x < left { start = mid + 1 } else { end = mid }
                }
                var splits: [CGPoint] = []
                for item in ends[start...] {
                    let p = item.p
                    if p.x > right { break }
                    guard item.id != shape.id, p.y >= low, p.y <= high,
                          let q = segment.projection(p), hypot(p.x - q.x, p.y - q.y) <= epsilon,
                          !splits.contains(p) else { continue }
                    splits.append(p)
                }
                func distance(_ p: CGPoint) -> CGFloat { hypot(p.x - segment.a.x, p.y - segment.a.y) }
                for p in splits.sorted(by: { distance($0) > distance($1) }) {
                    result[i].insertJunction(p, after: segment.index)
                }
            }
        }
        return result
    }

    struct Crossing {
        let firstID: String
        let secondID: String
        let firstEdge: Int
        let secondEdge: Int
        let point: CGPoint

        func joining(in page: [PageShape]) -> [PageShape] {
            guard let first = page.firstIndex(where: { $0.id == firstID }),
                  let second = page.firstIndex(where: { $0.id == secondID }),
                  let a = ShapeSegment.edges(page[first]).first(where: { $0.index == firstEdge }),
                  let b = ShapeSegment.edges(page[second]).first(where: { $0.index == secondEdge }),
                  a.crossing(b) == point else { return page }
            var result = page
            result[first].insertJunction(point, after: firstEdge)
            result[second].insertJunction(point, after: secondEdge)
            return result
        }
    }

    static func crossings(of shape: PageShape, in page: [PageShape]) -> [Crossing] {
        let first = ShapeSegment.edges(shape)
        var result: [Crossing] = []
        for other in page where other.id != shape.id {
            for b in ShapeSegment.edges(other) {
                for a in first {
                    guard let point = a.crossing(b) else { continue }
                    result.append(Crossing(firstID: shape.id, secondID: other.id, firstEdge: a.index, secondEdge: b.index, point: point))
                }
            }
        }
        return result
    }
}
