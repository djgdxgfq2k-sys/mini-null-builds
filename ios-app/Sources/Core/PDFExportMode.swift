import Foundation
import UIKit
import PencilKit
import PDFKit

/// How ink ends up in an exported PDF.
/// - editable ("Bearbeitbar"): pen strokes become real PDF ink annotations (separate layer, removable in PDF editors).
/// - flattened ("Reduziert"): ink is burned into the page content.
enum PDFExportMode: String, CaseIterable, Identifiable {
    case editable, flattened
    var id: String { rawValue }
    var title: String { self == .editable ? "Bearbeitbar" : "Reduziert" }
    var detail: String { self == .editable ? "Striche bleiben als PDF-Anmerkungen erhalten (liegen über Text, Textmarker ohne Multiplikation)." : "Striche werden in die Seite eingebrannt." }
}

/// One pen stroke as a PDF ink annotation, in PDF page space (origin bottom-left).
struct InkAnnotationSpec {
    var bounds: CGRect
    /// Points relative to `bounds.origin`.
    var points: [CGPoint]
    var color: UIColor
    var lineWidth: CGFloat
}

enum PDFExportSupport {
    /// Only unrotated pages can carry annotations safely; rotated pages are flattened.
    static func usesAnnotations(mode: PDFExportMode, quarterTurns: Int) -> Bool { mode == .editable && quarterTurns == 0 }

    /// Text boxes that must exist as real, searchable PDF text (non-empty only).
    static func searchableBoxes(_ boxes: [TextBox]) -> [TextBox] {
        boxes.filter { !$0.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
    }

    /// Converts a top-left UIKit rect into PDF page space.
    static func pdfRect(_ rect: CGRect, pageHeight: CGFloat) -> CGRect {
        CGRect(x: rect.minX, y: pageHeight - rect.maxY, width: rect.width, height: rect.height)
    }

    /// A single-point path (dot on an i, full stop) can have no interpolated points; keep its one point then.
    static func strokeLocations(interpolated: [CGPoint], first: CGPoint?) -> [CGPoint] {
        if !interpolated.isEmpty { return interpolated }
        return first.map { [$0] } ?? []
    }

    static func inkSpecs(for drawing: PKDrawing, pageHeight: CGFloat) -> [InkAnnotationSpec] {
        var specs: [InkAnnotationSpec] = []
        for stroke in drawing.strokes {
            let pts0 = strokeLocations(interpolated: stroke.path.interpolatedPoints(by: .distance(3)).map(\.location), first: stroke.path.first?.location)
            var pts = pts0.map { $0.applying(stroke.transform) }
            guard pts.count > 0 else { continue }
            pts = pts.filter { $0.x.isFinite && $0.y.isFinite }
            guard pts.count > 0 else { continue }
            let t = stroke.transform
            let scale = sqrt(abs(t.a * t.d - t.b * t.c))
            let widths = stroke.path.map { $0.size.width }.sorted()
            let median = widths.isEmpty ? 2 : widths[widths.count / 2]
            let pad = max(1, median * (scale.isFinite && scale > 0 ? scale : 1))
            let box = stroke.renderBounds.insetBy(dx: -pad, dy: -pad)
            guard box.width.isFinite, box.height.isFinite, box.width > 0, box.height > 0 else { continue }
            let bounds = pdfRect(box, pageHeight: pageHeight)
            let rel = pts.map { CGPoint(x: $0.x - box.minX, y: (pageHeight - $0.y) - bounds.minY) }
            let isMarker = stroke.ink.inkType == .marker
            let color = isMarker ? stroke.ink.color.withAlphaComponent(0.35) : stroke.ink.color
            specs.append(InkAnnotationSpec(bounds: bounds, points: rel, color: color, lineWidth: max(0.5, pad)))
        }
        return specs
    }

    static func annotation(from spec: InkAnnotationSpec) -> PDFAnnotation {
        let a = PDFAnnotation(bounds: spec.bounds, forType: .ink, withProperties: nil)
        a.color = spec.color
        // Viewers skip annotations without the Print flag when printing, which would drop the handwriting on paper.
        a.shouldPrint = true
        let border = PDFBorder(); border.lineWidth = spec.lineWidth; a.border = border
        let path = UIBezierPath()
        for (i, p) in spec.points.enumerated() { if i == 0 { path.move(to: p) } else { path.addLine(to: p) } }
        if spec.points.count == 1 { path.addLine(to: CGPoint(x: spec.points[0].x + 0.1, y: spec.points[0].y)) }
        a.add(path)
        return a
    }

    /// Presentation navigation: clamps instead of wrapping.
    static func presentationIndex(current: Int, delta: Int, count: Int) -> Int {
        guard count > 0 else { return 0 }
        return min(max(0, current + delta), count - 1)
    }
}
