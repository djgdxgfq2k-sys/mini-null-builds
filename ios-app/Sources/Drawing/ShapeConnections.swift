import UIKit

/// Shared vertices and manual groups form independent links. A connector follows
/// its targets visually, but dragging one target must never drag the other one.
struct ShapeConnections {
    var members: [PageShape]
    private var source: [PageShape] = []
    private var primary: String?
    private var followers = Set<String>()

    init(_ page: [PageShape], selecting id: String?, single: Bool = false) {
        members = []
        guard let id, let first = page.firstIndex(where: { $0.id == id }) else { return }
        primary = id
        source = ShapeJunctions.insertingBranches(in: page)
        var found = IndexSet(integer: first)
        if !single {
            var index: [PageShapePoint: [Int]] = [:]
            var groups: [String: [Int]] = [:]
            for (i, shape) in source.enumerated() {
                if let group = shape.groupID { groups[group, default: []].append(i) }
                for point in shape.junctions { index[point, default: []].append(i) }
            }
            var pending = [first]
            while let i = pending.popLast() {
                var neighbors: [Int] = []
                if let group = source[i].groupID { neighbors = groups.removeValue(forKey: group) ?? [] }
                for point in source[i].junctions {
                    neighbors += index.removeValue(forKey: point) ?? []
                }
                for neighbor in neighbors where !found.contains(neighbor) {
                    found.insert(neighbor)
                    pending.append(neighbor)
                }
            }
        }
        members = found.map { source[$0] }
        let selected = ids
        for shape in source where shape.connectorAnchors?.contains(where: { selected.contains($0.targetID) }) == true {
            followers.insert(shape.id)
        }
    }

    var ids: Set<String> { Set(members.map(\.id)) }
    var bounds: CGRect { members.reduce(CGRect.null) { $0.union($1.bounds) } }
    var handles: [CGPoint] {
        var seen = Set<PageShapePoint>()
        return members.flatMap(\.editableVertexHandles).filter { seen.insert(PageShapePoint($0)).inserted }
    }

    var previewIDs: Set<String> { ids.union(followers) }
    var preview: [PageShape] {
        guard !followers.isEmpty else { return members }
        let visible = previewIDs
        return replacing(in: source).filter { visible.contains($0.id) }
    }

    private func replacing(in page: [PageShape]) -> [PageShape] {
        let edits = Dictionary(members.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let changed = page.map { original -> PageShape in
            guard var replacement = edits[original.id] else { return original }
            // Moving a connector itself releases the pins left behind. Moving
            // the connector and its targets as a group retains internal pins.
            for anchor in replacement.connectorAnchors ?? [] where edits[anchor.targetID] == nil {
                let i = anchor.endpoint
                if original.vertices.indices.contains(i), replacement.vertices.indices.contains(i),
                   replacement.vertices[i] != original.vertices[i] {
                    replacement.detach(at: i)
                }
            }
            return replacement
        }
        return ShapeConnectorAnchor.resolving(changed)
    }

    func applying(to page: [PageShape]) -> [PageShape] {
        ShapeJunctions.insertingBranches(in: replacing(in: page))
    }

    func moving(_ handle: CGPoint, to proposed: CGPoint, targets: [CGPoint], tolerance: CGFloat) -> Self {
        var result = self
        let key = PageShapePoint(handle)
        let candidates = members.filter { $0.editableVertexHandles.contains(handle) }
        guard let owner = candidates.first(where: { $0.id == primary }) ?? candidates.first else { return self }
        let linked = owner.junctions.contains(key)
        let incident = candidates.filter { $0.id == owner.id || (linked && $0.junctions.contains(key)) }
        let participants = Set(incident.map(\.id))
        let blocked = Set(incident.flatMap(\.editableVertexHandles).map(PageShapePoint.init))
        var target = proposed
        var best = tolerance
        if tolerance > 0, owner.kind != .ellipse {
            var found = false
            for p in targets where !blocked.contains(PageShapePoint(p)) {
                let distance = hypot(proposed.x - p.x, proposed.y - p.y)
                if distance <= best { target = p; best = distance; found = true }
            }
            if !found, linked {
                let others = source.filter { !participants.contains($0.id) }
                target = ShapeJunctions.nearest(proposed, in: others, tolerance: tolerance) ?? proposed
            }
        }
        result.members = members.map { shape in
            guard participants.contains(shape.id), let index = shape.editableVertexHandles.firstIndex(of: handle) else { return shape }
            var changed = shape
            if target != handle, shape.connectorAnchors != nil { changed.detach(at: index) }
            return changed.movingVertex(at: index, to: target)
        }
        return result
    }
}
