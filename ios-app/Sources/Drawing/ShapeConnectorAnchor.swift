import UIKit

/// A connector owns its endpoints. Targets stay independently selectable and movable.
/// Store distance along the visible path so splitting a target edge does not shift an anchor.
struct ShapeConnectorAnchor: Codable, Equatable {
    var endpoint: Int
    var targetID: String
    var fraction: Double

    private static func lengths(_ points: [CGPoint]) -> [CGFloat] {
        zip(points, points.dropFirst()).map { a, b in hypot(b.x - a.x, b.y - a.y) }
    }

    private static func anchor(_ index: Int, on target: PageShape, toward p: CGPoint) -> Self? {
        let points = target.renderPoints
        let lengths = Self.lengths(points)
        let total = lengths.reduce(0, +)
        guard total.isFinite, total > 0 else { return nil }
        var best = CGFloat.infinity, at: CGFloat = 0, travelled: CGFloat = 0
        for (i, length) in lengths.enumerated() where length > 0 {
            let a = points[i], b = points[i + 1]
            let ux = (b.x - a.x) / length, uy = (b.y - a.y) / length
            let along = min(length, max(0, (p.x - a.x) * ux + (p.y - a.y) * uy))
            let distance = hypot(p.x - a.x - along * ux, p.y - a.y - along * uy)
            if distance < best { best = distance; at = travelled + along }
            travelled += length
        }
        return Self(endpoint: index, targetID: target.id, fraction: Double(at / total))
    }

    private func resolved(on target: PageShape) -> CGPoint? {
        let points = target.renderPoints
        let lengths = Self.lengths(points)
        var remaining = CGFloat(fraction) * lengths.reduce(0, +)
        guard remaining.isFinite, (0...1).contains(fraction) else { return nil }
        for (i, length) in lengths.enumerated() where length > 0 {
            if remaining <= length {
                let t = remaining / length, a = points[i], b = points[i + 1]
                return CGPoint(x: a.x + (b.x - a.x) * t, y: a.y + (b.y - a.y) * t)
            }
            remaining -= length
        }
        return points.last
    }

    static func connector(from a: PageShape, to b: PageShape) -> PageShape? {
        guard a.id != b.id, a.connectorAnchors == nil, b.connectorAnchors == nil else { return nil }
        func center(_ shape: PageShape) -> CGPoint { CGPoint(x: shape.bounds.midX, y: shape.bounds.midY) }
        guard let start = anchor(0, on: a, toward: center(b)),
              let end = anchor(1, on: b, toward: center(a)),
              let p = start.resolved(on: a), let q = end.resolved(on: b), hypot(p.x - q.x, p.y - q.y) > 0.1 else { return nil }
        return PageShape(kind: .freehand, vertices: [PageShapePoint(p), PageShapePoint(q)], closed: false,
                         strokeColor: a.strokeColor, strokeWidth: a.strokeWidth, strokePattern: a.strokePattern,
                         strokeOpacity: a.strokeOpacity, connectorAnchors: [start, end])
    }

    static func resolving(_ page: [PageShape]) -> [PageShape] {
        guard page.contains(where: { $0.connectorAnchors != nil }) else { return page }
        let targets = Dictionary(page.filter { $0.connectorAnchors == nil }.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        return page.map { shape in
            guard let anchors = shape.connectorAnchors else { return shape }
            var copy = shape
            for anchor in anchors {
                guard copy.vertices.indices.contains(anchor.endpoint) else { continue }
                if let target = targets[anchor.targetID], let p = anchor.resolved(on: target) {
                    copy.vertices[anchor.endpoint] = PageShapePoint(p)
                } else {
                    // Deleting an object leaves the last visible line in place.
                    copy.detach(at: anchor.endpoint)
                }
            }
            return copy
        }
    }
}

extension PageShape {
    mutating func remapConnections(_ idMap: [String: String]) {
        guard let anchors = connectorAnchors else { return }
        var mapped: [ShapeConnectorAnchor] = []
        for var anchor in anchors {
            if let target = idMap[anchor.targetID] {
                anchor.targetID = target
                mapped.append(anchor)
            } else {
                detach(at: anchor.endpoint)
            }
        }
        connectorAnchors = mapped.isEmpty ? nil : mapped
    }
}
