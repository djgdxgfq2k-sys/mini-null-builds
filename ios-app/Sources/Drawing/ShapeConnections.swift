import UIKit

/// A selection is a connected component, not a destructive merge. Existing notebooks
/// need no migration and undo, erasing and export still operate on the original strokes.
struct ShapeConnections {
    var members: [PageShape]

    init(_ page: [PageShape], selecting id: String?) {
        members = []
        guard let id, let first = page.firstIndex(where: { $0.id == id }) else { return }
        guard !page[first].junctions.isEmpty else { members = [page[first]]; return }
        var index: [PageShapePoint: [Int]] = [:]
        for (i, shape) in page.enumerated() {
            for point in shape.junctions { index[point, default: []].append(i) }
        }
        var found = IndexSet(integer: first)
        var pending = [first]
        while let i = pending.popLast() {
            for point in page[i].junctions {
                for neighbor in index.removeValue(forKey: point) ?? [] where !found.contains(neighbor) {
                    found.insert(neighbor)
                    pending.append(neighbor)
                }
            }
        }
        members = found.map { page[$0] }
    }

    var ids: Set<String> { Set(members.map(\.id)) }
    var bounds: CGRect { members.reduce(CGRect.null) { $0.union($1.bounds) } }
    var handles: [CGPoint] {
        var seen = Set<PageShapePoint>()
        return members.flatMap(\.editableVertexHandles).filter { seen.insert(PageShapePoint($0)).inserted }
    }

    func applying(to page: [PageShape]) -> [PageShape] {
        let edits = Dictionary(members.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        return page.map { edits[$0.id] ?? $0 }
    }

    func moving(_ handle: CGPoint, to proposed: CGPoint, targets: [CGPoint], tolerance: CGFloat) -> Self {
        var result = self
        let incident = members.filter { $0.editableVertexHandles.contains(handle) }
        let blocked = Set(incident.flatMap(\.editableVertexHandles).map(PageShapePoint.init))
        var target = proposed
        var best = tolerance
        if tolerance > 0, incident.first?.kind != .ellipse {
            for p in targets where !blocked.contains(PageShapePoint(p)) {
                let distance = hypot(proposed.x - p.x, proposed.y - p.y)
                if distance <= best { target = p; best = distance }
            }
        }
        result.members = members.map { shape in
            guard let index = shape.editableVertexHandles.firstIndex(of: handle) else { return shape }
            return shape.movingVertex(at: index, to: target)
        }
        return result
    }
}

private extension PageShape {
    /// Only actual vertices can link. Intersections, box corners around an ellipse,
    /// and off-curve control points must not join unrelated objects.
    var junctions: [PageShapePoint] {
        switch kind {
        case .ellipse, .roundedRectangle: return []
        case .curve: return [vertices.first, vertices.last].compactMap { $0 }
        case .freehand where vertices.count > 6 && !closed && arrowTips == nil:
            return [vertices[0], vertices[vertices.count - 1]]
        default: return vertices
        }
    }
}
