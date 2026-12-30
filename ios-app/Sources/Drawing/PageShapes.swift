import UIKit
import PencilKit

/// Codable 2D point for editable vector shapes on a page.
struct PageShapePoint: Codable, Equatable {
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

    /// Editable vertex handles (for ellipses/rounded rectangles, the 4 corner handles control the bounding rect;
    /// for polygons/lines/elbows/curves, every control vertex is individually draggable).
    var editableVertexHandles: [CGPoint] {
        switch kind {
        case .ellipse, .roundedRectangle:
            return []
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
        let pts = cgPoints
        switch kind {
        case .ellipse, .roundedRectangle:
            guard pts.count == 4 else { return [] }
            return (0..<4).map { i in CGPoint(x: (pts[i].x + pts[(i + 1) % 4].x) / 2, y: (pts[i].y + pts[(i + 1) % 4].y) / 2) }
        case .curve where pts.count == 3:
            // The middle vertex is a control point off the curve.
            let middle = CGPoint(x: (pts[0].x + 2 * pts[1].x + pts[2].x) / 4, y: (pts[0].y + 2 * pts[1].y + pts[2].y) / 4)
            return [pts[0], middle, pts[2]]
        case .freehand where !closed && arrowTips == nil && pts.count > 6:
            return [pts[0], pts[pts.count - 1]]
        default:
            return pts
        }
    }
    var snapCentre: CGPoint? {
        guard closed, !cgPoints.isEmpty else { return nil }
        let r = rawBounds
        return CGPoint(x: r.midX, y: r.midY)
    }

    private var rawBounds: CGRect {
        cgPoints.reduce(CGRect.null) { $0.union(CGRect(origin: $1, size: .zero)) }
    }

    var bounds: CGRect {
        let r = renderPoints.reduce(CGRect.null) { $0.union(CGRect(origin: $1, size: .zero)) }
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
        var copy = self
        copy.vertices = vertices.map { PageShapePoint(x: $0.x + Double(offset.x), y: $0.y + Double(offset.y)) }
        return copy
    }

    func transformed(_ t: CGAffineTransform) -> PageShape {
        var copy = self
        copy.vertices = vertices.map { PageShapePoint($0.cgPoint.applying(t)) }
        return copy
    }

    func resized(from oldRect: CGRect, to newRect: CGRect) -> PageShape {
        guard oldRect.width > 0.5, oldRect.height > 0.5 else { return self }
        let sx = newRect.width / oldRect.width
        let sy = newRect.height / oldRect.height
        var copy = self
        copy.vertices = vertices.map { pt in
            let nx = newRect.minX + (CGFloat(pt.x) - oldRect.minX) * sx
            let ny = newRect.minY + (CGFloat(pt.y) - oldRect.minY) * sy
            return PageShapePoint(x: Double(nx), y: Double(ny))
        }
        return copy
    }

    func movingVertex(at index: Int, to point: CGPoint) -> PageShape {
        guard vertices.indices.contains(index) else { return self }
        var copy = self
        if arrowTips != nil {
            let handles = editableVertexHandles
            guard handles.indices.contains(index) else { return self }
            let from = handles[index]
            copy.vertices = vertices.map { hypot($0.cgPoint.x - from.x, $0.cgPoint.y - from.y) < 0.5 ? PageShapePoint(point) : $0 }
            return copy
        }
        copy.vertices[index] = PageShapePoint(point)
        return copy
    }

    func contains(point: CGPoint, tolerance: CGFloat = 12) -> Bool {
        let pts = renderPoints
        guard pts.count >= 2 else { return false }
        if closed, fillColor != nil, fillOpacity > 0.01 {
            let p = CGMutablePath()
            p.addLines(between: pts); p.closeSubpath()
            if p.contains(point, using: .winding) { return true }
        }
        let hit = max(tolerance, CGFloat(strokeWidth) / 2 + 8)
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
    var onSelectionChange: ((String?) -> Void)?
    var onInteraction: ((Bool) -> Void)?
    var tapSelectEnabled = false

    private(set) var selectedID: String? { didSet { if oldValue != selectedID { onSelectionChange?(selectedID) } } }
    private var activeShape: PageShape?
    private var snapshotBeforeEdit: [PageShape]?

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
    private var fillButton: UIButton?

    private enum DragMode {
        case none
        case move(origin: CGPoint, initial: PageShape)
        case resize(corner: Int, initialRect: CGRect, initial: PageShape)
        case vertex(index: Int, initial: PageShape)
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

    private var screenScale: CGFloat {
        guard window != nil else { return 1 }
        let unit = convert(CGRect(x: 0, y: 0, width: 1, height: 1), to: nil)
        return max(0.05, unit.width)
    }

    private func renderActive() { activeView.sync(activeShape.map { [$0] } ?? []) }

    override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? {
        guard !isHidden, isUserInteractionEnabled else { return nil }
        if !menuBackground.isHidden, menuBackground.alpha > 0.01,
           let hit = menuBackground.hitTest(convert(point, to: menuBackground), with: event) { return hit }
        if selectedID != nil {
            // Only the selected shape and its handles own touches. Anything else falls through to the ink
            // layers below and dismisses the selection, so a recognised shape never swallows the next strokes.
            if let shape = activeShape {
                let reach = 24 / screenScale
                if shape.bounds.insetBy(dx: -reach, dy: -reach).contains(point) { return self }
                if shape.editableVertexHandles.contains(where: { hypot($0.x - point.x, $0.y - point.y) <= reach }) { return self }
            }
            // Another shape under the finger: keep the touch so the tap handler switches the selection to it.
            if tapSelectEnabled, let items = itemsProvider?(), items.contains(where: { $0.contains(point: point, tolerance: 12 / screenScale) }) { return self }
            // Only a real touch dismisses the selection (Pencil hover and accessibility hit tests must not).
            if event?.type == .touches { DispatchQueue.main.async { [weak self] in self?.clearSelection() } }
            return nil
        }
        if tapSelectEnabled, let items = itemsProvider?(), items.contains(where: { $0.contains(point: point, tolerance: 12 / screenScale) }) {
            return self
        }
        return nil
    }

    func select(_ id: String?) {
        dragMode = .none
        let appearing = id != nil && id != selectedID
        selectedID = id
        if let id, let found = itemsProvider?().first(where: { $0.id == id }) {
            activeShape = found
            refreshVisuals()
            showMenu()
            if appearing { ChromeMotion.appear([borderLayer] + cornerHandles + vertexHandles, views: [menuBackground]) }
        } else {
            activeShape = nil
            hideChrome()
        }
    }

    func refreshIfSelected() {
        guard let id = selectedID else { hideChrome(); return }
        if let found = itemsProvider?().first(where: { $0.id == id }) {
            activeShape = found
            refreshVisuals()
            showMenu()
        } else {
            select(nil)
        }
    }

    func clearSelection() {
        guard selectedID != nil else { return }
        select(nil)
    }

    private func buildMenu() {
        menuBackground.backgroundColor = .white
        menuBackground.layer.cornerRadius = 16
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

        let colorBtn = iconButton("paintpalette", "Farbe") {}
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

        let widthBtn = iconButton("lineweight", "Linienbreite") {}
        widthBtn.menu = UIMenu(title: "Stil & Breite", children: [
            UIMenu(title: "Breite", options: .displayInline, children: [1.0, 2.0, 3.0, 5.0, 8.0].map { w in
                UIAction(title: "\(Int(w)) pt") { [weak self] _ in self?.mutateActive { $0.strokeWidth = w } }
            }),
            UIMenu(title: "Muster", options: .displayInline, children: StrokePattern.allCases.map { pattern in
                UIAction(title: pattern.rawValue) { [weak self] _ in self?.mutateActive { $0.strokePattern = pattern } }
            })
        ])
        widthBtn.showsMenuAsPrimaryAction = true
        menuStack.addArrangedSubview(widthBtn)

        let fBtn = iconButton("drop.fill", "Füllung") {}
        fBtn.menu = UIMenu(title: "Füllung", children: [
            UIAction(title: "Keine Füllung") { [weak self] _ in self?.mutateActive { $0.fillColor = nil; $0.fillOpacity = 0 } },
            UIAction(title: "Füllung 20%") { [weak self] _ in self?.mutateActive { $0.fillColor = $0.strokeColor; $0.fillOpacity = 0.2 } },
            UIAction(title: "Füllung 45%") { [weak self] _ in self?.mutateActive { $0.fillColor = $0.strokeColor; $0.fillOpacity = 0.45 } },
            UIAction(title: "Füllung 100%") { [weak self] _ in self?.mutateActive { $0.fillColor = $0.strokeColor; $0.fillOpacity = 1.0 } },
        ])
        fBtn.showsMenuAsPrimaryAction = true
        fillButton = fBtn
        menuStack.addArrangedSubview(fBtn)

        menuStack.addArrangedSubview(iconButton("plus.square.on.square", "Duplizieren") { [weak self] in self?.duplicateSelected() })
        menuStack.addArrangedSubview(iconButton("trash", "Löschen", tint: UIColor(red: 0.89, green: 0.27, blue: 0.27, alpha: 1)) { [weak self] in self?.deleteSelected() })
        menuStack.addArrangedSubview(iconButton("checkmark", "Fertig", tint: Self.accent) { [weak self] in self?.clearSelection() })

        addSubview(menuBackground)
    }

    private func iconButton(_ symbol: String, _ label: String, tint: UIColor = UIColor(white: 0.24, alpha: 1), action: @escaping () -> Void) -> UIButton {
        let b = UIButton(type: .system, primaryAction: UIAction { _ in action() })
        b.setImage(UIImage(systemName: symbol, withConfiguration: UIImage.SymbolConfiguration(pointSize: 15, weight: .regular)), for: .normal)
        b.tintColor = tint
        b.accessibilityLabel = label
        b.widthAnchor.constraint(equalToConstant: 36).isActive = true
        b.heightAnchor.constraint(equalToConstant: 34).isActive = true
        return b
    }

    private func showMenu() {
        guard let shape = activeShape else { menuBackground.isHidden = true; return }
        fillButton?.isHidden = !shape.closed
        fillButton?.tintColor = (shape.fillColor != nil && shape.fillOpacity > 0.01) ? Self.accent : UIColor(white: 0.24, alpha: 1)
        let scale = screenScale
        menuBackground.transform = .identity
        let size = menuBackground.systemLayoutSizeFitting(UIView.layoutFittingCompressedSize)
        menuBackground.bounds = CGRect(origin: .zero, size: CGSize(width: max(size.width, 80), height: 34))
        let box = shape.bounds
        let gap = 22 / scale, half = 17 / scale
        let above = box.minY - gap - half
        let y = above > half ? above : box.maxY + 14 / scale + half
        menuBackground.center = CGPoint(x: min(max(box.midX, 20), max(20, bounds.width - 20)), y: y)
        menuBackground.transform = CGAffineTransform(scaleX: 1 / scale, y: 1 / scale)
        menuBackground.alpha = 1
        menuBackground.isHidden = false
    }

    private func hideChrome() {
        ChromeMotion.disappear([borderLayer] + cornerHandles + vertexHandles, views: [menuBackground], in: self)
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
        borderLayer.path = CGPath(rect: rect, transform: nil)

        for (i, pt) in cornerPoints(for: rect).enumerated() {
            let h = cornerHandles[i]
            h.isHidden = false
            h.bounds = CGRect(origin: .zero, size: CGSize(width: dotSize, height: dotSize))
            h.position = pt
            h.cornerRadius = 2 / scale
            h.borderWidth = 2 / scale
        }

        let verts = shape.editableVertexHandles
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
        let vSize = 14 / scale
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
        guard var shape = activeShape, let before = itemsProvider?(), let idx = before.firstIndex(where: { $0.id == shape.id }) else { return }
        change(&shape)
        activeShape = shape
        var after = before
        after[idx] = shape
        onCommit?(before, after)
        refreshVisuals()
        showMenu()
    }

    private func duplicateSelected() {
        guard let shape = activeShape, let before = itemsProvider?() else { return }
        var copy = shape.translated(by: CGPoint(x: 20, y: 20))
        copy.id = UUID().uuidString
        onCommit?(before, before + [copy])
        select(copy.id)
    }

    private func deleteSelected() {
        guard let id = selectedID, let before = itemsProvider?() else { return }
        onCommit?(before, before.filter { $0.id != id })
        select(nil)
    }

    override func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
        if gestureRecognizer === pan || gestureRecognizer === tap {
            if !menuBackground.isHidden, menuBackground.bounds.contains(gestureRecognizer.location(in: menuBackground)) { return false }
        }
        return true
    }

    @objc private func handleTap(_ recognizer: UITapGestureRecognizer) {
        let p = recognizer.location(in: self)
        if let shape = activeShape, shape.contains(point: p, tolerance: 14 / screenScale) { return }
        if let items = itemsProvider?(), let hit = items.last(where: { $0.contains(point: p, tolerance: 12 / screenScale) }) {
            select(hit.id)
        } else {
            clearSelection()
        }
    }

    @objc private func handlePan(_ recognizer: UIPanGestureRecognizer) {
        guard let shape = activeShape else { return }
        let p = recognizer.location(in: self)
        let hitRadius = max(22 / screenScale, 12)

        switch recognizer.state {
        case .began:
            snapshotBeforeEdit = itemsProvider?()
            let verts = shape.editableVertexHandles
            if let vIdx = verts.firstIndex(where: { hypot($0.x - p.x, $0.y - p.y) <= hitRadius }) {
                dragMode = .vertex(index: vIdx, initial: shape)
            } else {
                let rect = shape.bounds.insetBy(dx: -4 / screenScale, dy: -4 / screenScale)
                if let cIdx = cornerPoints(for: rect).firstIndex(where: { hypot($0.x - p.x, $0.y - p.y) <= hitRadius }) {
                    dragMode = .resize(corner: cIdx, initialRect: shape.bounds, initial: shape)
                } else if shape.bounds.insetBy(dx: -12 / screenScale, dy: -12 / screenScale).contains(p) {
                    dragMode = .move(origin: p, initial: shape)
                } else {
                    dragMode = .none
                    return
                }
            }
            menuBackground.isHidden = true
            onInteraction?(true)

        case .changed:
            switch dragMode {
            case .none: return
            case .move(let origin, let initial):
                activeShape = initial.translated(by: CGPoint(x: p.x - origin.x, y: p.y - origin.y))
                refreshVisuals()
            case .vertex(let index, _):
                if let current = activeShape {
                    let clamped = CGPoint(x: min(max(0, p.x), bounds.width), y: min(max(0, p.y), bounds.height))
                    activeShape = current.movingVertex(at: index, to: clamped)
                    refreshVisuals()
                }
            case .resize(let corner, let initialRect, let initial):
                var minX = initialRect.minX, maxX = initialRect.maxX, minY = initialRect.minY, maxY = initialRect.maxY
                switch corner {
                case 0: minX = min(p.x, maxX - 16); minY = min(p.y, maxY - 16)
                case 1: maxX = max(p.x, minX + 16); minY = min(p.y, maxY - 16)
                case 2: maxX = max(p.x, minX + 16); maxY = max(p.y, minY + 16)
                case 3: minX = min(p.x, maxX - 16); maxY = max(p.y, minY + 16)
                default: break
                }
                let nextRect = CGRect(x: minX, y: minY, width: max(16, maxX - minX), height: max(16, maxY - minY))
                activeShape = initial.resized(from: initialRect, to: nextRect)
                refreshVisuals()
            }

        case .ended:
            if case .none = dragMode { return }
            dragMode = .none
            if let before = snapshotBeforeEdit, let updated = activeShape, let idx = before.firstIndex(where: { $0.id == updated.id }) {
                var after = before
                after[idx] = updated
                if before != after { onCommit?(before, after) }
            }
            snapshotBeforeEdit = nil
            refreshVisuals()
            showMenu()
            onInteraction?(false)

        default:
            if case .none = dragMode { return }
            dragMode = .none
            if let before = snapshotBeforeEdit, let id = selectedID {
                activeShape = before.first(where: { $0.id == id })
            }
            snapshotBeforeEdit = nil
            refreshVisuals()
            showMenu()
            onInteraction?(false)
        }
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
        liveStrokes = []
        if ownsLive { ownsLive = false; onLiveChanged?([]); onCancel?() }
        if ownsStroke { ownsStroke = false; onCancel?() }
    }

    private func location(of touch: UITouch) -> CGPoint {
        touch.preciseLocation(in: coordinateView ?? view)
    }

    private func inkSample(of touch: UITouch) -> InkSample {
        let mode = strokeSettings?.pressureMode ?? .automatic
        let force = StylusInputPolicy.force(type: touch.type, value: touch.force, maximum: touch.maximumPossibleForce, mode: mode)
        var roll: CGFloat = 0
        if #available(iOS 17.5, macCatalyst 17.5, *), touch.type == .pencil { roll = touch.rollAngle }
        let altitude: CGFloat = touch.type == .pencil && touch.altitudeAngle > 0 ? touch.altitudeAngle : .pi / 2
        let azimuth: CGFloat = touch.type == .pencil ? touch.azimuthAngle(in: coordinateView ?? view) : 0
        return InkSample(point: location(of: touch), time: touch.timestamp, force: force, altitude: altitude, azimuth: azimuth, roll: roll)
    }

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent) {
        guard isHoldEnabled || liveSettings != nil, let touch = touches.first(where: { $0.type == .pencil }) ?? touches.first else { state = .failed; return }
        // A palm or second finger must not steal the stroke being followed; the Pencil always may.
        if let current = activeTouch, current !== touch, current.phase != .ended, current.phase != .cancelled,
           current.type == .pencil || touch.type != .pencil {
            // Two fingers right at the start mean scrolling: PencilKit drops its stroke, so does the preview.
            if ownsLive, current.type == .direct, touch.type == .direct, touch.timestamp - (inkSamples.first?.time ?? 0) < 0.35 { resetPreview() }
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
        inkSamples = [sample]
        liveStrokes = []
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
            if sample.time > (inkSamples.last?.time ?? -.infinity) { inkSamples.append(sample) }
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

    private func refreshLive(predicted: [InkSample]) {
        guard let settings = strokeSettings else { return }
        let ahead = predicted.filter { $0.time > (inkSamples.last?.time ?? -.infinity) }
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
            for sample in last where sample.time > (inkSamples.last?.time ?? -.infinity) { inkSamples.append(sample) }
            refreshLive(predicted: [])
            ownsLive = false
            onLiveCommit?(liveStrokes)
        }
        samples.removeAll(keepingCapacity: true)
        inkSamples.removeAll(keepingCapacity: true)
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
