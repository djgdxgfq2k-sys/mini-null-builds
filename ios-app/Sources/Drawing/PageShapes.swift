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

    var cgPoints: [CGPoint] { vertices.map(\.cgPoint) }

    /// Contour points used for drawing, hit-testing, and export.
    var renderPoints: [CGPoint] {
        let pts = cgPoints
        guard pts.count >= 2 else { return pts }
        switch kind {
        case .ellipse:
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
            return pts
        }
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
        let isEllipse = shape.closed && shape.points.count > 12
        var verts = shape.points
        if shape.closed, !isEllipse, verts.count > 2, let f = verts.first, let l = verts.last, hypot(f.x - l.x, f.y - l.y) < 1 {
            verts.removeLast()
        }
        let kind: GeometricShape
        if isEllipse {
            kind = .ellipse
            let r = shape.points.reduce(CGRect.null) { $0.union(CGRect(origin: $1, size: .zero)) }
            verts = [r.origin, CGPoint(x: r.maxX, y: r.minY), CGPoint(x: r.maxX, y: r.maxY), CGPoint(x: r.minX, y: r.maxY)]
        } else if !shape.closed && shape.points.count > 6 {
            kind = .curve
            let first = shape.points.first!, last = shape.points.last!, mid = shape.points[shape.points.count / 2]
            let control = CGPoint(x: mid.x * 2 - (first.x + last.x) / 2, y: mid.y * 2 - (first.y + last.y) / 2)
            verts = [first, control, last]
        } else if shape.closed && verts.count == 3 {
            kind = .triangle
        } else if shape.closed && verts.count == 4 {
            kind = .rectangle
        } else {
            kind = .freehand
        }
        return PageShape(
            kind: kind,
            vertices: verts.map(PageShapePoint.init),
            closed: shape.closed,
            hasArrowhead: false,
            strokeColor: settings.color,
            strokeWidth: Double(max(0.5, settings.tool == .marker ? PenWidthModel.markerWidth(settings.width) : settings.width)),
            strokePattern: settings.strokePattern,
            fillColor: (shape.closed && settings.fillsShapes) ? settings.color : nil,
            fillOpacity: (shape.closed && settings.fillsShapes) ? settings.fillOpacity : 0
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
        c.setStrokeColor(UIColor(hex: strokeColor).cgColor)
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

        if hasArrowhead {
            let arrow = GeometricInk.arrowhead(pts, width: width)
            if arrow.count >= 2 {
                c.setLineDash(phase: 0, lengths: [])
                c.beginPath()
                c.move(to: arrow[0])
                for pt in arrow.dropFirst() { c.addLine(to: pt) }
                c.strokePath()
            }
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

/// Passive vector layer rendering committed editable shapes cleanly at any zoom level.
final class PageShapeLayerView: UIView {
    private var shapes: [PageShape] = []
    private var hiddenID: String?

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .clear
        isOpaque = false
        isUserInteractionEnabled = false
        contentMode = .redraw
    }
    required init?(coder: NSCoder) { nil }

    func sync(_ items: [PageShape], hiddenID: String? = nil) {
        shapes = items
        self.hiddenID = hiddenID
        setNeedsDisplay()
    }

    override func draw(_ rect: CGRect) {
        guard let c = UIGraphicsGetCurrentContext() else { return }
        for shape in shapes where shape.id != hiddenID {
            shape.draw(in: c)
        }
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
        contentMode = .redraw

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

    override func draw(_ rect: CGRect) {
        guard let shape = activeShape, let c = UIGraphicsGetCurrentContext() else { return }
        shape.draw(in: c)
    }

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
        selectedID = id
        if let id, let found = itemsProvider?().first(where: { $0.id == id }) {
            activeShape = found
            refreshVisuals()
            showMenu()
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
        borderLayer.path = nil
        for h in cornerHandles { h.isHidden = true }
        for v in vertexHandles { v.removeFromSuperlayer() }
        vertexHandles.removeAll()
        menuBackground.isHidden = true
        setNeedsDisplay()
    }

    private func cornerPoints(for rect: CGRect) -> [CGPoint] {
        [CGPoint(x: rect.minX, y: rect.minY), CGPoint(x: rect.maxX, y: rect.minY), CGPoint(x: rect.maxX, y: rect.maxY), CGPoint(x: rect.minX, y: rect.maxY)]
    }

    private func refreshVisuals() {
        guard let shape = activeShape else { hideChrome(); return }
        setNeedsDisplay()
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
final class HoldShapePreviewRecognizer: UIGestureRecognizer, UIGestureRecognizerDelegate {
    var isHoldEnabled = false
    var snapShape: ((RecognizedShape) -> RecognizedShape)?
    var onPreviewChanged: ((RecognizedShape?) -> Void)?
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
    }

    private func location(of touch: UITouch) -> CGPoint {
        touch.preciseLocation(in: coordinateView ?? view)
    }

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent) {
        guard isHoldEnabled, let touch = touches.first else { state = .failed; return }
        generation += 1
        holdTask?.cancel(); holdTask = nil
        activeTouch = touch
        samples = [location(of: touch)]
        holdAnchor = nil
        baseShape = nil
        liveSnappedShape = nil
        onPreviewChanged?(nil)
        scheduleHoldCheck()
        if state == .possible { state = .began }
    }

    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent) {
        guard let touch = activeTouch, touches.contains(touch) else { return }
        let coalesced = (event.coalescedTouches(for: touch) ?? [touch]).map(location(of:))
        samples.append(contentsOf: coalesced)
        guard let latest = samples.last else { return }
        if let base = baseShape {
            let adjusted = snapShape?(base.adjusted(from: holdHandle, to: latest)) ?? base.adjusted(from: holdHandle, to: latest)
            liveSnappedShape = adjusted
            onPreviewChanged?(adjusted)
        } else {
            scheduleHoldCheck()
        }
        if state == .began || state == .changed { state = .changed }
    }

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent) {
        guard let touch = activeTouch, touches.contains(touch) else { return }
        holdTask?.cancel(); holdTask = nil
        activeTouch = nil
        samples.removeAll(keepingCapacity: true)
        baseShape = nil
        holdAnchor = nil
        onPreviewChanged?(nil)
        state = state == .possible ? .failed : .ended
    }

    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent) {
        guard let touch = activeTouch, touches.contains(touch) else { return }
        resetPreview()
        state = state == .possible ? .failed : .cancelled
    }

    private func scheduleHoldCheck() {
        guard isHoldEnabled, baseShape == nil, let latest = samples.last else { return }
        if let anchor = holdAnchor, hypot(anchor.x - latest.x, anchor.y - latest.y) < 4 { return }
        holdAnchor = latest
        holdTask?.cancel()
        let expected = generation
        let work = DispatchWorkItem { [weak self] in
            guard let self, self.generation == expected, self.activeTouch != nil, self.baseShape == nil else { return }
            guard let recognized = ShapeRecognition.recognize(self.samples) else { return }
            let snapped = self.snapShape?(recognized) ?? recognized
            self.baseShape = snapped
            self.liveSnappedShape = snapped
            self.holdHandle = self.samples.last ?? latest
            self.onPreviewChanged?(snapped)
        }
        holdTask = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.45, execute: work)
    }
}
