import PencilKit
import UIKit

/// Mirrors the 8 "In Auswahl inbegriffen" toggles in `ToolOptionsView`.
struct LassoFilter: Equatable {
    var handwriting = true
    var images = true
    var shapes = true
    var arrows = true
    var text = true
    var equations = false
    var tape = false
    var notes = false

    static let all = LassoFilter(handwriting: true, images: true, shapes: true, arrows: true, text: true, equations: true, tape: true, notes: true)

    init(handwriting: Bool = true, images: Bool = true, shapes: Bool = true, arrows: Bool = true, text: Bool = true, equations: Bool = false, tape: Bool = false, notes: Bool = false) {
        self.handwriting = handwriting; self.images = images; self.shapes = shapes; self.arrows = arrows
        self.text = text; self.equations = equations; self.tape = tape; self.notes = notes
    }

    init(settings: ToolSettings) {
        handwriting = settings.selectHandwriting
        images = settings.selectImages
        shapes = settings.selectShapes
        arrows = settings.selectArrows
        text = settings.selectText
        equations = settings.selectEquations
        tape = settings.selectTape
        notes = settings.selectNotes
    }

    func includes(_ stroke: PKStroke) -> Bool {
        if TapeInk.isTape(stroke) { return tape }
        if stroke.mask != nil { return shapes }
        let pts = stroke.path.map { $0.location.applying(stroke.transform) }
        if pts.count == 3, Self.isArrowhead(pts) { return arrows }
        if pts.count >= 3, Self.isGeometricStroke(pts) { return shapes || handwriting }
        if equations && !handwriting {
            let box = stroke.renderBounds
            return max(box.width, box.height) <= 48
        }
        return handwriting
    }

    static func isArrowhead(_ pts: [CGPoint]) -> Bool {
        guard pts.count == 3 else { return false }
        let a = hypot(pts[1].x - pts[0].x, pts[1].y - pts[0].y)
        let b = hypot(pts[2].x - pts[1].x, pts[2].y - pts[1].y)
        guard a > 4, b > 4, abs(a - b) / max(a, b) < 0.25 else { return false }
        let v1 = CGPoint(x: (pts[0].x - pts[1].x) / a, y: (pts[0].y - pts[1].y) / a)
        let v2 = CGPoint(x: (pts[2].x - pts[1].x) / b, y: (pts[2].y - pts[1].y) / b)
        let dot = v1.x * v2.x + v1.y * v2.y
        return dot > 0.2 && dot < 0.95
    }

    private static func isGeometricStroke(_ pts: [CGPoint]) -> Bool {
        guard let first = pts.first, let last = pts.last, pts.count >= 4 else { return false }
        let closed = hypot(first.x - last.x, first.y - last.y) < 3
        guard closed else { return false }
        return ShapeRecognition.recognize(pts) != nil
    }
}

/// Rich clipboard payload allowing same-page and cross-page copy/cut/paste of mixed ink + text + sticky notes + images + shapes.
struct LassoClipboardBundle: Codable {
    var assets: [String: Data]?
    var drawingData: Data?
    var texts: [TextBox] = []
    var images: [PageImage] = []
    var shapes: [PageShape] = []
    var isEmpty: Bool {
        let hasDrawing = (drawingData.flatMap { try? PKDrawing(data: $0) }?.strokes.isEmpty == false)
        return !hasDrawing && texts.isEmpty && images.isEmpty && shapes.isEmpty
    }
}

/// Stroke and non-ink selection rules for the custom lasso.
enum LassoSelection {
    static let pasteboardType = "com.apple.drawing"
    static let bundlePasteboardType = "studio.nullmini.lasso-bundle"

    static func polygonPath(_ points: [CGPoint]) -> CGPath {
        let path = CGMutablePath()
        guard let first = points.first else { return path }
        path.move(to: first); path.addLines(between: points); path.closeSubpath()
        return path
    }
    /// Writes `image` as a PNG file into a fresh temporary folder so the share sheet offers a real file name.
    static func writePNG(_ image: UIImage, name: String = "Auswahl.png") -> URL? {
        guard let data = image.pngData() else { return nil }
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("lasso-share-" + UUID().uuidString, isDirectory: true)
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            let url = folder.appendingPathComponent(name)
            try data.write(to: url, options: .atomic)
            return url
        } catch { return nil }
    }
    /// Where the touch went down: the recognised pan location minus the distance it travelled before it began.
    static func touchDown(location: CGPoint, translation: CGPoint) -> CGPoint {
        CGPoint(x: location.x - translation.x, y: location.y - translation.y)
    }
    static func rectangle(from a: CGPoint, to b: CGPoint) -> [CGPoint] {
        [a, CGPoint(x: b.x, y: a.y), b, CGPoint(x: a.x, y: b.y)]
    }
    static func indices(in drawing: PKDrawing, polygon: [CGPoint], filter: LassoFilter = .all, rectangular: Bool = false) -> IndexSet {
        guard polygon.count > 2 else { return [] }
        let path = polygonPath(polygon), area = path.boundingBoxOfPath
        var result = IndexSet()
        for (index, stroke) in drawing.strokes.enumerated() where filter.includes(stroke) && stroke.renderBounds.intersects(area) {
            // A rectangle that fully contains the stroke's box always selects it, however the ink was sampled.
            if rectangular, area.insetBy(dx: -1, dy: -1).contains(stroke.renderBounds) { result.insert(index); continue }
            let points = samplePoints(stroke)
            guard !points.isEmpty else { continue }
            let inside = points.filter { path.contains($0, using: .winding) }.count
            if inside * 2 >= points.count { result.insert(index) }
        }
        return result
    }
    static func textIndices(in texts: [TextBox], polygon: [CGPoint], filter: LassoFilter) -> IndexSet {
        guard polygon.count > 2 else { return [] }
        let path = polygonPath(polygon), area = path.boundingBoxOfPath
        var result = IndexSet()
        for (index, box) in texts.enumerated() {
            let allowed = box.color == nil ? filter.text : filter.notes
            guard allowed else { continue }
            let rect = CGRect(x: box.x, y: box.y, width: max(1, box.width), height: max(1, box.height))
            guard rect.intersects(area) else { continue }
            let center = CGPoint(x: rect.midX, y: rect.midY)
            if path.contains(center, using: .winding) || area.contains(rect) { result.insert(index) }
        }
        return result
    }
    static func imageIndices(in images: [PageImage], polygon: [CGPoint], filter: LassoFilter) -> IndexSet {
        guard filter.images, polygon.count > 2 else { return [] }
        let path = polygonPath(polygon), area = path.boundingBoxOfPath
        var result = IndexSet()
        for (index, image) in images.enumerated() {
            let rect = image.rect
            guard rect.intersects(area) else { continue }
            if path.contains(image.center, using: .winding) || area.contains(rect) { result.insert(index) }
        }
        return result
    }
    static func shapeIndices(in shapes: [PageShape], polygon: [CGPoint], filter: LassoFilter) -> IndexSet {
        guard polygon.count > 2 else { return [] }
        let path = polygonPath(polygon), area = path.boundingBoxOfPath
        var result = IndexSet()
        for (index, shape) in shapes.enumerated() {
            let allowed = (shape.hasArrowhead || shape.arrowTips != nil) ? (filter.arrows || filter.shapes) : filter.shapes
            guard allowed, shape.bounds.intersects(area) else { continue }
            let pts = shape.renderPoints
            let inside = pts.filter { path.contains($0, using: .winding) }.count
            if (!pts.isEmpty && inside * 2 >= pts.count) || path.contains(CGPoint(x: shape.bounds.midX, y: shape.bounds.midY), using: .winding) {
                result.insert(index)
            }
        }
        return ShapeGroups.expanded(result, in: shapes)
    }
    /// Keep the lasso's membership unchanged. Only the shared ends of unselected
    /// neighbors follow the transformed shapes. Explicitly detached ends stay put.
    static func transformedShapes(_ page: [PageShape], selected: IndexSet, by matrix: CGAffineTransform) -> [PageShape] {
        guard !selected.isEmpty, !matrix.isIdentity else { return page }
        let source = ShapeJunctions.insertingBranches(in: page)
        var result = page
        var moved: [PageShapePoint: PageShapePoint] = [:]
        for i in selected where source.indices.contains(i) {
            let shape = source[i]
            let changed = shape.transformed(matrix)
            result[i] = changed
            for index in shape.linkableIndices {
                moved[shape.vertices[index]] = changed.vertices[index]
            }
        }
        for i in source.indices where !selected.contains(i) {
            var neighbor = source[i]
            var changed = false
            for index in neighbor.linkableIndices {
                let old = neighbor.vertices[index]
                guard let point = moved[old], point != old else { continue }
                neighbor.vertices[index] = point
                changed = true
            }
            if changed { result[i] = neighbor }
        }
        return ShapeConnectorAnchor.resolving(result)
    }

    static func samplePoints(_ stroke: PKStroke) -> [CGPoint] {
        var points = stroke.path.interpolatedPoints(by: .distance(4)).map { $0.location.applying(stroke.transform) }
        if points.isEmpty, let first = stroke.path.first { points = [first.location.applying(stroke.transform)] }
        return points
    }
    static func bounds(_ drawing: PKDrawing, _ indices: IndexSet) -> CGRect {
        indices.reduce(CGRect.null) { rect, i in drawing.strokes.indices.contains(i) ? rect.union(drawing.strokes[i].renderBounds) : rect }
    }
    static func translated(_ drawing: PKDrawing, _ indices: IndexSet, by offset: CGPoint) -> PKDrawing {
        transformed(drawing, indices, transform: CGAffineTransform(translationX: offset.x, y: offset.y))
    }
    static func transformed(_ drawing: PKDrawing, _ indices: IndexSet, transform: CGAffineTransform) -> PKDrawing {
        var next = drawing
        for i in indices where next.strokes.indices.contains(i) {
            next.strokes[i].transform = next.strokes[i].transform.concatenating(transform)
        }
        return next
    }
    static func scaledAndRotated(_ drawing: PKDrawing, _ indices: IndexSet, around center: CGPoint, scale: CGFloat, angle: CGFloat) -> PKDrawing {
        let clampedScale = max(0.1, min(10, scale))
        let t = CGAffineTransform(translationX: -center.x, y: -center.y)
            .concatenating(CGAffineTransform(rotationAngle: angle))
            .concatenating(CGAffineTransform(scaleX: clampedScale, y: clampedScale))
            .concatenating(CGAffineTransform(translationX: center.x, y: center.y))
        return transformed(drawing, indices, transform: t)
    }
    static func recolored(_ drawing: PKDrawing, _ indices: IndexSet, color: UIColor) -> PKDrawing {
        var next = drawing
        for i in indices where next.strokes.indices.contains(i) {
            let ink = next.strokes[i].ink
            next.strokes[i].ink = PKInk(ink.inkType, color: ink.inkType == .marker ? color.withAlphaComponent(0.35) : color)
        }
        return next
    }
    static func removing(_ drawing: PKDrawing, _ indices: IndexSet) -> PKDrawing {
        PKDrawing(strokes: drawing.strokes.enumerated().filter { !indices.contains($0.offset) }.map(\.element))
    }
    static func selected(_ drawing: PKDrawing, _ indices: IndexSet) -> PKDrawing {
        PKDrawing(strokes: drawing.strokes.enumerated().filter { indices.contains($0.offset) }.map(\.element))
    }
    /// Appends a copy offset like the original's duplicate and returns the drawing plus the indices of the copies.
    static func duplicated(_ drawing: PKDrawing, _ indices: IndexSet, offset: CGPoint = CGPoint(x: 20, y: 20)) -> (PKDrawing, IndexSet) {
        let copies = translated(selected(drawing, indices), IndexSet(integersIn: 0..<indices.count), by: offset).strokes
        let start = drawing.strokes.count
        return (PKDrawing(strokes: drawing.strokes + copies), IndexSet(integersIn: start..<(start + copies.count)))
    }
    /// Pastes a clipboard drawing centered at `target`, returning the updated drawing and pasted stroke indices.
    static func pasted(_ clipboard: PKDrawing, into drawing: PKDrawing, centeredAt target: CGPoint) -> (PKDrawing, IndexSet) {
        guard !clipboard.strokes.isEmpty else { return (drawing, []) }
        let box = clipboard.bounds
        let offset = (box.isNull || box.isEmpty) ? CGPoint.zero : CGPoint(x: target.x - box.midX, y: target.y - box.midY)
        let moved = translated(clipboard, IndexSet(integersIn: 0..<clipboard.strokes.count), by: offset).strokes
        let start = drawing.strokes.count
        return (PKDrawing(strokes: drawing.strokes + moved), IndexSet(integersIn: start..<(start + moved.count)))
    }
    static func clipboardDrawing(pasteboard: UIPasteboard = .general) -> PKDrawing? {
        guard let data = pasteboard.data(forPasteboardType: pasteboardType),
              let decoded = try? PKDrawing(data: data),
              !decoded.strokes.isEmpty else { return nil }
        return decoded
    }
    static func clipboardBundle(pasteboard: UIPasteboard = .general) -> LassoClipboardBundle? {
        if let data = pasteboard.data(forPasteboardType: bundlePasteboardType),
           let bundle = try? JSONDecoder().decode(LassoClipboardBundle.self, from: data),
           !bundle.isEmpty {
            return bundle
        }
        if let drawing = clipboardDrawing(pasteboard: pasteboard) {
            return LassoClipboardBundle(drawingData: drawing.dataRepresentation())
        }
        return nil
    }
}

/// Custom lasso surface matching the original: blue dashed loop, resize/rotate handles, floating white action menu
/// with full saved/custom color palette, mixed ink + text + sticky + image + shape selection, and cross-page paste.
final class LassoSelectionView: UIView, UIGestureRecognizerDelegate, UIColorPickerViewControllerDelegate {
    static let tint = UIColor(red: 0.29, green: 0.56, blue: 0.85, alpha: 1)
    var drawing: (() -> PKDrawing)?
    var commit: ((PKDrawing) -> Void)?
    var textsProvider: (() -> [TextBox])?
    var commitTexts: (([TextBox]) -> Void)?
    var imagesProvider: (() -> [PageImage])?
    var commitImages: (([PageImage]) -> Void)?
    var shapesProvider: (() -> [PageShape])?
    var onShapeTap: ((CGPoint) -> Bool)?
    var convertGeometry: ((ShapeConversion) -> Bool)?
    var commitShapes: (([PageShape]) -> Void)?
    var beginUndoGroup: (() -> Void)?
    var endUndoGroup: (() -> Void)?
    var rememberClip: ((LassoClipboardBundle) -> Void)?
    var clipError: ((String) -> Void)?
    var linkSelection: ((CGRect) -> Void)?
    var onInteraction: ((Bool) -> Void)?
    var rectangular = false
    var filter = LassoFilter()
    /// Folder of the notebook; needed to render selected images for "Teilen" and "Als Bild kopieren".
    var assetDirectory: URL?

    private(set) var selection = IndexSet()
    private(set) var selectedTexts = IndexSet()
    private(set) var selectedImages = IndexSet()
    private(set) var selectedShapes = IndexSet()

    private var hasSelection: Bool {
        !selection.isEmpty || !selectedTexts.isEmpty || !selectedImages.isEmpty || !selectedShapes.isEmpty
    }

    private let loop = CAShapeLayer()
    private let selectionBox = CAShapeLayer()
    private let rotateStem = CAShapeLayer()
    private var cornerHandles: [CALayer] = []
    private let rotateHandle = CALayer()
    private let menu = UIStackView()
    private let menuBackground = UIView()
    private let pasteBackground = UIView()
    private var pasteAnchor = CGPoint.zero
    private let ghost = UIImageView()
    private var points: [CGPoint] = []
    private var start = CGPoint.zero
    private var selectionPath: CGPath?
    private let pan = UIPanGestureRecognizer()
    private let tap = UITapGestureRecognizer()

    private enum TransformMode {
        case none
        case move(origin: CGPoint)
        case scale(center: CGPoint, startDistance: CGFloat, current: CGFloat)
        case rotate(center: CGPoint, startAngle: CGFloat, current: CGFloat)
    }
    private var mode: TransformMode = .none
    private var ghostBaseFrame = CGRect.zero

    override var canBecomeFirstResponder: Bool { true }

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .clear
        loop.strokeColor = Self.tint.cgColor; loop.fillColor = nil; loop.lineWidth = 1.5; loop.lineDashPattern = [5, 4]
        loop.lineCap = .round; loop.lineJoin = .round
        layer.addSublayer(loop)

        selectionBox.strokeColor = Self.tint.withAlphaComponent(0.65).cgColor
        selectionBox.fillColor = nil
        selectionBox.lineWidth = 1
        layer.addSublayer(selectionBox)

        rotateStem.strokeColor = Self.tint.cgColor
        rotateStem.fillColor = nil
        rotateStem.lineWidth = 1.5
        layer.addSublayer(rotateStem)

        for _ in 0..<4 {
            let dot = CALayer()
            dot.backgroundColor = UIColor.white.cgColor
            dot.borderColor = Self.tint.cgColor
            dot.borderWidth = 2
            dot.isHidden = true
            layer.addSublayer(dot)
            cornerHandles.append(dot)
        }
        rotateHandle.backgroundColor = UIColor.white.cgColor
        rotateHandle.borderColor = Self.tint.cgColor
        rotateHandle.borderWidth = 2
        rotateHandle.isHidden = true
        layer.addSublayer(rotateHandle)

        ghost.alpha = 0.5; ghost.isHidden = true; addSubview(ghost)
        buildMenu()
        buildPastePill()
        pan.addTarget(self, action: #selector(panned(_:))); pan.maximumNumberOfTouches = 1; pan.delegate = self; addGestureRecognizer(pan)
        tap.addTarget(self, action: #selector(tapped(_:))); addGestureRecognizer(tap)
    }
    required init?(coder: NSCoder) { nil }

    func setAllowedTouches(_ types: [UITouch.TouchType]) {
        let values = types.map { NSNumber(value: $0.rawValue) }
        pan.allowedTouchTypes = values
        // Taps (deselect, menu, paste) must work with a finger even in pencil-only mode; a tap never conflicts with scrolling.
        tap.allowedTouchTypes = [UITouch.TouchType.direct, .pencil, .indirectPointer].map { NSNumber(value: $0.rawValue) }
    }
    override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? {
        guard !isHidden, isUserInteractionEnabled else { return nil }
        if !menuBackground.isHidden, menuBackground.alpha > 0.01, let hit = menuBackground.hitTest(convert(point, to: menuBackground), with: event) { return hit }
        if !pasteBackground.isHidden, pasteBackground.alpha > 0.01, let hit = pasteBackground.hitTest(convert(point, to: pasteBackground), with: event) { return hit }
        return super.hitTest(point, with: event)
    }

    // MARK: Keyboard shortcuts (Cmd+C / Cmd+X / Cmd+V)

    override func canPerformAction(_ action: Selector, withSender sender: Any?) -> Bool {
        if action == #selector(copy(_:)) || action == #selector(cut(_:)) { return hasSelection }
        if action == #selector(paste(_:)) { return LassoSelection.clipboardBundle() != nil }
        return super.canPerformAction(action, withSender: sender)
    }
    override func copy(_ sender: Any?) { copySelection() }
    override func cut(_ sender: Any?) { cut() }
    override func paste(_ sender: Any?) { pasteFromClipboard() }

    // MARK: Menu & Paste Pill

    private func buildMenu() {
        menuBackground.backgroundColor = .white; menuBackground.layer.cornerRadius = 16
        menuBackground.layer.shadowColor = UIColor.black.cgColor; menuBackground.layer.shadowOpacity = 0.16
        menuBackground.layer.shadowRadius = 10; menuBackground.layer.shadowOffset = CGSize(width: 0, height: 3)
        menuBackground.isHidden = true; menuBackground.alpha = 0
        menu.axis = .horizontal; menu.spacing = 2; menu.alignment = .center
        menu.translatesAutoresizingMaskIntoConstraints = false
        menuBackground.addSubview(menu)
        NSLayoutConstraint.activate([
            menu.leadingAnchor.constraint(equalTo: menuBackground.leadingAnchor, constant: 6),
            menu.trailingAnchor.constraint(equalTo: menuBackground.trailingAnchor, constant: -6),
            menu.topAnchor.constraint(equalTo: menuBackground.topAnchor),
            menu.bottomAnchor.constraint(equalTo: menuBackground.bottomAnchor)
        ])
        let color = button("paintpalette", "Farbe") {}
        color.menu = UIMenu(title: "Farbe", children: [
            UIDeferredMenuElement.uncached { [weak self] completion in
                completion(self?.buildPaletteMenuElements() ?? [])
            }
        ])
        color.showsMenuAsPrimaryAction = true
        menu.addArrangedSubview(color)
        menu.addArrangedSubview(button("scissors", "Ausschneiden") { [weak self] in self?.cut() })
        menu.addArrangedSubview(button("doc.on.doc", "Kopieren") { [weak self] in self?.copySelection() })
        menu.addArrangedSubview(button("plus.square.on.square", "Duplizieren") { [weak self] in self?.duplicate() })
        menu.addArrangedSubview(button("square.and.arrow.up", "Teilen") { [weak self] in self?.shareSelection() })
        menu.addArrangedSubview(button("trash", "Löschen", tint: UIColor(red: 0.89, green: 0.27, blue: 0.27, alpha: 1)) { [weak self] in self?.delete() })
        let more = button("ellipsis.circle", "Mehr") {}
        more.menu = UIMenu(children: [
            UIAction(title: "Verknüpfen …", image: UIImage(systemName: "link")) { [weak self] _ in
                guard let self, self.hasSelection else { return }
                let rect = self.selectionBounds()
                if !rect.isNull { self.linkSelection?(rect) }
            },
            UIAction(title: "Einsetzen", image: UIImage(systemName: "doc.on.clipboard")) { [weak self] _ in self?.pasteFromClipboard() },
            UIDeferredMenuElement.uncached { [weak self] completion in
                guard let self, !self.selection.isEmpty, self.convertGeometry != nil else { completion([]); return }
                completion([UIAction(title: "In Formen umwandeln …", image: UIImage(systemName: "triangle")) { [weak self] _ in
                    self?.previewGeometry()
                }])
            },
            UIDeferredMenuElement.uncached { [weak self] completion in
                guard let self, !self.selection.isEmpty else { completion([]); return }
                completion([UIAction(title: "Formel erkennen …", image: UIImage(systemName: "function")) { [weak self] _ in
                    self?.previewFormula()
                }, UIAction(title: "Handschrift glätten …", image: UIImage(systemName: "scribble")) { [weak self] _ in
                    self?.previewCleanup()
                }])
            },
            UIAction(title: "90° drehen", image: UIImage(systemName: "rotate.right")) { [weak self] _ in self?.rotateSelection(by: .pi / 2) },
            UIDeferredMenuElement.uncached { [weak self] completion in
                guard let self, let shapes = self.shapesProvider?() else { completion([]); return }
                let selected = self.selectedShapes.compactMap { shapes.indices.contains($0) ? shapes[$0] : nil }
                completion(ShapeGroups.actions(for: selected) { [weak self] grouped in
                    self?.setShapeGrouping(grouped)
                })
            },
            UIAction(title: "Als Bild kopieren", image: UIImage(systemName: "photo")) { [weak self] _ in self?.copyAsImage() },
            UIAction(title: "Vorlesungs-Audio abspielen", image: UIImage(systemName: "waveform")) { [weak self] _ in self?.playLectureAudio() }
        ])
        more.showsMenuAsPrimaryAction = true
        menu.addArrangedSubview(more)
        addSubview(menuBackground)
    }

    private func buildPaletteMenuElements() -> [UIMenuElement] {
        let store = InkPaletteStore()
        var sections: [UIMenuElement] = []

        func action(for hex: String, label: String? = nil) -> UIAction {
            let clean = label ?? hex.replacingOccurrences(of: "display-p3:", with: "")
            let swatch = UIImage(systemName: "circle.fill")?.withTintColor(UIColor(hex: hex), renderingMode: .alwaysOriginal)
            return UIAction(title: clean, image: swatch) { [weak self] _ in
                InkPaletteStore().remember(hex)
                self?.recolor(hex)
            }
        }

        sections.append(UIAction(title: "Eigene Farbe wählen …", image: UIImage(systemName: "eyedropper")) { [weak self] _ in
            self?.presentCustomColorPicker()
        })

        if !store.saved.isEmpty {
            sections.append(UIMenu(title: "Gespeicherte Farben", options: .displayInline, children: store.saved.map { action(for: $0) }))
        }
        let recentUnique = store.recent.filter { !store.saved.contains($0) }.prefix(8)
        if !recentUnique.isEmpty {
            sections.append(UIMenu(title: "Zuletzt verwendet", options: .displayInline, children: recentUnique.map { action(for: $0) }))
        }
        let presetNames: [String: String] = [
            "display-p3:#E04F47": "Rot", "display-p3:#E78B42": "Orange", "display-p3:#F0CC4A": "Gelb",
            "display-p3:#6FC35E": "Grün", "display-p3:#67B6D0": "Türkis", "display-p3:#69A8F8": "Blau",
            "display-p3:#B18BE4": "Lila", "display-p3:#DE72AC": "Pink", "display-p3:#1D1B1B": "Schwarz",
            "display-p3:#FFFFFF": "Weiß"
        ]
        sections.append(UIMenu(title: "Palette", options: .displayInline, children: InkColorPalette.presetColors.map { hex in
            action(for: hex, label: presetNames[hex])
        }))
        return sections
    }

    private func presentCustomColorPicker() {
        var responder: UIResponder? = self
        while let next = responder?.next {
            if let vc = next as? UIViewController {
                let picker = UIColorPickerViewController()
                picker.supportsAlpha = false
                picker.delegate = self
                vc.present(picker, animated: true)
                return
            }
            responder = next
        }
    }

    func colorPickerViewControllerDidFinish(_ viewController: UIColorPickerViewController) {
        let hex = viewController.selectedColor.displayP3Hex
        InkPaletteStore().save(hex)
        recolor(hex)
    }

    private func buildPastePill() {
        pasteBackground.backgroundColor = .white; pasteBackground.layer.cornerRadius = 16
        pasteBackground.layer.shadowColor = UIColor.black.cgColor; pasteBackground.layer.shadowOpacity = 0.16
        pasteBackground.layer.shadowRadius = 10; pasteBackground.layer.shadowOffset = CGSize(width: 0, height: 3)
        pasteBackground.isHidden = true; pasteBackground.alpha = 0
        var config = UIButton.Configuration.plain()
        config.title = "Einsetzen"
        config.image = UIImage(systemName: "doc.on.clipboard", withConfiguration: UIImage.SymbolConfiguration(pointSize: 13, weight: .medium))
        config.imagePadding = 6
        config.contentInsets = NSDirectionalEdgeInsets(top: 6, leading: 12, bottom: 6, trailing: 12)
        config.baseForegroundColor = UIColor(white: 0.16, alpha: 1)
        config.titleTextAttributesTransformer = UIConfigurationTextAttributesTransformer { incoming in
            var outgoing = incoming
            outgoing.font = UIFont.systemFont(ofSize: 14, weight: .medium)
            return outgoing
        }
        let btn = UIButton(configuration: config, primaryAction: UIAction { [weak self] _ in
            guard let self else { return }
            let target = self.pasteAnchor
            self.hidePastePill(animated: false)
            self.pasteFromClipboard(at: target)
        })
        btn.translatesAutoresizingMaskIntoConstraints = false
        pasteBackground.addSubview(btn)
        NSLayoutConstraint.activate([
            btn.leadingAnchor.constraint(equalTo: pasteBackground.leadingAnchor),
            btn.trailingAnchor.constraint(equalTo: pasteBackground.trailingAnchor),
            btn.topAnchor.constraint(equalTo: pasteBackground.topAnchor),
            btn.bottomAnchor.constraint(equalTo: pasteBackground.bottomAnchor)
        ])
        addSubview(pasteBackground)
    }

    private func button(_ symbol: String, _ label: String, tint: UIColor = UIColor(white: 0.24, alpha: 1), action: @escaping () -> Void) -> UIButton {
        let b = UIButton(type: .system, primaryAction: UIAction { _ in action() })
        b.setImage(UIImage(systemName: symbol, withConfiguration: UIImage.SymbolConfiguration(pointSize: 15, weight: .regular)), for: .normal)
        b.tintColor = tint; b.accessibilityLabel = label
        b.widthAnchor.constraint(equalToConstant: 36).isActive = true; b.heightAnchor.constraint(equalToConstant: 32).isActive = true
        return b
    }
    private var screenScale: CGFloat {
        guard window != nil else { return 1 }
        let unit = convert(CGRect(x: 0, y: 0, width: 1, height: 1), to: nil)
        return max(0.05, unit.width)
    }
    private func showPastePill(at point: CGPoint) {
        pasteAnchor = point
        let scale = screenScale
        pasteBackground.transform = .identity
        let size = pasteBackground.systemLayoutSizeFitting(UIView.layoutFittingCompressedSize)
        pasteBackground.bounds = CGRect(origin: .zero, size: CGSize(width: max(size.width, 96), height: 34))
        let yOffset = 24 / scale
        let y = point.y - yOffset > 20 / scale ? point.y - yOffset : point.y + yOffset
        pasteBackground.center = CGPoint(x: min(max(point.x, 40 / scale), max(40 / scale, bounds.width - 40 / scale)), y: y)
        let base = CGAffineTransform(scaleX: 1 / scale, y: 1 / scale)
        pasteBackground.isHidden = false
        pasteBackground.alpha = 0
        pasteBackground.transform = base.scaledBy(x: 0.92, y: 0.92)
        UIView.animate(withDuration: 0.12, delay: 0, options: [.curveEaseOut, .allowUserInteraction]) {
            self.pasteBackground.alpha = 1; self.pasteBackground.transform = base
        }
    }
    private func hidePastePill(animated: Bool = true) {
        guard !pasteBackground.isHidden else { return }
        UIView.animate(withDuration: animated ? 0.12 : 0, delay: 0, options: [.curveEaseIn, .allowUserInteraction], animations: { self.pasteBackground.alpha = 0 },
            completion: { _ in if self.pasteBackground.alpha < 0.01 { self.pasteBackground.isHidden = true } })
    }
    private func rawSelectionBounds() -> CGRect {
        var rect = CGRect.null
        if let drawing = drawing?(), !selection.isEmpty {
            rect = rect.union(LassoSelection.bounds(drawing, selection))
        }
        if let texts = textsProvider?(), !selectedTexts.isEmpty {
            for i in selectedTexts where texts.indices.contains(i) {
                let t = texts[i]
                rect = rect.union(CGRect(x: t.x, y: t.y, width: t.width, height: t.height))
            }
        }
        if let images = imagesProvider?(), !selectedImages.isEmpty {
            for i in selectedImages where images.indices.contains(i) {
                rect = rect.union(images[i].rect)
            }
        }
        if let shapes = shapesProvider?(), !selectedShapes.isEmpty {
            for i in selectedShapes where shapes.indices.contains(i) {
                rect = rect.union(shapes[i].bounds)
            }
        }
        return rect
    }
    private func selectionBounds() -> CGRect {
        guard hasSelection else { return .null }
        let rect = rawSelectionBounds()
        return rect.isNull ? (selectionPath?.boundingBoxOfPath ?? .null) : rect.insetBy(dx: -4, dy: -4)
    }
    private func cornerPoints(for rect: CGRect) -> [CGPoint] {
        [CGPoint(x: rect.minX, y: rect.minY), CGPoint(x: rect.maxX, y: rect.minY), CGPoint(x: rect.maxX, y: rect.maxY), CGPoint(x: rect.minX, y: rect.maxY)]
    }
    private func rotateHandleCenter(for rect: CGRect) -> CGPoint {
        CGPoint(x: rect.midX, y: rect.minY - 22 / screenScale)
    }
    private func updateHandles(visible: Bool, animated: Bool = true) {
        let rect = selectionBounds()
        let chrome: [CALayer] = [selectionBox, rotateStem, rotateHandle] + cornerHandles
        guard visible, hasSelection, !rect.isNull, rect.width > 0, rect.height > 0 else {
            if animated && selectionBox.path != nil { ChromeMotion.disappear(chrome, views: [], in: self) }
            CATransaction.begin(); CATransaction.setDisableActions(true)
            selectionBox.path = nil; rotateStem.path = nil
            for h in cornerHandles { h.isHidden = true }
            rotateHandle.isHidden = true
            CATransaction.commit()
            return
        }
        let appearing = selectionBox.path == nil
        let scale = screenScale
        let dotSize = 13 / scale
        let rotSize = 15 / scale
        let rotCenter = rotateHandleCenter(for: rect)
        let stem = CGMutablePath(); stem.move(to: CGPoint(x: rect.midX, y: rect.minY)); stem.addLine(to: rotCenter)
        CATransaction.begin(); CATransaction.setDisableActions(true)
        selectionBox.lineWidth = 1 / scale
        selectionBox.path = CGPath(rect: rect, transform: nil)
        rotateStem.lineWidth = 1.5 / scale
        rotateStem.path = stem
        for (i, pt) in cornerPoints(for: rect).enumerated() {
            let h = cornerHandles[i]
            h.isHidden = false
            h.bounds = CGRect(origin: .zero, size: CGSize(width: dotSize, height: dotSize))
            h.position = pt
            h.cornerRadius = dotSize / 2
            h.borderWidth = 2 / scale
        }
        rotateHandle.isHidden = false
        rotateHandle.bounds = CGRect(origin: .zero, size: CGSize(width: rotSize, height: rotSize))
        rotateHandle.position = rotCenter
        rotateHandle.cornerRadius = rotSize / 2
        rotateHandle.borderWidth = 2 / scale
        CATransaction.commit()
        if appearing { ChromeMotion.appear(chrome) }
    }
    private func placeMenu() {
        let rect = rawSelectionBounds().union(selectionPath?.boundingBoxOfPath ?? .null)
        guard !rect.isNull else { return }
        let scale = screenScale
        menuBackground.transform = .identity
        let size = menuBackground.systemLayoutSizeFitting(UIView.layoutFittingCompressedSize)
        menuBackground.bounds = CGRect(origin: .zero, size: CGSize(width: max(size.width, 60), height: 32))
        let gap = 36 / scale, half = 16 / scale
        let above = rect.minY - gap - half
        let y = above > half ? above : rect.maxY + 14 / scale + half
        menuBackground.center = CGPoint(x: min(max(rect.midX, 0), bounds.width), y: y)
        menuBackground.transform = CGAffineTransform(scaleX: 1 / scale, y: 1 / scale)
    }
    private func showMenu() {
        placeMenu()
        menuBackground.isHidden = false
        let base = menuBackground.transform
        menuBackground.alpha = 0; menuBackground.transform = base.scaledBy(x: 0.92, y: 0.92)
        UIView.animate(withDuration: 0.12, delay: 0, options: [.curveEaseOut, .allowUserInteraction]) {
            self.menuBackground.alpha = 1; self.menuBackground.transform = base
        }
    }
    private func hideMenu(animated: Bool = true) {
        guard !menuBackground.isHidden else { return }
        UIView.animate(withDuration: animated ? 0.12 : 0, delay: 0, options: [.curveEaseIn, .allowUserInteraction], animations: { self.menuBackground.alpha = 0 },
            completion: { _ in if self.menuBackground.alpha < 0.01 { self.menuBackground.isHidden = true } })
    }

    // MARK: Selection state

    func clearSelection(animated: Bool = true) {
        selection = []; selectedTexts = []; selectedImages = []; selectedShapes = []
        selectionPath = nil; mode = .none; ghost.isHidden = true; ghost.transform = .identity
        updateHandles(visible: false, animated: animated)
        hideMenu(animated: animated)
        hidePastePill(animated: animated)
        fadeLoop(animated: animated)
    }
    private func fadeLoop(animated: Bool) {
        guard loop.path != nil else { return }
        if animated {
            let fade = CABasicAnimation(keyPath: "opacity"); fade.fromValue = 1; fade.toValue = 0; fade.duration = 0.2
            loop.add(fade, forKey: "fade")
        }
        CATransaction.begin(); CATransaction.setDisableActions(true); loop.opacity = 0; loop.path = nil; loop.opacity = 1; CATransaction.commit()
    }
    private func select(strokes: IndexSet, texts: IndexSet = [], images: IndexSet = [], shapes: IndexSet = [], outline: CGPath) {
        hidePastePill(animated: false)
        selection = strokes; selectedTexts = texts; selectedImages = images; selectedShapes = shapes
        selectionPath = outline
        CATransaction.begin(); CATransaction.setDisableActions(true); loop.removeAllAnimations(); loop.opacity = 1; loop.path = outline; CATransaction.commit()
        updateHandles(visible: true)
        becomeFirstResponder()
        showMenu()
    }
    private func selectionContains(_ point: CGPoint) -> Bool {
        guard hasSelection else { return false }
        if let selectionPath, selectionPath.contains(point, using: .winding) { return true }
        let box = rawSelectionBounds()
        return !box.isNull && box.insetBy(dx: -12, dy: -12).contains(point)
    }

    // MARK: Gestures

    @objc private func tapped(_ recognizer: UITapGestureRecognizer) {
        let p = recognizer.location(in: self)
        if selectionContains(p) {
            hidePastePill(animated: false)
            menuBackground.isHidden ? showMenu() : hideMenu()
        } else if hasSelection {
            clearSelection()
        } else if onShapeTap?(p) == true {
            hidePastePill(animated: false)
        } else if LassoSelection.clipboardBundle() != nil {
            becomeFirstResponder()
            if !pasteBackground.isHidden { hidePastePill() } else { showPastePill(at: p) }
        } else {
            hidePastePill()
        }
    }
    @objc private func panned(_ recognizer: UIPanGestureRecognizer) {
        let p = recognizer.location(in: self)
        switch recognizer.state {
        case .began:
            hidePastePill(animated: false)
            onInteraction?(true)
            // A pan only begins after the finger has moved a few points; the loop must start where it touched down.
            let down = LassoSelection.touchDown(location: p, translation: recognizer.translation(in: self))
            let hitRadius = max(20 / screenScale, 12)
            let box = selectionBounds()
            if hasSelection, !box.isNull {
                let rotCenter = rotateHandleCenter(for: box)
                if hypot(rotCenter.x - p.x, rotCenter.y - p.y) <= hitRadius || hypot(rotCenter.x - down.x, rotCenter.y - down.y) <= hitRadius {
                    beginTransform(.rotate(center: CGPoint(x: box.midX, y: box.midY), startAngle: atan2(p.y - box.midY, p.x - box.midX), current: 0))
                    return
                }
                if cornerPoints(for: box).contains(where: { hypot($0.x - down.x, $0.y - down.y) <= hitRadius }) {
                    let center = CGPoint(x: box.midX, y: box.midY)
                    beginTransform(.scale(center: center, startDistance: max(10, hypot(p.x - center.x, p.y - center.y)), current: 1))
                    return
                }
                if selectionContains(down) {
                    beginTransform(.move(origin: p))
                    return
                }
            }
            if hasSelection { clearSelection(animated: false) }
            start = down; points = [down, p]; loop.removeAllAnimations(); loop.opacity = 1; updateLoop(to: p)
        case .changed:
            switch mode {
            case .none: points.append(p); updateLoop(to: p)
            default: updateTransform(to: p)
            }
        case .ended:
            switch mode {
            case .none: points.append(p); finishLoop(at: p)
            default: endTransform(at: p)
            }
            onInteraction?(false)
        default:
            switch mode {
            case .none: fadeLoop(animated: true)
            default: cancelTransform()
            }
            onInteraction?(false)
        }
    }
    private func outline(to p: CGPoint) -> [CGPoint] { rectangular ? LassoSelection.rectangle(from: start, to: p) : points }
    private func updateLoop(to p: CGPoint) {
        let shape = outline(to: p)
        let path = CGMutablePath(); if let first = shape.first { path.move(to: first); path.addLines(between: shape); if rectangular { path.closeSubpath() } }
        CATransaction.begin(); CATransaction.setDisableActions(true); loop.path = path; CATransaction.commit()
    }
    private func finishLoop(at p: CGPoint) {
        let poly = outline(to: p)
        let foundStrokes = drawing.map { LassoSelection.indices(in: $0(), polygon: poly, filter: filter, rectangular: rectangular) } ?? []
        let foundTexts = textsProvider.map { LassoSelection.textIndices(in: $0(), polygon: poly, filter: filter) } ?? []
        let foundImages = imagesProvider.map { LassoSelection.imageIndices(in: $0(), polygon: poly, filter: filter) } ?? []
        let pageShapes = shapesProvider?() ?? []
        let foundShapes = LassoSelection.shapeIndices(in: pageShapes, polygon: poly, filter: filter)
        if foundStrokes.isEmpty && foundTexts.isEmpty && foundImages.isEmpty && foundShapes.isEmpty {
            fadeLoop(animated: true); return
        }
        var outline = LassoSelection.polygonPath(poly)
        // Show the actual group footprint when the loop picked a distant sibling.
        if foundShapes.contains(where: { pageShapes[$0].groupID != nil }) {
            let frame = foundShapes.reduce(outline.boundingBoxOfPath) { $0.union(pageShapes[$1].bounds) }
            outline = CGPath(rect: frame.insetBy(dx: -3, dy: -3), transform: nil)
        }
        select(strokes: foundStrokes, texts: foundTexts, images: foundImages, shapes: foundShapes, outline: outline)
    }
    private func beginTransform(_ nextMode: TransformMode) {
        mode = nextMode; hideMenu(); updateHandles(visible: false)
        let rect = rawSelectionBounds().insetBy(dx: -2, dy: -2)
        guard !rect.isNull, rect.width > 0, rect.height > 0 else { return }
        ghostBaseFrame = rect
        ghost.transform = .identity
        if let drawing = drawing?(), !selection.isEmpty {
            ghost.image = LassoSelection.selected(drawing, selection).paperImage(from: rect, scale: max(1, min(3, screenScale * (window?.screen.scale ?? 2))))
            ghost.frame = rect; ghost.isHidden = false
        } else {
            ghost.isHidden = true
        }
    }
    private func updateTransform(to p: CGPoint) {
        switch mode {
        case .none: return
        case .move(let origin):
            let t = CGAffineTransform(translationX: p.x - origin.x, y: p.y - origin.y)
            ghost.transform = t
            CATransaction.begin(); CATransaction.setDisableActions(true); loop.setAffineTransform(t); CATransaction.commit()
        case .scale(let center, let startDistance, _):
            let dist = max(4, hypot(p.x - center.x, p.y - center.y))
            let s = max(0.15, min(6, dist / max(10, startDistance)))
            mode = .scale(center: center, startDistance: startDistance, current: s)
            let t = CGAffineTransform(translationX: -center.x, y: -center.y)
                .concatenating(CGAffineTransform(scaleX: s, y: s))
                .concatenating(CGAffineTransform(translationX: center.x, y: center.y))
            applyGhostTransform(t, scale: s, angle: 0)
        case .rotate(let center, let startAngle, _):
            var angle = atan2(p.y - center.y, p.x - center.x) - startAngle
            let quarter = (angle / (.pi / 2)).rounded() * (.pi / 2)
            if abs(angle - quarter) < 0.05 { angle = quarter }
            mode = .rotate(center: center, startAngle: startAngle, current: angle)
            let t = CGAffineTransform(translationX: -center.x, y: -center.y)
                .concatenating(CGAffineTransform(rotationAngle: angle))
                .concatenating(CGAffineTransform(translationX: center.x, y: center.y))
            applyGhostTransform(t, scale: 1, angle: angle)
        }
    }
    private func applyGhostTransform(_ pageTransform: CGAffineTransform, scale: CGFloat, angle: CGFloat) {
        ghost.transform = CGAffineTransform(rotationAngle: angle).scaledBy(x: scale, y: scale)
        CATransaction.begin(); CATransaction.setDisableActions(true)
        if let base = selectionPath {
            var copyT = pageTransform
            loop.path = base.copy(using: &copyT)
        }
        CATransaction.commit()
    }
    private func applyTransform(offset: CGPoint? = nil, center: CGPoint? = nil, scale: CGFloat = 1, angle: CGFloat = 0) {
        let t: CGAffineTransform
        if let offset {
            t = CGAffineTransform(translationX: offset.x, y: offset.y)
        } else if let center {
            t = CGAffineTransform(translationX: -center.x, y: -center.y)
                .concatenating(CGAffineTransform(rotationAngle: angle))
                .concatenating(CGAffineTransform(scaleX: scale, y: scale))
                .concatenating(CGAffineTransform(translationX: center.x, y: center.y))
        } else { return }

        beginUndoGroup?()
        if let drawing = drawing?(), !selection.isEmpty {
            commit?(LassoSelection.transformed(drawing, selection, transform: t))
        }
        if var texts = textsProvider?(), !selectedTexts.isEmpty {
            for i in selectedTexts where texts.indices.contains(i) {
                if let offset {
                    texts[i].x += Double(offset.x); texts[i].y += Double(offset.y)
                } else if let center {
                    let oldCenter = CGPoint(x: texts[i].x + texts[i].width / 2, y: texts[i].y + texts[i].height / 2)
                    let newCenter = oldCenter.applying(t)
                    texts[i].width = max(40, texts[i].width * Double(scale))
                    texts[i].height = max(32, texts[i].height * Double(scale))
                    texts[i].x = Double(newCenter.x) - texts[i].width / 2
                    texts[i].y = Double(newCenter.y) - texts[i].height / 2
                    if abs(scale - 1) > 0.01 {
                        let fs = texts[i].fontSize ?? Double(texts[i].effectiveFontSize)
                        texts[i].fontSize = max(8, min(96, fs * Double(scale)))
                    }
                    _ = center
                }
            }
            commitTexts?(texts)
        }
        if var images = imagesProvider?(), !selectedImages.isEmpty {
            for i in selectedImages where images.indices.contains(i) {
                if let offset {
                    images[i].x += Double(offset.x); images[i].y += Double(offset.y)
                } else {
                    let newCenter = images[i].center.applying(t)
                    images[i].width = max(24, images[i].width * Double(scale))
                    images[i].height = max(24, images[i].height * Double(scale))
                    images[i].x = Double(newCenter.x) - images[i].width / 2
                    images[i].y = Double(newCenter.y) - images[i].height / 2
                    images[i].rotation += Double(angle)
                }
            }
            commitImages?(images)
        }
        if let shapes = shapesProvider?(), !selectedShapes.isEmpty {
            commitShapes?(LassoSelection.transformedShapes(shapes, selected: selectedShapes, by: t))
        }
        endUndoGroup?()

        var copyT = t
        selectionPath = selectionPath?.copy(using: &copyT)
    }
    private func endTransform(at p: CGPoint) {
        let active = mode
        mode = .none; ghost.isHidden = true; ghost.transform = .identity
        CATransaction.begin(); CATransaction.setDisableActions(true); loop.setAffineTransform(.identity); CATransaction.commit()
        switch active {
        case .move(let origin):
            let offset = CGPoint(x: p.x - origin.x, y: p.y - origin.y)
            if hypot(offset.x, offset.y) > 0.5 { applyTransform(offset: offset) }
        case .scale(let center, _, let s):
            if abs(s - 1) > 0.01 { applyTransform(center: center, scale: s, angle: 0) }
        case .rotate(let center, _, let angle):
            if abs(angle) > 0.005 { applyTransform(center: center, scale: 1, angle: angle) }
        case .none: break
        }
        CATransaction.begin(); CATransaction.setDisableActions(true); loop.path = selectionPath; CATransaction.commit()
        updateHandles(visible: true)
        showMenu()
    }
    private func cancelTransform() {
        mode = .none; ghost.isHidden = true; ghost.transform = .identity
        CATransaction.begin(); CATransaction.setDisableActions(true); loop.setAffineTransform(.identity); loop.path = selectionPath; CATransaction.commit()
        updateHandles(visible: true)
        showMenu()
    }
    override func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
        if gestureRecognizer === pan || gestureRecognizer === tap {
            if !menuBackground.isHidden && menuBackground.bounds.contains(gestureRecognizer.location(in: menuBackground)) { return false }
            if !pasteBackground.isHidden && pasteBackground.bounds.contains(gestureRecognizer.location(in: pasteBackground)) { return false }
        }
        return true
    }

    // MARK: Actions

    func pasteFromClipboard(at point: CGPoint? = nil) {
        guard let bundle = LassoSelection.clipboardBundle() else { return }
        insertClip(bundle, at: point)
    }
    func insertClip(_ source: LassoClipboardBundle, at point: CGPoint? = nil) {
        var bundle = source
        if !bundle.images.isEmpty {
            guard let assetDirectory else { return }
            do { try bundle.installAssets(in: assetDirectory) }
            catch { clipError?(error.localizedDescription); return }
        }
        let target: CGPoint
        if let point {
            target = point
        } else if let window {
            let mid = convert(CGPoint(x: window.bounds.midX, y: window.bounds.midY), from: window)
            target = bounds.contains(mid) ? mid : CGPoint(x: bounds.midX, y: bounds.midY)
        } else {
            target = CGPoint(x: bounds.midX, y: bounds.midY)
        }

        // Compute combined source bounds so mixed bundles keep their relative layout on paste.
        var sourceBounds = CGRect.null
        let clipDrawing = bundle.drawingData.flatMap { try? PKDrawing(data: $0) }
        if let d = clipDrawing, !d.strokes.isEmpty { sourceBounds = sourceBounds.union(d.bounds) }
        for t in bundle.texts { sourceBounds = sourceBounds.union(CGRect(x: t.x, y: t.y, width: t.width, height: t.height)) }
        for img in bundle.images { sourceBounds = sourceBounds.union(img.rect) }
        for s in bundle.shapes { sourceBounds = sourceBounds.union(s.bounds) }
        let offset = (sourceBounds.isNull || sourceBounds.isEmpty) ? CGPoint.zero : CGPoint(x: target.x - sourceBounds.midX, y: target.y - sourceBounds.midY)

        var newStrokes = IndexSet(), newTexts = IndexSet(), newImages = IndexSet(), newShapes = IndexSet()
        beginUndoGroup?()
        if let drawing = drawing?(), let clip = clipDrawing, !clip.strokes.isEmpty {
            let moved = LassoSelection.translated(clip, IndexSet(integersIn: 0..<clip.strokes.count), by: offset).strokes
            let startIdx = drawing.strokes.count
            commit?(PKDrawing(strokes: drawing.strokes + moved))
            newStrokes = IndexSet(integersIn: startIdx..<(startIdx + moved.count))
        }
        if let existingTexts = textsProvider?(), !bundle.texts.isEmpty {
            let moved = bundle.texts.map { t -> TextBox in var c = t; c.x += Double(offset.x); c.y += Double(offset.y); return c }
            let startIdx = existingTexts.count
            commitTexts?(existingTexts + moved)
            newTexts = IndexSet(integersIn: startIdx..<(startIdx + moved.count))
        }
        if let existingImages = imagesProvider?(), !bundle.images.isEmpty {
            let moved = bundle.images.map { img -> PageImage in var c = img; c.id = UUID().uuidString; c.x += Double(offset.x); c.y += Double(offset.y); return c }
            let startIdx = existingImages.count
            commitImages?(existingImages + moved)
            newImages = IndexSet(integersIn: startIdx..<(startIdx + moved.count))
        }
        if let existingShapes = shapesProvider?(), !bundle.shapes.isEmpty {
            let moved = ShapeCopies.make(bundle.shapes, offset: offset)
            let startIdx = existingShapes.count
            commitShapes?(existingShapes + moved)
            newShapes = IndexSet(integersIn: startIdx..<(startIdx + moved.count))
        }
        endUndoGroup?()

        guard !newStrokes.isEmpty || !newTexts.isEmpty || !newImages.isEmpty || !newShapes.isEmpty else { return }
        selection = newStrokes; selectedTexts = newTexts; selectedImages = newImages; selectedShapes = newShapes
        let box = rawSelectionBounds().insetBy(dx: -4, dy: -4)
        hideMenu(animated: false)
        select(strokes: newStrokes, texts: newTexts, images: newImages, shapes: newShapes, outline: CGPath(rect: box, transform: nil))
    }

    private func rotateSelection(by angle: CGFloat) {
        let box = rawSelectionBounds()
        guard hasSelection, !box.isNull else { return }
        applyTransform(center: CGPoint(x: box.midX, y: box.midY), scale: 1, angle: angle)
        CATransaction.begin(); CATransaction.setDisableActions(true); loop.path = selectionPath; CATransaction.commit()
        updateHandles(visible: true)
        placeMenu()
    }

    private func setShapeGrouping(_ grouped: Bool) {
        guard let shapes = shapesProvider?() else { return }
        let changed = ShapeGroups.changing(shapes, indices: selectedShapes, grouped: grouped)
        if changed != shapes { commitShapes?(changed) }
    }

    @discardableResult private func copySelection() -> Bool {
        guard hasSelection else { return false }
        var bundle = LassoClipboardBundle()
        if let drawing = drawing?(), !selection.isEmpty {
            let picked = LassoSelection.selected(drawing, selection)
            let data = picked.dataRepresentation()
            bundle.drawingData = data
        }
        if let texts = textsProvider?(), !selectedTexts.isEmpty {
            bundle.texts = selectedTexts.compactMap { texts.indices.contains($0) ? texts[$0] : nil }
        }
        if let images = imagesProvider?(), !selectedImages.isEmpty {
            bundle.images = selectedImages.compactMap { images.indices.contains($0) ? images[$0] : nil }
        }
        if let shapes = shapesProvider?(), !selectedShapes.isEmpty {
            bundle.shapes = selectedShapes.compactMap { shapes.indices.contains($0) ? shapes[$0] : nil }
        }
        if !bundle.images.isEmpty {
            guard let assetDirectory else { return false }
            do { try bundle.collectAssets(in: assetDirectory) }
            catch { clipError?(error.localizedDescription); return false }
        }
        guard !bundle.isEmpty, let encoded = try? JSONEncoder().encode(bundle) else { return false }
        var item: [String: Any] = [LassoSelection.bundlePasteboardType: encoded]
        if let ink = bundle.drawingData { item[LassoSelection.pasteboardType] = ink }
        UIPasteboard.general.setItems([item])
        rememberClip?(bundle)
        hideMenu()
        return true
    }
    /// Renders everything that is selected (images, shapes, ink, text) into one transparent image.
    private func renderSelectionImage() -> UIImage? {
        let rect = rawSelectionBounds()
        guard hasSelection, !rect.isNull, rect.width > 0, rect.height > 0 else { return nil }
        let format = UIGraphicsImageRendererFormat(); format.scale = 2; format.opaque = false
        return UIGraphicsImageRenderer(size: rect.size, format: format).image { ctx in
            let c = ctx.cgContext
            c.translateBy(x: -rect.minX, y: -rect.minY)
            if let images = imagesProvider?(), !selectedImages.isEmpty, let directory = assetDirectory {
                PageImageDisk.draw(selectedImages.compactMap { images.indices.contains($0) ? images[$0] : nil }, directory: directory, in: c)
            }
            if let shapes = shapesProvider?(), !selectedShapes.isEmpty {
                for i in selectedShapes where shapes.indices.contains(i) { shapes[i].draw(in: c) }
            }
            if let drawing = drawing?(), !selection.isEmpty {
                LassoSelection.selected(drawing, selection).paperImage(from: rect, scale: 2).draw(in: rect)
            }
            if let texts = textsProvider?(), !selectedTexts.isEmpty {
                for i in selectedTexts where texts.indices.contains(i) { texts[i].draw(in: c, paperColor: nil) }
            }
        }
    }
    /// Plays the lecture recording from the moment the selected ink was written (see `LectureTimeline`).
    private func playLectureAudio() {
        guard let drawing = drawing?(), !selection.isEmpty else { return }
        let strokes = selection.compactMap { drawing.strokes.indices.contains($0) ? drawing.strokes[$0] : nil }
        LectureReplay.play(strokes: strokes)
        hideMenu()
    }
    private func copyAsImage() {
        guard let img = renderSelectionImage() else { return }
        UIPasteboard.general.image = img
        hideMenu()
    }
    /// "Teilen": the selection as a PNG file in the system share sheet.
    private func shareSelection() {
        guard let img = renderSelectionImage(), let url = LassoSelection.writePNG(img) else { return }
        let sheet = UIActivityViewController(activityItems: [url], applicationActivities: nil)
        sheet.completionWithItemsHandler = { _, _, _, _ in try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
        if let popover = sheet.popoverPresentationController {
            popover.sourceView = self
            let anchor = selectionBounds()
            popover.sourceRect = anchor.isNull ? CGRect(x: bounds.midX, y: bounds.midY, width: 1, height: 1) : anchor
        }
        var top = window?.rootViewController
        while let presented = top?.presentedViewController { top = presented }
        top?.present(sheet, animated: true)
        hideMenu()
    }
    private func recolor(_ hex: String) {
        guard hasSelection else { return }
        beginUndoGroup?()
        if let drawing = drawing?(), !selection.isEmpty {
            commit?(LassoSelection.recolored(drawing, selection, color: UIColor(hex: hex)))
        }
        if var texts = textsProvider?(), !selectedTexts.isEmpty {
            for i in selectedTexts where texts.indices.contains(i) {
                texts[i].textColor = hex
            }
            commitTexts?(texts)
        }
        if var shapes = shapesProvider?(), !selectedShapes.isEmpty {
            for i in selectedShapes where shapes.indices.contains(i) {
                shapes[i].strokeColor = hex
                if shapes[i].fillColor != nil { shapes[i].fillColor = hex }
            }
            commitShapes?(shapes)
        }
        endUndoGroup?()
    }
    private func cut() { if copySelection() { delete() } }
    private func delete() {
        guard hasSelection else { return }
        beginUndoGroup?()
        if let drawing = drawing?(), !selection.isEmpty {
            commit?(LassoSelection.removing(drawing, selection))
        }
        if let texts = textsProvider?(), !selectedTexts.isEmpty {
            commitTexts?(texts.enumerated().filter { !selectedTexts.contains($0.offset) }.map(\.element))
        }
        if let images = imagesProvider?(), !selectedImages.isEmpty {
            commitImages?(images.enumerated().filter { !selectedImages.contains($0.offset) }.map(\.element))
        }
        if let shapes = shapesProvider?(), !selectedShapes.isEmpty {
            commitShapes?(shapes.enumerated().filter { !selectedShapes.contains($0.offset) }.map(\.element))
        }
        endUndoGroup?()
        clearSelection()
    }
    private func duplicate() {
        guard hasSelection else { return }
        var newStrokes = IndexSet(), newTexts = IndexSet(), newImages = IndexSet(), newShapes = IndexSet()
        let delta = CGPoint(x: 20, y: 20)
        beginUndoGroup?()
        if let drawing = drawing?(), !selection.isEmpty {
            let (next, copies) = LassoSelection.duplicated(drawing, selection, offset: delta)
            commit?(next); newStrokes = copies
        }
        if let texts = textsProvider?(), !selectedTexts.isEmpty {
            let copies = selectedTexts.compactMap { i -> TextBox? in
                guard texts.indices.contains(i) else { return nil }
                var c = texts[i]; c.x += Double(delta.x); c.y += Double(delta.y); return c
            }
            let startIdx = texts.count
            commitTexts?(texts + copies)
            newTexts = IndexSet(integersIn: startIdx..<(startIdx + copies.count))
        }
        if let images = imagesProvider?(), !selectedImages.isEmpty {
            let copies = selectedImages.compactMap { i -> PageImage? in
                guard images.indices.contains(i) else { return nil }
                var c = images[i]; c.id = UUID().uuidString; c.x += Double(delta.x); c.y += Double(delta.y); return c
            }
            let startIdx = images.count
            commitImages?(images + copies)
            newImages = IndexSet(integersIn: startIdx..<(startIdx + copies.count))
        }
        if let shapes = shapesProvider?(), !selectedShapes.isEmpty {
            let picked = selectedShapes.compactMap { shapes.indices.contains($0) ? shapes[$0] : nil }
            let copies = ShapeCopies.make(picked, offset: delta)
            let startIdx = shapes.count
            commitShapes?(shapes + copies)
            newShapes = IndexSet(integersIn: startIdx..<(startIdx + copies.count))
        }
        endUndoGroup?()

        var move = CGAffineTransform(translationX: delta.x, y: delta.y)
        let outline = selectionPath?.copy(using: &move) ?? CGPath(rect: rawSelectionBounds(), transform: nil)
        hideMenu(animated: false)
        select(strokes: newStrokes, texts: newTexts, images: newImages, shapes: newShapes, outline: outline)
    }
}
