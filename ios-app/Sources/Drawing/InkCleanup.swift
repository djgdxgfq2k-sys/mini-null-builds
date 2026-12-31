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
            let dx = end.x - start.x, dy = end.y - start.y
            let length = hypot(dx, dy)
            let straight = length > 18 && points.allSatisfy {
                abs(($0.location.x - start.x) * dy - ($0.location.y - start.y) * dx) < length * 1.4
            }
            let controls = points.enumerated().map { i, sample -> PKStrokePoint in
                guard i > 0, i < points.count - 1 else { return sample }
                let a = points[i-1].location, b = points[i+1].location, p = sample.location
                let location: CGPoint
                if straight {
                    let t = ((p.x - start.x) * dx + (p.y - start.y) * dy) / (length * length)
                    location = CGPoint(x: start.x + t * dx, y: start.y + t * dy)
                } else {
                    guard (p.x-a.x)*(b.x-p.x) + (p.y-a.y)*(b.y-p.y) > 0 else { return sample }
                    location = CGPoint(x: p.x + 0.16 * (a.x + b.x - 2*p.x), y: p.y + 0.16 * (a.y + b.y - 2*p.y))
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
