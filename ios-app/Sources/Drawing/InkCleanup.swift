import SwiftUI
import PencilKit

enum InkCleanup {
    static func clean(_ drawing: PKDrawing, selection: IndexSet) -> PKDrawing {
        var strokes = drawing.strokes
        for index in selection where strokes.indices.contains(index) {
            var stroke = strokes[index]
            let points = Array(stroke.path)
            guard points.count > 2, stroke.mask == nil, stroke.ink.inkType != .marker else { continue }
            let start = points[0].location, end = points[points.count - 1].location
            let dx: CGFloat = end.x - start.x
            let dy: CGFloat = end.y - start.y
            let length: CGFloat = hypot(dx, dy)
            let tolerance: CGFloat = length * 1.4
            let straight = length > 18 && points.allSatisfy { sample in
                let offsetX: CGFloat = sample.location.x - start.x
                let offsetY: CGFloat = sample.location.y - start.y
                let cross: CGFloat = offsetX * dy - offsetY * dx
                return abs(cross) < tolerance
            }
            let controls = points.enumerated().map { i, sample -> PKStrokePoint in
                guard i > 0, i < points.count - 1 else { return sample }
                let a = points[i-1].location, b = points[i+1].location, p = sample.location
                let location: CGPoint
                if straight {
                    let offsetX: CGFloat = p.x - start.x
                    let offsetY: CGFloat = p.y - start.y
                    let projection: CGFloat = offsetX * dx + offsetY * dy
                    let t: CGFloat = projection / (length * length)
                    location = CGPoint(x: start.x + t * dx, y: start.y + t * dy)
                } else {
                    let ax: CGFloat = p.x - a.x
                    let ay: CGFloat = p.y - a.y
                    let bx: CGFloat = b.x - p.x
                    let by: CGFloat = b.y - p.y
                    let dot: CGFloat = ax * bx + ay * by
                    guard dot > 0 else { return sample }
                    let smoothX: CGFloat = (a.x + b.x - 2 * p.x) * 0.16
                    let smoothY: CGFloat = (a.y + b.y - 2 * p.y) * 0.16
                    location = CGPoint(x: p.x + smoothX, y: p.y + smoothY)
                }
                return PKStrokePoint(location: location, timeOffset: sample.timeOffset, size: sample.size,
                    opacity: sample.opacity, force: sample.force, azimuth: sample.azimuth, altitude: sample.altitude)
            }
            stroke.path = PKStrokePath(controlPoints: controls, creationDate: stroke.path.creationDate)
            strokes[index] = stroke
        }
        return PKDrawing(strokes: strokes)
    }
}

extension LassoSelectionView {
    func previewCleanup() {
        guard let presenter = ShapeEditorPresentation.presenter(for: self), let original = drawing?(), !selection.isEmpty else { return }
        let indices = selection
        let cleaned = InkCleanup.clean(original, selection: indices)
        let before = LassoSelection.selected(original, indices)
        let after = LassoSelection.selected(cleaned, indices)
        let rect = before.bounds.union(after.bounds).insetBy(dx: -6, dy: -6)
        guard !rect.isEmpty, !rect.isInfinite else { return }
        let scale = min(4, 1000 / max(rect.width, rect.height))
        let preview = ShapeConversionPreview(original: before.paperImage(from: rect, scale: scale),
            result: after.paperImage(from: rect, scale: scale), skipped: 0, title: "Handschrift glätten") { [weak self] in
            guard let self, self.selection == indices, let commit = self.commit,
                  self.drawing?().dataRepresentation() == original.dataRepresentation() else { return false }
            commit(cleaned)
            self.clearSelection()
            return true
        }
        let controller = UIHostingController(rootView: preview)
        controller.modalPresentationStyle = .formSheet
        presenter.present(controller, animated: true)
    }
}
