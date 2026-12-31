import UIKit

/// An eraser sweep in the original page coordinate space. Keeping its affine
/// transform separate preserves circular cuts under later nonuniform resizing.
struct ShapeCut: Codable, Equatable {
    let points: [PageShapePoint]
    let diameter: CGFloat
    var transform = CGAffineTransform.identity

    var path: CGPath {
        guard let first = points.first?.cgPoint, diameter.isFinite, diameter > 0 else { return CGMutablePath() }
        var matrix = transform
        if points.allSatisfy({ $0.cgPoint == first }) {
            let frame = CGRect(x: first.x - diameter / 2, y: first.y - diameter / 2,
                               width: diameter, height: diameter)
            return CGPath(ellipseIn: frame, transform: &matrix)
        }
        let line = CGMutablePath()
        line.addLines(between: points.map(\.cgPoint))
        let outline = line.copy(strokingWithWidth: diameter, lineCap: .round, lineJoin: .round, miterLimit: 1)
        return outline.copy(using: &matrix) ?? outline
    }
}

extension PageShape {
    /// Preserve the source vertices and styles. Only the visible paths are cut,
    /// so arrows retain their tips and filled shapes remain editable and closed.
    func visibleRegions() -> [(path: CGPath, color: UIColor, fill: Bool)] {
        let points = renderPoints
        guard points.count > 1 else { return [] }
        let contour = CGMutablePath()
        if let graph {
            for path in graph.paths(cgPoints) { contour.addLines(between: path) }
        } else { contour.addLines(between: points) }
        if closed { contour.closeSubpath() }
        let cuts = erasedAreas?.map(\.path) ?? []
        var result: [(CGPath, UIColor, Bool)] = []
        func add(_ path: CGPath, _ color: UIColor, fill: Bool) {
            var visible = path
            for cut in cuts where visible.boundingBoxOfPath.intersects(cut.boundingBoxOfPath) {
                visible = visible.subtracting(cut, using: .winding)
            }
            if !visible.isEmpty { result.append((visible, color, fill)) }
        }
        if closed, let fillColor, fillOpacity > 0.005 {
            add(contour, UIColor(hex: fillColor).withAlphaComponent(CGFloat(min(1, fillOpacity))), fill: true)
        }
        let w = max(0.5, CGFloat(strokeWidth))
        let shaft: CGPath
        switch strokePattern {
        case .solid: shaft = contour
        case .dashed: shaft = contour.copy(dashingWithPhase: 0, lengths: [max(w * 4, 7), max(w * 2.5, 5)])
        case .dotted: shaft = contour.copy(dashingWithPhase: 0, lengths: [0.5, max(w * 2.5, 5)])
        }
        let outline = CGMutablePath()
        outline.addPath(shaft)
        for arrow in arrowheadPaths where arrow.count >= 2 { outline.addLines(between: arrow) }
        add(outline.copy(strokingWithWidth: w, lineCap: .round, lineJoin: .round, miterLimit: 2), strokeUIColor, fill: false)
        return result
    }

    func erasing(_ cut: ShapeCut, whole: Bool) -> [PageShape] {
        let sweep = cut.path
        guard visibleRegions().contains(where: { !$0.path.intersection(sweep, using: .winding).isEmpty }) else { return [self] }
        guard !whole else { return [] }
        var saved = erasedAreas ?? []
        // The eraser reports successive two-point segments. Keep each continuous
        // pass as one sweep to avoid replaying a Boolean operation per event.
        if let prior = saved.last, prior.transform == .identity, prior.diameter == cut.diameter,
           prior.points.last == cut.points.first {
            saved.removeLast()
            saved.append(ShapeCut(points: prior.points + cut.points.dropFirst(), diameter: cut.diameter))
        } else {
            saved.append(cut)
        }
        var copy = self
        copy.erasedAreas = saved
        return copy.visibleRegions().isEmpty ? [] : [copy]
    }
}

enum ShapeGroups {
    static func expanded(_ indices: IndexSet, in page: [PageShape]) -> IndexSet {
        var result = IndexSet(indices.filter { page.indices.contains($0) })
        let groups = Set(result.compactMap { page[$0].groupID })
        guard !groups.isEmpty else { return result }
        for (i, shape) in page.enumerated() {
            if let group = shape.groupID, groups.contains(group) { result.insert(i) }
        }
        return result
    }

    static func changing(_ page: [PageShape], indices: IndexSet, grouped: Bool) -> [PageShape] {
        let members = expanded(indices, in: page)
        guard !members.isEmpty, !grouped || members.count > 1 else { return page }
        let group = grouped ? UUID().uuidString : nil
        var result = page
        for index in members { result[index].groupID = group }
        return result
    }

    @MainActor static func actions(for shapes: [PageShape], change: @escaping (Bool) -> Void) -> [UIMenuElement] {
        var result: [UIMenuElement] = []
        let groups = Set(shapes.compactMap(\.groupID))
        if shapes.count > 1 && (groups.count != 1 || shapes.contains(where: { $0.groupID == nil })) {
            result.append(UIAction(title: "Gruppieren", image: UIImage(systemName: "square.on.square")) { _ in change(true) })
        }
        if !groups.isEmpty {
            result.append(UIAction(title: "Gruppierung aufheben", image: UIImage(systemName: "square.split.2x1")) { _ in change(false) })
        }
        return result
    }
}

enum ShapeCopies {
    /// A copy gets a private set of manual group IDs and internal connector references.
    static func make(_ source: [PageShape], offset: CGPoint) -> [PageShape] {
        let ids = source.map { _ in UUID().uuidString }
        let map = Dictionary(zip(source.map(\.id), ids), uniquingKeysWith: { first, _ in first })
        let groups = Dictionary(grouping: source.compactMap(\.groupID), by: { $0 })
            .filter { $0.value.count > 1 }.mapValues { _ in UUID().uuidString }
        return zip(source, ids).map { shape, id in
            var copy = shape.translated(by: offset)
            copy.id = id
            copy.groupID = shape.groupID.flatMap { groups[$0] }
            copy.remapConnections(map)
            return copy
        }
    }
}
