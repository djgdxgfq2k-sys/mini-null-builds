import SwiftUI
import UIKit
import PencilKit

/// Codable 2D point for editable vector shapes on a page.
struct PageShapePoint: Codable, Hashable {
    var x: Double
    var y: Double
    var cgPoint: CGPoint { CGPoint(x: x, y: y) }
    init(_ point: CGPoint) { x = Double(point.x); y = Double(point.y) }
    init(x: Double, y: Double) { self.x = x; self.y = y }
}

/// Editable vector shape persisted per page (`<pageID>.shapes.json`). Supports post-draw resize,
/// vertex dragging, fill toggle/opacity, stroke color/width/pattern editing, undo, and vector PDF export.
struct PageShape: Identifiable, Codable, Equatable {
    var id = UUID().uuidString
    var kind: GeometricShape
    var vertices: [PageShapePoint]
    var closed: Bool
    var hasArrowhead: Bool = false
    var strokeColor: String
    var strokeWidth: Double
    var strokePattern: StrokePattern = .solid
    var fillColor: String? = nil
    var fillOpacity: Double = 0
    /// Vertex indices that end in an arrowhead (coordinate axes). Optional so saved shapes keep decoding.
    var arrowTips: [Int]? = nil
    /// Set for highlighter shapes, which stay translucent. Nil means opaque.
    var strokeOpacity: Double? = nil
    var groupID: String? = nil
    var erasedAreas: [ShapeCut]? = nil
    /// Optional fields keep pre-junction notebooks readable.
    var detachedVertices: [Int]? = nil
    var connectorAnchors: [ShapeConnectorAnchor]? = nil
    var junctionPolyline: Bool? = nil
    var compass: CompassArc? = nil
    var graph: GraphDefinition? = nil

    var strokeUIColor: UIColor {
        let color = UIColor(hex: strokeColor)
        guard let strokeOpacity else { return color }
        return color.withAlphaComponent(CGFloat(min(1, max(0, strokeOpacity))))
    }
    /// The arrowheads as separate polylines, drawn solid whatever the outline's pattern.
    var arrowheadPaths: [[CGPoint]] {
        let width = max(0.5, CGFloat(strokeWidth))
        if let arrowTips { return GeometricInk.arrowheads(cgPoints, tips: arrowTips, width: width) }
        return hasArrowhead ? [GeometricInk.arrowhead(renderPoints, width: width)] : []
    }

    var cgPoints: [CGPoint] { vertices.map(\.cgPoint) }

    /// Contour points used for drawing, hit-testing, and export.
    var renderPoints: [CGPoint] {
        if let graph { return graph.paths(cgPoints).flatMap { $0 } }
        let pts = cgPoints
        guard pts.count >= 2 else { return pts }
        switch kind {
        case .ellipse:
            // Four corners in order span the ellipse, so a turned one stays turned.
            if pts.count == 4 {
                let center = CGPoint(x: (pts[0].x + pts[1].x + pts[2].x + pts[3].x) / 4, y: (pts[0].y + pts[1].y + pts[2].y + pts[3].y) / 4)
                let u = CGPoint(x: (pts[1].x - pts[0].x) / 2, y: (pts[1].y - pts[0].y) / 2)
                let v = CGPoint(x: (pts[3].x - pts[0].x) / 2, y: (pts[3].y - pts[0].y) / 2)
                guard hypot(u.x, u.y) > 0.25, hypot(v.x, v.y) > 0.25 else { return pts }
                return (0...96).map { i -> CGPoint in
                    let t = CGFloat(i) * .pi / 48
                    let c = cos(t), s = sin(t)
                    return CGPoint(x: center.x + c * u.x + s * v.x, y: center.y + c * u.y + s * v.y)
                }
            }
            let r = rawBounds
            guard r.width > 0.5, r.height > 0.5 else { return pts }
            return GeometricShape.ellipse.points(from: r.origin, to: CGPoint(x: r.maxX, y: r.maxY), samples: [])
        case .roundedRectangle:
            if let outline = Self.roundedOutline(pts) { return outline }
            let r = rawBounds
            guard r.width > 0.5, r.height > 0.5 else { return pts }
            return GeometricShape.roundedRectangle.points(from: r.origin, to: CGPoint(x: r.maxX, y: r.maxY), samples: [])
        case .curve where pts.count == 3:
            let a = pts[0], c = pts[1], b = pts[2]
            return (0...48).map { i in
                let t = CGFloat(i) / 48, u = 1 - t
                let first = u * u
                let control = 2 * u * t
                let last = t * t
                let x = first * a.x + control * c.x + last * b.x
                let y = first * a.y + control * c.y + last * b.y
                return CGPoint(x: x, y: y)
            }
        default:
            if closed, let first = pts.first, let last = pts.last, hypot(first.x - last.x, first.y - last.y) > 0.5 {
                return pts + [first]
            }
            return pts
        }
    }

    /// Show the point on the visible curve, never the off-curve Bézier control.
    var editableVertexHandles: [CGPoint] {
        if let graph { return graph.paths(cgPoints).prefix(2).compactMap { $0.last } + Array(cgPoints.prefix(1)) }
        if let compass { return compass.handles }
        switch kind {
        case .ellipse, .curve: return snapCorners
        case .roundedRectangle: return []
        case .freehand where isSampledPath: return snapCorners
        default:
            var pts = cgPoints
            if closed, pts.count > 2, let first = pts.first, let last = pts.last, hypot(first.x - last.x, first.y - last.y) < 1 {
                pts.removeLast()
            }
            if arrowTips != nil {
                // Axes pass through their origin more than once: one handle for each place.
                pts = pts.reduce(into: [CGPoint]()) { unique, p in
                    if !unique.contains(where: { hypot($0.x - p.x, $0.y - p.y) < 0.5 }) { unique.append(p) }
                }
            }
            return pts
        }
    }

    /// Corners other shapes may meet. Round outlines offer the ends of their two axes instead.
    var snapCorners: [CGPoint] {
        if let graph { return graph.paths(cgPoints).prefix(2).compactMap { $0.last } + Array(cgPoints.prefix(1)) }
        if let compass { return compass.handles }
        let pts = cgPoints
        switch kind {
        case .ellipse, .roundedRectangle:
            guard pts.count == 4 else { return [] }
            return (0..<4).map { i in CGPoint(x: (pts[i].x + pts[(i + 1) % 4].x) / 2, y: (pts[i].y + pts[(i + 1) % 4].y) / 2) }
        case .curve where pts.count == 3:
            // The middle vertex is a control point off the curve.
            let middle = CGPoint(x: (pts[0].x + 2 * pts[1].x + pts[2].x) / 4, y: (pts[0].y + 2 * pts[1].y + pts[2].y) / 4)
            return [pts[0], middle, pts[2]]
        case .freehand where isSampledPath:
            return [pts[0], pts[pts.count - 1]]
        default:
            return pts
        }
    }
    var snapCentre: CGPoint? {
        if let compass { return compass.pivot }
        guard closed, !cgPoints.isEmpty else { return nil }
        let r = rawBounds
        return CGPoint(x: r.midX, y: r.midY)
    }

    private var rawBounds: CGRect {
        cgPoints.reduce(CGRect.null) { $0.union(CGRect(origin: $1, size: .zero)) }
    }

    var bounds: CGRect {
        let r = (renderPoints + arrowheadPaths.flatMap { $0 }).reduce(CGRect.null) { $0.union(CGRect(origin: $1, size: .zero)) }
        guard !r.isNull else { return .zero }
        let pad = max(2, CGFloat(strokeWidth) / 2)
        return r.insetBy(dx: -pad, dy: -pad)
    }

    static func fromGeometric(kind: GeometricShape, start: CGPoint, end: CGPoint, samples: [CGPoint], settings: ToolSettings) -> PageShape? {
        let r = CGRect(x: min(start.x, end.x), y: min(start.y, end.y), width: abs(end.x - start.x), height: abs(end.y - start.y))
        guard hypot(end.x - start.x, end.y - start.y) > 4 || samples.count > 2 else { return nil }
        let controlPts: [CGPoint]
        switch kind {
        case .rectangle, .ellipse, .roundedRectangle:
            controlPts = [r.origin, CGPoint(x: r.maxX, y: r.minY), CGPoint(x: r.maxX, y: r.maxY), CGPoint(x: r.minX, y: r.maxY)]
        case .triangle:
            controlPts = [CGPoint(x: r.midX, y: r.minY), CGPoint(x: r.maxX, y: r.maxY), CGPoint(x: r.minX, y: r.maxY)]
        case .diamond:
            controlPts = [CGPoint(x: r.midX, y: r.minY), CGPoint(x: r.maxX, y: r.midY), CGPoint(x: r.midX, y: r.maxY), CGPoint(x: r.minX, y: r.midY)]
        case .elbow:
            controlPts = [start, CGPoint(x: end.x, y: start.y), end]
        case .curve:
            let mid = CGPoint(x: (start.x + end.x) / 2, y: start.y)
            controlPts = [start, mid, end]
        case .freehand:
            controlPts = samples.count > 24 ? stride(from: 0, to: samples.count, by: max(1, samples.count / 24)).map { samples[$0] } + [samples.last!] : samples
        }
        guard controlPts.count >= 2 else { return nil }
        let hasArrow = [.elbow, .curve].contains(kind)
        return PageShape(
            kind: kind,
            vertices: controlPts.map(PageShapePoint.init),
            closed: kind.isClosed,
            hasArrowhead: hasArrow,
            strokeColor: settings.color,
            strokeWidth: Double(max(0.5, settings.width)),
            strokePattern: settings.strokePattern,
            fillColor: (kind.isClosed && settings.fillsShapes) ? settings.color : nil,
            fillOpacity: (kind.isClosed && settings.fillsShapes) ? settings.fillOpacity : 0
        )
    }

    static func fromRecognized(_ shape: RecognizedShape, settings: ToolSettings) -> PageShape? {
        guard shape.points.count >= 2 else { return nil }
        let isEllipse = shape.kind == .circle || shape.kind == .ellipse || (shape.kind == nil && shape.closed && shape.points.count > 12)
        var verts = shape.points
        if shape.closed, !isEllipse, verts.count > 2, let f = verts.first, let l = verts.last, hypot(f.x - l.x, f.y - l.y) < 1 {
            verts.removeLast()
        }
        let kind: GeometricShape
        if isEllipse {
            kind = .ellipse
            if shape.kind != nil, shape.points.count == 97 {
                // The sampled outline starts on one axis and reaches the other after a quarter turn.
                let ring = shape.points.dropLast()
                let center = CGPoint(x: ring.reduce(CGFloat(0)) { $0 + $1.x } / CGFloat(ring.count), y: ring.reduce(CGFloat(0)) { $0 + $1.y } / CGFloat(ring.count))
                let u = CGPoint(x: shape.points[0].x - center.x, y: shape.points[0].y - center.y)
                let v = CGPoint(x: shape.points[24].x - center.x, y: shape.points[24].y - center.y)
                verts = [CGPoint(x: center.x - u.x - v.x, y: center.y - u.y - v.y), CGPoint(x: center.x + u.x - v.x, y: center.y + u.y - v.y),
                         CGPoint(x: center.x + u.x + v.x, y: center.y + u.y + v.y), CGPoint(x: center.x - u.x + v.x, y: center.y - u.y + v.y)]
            } else {
                let r = shape.points.reduce(CGRect.null) { $0.union(CGRect(origin: $1, size: .zero)) }
                verts = [r.origin, CGPoint(x: r.maxX, y: r.minY), CGPoint(x: r.maxX, y: r.maxY), CGPoint(x: r.minX, y: r.maxY)]
            }
        } else if shape.kind == .parabola || (shape.kind == nil && !shape.closed && shape.points.count > 6) {
            kind = .curve
            let first = shape.points[0], last = shape.points[shape.points.count - 1], mid = shape.points[shape.points.count / 2]
            let control = CGPoint(x: mid.x * 2 - (first.x + last.x) / 2, y: mid.y * 2 - (first.y + last.y) / 2)
            verts = [first, control, last]
        } else if shape.kind == .diamond {
            kind = .diamond
        } else if shape.closed && verts.count == 3 {
            kind = .triangle
        } else if shape.closed && verts.count == 4 {
            kind = .rectangle
        } else {
            kind = .freehand
        }
        let marker = settings.tool == .marker
        return PageShape(
            kind: kind,
            vertices: verts.map(PageShapePoint.init),
            closed: shape.closed,
            hasArrowhead: false,
            strokeColor: settings.color,
            strokeWidth: Double(max(0.5, marker ? PenWidthModel.markerWidth(settings.width) : settings.width)),
            strokePattern: settings.strokePattern,
            fillColor: (shape.closed && settings.fillsShapes) ? settings.color : nil,
            fillOpacity: (shape.closed && settings.fillsShapes) ? settings.fillOpacity : 0,
            arrowTips: shape.arrowTips.isEmpty ? nil : shape.arrowTips,
            strokeOpacity: marker ? 0.35 : nil
        )
    }

    func translated(by offset: CGPoint) -> PageShape {
        transformed(CGAffineTransform(translationX: offset.x, y: offset.y))
    }

    func transformed(_ t: CGAffineTransform) -> PageShape {
        var copy = self
        copy.vertices = vertices.map { PageShapePoint($0.cgPoint.applying(t)) }
        copy.compass = compass?.transformed(t)
        copy.erasedAreas = erasedAreas?.map { cut in
            var moved = cut
            moved.transform = cut.transform.concatenating(t)
            return moved
        }
        return copy
    }

    func resized(from oldRect: CGRect, to newRect: CGRect) -> PageShape {
        guard oldRect.width > 0.5, oldRect.height > 0.5 else { return self }
        let sx = newRect.width / oldRect.width
        let sy = compass == nil ? newRect.height / oldRect.height : sx
        return transformed(CGAffineTransform(a: sx, b: 0, c: 0, d: sy,
                                             tx: newRect.minX - oldRect.minX * sx,
                                             ty: newRect.minY - oldRect.minY * sy))
    }

    func movingVertex(at index: Int, to point: CGPoint) -> PageShape {
        guard vertices.indices.contains(index) else { return self }
        var copy = self
        if let graph, vertices.count == 3 {
            let origin = cgPoints[0]
            if index == 2 { return translated(by: CGPoint(x: point.x - origin.x, y: point.y - origin.y)) }
            let units = CGFloat(index == 0 ? graph.xLimit : graph.yLimit)
            guard units > 0 else { return self }
            let unit = CGPoint(x: (point.x - origin.x) / units, y: (point.y - origin.y) / units)
            guard hypot(unit.x, unit.y) > 1 else { return self }
            let other = cgPoints[index == 0 ? 2 : 1]
            let perpendicular = CGPoint(x: other.y - origin.y, y: origin.x - other.x)
            let length = hypot(perpendicular.x, perpendicular.y)
            guard length > 0 else { return self }
            let factor = (unit.x * perpendicular.x + unit.y * perpendicular.y) / (length * length)
            guard abs(factor) * length > 1 else { return self }
            copy.vertices[index + 1] = PageShapePoint(x: origin.x + factor * perpendicular.x, y: origin.y + factor * perpendicular.y)
            return copy
        }
        if let compass {
            if index == 0 { return translated(by: CGPoint(x: point.x - compass.pivot.x, y: point.y - compass.pivot.y)) }
            let updated = compass.moving(index, to: point)
            copy.compass = updated
            copy.vertices = updated.outline
            return copy
        }
        if isSampledPath, index == 1 {
            copy.vertices[vertices.count - 1] = PageShapePoint(point)
            return copy
        }
        if kind == .ellipse, vertices.count == 4 {
            // Resize about the centre along the ellipse's own rotated axes.
            let handles = snapCorners
            let opposite = handles[(index + 2) % 4]
            let center = CGPoint(x: (handles[index].x + opposite.x) / 2, y: (handles[index].y + opposite.y) / 2)
            let dx = handles[index].x - center.x, dy = handles[index].y - center.y
            let length = hypot(dx, dy)
            guard length > 0.001 else { return self }
            let extent = max(1, ((point.x - center.x) * dx + (point.y - center.y) * dy) / length)
            let factor = extent / length - 1
            copy.vertices = cgPoints.enumerated().map { i, p in
                let sign: CGFloat = (i == index || i == (index + 1) % 4) ? 1 : -1
                return PageShapePoint(CGPoint(x: p.x + sign * dx * factor, y: p.y + sign * dy * factor))
            }
            return copy
        }
        if kind == .curve, index == 1, vertices.count == 3 {
            let a = vertices[0].cgPoint, b = vertices[2].cgPoint
            copy.vertices[1] = PageShapePoint(CGPoint(x: 2 * point.x - (a.x + b.x) / 2,
                                                     y: 2 * point.y - (a.y + b.y) / 2))
            return copy
        }
        if arrowTips != nil {
            let handles = editableVertexHandles
            guard handles.indices.contains(index) else { return self }
            let from = handles[index]
            copy.vertices = vertices.map { hypot($0.cgPoint.x - from.x, $0.cgPoint.y - from.y) < 0.5 ? PageShapePoint(point) : $0 }
            return copy
        }
        if closed, index == 0, vertices.last == vertices.first {
            copy.vertices[vertices.count - 1] = PageShapePoint(point)
        }
        copy.vertices[index] = PageShapePoint(point)
        return copy
    }

    func contains(point: CGPoint, tolerance: CGFloat = 12, includeFill: Bool = true) -> Bool {
        let pts = renderPoints
        guard pts.count >= 2 else { return false }
        if graph != nil || erasedAreas?.isEmpty == false {
            guard bounds.insetBy(dx: -tolerance, dy: -tolerance).contains(point) else { return false }
            for region in visibleRegions() where includeFill || !region.fill {
                if region.path.contains(point, using: .winding) { return true }
                if tolerance > 0, !region.fill,
                   region.path.copy(strokingWithWidth: tolerance * 2, lineCap: .round, lineJoin: .round, miterLimit: 2)
                    .contains(point, using: .winding) { return true }
            }
            return false
        }
        if includeFill, closed, fillColor != nil, fillOpacity > 0.01 {
            let p = CGMutablePath()
            p.addLines(between: pts); p.closeSubpath()
            if p.contains(point, using: .winding) { return true }
        }
        let hit = tolerance + CGFloat(strokeWidth) / 2
        for path in arrowheadPaths where path.count > 1 {
            for i in 1..<path.count where Self.distance(point, toSegment: path[i - 1], path[i]) <= hit { return true }
        }
        for i in 1..<pts.count {
            if Self.distance(point, toSegment: pts[i - 1], pts[i]) <= hit { return true }
        }
        return false
    }

    private static func distance(_ p: CGPoint, toSegment a: CGPoint, _ b: CGPoint) -> CGFloat {
        let dx = b.x - a.x, dy = b.y - a.y, len2 = dx * dx + dy * dy
        guard len2 > 0 else { return hypot(p.x - a.x, p.y - a.y) }
        let t = max(0, min(1, ((p.x - a.x) * dx + (p.y - a.y) * dy) / len2))
        return hypot(p.x - (a.x + t * dx), p.y - (a.y + t * dy))
    }

    func draw(in c: CGContext) {
        if graph != nil || erasedAreas?.isEmpty == false {
            c.saveGState()
            for region in visibleRegions() {
                c.setFillColor(region.color.cgColor)
                c.addPath(region.path)
                c.fillPath()
            }
            c.restoreGState()
            return
        }
        let pts = renderPoints
        guard pts.count >= 2 else { return }
        let path = CGMutablePath()
        path.move(to: pts[0])
        for pt in pts.dropFirst() { path.addLine(to: pt) }
        if closed { path.closeSubpath() }

        c.saveGState()
        if closed, let fillHex = fillColor, fillOpacity > 0.005 {
            c.setFillColor(UIColor(hex: fillHex).withAlphaComponent(CGFloat(min(1, max(0, fillOpacity)))).cgColor)
            c.addPath(path)
            c.fillPath()
        }
        let width = max(0.5, CGFloat(strokeWidth))
        c.setStrokeColor(strokeUIColor.cgColor)
        c.setLineWidth(width)
        c.setLineCap(.round)
        c.setLineJoin(.round)
        switch strokePattern {
        case .solid: break
        case .dashed: c.setLineDash(phase: 0, lengths: [max(width * 4, 7), max(width * 2.5, 5)])
        case .dotted: c.setLineDash(phase: 0, lengths: [0.5, max(width * 2.5, 5)])
        }
        c.addPath(path)
        c.strokePath()

        for arrow in arrowheadPaths where arrow.count >= 2 {
            c.setLineDash(phase: 0, lengths: [])
            c.beginPath()
            c.move(to: arrow[0])
            for pt in arrow.dropFirst() { c.addLine(to: pt) }
            c.strokePath()
        }
        c.restoreGState()
    }
}

enum PageShapeDisk {
    static func url(_ directory: URL, _ pageID: String) -> URL {
        directory.appendingPathComponent(pageID + ".shapes.json")
    }
    static func load(_ directory: URL, _ pageID: String) throws -> [PageShape] {
        let file = url(directory, pageID)
        guard FileManager.default.fileExists(atPath: file.path) else { return [] }
        return try JSONDecoder().decode([PageShape].self, from: Data(contentsOf: file))
    }
    static func save(_ shapes: [PageShape], directory: URL, pageID: String) throws {
        try JSONEncoder().encode(shapes).write(to: url(directory, pageID), options: .atomic)
    }
    static func draw(_ shapes: [PageShape], in c: CGContext) {
        for shape in shapes { shape.draw(in: c) }
    }
}

/// Passive layer showing committed editable shapes as vector layers. Core Animation rasterizes them at
/// `renderScale` (screen scale times on-screen zoom), so they stay sharp without a page-sized bitmap.
final class PageShapeLayerView: UIView {
    private var shapes: [PageShape] = []
    private var hiddenID: String?
    private(set) var shapeLayers: [CAShapeLayer] = []
    var renderScale: CGFloat = max(UIScreen.main.scale, 2) {
        didSet { if renderScale != oldValue { applyScale() } }
    }

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .clear
        isOpaque = false
        isUserInteractionEnabled = false
    }
    required init?(coder: NSCoder) { nil }

    func sync(_ items: [PageShape], hiddenID: String? = nil) {
        shapes = items
        self.hiddenID = hiddenID
        rebuild()
    }

    private func applyScale() {
        CATransaction.begin(); CATransaction.setDisableActions(true)
        for shapeLayer in shapeLayers { shapeLayer.contentsScale = renderScale; shapeLayer.setNeedsDisplay() }
        CATransaction.commit()
    }

    private func rebuild() {
        CATransaction.begin(); CATransaction.setDisableActions(true)
        for old in shapeLayers { old.removeFromSuperlayer() }
        shapeLayers.removeAll()
        for shape in shapes where shape.id != hiddenID { add(shape) }
        CATransaction.commit()
    }

    private func add(_ shape: PageShape) {
        if shape.graph != nil || shape.erasedAreas?.isEmpty == false {
            for region in shape.visibleRegions() {
                let piece = vectorLayer(region.path, shape: shape, width: 0)
                piece.strokeColor = nil
                piece.fillColor = region.color.cgColor
            }
            return
        }
        let points = shape.renderPoints
        guard points.count >= 2 else { return }
        let width = max(0.5, CGFloat(shape.strokeWidth))
        let path = CGMutablePath()
        path.addLines(between: points)
        if shape.closed { path.closeSubpath() }
        let outline = vectorLayer(path, shape: shape, width: width)
        if shape.closed, let fill = shape.fillColor, shape.fillOpacity > 0.005 {
            outline.fillColor = UIColor(hex: fill).withAlphaComponent(CGFloat(min(1, max(0, shape.fillOpacity)))).cgColor
        }
        switch shape.strokePattern {
        case .solid: break
        case .dashed: outline.lineDashPattern = [NSNumber(value: Double(max(width * 4, 7))), NSNumber(value: Double(max(width * 2.5, 5)))]
        case .dotted: outline.lineDashPattern = [NSNumber(value: 0.5), NSNumber(value: Double(max(width * 2.5, 5)))]
        }
        let heads = CGMutablePath()
        for arrow in shape.arrowheadPaths where arrow.count >= 2 { heads.addLines(between: arrow) }
        if !heads.isEmpty { _ = vectorLayer(heads, shape: shape, width: width) }
    }

    private func vectorLayer(_ path: CGPath, shape: PageShape, width: CGFloat) -> CAShapeLayer {
        let shapeLayer = CAShapeLayer()
        shapeLayer.contentsScale = renderScale
        shapeLayer.path = path
        shapeLayer.fillColor = nil
        shapeLayer.strokeColor = shape.strokeUIColor.cgColor
        shapeLayer.lineWidth = width
        shapeLayer.lineCap = .round
        shapeLayer.lineJoin = .round
        layer.addSublayer(shapeLayer)
        shapeLayers.append(shapeLayer)
        return shapeLayer
    }
}

/// Interactive post-draw editor for shapes: move, corner resize, vertex drag, fill/color/width/pattern, duplicate, delete.
final class PageShapeOverlayView: UIView, UIGestureRecognizerDelegate {
    private static let accent = UIColor(red: 0.25, green: 0.56, blue: 0.97, alpha: 1)

    var itemsProvider: (() -> [PageShape])?
    var onCommit: (([PageShape], [PageShape]) -> Void)?
    var onSelectionChange: ((Set<String>) -> Void)?
    var onEditingChanged: ((PageShapeOverlayView) -> Void)?
    var onInteraction: ((Bool) -> Void)?
    var tapSelectEnabled = false

    var snapEnabled = true
    var gridPaper: String?
    private(set) var selectedID: String?
    private var singleSelection = false
    private var lastHitPoint: CGPoint?
    private var selection = ShapeConnections([], selecting: nil)
    var selectedIDs: Set<String> { selection.ids }
    var previewIDs: Set<String> { selection.previewIDs }
    private let connectorHint = UILabel()
    var pendingConnectorSourceID: String? {
        didSet {
            menuStack.isHidden = pendingConnectorSourceID != nil
            connectorHint.isHidden = pendingConnectorSourceID == nil
        }
    }
    private var activeShape: PageShape? { selection.members.first { $0.id == selectedID } }
    private var snapshotBeforeEdit: [PageShape]?
    private var dragStart = ShapeConnections([], selecting: nil)
    private var targets: [CGPoint] = []
    private var colorButton: UIButton?

    private let rotationHandle = UIImageView(image: UIImage(systemName: "rotate.right"))
    private let scaleHandle = UIImageView(image: UIImage(systemName: "arrow.up.left.and.arrow.down.right"))
    private let borderLayer = CAShapeLayer()
    private let activeView = PageShapeLayerView()
    var renderScale: CGFloat {
        get { activeView.renderScale }
        set { activeView.renderScale = newValue; borderLayer.contentsScale = newValue }
    }
    private var cornerHandles: [CALayer] = []
    private var vertexHandles: [CALayer] = []
    private let menuBackground = UIView()
    private let menuStack = UIStackView()

    private enum DragMode {
        case none
        case move(origin: CGPoint)
        case transform(start: CGPoint, rotating: Bool)
        case resize(corner: Int, initialRect: CGRect, initial: PageShape)
        case vertex(CGPoint)
    }
    private var dragMode: DragMode = .none

    private let pan = UIPanGestureRecognizer()
    private let tap = UITapGestureRecognizer()

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .clear
        isOpaque = false
        addSubview(activeView)

        borderLayer.strokeColor = Self.accent.cgColor
        borderLayer.fillColor = nil
        borderLayer.lineWidth = 1.2
        borderLayer.lineDashPattern = [4, 3]
        layer.addSublayer(borderLayer)

        for _ in 0..<4 {
            let dot = CALayer()
            dot.backgroundColor = UIColor.white.cgColor
            dot.borderColor = Self.accent.cgColor
            dot.borderWidth = 2
            dot.isHidden = true
            layer.addSublayer(dot)
            cornerHandles.append(dot)
        }

        for handle in [rotationHandle, scaleHandle] {
            handle.bounds = CGRect(x: 0, y: 0, width: 30, height: 30)
            handle.contentMode = .center
            handle.tintColor = .white
            handle.backgroundColor = Self.accent
            handle.layer.cornerRadius = 15
            handle.layer.borderWidth = 1.5
            handle.layer.borderColor = UIColor.white.cgColor
            handle.isHidden = true
            addSubview(handle)
        }
        rotationHandle.accessibilityLabel = "Drehen"
        scaleHandle.accessibilityLabel = "Proportional skalieren"
        buildMenu()

        pan.addTarget(self, action: #selector(handlePan(_:)))
        pan.maximumNumberOfTouches = 1
        pan.delegate = self
        addGestureRecognizer(pan)

        tap.addTarget(self, action: #selector(handleTap(_:)))
        tap.delegate = self
        addGestureRecognizer(tap)
    }
    required init?(coder: NSCoder) { nil }

    var snapRadius: CGFloat { min(24, 12 / screenScale) }
    var screenScale: CGFloat {
        guard window != nil else { return 1 }
        let unit = convert(CGRect(x: 0, y: 0, width: 1, height: 1), to: nil)
        return max(0.05, unit.width)
    }

    private func renderActive() { activeView.sync(selection.preview) }

    override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? {
        guard !isHidden, isUserInteractionEnabled else { return nil }
        if pendingConnectorSourceID != nil { return self }
        if !menuBackground.isHidden, menuBackground.alpha > 0.01,
           let hit = menuBackground.hitTest(convert(point, to: menuBackground), with: event) { return hit }
        if selectedID != nil {
            // Only the selected shape and its handles own touches. Anything else falls through to the ink
            // layers below and dismisses the selection, so a recognised shape never swallows the next strokes.
            let reach = 20 / screenScale
            if transformHandle(at: point) != nil { return self }
            if selection.handles.contains(where: { hypot($0.x - point.x, $0.y - point.y) <= reach }) { return self }
            if selection.members.contains(where: { $0.contains(point: point, tolerance: 12 / screenScale) }) { return self }
            if activeShape?.kind == .roundedRectangle,
               selection.bounds.insetBy(dx: -reach, dy: -reach).contains(point) { return self }
            // Another shape under the finger: keep the touch so the tap handler switches the selection to it.
            if tapSelectEnabled, let items = itemsProvider?(), items.contains(where: { $0.contains(point: point, tolerance: 12 / screenScale) }) { return self }
            // Only a real touch dismisses the selection (Pencil hover and accessibility hit tests must not).
            if event?.type == .touches {
                let dismissing = selectedID
                DispatchQueue.main.async { [weak self] in
                    if self?.selectedID == dismissing { self?.clearSelection() }
                }
            }
            return nil
        }
        if tapSelectEnabled, let items = itemsProvider?(), items.contains(where: { $0.contains(point: point, tolerance: 12 / screenScale) }) {
            return self
        }
        return nil
    }

    func selectPenTap(_ stroke: PKStroke, lifted: Date) -> Bool {
        guard lifted.timeIntervalSince(stroke.path.creationDate) < 0.35,
              let point = stroke.path.first?.location.applying(stroke.transform) else { return false }
        let radius = 2 / screenScale
        for sample in stroke.path {
            let p = sample.location.applying(stroke.transform)
            if hypot(p.x - point.x, p.y - point.y) > radius { return false }
        }
        // The finger gets a generous target. A pen dot inside a filled shape
        // or next to its edge is ink unless the tip actually touches the line.
        return selectHit(at: point, tolerance: 1 / screenScale, includeFill: false, allowArrows: true, allowShapes: true)
    }

    @discardableResult
    func selectShape(at point: CGPoint, allowArrows: Bool = true, allowShapes: Bool = true) -> Bool {
        if pendingConnectorSourceID != nil { finishConnector(at: point); return true }
        return selectHit(at: point, tolerance: 10 / screenScale, includeFill: true, allowArrows: allowArrows, allowShapes: allowShapes)
    }

    /// Prefer a direct hit to a nearby outline. Repeating the tap at the same
    /// location walks down the paint stack without changing document order.
    private func selectHit(at point: CGPoint, tolerance: CGFloat, includeFill: Bool, allowArrows: Bool, allowShapes: Bool) -> Bool {
        guard isUserInteractionEnabled, let page = itemsProvider?() else { return false }
        var direct: [String] = [], nearby: [String] = []
        for shape in page.reversed() {
            guard allowShapes || (allowArrows && (shape.hasArrowhead || shape.arrowTips != nil)),
                  shape.bounds.insetBy(dx: -tolerance, dy: -tolerance).contains(point) else { continue }
            if shape.contains(point: point, tolerance: 0, includeFill: includeFill) { direct.append(shape.id) }
            else if shape.contains(point: point, tolerance: tolerance, includeFill: includeFill) { nearby.append(shape.id) }
        }
        let hits = direct + nearby
        guard let top = hits.first else { return false }
        if let previous = lastHitPoint, hypot(previous.x - point.x, previous.y - point.y) <= 6 / screenScale,
           let current = selectedID, hits.count > 1, let index = hits.firstIndex(of: current) {
            let next = hits[(index + 1) % hits.count]
            select(next, single: selection.ids.contains(next) && page.first(where: { $0.id == next })?.groupID == nil)
        } else {
            select(top)
        }
        lastHitPoint = point
        return true
    }

    func select(_ id: String?) { select(id, single: false) }

    func select(_ id: String?, single: Bool) {
        pendingConnectorSourceID = nil
        lastHitPoint = nil
        singleSelection = single
        if snapshotBeforeEdit != nil { finishDrag(commit: false) }
        let appearing = id != nil && id != selectedID
        let previous = selection.ids
        selection = ShapeConnections(itemsProvider?() ?? [], selecting: id, single: single)
        selectedID = selection.members.isEmpty ? nil : id
        if previous != selection.ids { onSelectionChange?(selection.previewIDs) }
        if previous.isEmpty != selection.members.isEmpty {
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                self.onEditingChanged?(self)
            }
        }
        guard selectedID != nil else { hideChrome(); return }
        refreshVisuals()
        showMenu()
        if appearing {
            ChromeMotion.interrupt(in: self)
            ChromeMotion.appear([borderLayer] + cornerHandles + vertexHandles, views: [menuBackground, rotationHandle, scaleHandle])
        }
    }

    func refreshIfSelected() {
        if let selectedID { select(selectedID, single: singleSelection) }
    }

    func updateZoom() {
        guard selectedID != nil else { return }
        refreshVisuals()
        if snapshotBeforeEdit == nil { showMenu() }
    }

    func clearSelection() {
        guard selectedID != nil else { return }
        select(nil)
    }

    private func buildMenu() {
        menuBackground.backgroundColor = UIColor(white: 0.145, alpha: 0.98)
        menuBackground.layer.cornerRadius = 22
        menuBackground.layer.shadowColor = UIColor.black.cgColor
        menuBackground.layer.shadowOpacity = 0.16
        menuBackground.layer.shadowRadius = 10
        menuBackground.layer.shadowOffset = CGSize(width: 0, height: 3)
        menuBackground.isHidden = true

        menuStack.axis = .horizontal
        menuStack.spacing = 2
        menuStack.alignment = .center
        menuStack.translatesAutoresizingMaskIntoConstraints = false
        menuBackground.addSubview(menuStack)
        NSLayoutConstraint.activate([
            menuStack.leadingAnchor.constraint(equalTo: menuBackground.leadingAnchor, constant: 6),
            menuStack.trailingAnchor.constraint(equalTo: menuBackground.trailingAnchor, constant: -6),
            menuStack.topAnchor.constraint(equalTo: menuBackground.topAnchor),
            menuStack.bottomAnchor.constraint(equalTo: menuBackground.bottomAnchor)
        ])

        let colorBtn = iconButton("circle.fill", "Farbe") {}
        colorButton = colorBtn
        colorBtn.menu = UIMenu(title: "Formfarbe", children: [
            UIDeferredMenuElement.uncached { [weak self] completion in
                let saved = InkPaletteStore().saved
                let palette = saved + InkColorPalette.presetColors.filter { !saved.contains($0) }
                completion(palette.prefix(18).map { hex in
                    UIAction(title: hex.replacingOccurrences(of: "display-p3:", with: ""),
                             image: UIImage(systemName: "circle.fill")?.withTintColor(UIColor(hex: hex), renderingMode: .alwaysOriginal)) { _ in
                        self?.mutateActive { shape in
                            shape.strokeColor = hex
                            if shape.fillColor != nil { shape.fillColor = hex }
                        }
                    }
                })
            }
        ])
        colorBtn.showsMenuAsPrimaryAction = true
        menuStack.addArrangedSubview(colorBtn)

        let styleMenu = UIMenu(title: "Stil & Breite", children: [
            UIMenu(title: "Breite", options: .displayInline, children: [1.0, 2.0, 3.0, 5.0, 8.0].map { w in
                UIAction(title: "\(Int(w)) pt") { [weak self] _ in self?.mutateActive { $0.strokeWidth = w } }
            }),
            UIMenu(title: "Muster", options: .displayInline, children: StrokePattern.allCases.map { pattern in
                UIAction(title: pattern.rawValue) { [weak self] _ in self?.mutateActive { $0.strokePattern = pattern } }
            })
        ])
        let fillMenu = UIMenu(title: "Füllung", children: [
            UIAction(title: "Keine Füllung") { [weak self] _ in self?.mutateActive { $0.fillColor = nil; $0.fillOpacity = 0 } },
            UIAction(title: "Füllung 20%") { [weak self] _ in self?.mutateActive { $0.fillColor = $0.strokeColor; $0.fillOpacity = 0.2 } },
            UIAction(title: "Füllung 45%") { [weak self] _ in self?.mutateActive { $0.fillColor = $0.strokeColor; $0.fillOpacity = 0.45 } },
            UIAction(title: "Füllung 100%") { [weak self] _ in self?.mutateActive { $0.fillColor = $0.strokeColor; $0.fillOpacity = 1.0 } },
        ])
        menuStack.addArrangedSubview(iconButton("scissors", "Ausschneiden") { [weak self] in
            if self?.copySelected() == true { self?.deleteSelected() }
        })
        menuStack.addArrangedSubview(iconButton("doc.on.doc", "Kopieren") { [weak self] in
            if self?.copySelected() == true { self?.clearSelection() }
        })
        menuStack.addArrangedSubview(iconButton("trash", "Löschen", tint: .systemRed) { [weak self] in self?.deleteSelected() })
        let more = iconButton("ellipsis.circle", "Mehr") {}
        let colorMenu = colorBtn.menu
        more.menu = UIMenu(children: [UIDeferredMenuElement.uncached { [weak self] completion in
            let paste: UIMenuElement.Attributes = UIPasteboard.general.contains(pasteboardTypes: [LassoSelection.bundlePasteboardType]) ? [] : .disabled
            var actions: [UIMenuElement] = [
                UIMenu(options: .displayInline, children: [
                    UIAction(title: "Ausschneiden", image: UIImage(systemName: "scissors")) { [weak self] _ in
                        if self?.copySelected() == true { self?.deleteSelected() }
                    },
                    UIAction(title: "Vorne", image: UIImage(systemName: "square.3.layers.3d.top.filled")) { [weak self] _ in self?.reorder(front: true) },
                    UIAction(title: "Hinten", image: UIImage(systemName: "square.3.layers.3d.bottom.filled")) { [weak self] _ in self?.reorder(front: false) }
                ]),
                UIAction(title: "Kopieren", image: UIImage(systemName: "doc.on.doc")) { [weak self] _ in
                    if self?.copySelected() == true { self?.clearSelection() }
                },
                UIAction(title: "Einsetzen", image: UIImage(systemName: "doc.on.clipboard"), attributes: paste) { [weak self] _ in self?.pasteShapes(matchStyle: false) },
                UIAction(title: "Einfügen und Stil anwenden", attributes: paste) { [weak self] _ in self?.pasteShapes(matchStyle: true) },
                UIAction(title: "Duplizieren", image: UIImage(systemName: "plus.square.on.square")) { [weak self] _ in self?.duplicateSelected() }
            ]
            if let connections = self?.connectionMenu() { actions.append(connections) }
            if let colorMenu { actions.append(colorMenu) }
            if let self, let shape = self.activeShape {
                if let graph = shape.graph {
                    actions.append(UIAction(title: "Funktionen bearbeiten …", image: UIImage(systemName: "chart.xyaxis.line")) { [weak self] _ in
                        guard let self, let presenter = ShapeEditorPresentation.presenter(for: self) else { return }
                        let editor = GraphCalculator(graph: graph) { [weak self] updated in
                            guard let self, self.selectedID == shape.id, self.isUserInteractionEnabled else { return }
                            self.mutateActive { if $0.id == shape.id { $0.graph = updated } }
                            self.select(shape.id)
                        }
                        presenter.present(UIHostingController(rootView: editor), animated: true)
                    })
                }
                let dimensions: [UIAction] = ShapeMeasure.choices(for: shape).compactMap { measure in
                    guard let current = measure.value(in: shape) else { return nil }
                    let label = measure == .angle ? "Drehen …" : "\(measure.title) · \(String(format: "%.2f", current)) mm"
                    return UIAction(title: label) { [weak self] _ in
                        guard let self else { return }
                        ShapeEditorPresentation.prompt(measure, current: current, in: self) { [weak self] value in
                            guard let self, self.selectedID == shape.id, self.isUserInteractionEnabled else { return }
                            self.applyDimension(measure, value: value)
                        }
                    }
                }
                actions.append(UIMenu(title: "Maße und Drehung", image: UIImage(systemName: "ruler"), children: dimensions))
            }
            actions.append(styleMenu)
            if self?.selection.members.contains(where: { $0.closed }) == true { actions.append(fillMenu) }
            if let self {
                actions += ShapeGroups.actions(for: self.selection.members) { [weak self] grouped in
                    self?.setGrouping(grouped)
                }
                if self.selection.members.count > 1 && self.activeShape?.groupID == nil {
                    actions.append(UIAction(title: "Nur diese Form auswählen") { [weak self] _ in
                        guard let self else { return }
                        self.select(self.selectedID, single: true)
                    })
                }
            }
            actions.append(UIAction(title: "Löschen", image: UIImage(systemName: "trash"), attributes: .destructive) { [weak self] _ in self?.deleteSelected() })
            actions.append(UIAction(title: "Fertig", image: UIImage(systemName: "checkmark")) { [weak self] _ in self?.clearSelection() })
            completion(actions)
        }])
        more.showsMenuAsPrimaryAction = true
        menuStack.addArrangedSubview(more)

        addSubview(menuBackground)
    }

    private func iconButton(_ symbol: String, _ label: String, tint: UIColor = .white, action: @escaping () -> Void) -> UIButton {
        let b = UIButton(type: .system, primaryAction: UIAction { _ in action() })
        b.setImage(UIImage(systemName: symbol, withConfiguration: UIImage.SymbolConfiguration(pointSize: 15, weight: .regular)), for: .normal)
        b.tintColor = tint
        b.accessibilityLabel = label
        b.widthAnchor.constraint(equalToConstant: 44).isActive = true
        b.heightAnchor.constraint(equalToConstant: 44).isActive = true
        return b
    }

    func applyDimension(_ measure: ShapeMeasure, value: CGFloat) {
        guard let id = selectedID, let before = itemsProvider?() else { return }
        let edited = selection.setting(measure, to: value, on: id)
        let after = edited.applying(to: before)
        guard before != after else { return }
        onCommit?(before, after)
        refreshIfSelected()
    }

    private func transformHandle(at point: CGPoint) -> UIImageView? {
        [rotationHandle, scaleHandle].first { handle in
            !handle.isHidden && hypot(handle.center.x - point.x, handle.center.y - point.y) <= 19 / screenScale
        }
    }

    func beginConnector() {
        guard selectedID != nil else { return }
        if connectorHint.superview == nil {
            connectorHint.text = "Zielform antippen · Frei tippen zum Abbrechen"
            connectorHint.font = .systemFont(ofSize: 13, weight: .medium)
            connectorHint.adjustsFontSizeToFitWidth = true
            connectorHint.textColor = .white
            connectorHint.textAlignment = .center
            connectorHint.autoresizingMask = [.flexibleWidth, .flexibleHeight]
            menuBackground.addSubview(connectorHint)
        }
        connectorHint.frame = menuBackground.bounds.insetBy(dx: 10, dy: 0)
        pendingConnectorSourceID = selectedID
        UIAccessibility.post(notification: .announcement, argument: "Zielform antippen. Leere Stelle zum Abbrechen.")
    }

    private func showMenu() {
        guard let shape = activeShape else { menuBackground.isHidden = true; return }
        colorButton?.tintColor = shape.strokeUIColor
        let scale = screenScale
        menuBackground.transform = .identity
        let size = menuBackground.systemLayoutSizeFitting(UIView.layoutFittingCompressedSize)
        menuBackground.bounds = CGRect(origin: .zero, size: CGSize(width: max(size.width, 80), height: 44))
        let visible = window.map { bounds.intersection(convert($0.bounds, from: $0)) } ?? bounds
        let area = visible.isEmpty ? bounds : visible
        let box = selection.bounds
        let half = 22 / scale, margin = (menuBackground.bounds.width / 2 + 6) / scale
        let handleAbove = rotationHandle.center.y <= box.midY
        let above = box.minY - (handleAbove ? 78 : 38) / scale
        let below = box.maxY + (handleAbove ? 38 : 78) / scale
        var y = min(max(above > area.minY + half ? above : below, area.minY + half), area.maxY - half)
        // When zoom fills the page neither outside edge has room. Keep both
        // controls accessible by docking the menu on the opposite visible edge.
        if abs(y - rotationHandle.center.y) < 42 / scale {
            y = rotationHandle.center.y > area.midY ? area.minY + half : area.maxY - half
        }
        let x = area.width < 2 * margin ? area.midX : min(max(box.midX, area.minX + margin), area.maxX - margin)
        menuBackground.center = CGPoint(x: x, y: y)
        menuBackground.transform = CGAffineTransform(scaleX: 1 / scale, y: 1 / scale)
        menuBackground.alpha = 1
        menuBackground.isHidden = false
    }

    private func hideChrome() {
        ChromeMotion.disappear([borderLayer] + cornerHandles + vertexHandles, views: [menuBackground, rotationHandle, scaleHandle], in: self)
        rotationHandle.isHidden = true
        scaleHandle.isHidden = true
        borderLayer.path = nil
        for h in cornerHandles { h.isHidden = true }
        for v in vertexHandles { v.removeFromSuperlayer() }
        vertexHandles.removeAll()
        menuBackground.isHidden = true
        renderActive()
    }

    private func cornerPoints(for rect: CGRect) -> [CGPoint] {
        [CGPoint(x: rect.minX, y: rect.minY), CGPoint(x: rect.maxX, y: rect.minY), CGPoint(x: rect.maxX, y: rect.maxY), CGPoint(x: rect.minX, y: rect.maxY)]
    }

    private func refreshVisuals() {
        guard let shape = activeShape else { hideChrome(); return }
        renderActive()
        let scale = screenScale
        let rect = shape.bounds.insetBy(dx: -4 / scale, dy: -4 / scale)
        let dotSize = 13 / scale

        CATransaction.begin()
        CATransaction.setDisableActions(true)
        borderLayer.lineWidth = 1.2 / scale
        let box = selection.bounds
        let visible = window.map { bounds.intersection(convert($0.bounds, from: $0)) } ?? bounds
        let area = visible.isEmpty ? bounds : visible
        let x = min(max(box.midX, area.minX + 42 / scale), area.maxX - 42 / scale)
        let above = box.minY - 34 / scale
        let y = above >= area.minY + 18 / scale ? above : min(box.maxY + 34 / scale, area.maxY - 18 / scale)
        for handle in [rotationHandle, scaleHandle] {
            handle.isHidden = snapshotBeforeEdit != nil
            handle.transform = CGAffineTransform(scaleX: 1 / scale, y: 1 / scale)
            handle.center = CGPoint(x: x + (handle === rotationHandle ? -22 : 22) / scale, y: y)
        }
        let boxHandles = shape.kind == .roundedRectangle && selection.members.count == 1
        borderLayer.path = boxHandles ? CGPath(rect: rect, transform: nil) : nil

        for (i, pt) in cornerPoints(for: rect).enumerated() {
            let h = cornerHandles[i]
            h.isHidden = !boxHandles
            h.bounds = CGRect(origin: .zero, size: CGSize(width: dotSize, height: dotSize))
            h.position = pt
            h.cornerRadius = 2 / scale
            h.borderWidth = 2 / scale
        }

        let verts = selection.handles
        while vertexHandles.count < verts.count {
            let dot = CALayer()
            dot.backgroundColor = Self.accent.cgColor
            dot.borderColor = UIColor.white.cgColor
            layer.addSublayer(dot)
            vertexHandles.append(dot)
        }
        while vertexHandles.count > verts.count {
            vertexHandles.removeLast().removeFromSuperlayer()
        }
        let vSize = 12 / scale
        for (i, pt) in verts.enumerated() {
            let h = vertexHandles[i]
            h.isHidden = false
            h.bounds = CGRect(origin: .zero, size: CGSize(width: vSize, height: vSize))
            h.position = pt
            h.cornerRadius = vSize / 2
            h.borderWidth = 2 / scale
        }
        CATransaction.commit()
    }

    private func mutateActive(_ change: (inout PageShape) -> Void) {
        guard let before = itemsProvider?() else { return }
        var edited = selection
        for index in edited.members.indices { change(&edited.members[index]) }
        let after = edited.applying(to: before)
        if before != after { onCommit?(before, after) }
    }

    func setGrouping(_ grouped: Bool) {
        guard let before = itemsProvider?(), let selectedID else { return }
        let ids = selection.ids
        let indices = IndexSet(before.indices.filter { ids.contains(before[$0].id) })
        let after = ShapeGroups.changing(before, indices: indices, grouped: grouped)
        guard before != after else { return }
        onCommit?(before, after)
        select(selectedID)
    }

    private func copySelected() -> Bool {
        guard !selection.members.isEmpty else { return false }
        let bundle = LassoClipboardBundle(shapes: selection.members)
        guard let data = try? JSONEncoder().encode(bundle) else { return false }
        UIPasteboard.general.setData(data, forPasteboardType: LassoSelection.bundlePasteboardType)
        return true
    }

    func reorder(front: Bool) {
        guard let before = itemsProvider?() else { return }
        let ids = selection.ids
        let others = before.filter { !ids.contains($0.id) }
        let after = front ? others + selection.members : selection.members + others
        clearSelection()
        if before != after { onCommit?(before, after) }
    }

    private func pasteShapes(matchStyle: Bool) {
        guard let bundle = LassoSelection.clipboardBundle(), !bundle.shapes.isEmpty else { return }
        insertCopies(bundle.shapes, matching: matchStyle ? activeShape : nil)
    }

    private func duplicateSelected() { insertCopies(selection.members, matching: nil) }

    func insertCopies(_ shapes: [PageShape], matching style: PageShape?) {
        guard let before = itemsProvider?(), !shapes.isEmpty else { return }
        let source = shapes.reduce(CGRect.null) { $0.union($1.bounds) }
        let destination = selection.bounds
        guard !source.isNull, !destination.isNull else { return }
        let delta = CGPoint(x: destination.midX - source.midX + 20 / screenScale,
                            y: destination.midY - source.midY + 20 / screenScale)
        let copies = ShapeCopies.make(shapes, offset: delta).map { shape -> PageShape in
            var copy = shape
            if let style {
                copy.strokeColor = style.strokeColor
                copy.strokeWidth = style.strokeWidth
                copy.strokePattern = style.strokePattern
                copy.strokeOpacity = style.strokeOpacity
                if copy.closed {
                    copy.fillColor = style.fillColor
                    copy.fillOpacity = style.fillOpacity
                }
            }
            return copy
        }
        onCommit?(before, before + copies)
        select(copies.first?.id)
    }

    private func deleteSelected() {
        guard let before = itemsProvider?() else { return }
        let ids = selection.ids
        clearSelection()
        onCommit?(before, before.filter { !ids.contains($0.id) })
    }

    override func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
        if pendingConnectorSourceID != nil { return gestureRecognizer === tap }
        if gestureRecognizer === pan || gestureRecognizer === tap {
            if !menuBackground.isHidden, menuBackground.bounds.contains(gestureRecognizer.location(in: menuBackground)) { return false }
        }
        return true
    }

    @objc private func handleTap(_ recognizer: UITapGestureRecognizer) {
        let p = recognizer.location(in: self)
        if pendingConnectorSourceID != nil { finishConnector(at: p); return }
        if let handle = transformHandle(at: p), let activeShape {
            let measure: ShapeMeasure = handle === rotationHandle ? .angle :
                (ShapeMeasure.width.value(in: activeShape) == nil ? .height : .width)
            if let value = measure.value(in: activeShape) {
                ShapeEditorPresentation.prompt(measure, current: value, in: self) { [weak self] value in
                    guard let self, self.selectedID == activeShape.id, self.isUserInteractionEnabled else { return }
                    self.applyDimension(measure, value: value)
                }
            }
            return
        }
        if !selectShape(at: p) { clearSelection() }
    }

    @objc private func handlePan(_ recognizer: UIPanGestureRecognizer) {
        let p = recognizer.location(in: self)
        switch recognizer.state {
        case .began:
            let delta = recognizer.translation(in: self)
            let down = CGPoint(x: p.x - delta.x, y: p.y - delta.y)
            if selectedID == nil, tapSelectEnabled { selectShape(at: down) }
            guard let shape = activeShape, let page = itemsProvider?() else { return }
            let radius = 20 / screenScale
            func distance(_ point: CGPoint) -> CGFloat { hypot(point.x - down.x, point.y - down.y) }
            if let handle = transformHandle(at: down) {
                dragMode = .transform(start: down, rotating: handle === rotationHandle)
            } else if let closest = selection.handles.min(by: { distance($0) < distance($1) }), distance(closest) <= radius {
                dragMode = .vertex(closest)
            } else if shape.kind == .roundedRectangle, selection.members.count == 1,
                      let corner = cornerPoints(for: shape.bounds).firstIndex(where: { distance($0) <= radius }) {
                dragMode = .resize(corner: corner, initialRect: shape.bounds, initial: shape)
            } else if selection.members.contains(where: { $0.contains(point: down, tolerance: 12 / screenScale) }) {
                dragMode = .move(origin: down)
            } else { return }
            snapshotBeforeEdit = page
            dragStart = selection
            targets = snapEnabled ? page.flatMap(\.visibleSnapCorners) : []
            menuBackground.isHidden = true
            onInteraction?(true)
            updateDrag(p)
        case .changed: updateDrag(p)
        case .ended:
            updateDrag(p)
            finishDrag(commit: true)
        case .cancelled, .failed: finishDrag(commit: false)
        default: break
        }
    }

    private func updateDrag(_ p: CGPoint) {
        switch dragMode {
        case .none: return
        case .move(let origin):
            let delta = CGPoint(x: p.x - origin.x, y: p.y - origin.y)
            selection.members = dragStart.members.map { $0.translated(by: delta) }
        case .vertex(let handle):
            let clamped = CGPoint(x: min(max(0, p.x), bounds.width), y: min(max(0, p.y), bounds.height))
            var destination = clamped
            if snapEnabled, let gridPaper, UserDefaults.standard.bool(forKey: ConstructionGuides.gridKey),
               !targets.contains(where: { hypot($0.x - clamped.x, $0.y - clamped.y) <= snapRadius }),
               let hit = ConstructionGuides.intersection(clamped, paper: gridPaper, tolerance: snapRadius),
               bounds.contains(hit) { destination = hit }
            selection = dragStart.moving(handle, to: destination, targets: targets, tolerance: snapEnabled ? snapRadius : 0)
        case .transform(let start, let rotating):
            selection = dragStart.dragged(from: start, to: p, rotating: rotating)
        case .resize(let corner, let initialRect, let initial):
            var x0 = initialRect.minX, x1 = initialRect.maxX, y0 = initialRect.minY, y1 = initialRect.maxY
            if corner == 0 || corner == 3 { x0 = min(p.x, x1 - 16) } else { x1 = max(p.x, x0 + 16) }
            if corner < 2 { y0 = min(p.y, y1 - 16) } else { y1 = max(p.y, y0 + 16) }
            let rect = CGRect(x: x0, y: y0, width: x1 - x0, height: y1 - y0)
            selection.members = [initial.resized(from: initialRect, to: rect)]
        }
        refreshVisuals()
    }

    private func finishDrag(commit: Bool) {
        guard let before = snapshotBeforeEdit else { return }
        dragMode = .none
        snapshotBeforeEdit = nil
        if !commit { selection = dragStart }
        targets = []
        dragStart = ShapeConnections([], selecting: nil)
        let after = selection.applying(to: before)
        if commit && before != after { onCommit?(before, after) }
        refreshVisuals()
        showMenu()
        onInteraction?(false)
    }
}

/// Passive gesture recognizer observing active PencilKit strokes to provide live draw-and-hold shape preview
/// after holding still for >= 0.45s without intercepting or delaying PencilKit's touch delivery.
/// With `liveSettings` set (straight highlighter, dashed pens, tape) it takes the stroke over after the first
/// points and builds the finished strokes while the Pencil is still down.
final class HoldShapePreviewRecognizer: UIGestureRecognizer, UIGestureRecognizerDelegate {
    var isHoldEnabled = false
    var snapShape: ((RecognizedShape) -> RecognizedShape)?
    var onPreviewChanged: ((RecognizedShape?) -> Void)?
    /// A shape just snapped: return true after cancelling the live stroke, the shape then commits on lift.
    var onSnap: (() -> Bool)?
    var onCommit: ((RecognizedShape) -> Void)?
    var onCancel: (() -> Void)?
    /// Set for tools whose finished stroke differs from PencilKit's wet ink.
    var liveSettings: ToolSettings?
    /// Return true after cancelling PencilKit's wet stroke.
    var onLiveTakeover: (() -> Bool)?
    var onLiveChanged: (([PKStroke]) -> Void)?
    var onLiveCommit: (([PKStroke]) -> Void)?
    // Only the moving end is replaced. Completed sections are display-only.
    var onLiveSection: ((PKStroke, Bool) -> Void)?
    var rulerVisible: (() -> Bool)?
    private var sectionStart = 0
    private var pendingForces: [Int: Int] = [:]
    private var forceChanged = false
    var finishLive: (([PKStroke]) -> [PKStroke])?
    /// A shape snapped: the wet stroke's points, and whether the live preview was showing them.
    var onSnapMotion: (([CGPoint], Bool) -> Void)?
    private var ownsStroke = false
    private var ownsLive = false
    private var strokeSettings: ToolSettings?
    private var inkSamples: [InkSample] = []
    private var strokeDate = Date()
    private var strokeSeed: UInt32 = 0
    private var travelled: CGFloat = 0
    private(set) var liveStrokes: [PKStroke] = []
    private var hasPredictedTip = false
    private(set) var liveSnappedShape: RecognizedShape?
    private weak var coordinateView: UIView?
    private var samples: [CGPoint] = []
    private var activeTouch: UITouch?
    private var holdTask: DispatchWorkItem?
    private var holdAnchor: CGPoint?
    private var baseShape: RecognizedShape?
    private var holdHandle = CGPoint.zero
    private var generation = 0

    init(coordinateView: UIView) {
        self.coordinateView = coordinateView
        super.init(target: nil, action: nil)
        cancelsTouchesInView = false
        delaysTouchesBegan = false
        delaysTouchesEnded = false
        delegate = self
    }

    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool { true }

    func consumeSnappedShape() -> RecognizedShape? {
        let result = liveSnappedShape
        liveSnappedShape = nil
        return result
    }

    func resetPreview() {
        holdTask?.cancel(); holdTask = nil
        samples.removeAll(keepingCapacity: true)
        activeTouch = nil
        holdAnchor = nil
        baseShape = nil
        liveSnappedShape = nil
        onPreviewChanged?(nil)
        inkSamples.removeAll(keepingCapacity: true)
        resetSections()
        liveStrokes = []
        if ownsLive { ownsLive = false; onLiveChanged?([]); onCancel?() }
        if ownsStroke { ownsStroke = false; onCancel?() }
    }

    private func location(of touch: UITouch) -> CGPoint {
        touch.preciseLocation(in: coordinateView ?? view)
    }

    private func inkSample(of touch: UITouch) -> InkSample {
        let mode = strokeSettings?.pressureMode ?? .automatic
        let force = StylusInputPolicy.measuredForce(type: touch.type, value: touch.force, maximum: touch.maximumPossibleForce, mode: mode)
        var roll: CGFloat = 0
        if #available(iOS 17.5, macCatalyst 17.5, *), touch.type == .pencil { roll = touch.rollAngle }
        let altitude: CGFloat = touch.type == .pencil && touch.altitudeAngle > 0 ? touch.altitudeAngle : .pi / 2
        let azimuth: CGFloat = touch.type == .pencil ? touch.azimuthAngle(in: coordinateView ?? view) : 0
        return InkSample(point: location(of: touch), time: touch.timestamp, force: force ?? 0.5, altitude: altitude, azimuth: azimuth, roll: roll,
                         estimateID: touch.estimationUpdateIndex?.intValue,
                         awaitingUpdate: touch.estimatedPropertiesExpectingUpdates.contains(.force),
                         measuredPressure: force != nil)
    }

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent) {
        guard isHoldEnabled || liveSettings != nil else { state = .failed; return }
        let candidates = touches.filter { !CanvasTouchPolicy.rejects($0, event: event) }
        guard let touch = candidates.first(where: { $0.type == .pencil }) ?? candidates.first else { return }
        if activeTouch?.type != .pencil, touch.type == .direct,
           activeTouch?.type == .direct || candidates.count > 1 {
            resetPreview()
            state = state == .possible ? .failed : .cancelled
            return
        }
        // A palm or second finger must not steal the stroke being followed; the Pencil always may.
        if let current = activeTouch, current !== touch, current.phase != .ended, current.phase != .cancelled,
           current.type == .pencil || touch.type != .pencil {
            return
        }
        activeTouch = touch
        strokeSettings = liveSettings
        begin(inkSample(of: touch))
        if state == .possible { state = .began }
    }

    /// The first contact of a stroke.
    func begin(_ sample: InkSample) {
        if ownsStroke || ownsLive {
            let touch = activeTouch, settings = strokeSettings
            resetPreview()
            activeTouch = touch; strokeSettings = settings
        }
        if strokeSettings == nil { strokeSettings = liveSettings }
        generation += 1
        holdTask?.cancel(); holdTask = nil
        samples = [sample.point]
        resetSections()
        inkSamples = [sample]
        trackForce(sample, at: 0)
        liveStrokes = []
        hasPredictedTip = false
        travelled = 0
        strokeDate = Date(); strokeSeed = UInt32.random(in: 0...UInt32.max)
        holdAnchor = nil
        baseShape = nil
        liveSnappedShape = nil
        onPreviewChanged?(nil)
        scheduleHoldCheck()
    }

    /// Coalesced samples of a move; `predicted` only shapes the tip of the preview.
    func move(_ added: [InkSample], predicted: [InkSample] = []) {
        for sample in added {
            if let last = samples.last { travelled += hypot(sample.point.x - last.x, sample.point.y - last.y) }
            samples.append(sample.point)
            if sample.time > (inkSamples.last?.time ?? -.infinity) {
                trackForce(sample, at: inkSamples.count)
                inkSamples.append(sample)
            }
        }
        guard let latest = samples.last else { return }
        if let base = baseShape {
            let adjusted = snapShape?(base.adjusted(from: holdHandle, to: latest)) ?? base.adjusted(from: holdHandle, to: latest)
            liveSnappedShape = adjusted
            onPreviewChanged?(adjusted)
            return
        }
        // A tap stays PencilKit's; a tape tap must reach the strip below.
        if let settings = strokeSettings, !ownsLive, travelled >= (settings.tool == .marker && settings.tape ? 6 : 3) { ownsLive = onLiveTakeover?() ?? false }
        if ownsLive { refreshLive(predicted: predicted) }
        scheduleHoldCheck()
    }

    private func resetSections() {
        sectionStart = 0
        pendingForces.removeAll(keepingCapacity: true)
        forceChanged = false
    }

    private func trackForce(_ sample: InkSample, at index: Int) {
        if sample.awaitingUpdate, let id = sample.estimateID { pendingForces[id] = index }
    }

    override func touchesEstimatedPropertiesUpdated(_ touches: Set<UITouch>) {
        guard strokeSettings?.tool == .pen, !pendingForces.isEmpty else { return }
        for touch in touches { correctPressure(inkSample(of: touch)) }
    }

    // Keep the original timestamp and position. Apply late pressure on the next
    // move or lift without stalling the UI to wait for an estimate.
    func correctPressure(_ sample: InkSample) {
        guard let id = sample.estimateID, let i = pendingForces[id],
              sample.measuredPressure == true, sample.force.isFinite else { return }
        if !sample.awaitingUpdate { pendingForces[id] = nil }
        guard inkSamples[i].force != sample.force || inkSamples[i].measuredPressure != true else { return }
        inkSamples[i].force = sample.force
        inkSamples[i].measuredPressure = true
        forceChanged = true
        if i < sectionStart { sectionStart = 0 }
    }

    // Use real samples on both sides of each join so smoothing, pressure and
    // taper settle before a section is frozen. A lift still saves one stroke.
    private func showSections(_ settings: ToolSettings, ahead: [InkSample]) -> Bool {
        guard let onLiveSection, settings.tool == .pen, settings.strokePattern == .solid,
              !settings.customNib, rulerVisible?() != true,
              sectionStart > 0 || inkSamples.count >= 192 else { return false }
        if sectionStart == 0 { onLiveChanged?([]) }
        while true {
            let start = max(0, sectionStart - 48)
            let freeze = inkSamples.count - sectionStart >= 192
            let stop = freeze ? sectionStart + 192 : inkSamples.count
            var window = Array(inkSamples[start..<stop])
            if !freeze { window.append(contentsOf: ahead) }
            guard let stroke = InkBuilder.renderedStrokes(window, settings: settings, creationDate: strokeDate,
                                                           seed: strokeSeed, vectorPreview: true).first,
                  stroke.path.count == window.count else { return false }
            let lower = sectionStart - start
            let upper = freeze ? lower + 129 : stroke.path.count
            let points = Array(stroke.path[lower..<upper])
            let path = PKStrokePath(controlPoints: points, creationDate: strokeDate)
            let piece = PKStroke(ink: stroke.ink, path: path, randomSeed: strokeSeed)
            onLiveSection(piece.densified(), freeze)
            if !freeze { return true }
            sectionStart += 128
        }
    }

    private func refreshLive(predicted: [InkSample], final: Bool = false) {
        guard let settings = strokeSettings else { return }
        // A predicted endpoint would rotate an entire straight highlight. For writing,
        // limit the speculative tail to one frame and a few page points.
        var ahead: [InkSample] = []
        if settings.tool == .pen, let last = inkSamples.last {
            let start = coordinateView?.convert(last.point, to: nil) ?? last.point
            for sample in predicted where sample.time > (ahead.last?.time ?? last.time) {
                let tip = coordinateView?.convert(sample.point, to: nil) ?? sample.point
                guard sample.time - last.time <= 1.0 / 60,
                      hypot(tip.x - start.x, tip.y - start.y) <= 6,
                      hypot(sample.point.x - last.point.x, sample.point.y - last.point.y) <= 6 else { break }
                ahead.append(sample)
            }
        }
        hasPredictedTip = !ahead.isEmpty
        forceChanged = false
        if !final, showSections(settings, ahead: ahead) {
            liveStrokes = []
            return
        }
        sectionStart = 0
        let made = InkBuilder.liveStrokes(inkSamples + ahead, settings: settings, creationDate: strokeDate, seed: strokeSeed)
        liveStrokes = finishLive?(made) ?? made
        onLiveChanged?(liveStrokes)
    }

    /// The lift: what the preview shows is what gets committed.
    func end(_ last: [InkSample] = []) {
        holdTask?.cancel(); holdTask = nil
        activeTouch = nil
        baseShape = nil
        holdAnchor = nil
        if ownsLive {
            let previousCount = inkSamples.count
            for sample in last where sample.time > (inkSamples.last?.time ?? -.infinity) {
                // A stationary zero-force lift must not move the taper or smooth the last corner again.
                if sample.point != inkSamples.last?.point { inkSamples.append(sample) }
            }
            if hasPredictedTip || forceChanged || sectionStart > 0 || previousCount != inkSamples.count {
                refreshLive(predicted: [], final: true)
            }
            ownsLive = false
            onLiveCommit?(liveStrokes)
        }
        samples.removeAll(keepingCapacity: true)
        inkSamples.removeAll(keepingCapacity: true)
        resetSections()
        liveStrokes = []
        strokeSettings = nil
        if ownsStroke, let shape = liveSnappedShape {
            ownsStroke = false; liveSnappedShape = nil
            // The committed shape appears before the preview goes, so nothing blinks.
            onCommit?(shape)
        }
        onPreviewChanged?(nil)
    }

    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent) {
        guard let touch = activeTouch, touches.contains(touch) else { return }
        let coalesced = (event.coalescedTouches(for: touch) ?? [touch]).map(inkSample(of:))
        let predicted = strokeSettings?.reduceLatency == true ? (event.predictedTouches(for: touch) ?? []).map(inkSample(of:)) : []
        move(coalesced, predicted: predicted)
        if state == .began || state == .changed { state = .changed }
    }

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent) {
        guard let touch = activeTouch, touches.contains(touch) else { return }
        end((event.coalescedTouches(for: touch) ?? [touch]).map(inkSample(of:)))
        state = state == .possible ? .failed : .ended
    }

    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent) {
        guard let touch = activeTouch, touches.contains(touch) else { return }
        resetPreview()
        state = state == .possible ? .failed : .cancelled
    }

    /// The stroke being held has snapped to `shape`; `handle` is where the Pencil rests.
    func adoptSnappedShape(_ shape: RecognizedShape, handle: CGPoint) {
        baseShape = shape
        liveSnappedShape = shape
        holdHandle = handle
        let wet = samples
        let wasLive = ownsLive
        // A stroke already taken over for its live look only changes what it shows.
        if wasLive { ownsLive = false; liveStrokes = []; ownsStroke = true }
        else { ownsStroke = onSnap?() ?? false }
        onPreviewChanged?(shape)
        if ownsStroke { onSnapMotion?(wet, wasLive) }
    }

    /// Stops following a live stroke without waiting for the lift and hands over what the preview shows.
    func releaseLive() -> [PKStroke]? {
        guard ownsLive else { return nil }
        if hasPredictedTip || forceChanged || sectionStart > 0 { refreshLive(predicted: [], final: true) }
        let strokes = liveStrokes
        ownsLive = false
        resetPreview()
        return strokes
    }

    /// Stops following a held stroke without waiting for the lift and hands over its snapped shape.
    func releaseHold() -> RecognizedShape? {
        guard ownsStroke else { return nil }
        let shape = liveSnappedShape
        ownsStroke = false
        resetPreview()
        return shape
    }

    /// UIKit is done with this gesture; a hold that never saw its touch end must not stay open.
    override func reset() {
        super.reset()
        if ownsStroke || ownsLive { resetPreview() }
    }

    private func scheduleHoldCheck() {
        guard isHoldEnabled, baseShape == nil, let latest = samples.last else { return }
        if let anchor = holdAnchor, hypot(anchor.x - latest.x, anchor.y - latest.y) < 4 { return }
        holdAnchor = latest
        holdTask?.cancel()
        let expected = generation
        let work = DispatchWorkItem { [weak self] in
            guard let self, self.generation == expected, !self.samples.isEmpty, self.baseShape == nil else { return }
            guard let recognized = ShapeRecognition.recognize(self.samples) else { return }
            self.adoptSnappedShape(self.snapShape?(recognized) ?? recognized, handle: self.samples.last ?? latest)
        }
        holdTask = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.45, execute: work)
    }
}
