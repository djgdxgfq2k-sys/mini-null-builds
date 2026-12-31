import UIKit

extension PageShapeOverlayView {
    func connectionMenu() -> UIMenu? {
        guard let id = selectedID, let before = itemsProvider?() else { return nil }
        let page = ShapeJunctions.insertingBranches(in: before)
        guard let shape = page.first(where: { $0.id == id }) else { return nil }
        var actions: [UIMenuElement] = []
        if shape.connectorAnchors == nil, page.contains(where: { $0.id != id && $0.connectorAnchors == nil }) {
            actions.append(UIAction(title: "Verbinder starten · Ziel antippen", image: UIImage(systemName: "link")) { [weak self] _ in
                guard self?.selectedID == id else { return }
                self?.beginConnector()
            })
        }
        let crossings = ShapeJunctions.crossings(of: shape, in: page)
        if !crossings.isEmpty {
            let options: [UIAction] = crossings.map { crossing in
                UIAction(title: Self.positionLabel(crossing.point)) { [weak self] _ in
                    guard let self, self.selectedID == id, self.itemsProvider?() == before else { return }
                    self.onCommit?(before, crossing.joining(in: page))
                    self.select(id)
                }
            }
            actions.append(UIMenu(title: "Kreuzung verbinden", image: UIImage(systemName: "plus.circle"), children: options))
        }
        let others = Set(page.filter { $0.id != id }.flatMap(\.junctions))
        var seen = Set<PageShapePoint>()
        let points: [UIAction] = shape.vertices.indices.compactMap { index in
            let key = shape.vertices[index]
            let pinned = shape.connectorAnchors?.contains { $0.endpoint == index } == true
            guard pinned || (shape.linkableIndices.contains(index) && others.contains(key)),
                  seen.insert(key).inserted else { return nil }
            let title = "Punkt \(index + 1) · " + Self.positionLabel(key.cgPoint)
            return UIAction(title: title) { [weak self] _ in
                guard let self, self.selectedID == id, self.itemsProvider?() == before else { return }
                self.disconnectVertex(at: index)
            }
        }
        if !points.isEmpty {
            actions.append(UIMenu(title: "Punkt trennen", image: UIImage(systemName: "link.badge.minus"), children: points))
        }
        guard !actions.isEmpty else { return nil }
        return UIMenu(title: "Verbindungen", image: UIImage(systemName: "point.3.connected.trianglepath.dotted"), children: actions)
    }

    private static func positionLabel(_ point: CGPoint) -> String {
        String(format: "x %.1f · y %.1f", Double(point.x), Double(point.y))
    }

    func disconnectVertex(at index: Int) {
        guard let id = selectedID, let before = itemsProvider?() else { return }
        var next = ShapeJunctions.insertingBranches(in: before)
        guard let i = next.firstIndex(where: { $0.id == id }) else { return }
        next[i].detach(at: index)
        guard before != next else { return }
        onCommit?(before, next)
        select(id)
    }

    func finishConnector(at point: CGPoint) {
        guard let id = pendingConnectorSourceID else { return }
        pendingConnectorSourceID = nil
        guard let before = itemsProvider?(), let source = before.first(where: { $0.id == id }),
              let target = before.last(where: {
                  $0.id != id && $0.connectorAnchors == nil && $0.contains(point: point, tolerance: 12 / screenScale)
              }), let connector = ShapeConnectorAnchor.connector(from: source, to: target) else {
            select(id)
            return
        }
        onCommit?(before, before + [connector])
        select(connector.id)
    }
}
