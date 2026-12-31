import UIKit
import ImageIO

/// Editable image placed directly onto a notebook page.
struct PageImage: Identifiable, Codable, Equatable {
    var id = UUID().uuidString
    var file: String
    var x: Double
    var y: Double
    var width: Double
    var height: Double
    var rotation: Double = 0
    /// Normalized crop rectangle inside the source image ([0, 1] x [0, 1]).
    var cropX: Double = 0
    var cropY: Double = 0
    var cropW: Double = 1
    var cropH: Double = 1

    enum CodingKeys: String, CodingKey { case id, file, x, y, width, height, rotation, cropX, cropY, cropW, cropH }

    init(id: String = UUID().uuidString, file: String, x: Double, y: Double, width: Double, height: Double, rotation: Double = 0, cropX: Double = 0, cropY: Double = 0, cropW: Double = 1, cropH: Double = 1) {
        self.id = id; self.file = file; self.x = x; self.y = y; self.width = width; self.height = height
        self.rotation = rotation; self.cropX = cropX; self.cropY = cropY; self.cropW = cropW; self.cropH = cropH
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decodeIfPresent(String.self, forKey: .id) ?? UUID().uuidString
        file = try c.decode(String.self, forKey: .file)
        x = try c.decode(Double.self, forKey: .x)
        y = try c.decode(Double.self, forKey: .y)
        width = try c.decode(Double.self, forKey: .width)
        height = try c.decode(Double.self, forKey: .height)
        rotation = try c.decodeIfPresent(Double.self, forKey: .rotation) ?? 0
        cropX = try c.decodeIfPresent(Double.self, forKey: .cropX) ?? 0
        cropY = try c.decodeIfPresent(Double.self, forKey: .cropY) ?? 0
        cropW = try c.decodeIfPresent(Double.self, forKey: .cropW) ?? 1
        cropH = try c.decodeIfPresent(Double.self, forKey: .cropH) ?? 1
    }

    var rect: CGRect { CGRect(x: x, y: y, width: max(20, width), height: max(20, height)) }
    var center: CGPoint { CGPoint(x: x + width / 2, y: y + height / 2) }

    var normalizedCrop: CGRect {
        let cx = max(0, min(0.95, cropX))
        let cy = max(0, min(0.95, cropY))
        let cw = max(0.05, min(1 - cx, cropW))
        let ch = max(0.05, min(1 - cy, cropH))
        return CGRect(x: cx, y: cy, width: cw, height: ch)
    }

    var isCropped: Bool {
        let r = normalizedCrop
        return r.minX > 0.001 || r.minY > 0.001 || r.width < 0.999 || r.height < 0.999
    }

    func croppedImage(from source: UIImage) -> UIImage {
        let crop = normalizedCrop
        guard isCropped, let cg = source.cgImage else { return source }
        let pixelRect = CGRect(
            x: (crop.minX * CGFloat(cg.width)).rounded(),
            y: (crop.minY * CGFloat(cg.height)).rounded(),
            width: max(1, (crop.width * CGFloat(cg.width)).rounded()),
            height: max(1, (crop.height * CGFloat(cg.height)).rounded())
        ).intersection(CGRect(x: 0, y: 0, width: cg.width, height: cg.height))
        guard !pixelRect.isEmpty, let sub = cg.cropping(to: pixelRect) else { return source }
        return UIImage(cgImage: sub, scale: source.scale, orientation: source.imageOrientation)
    }

    /// Applies a normalized sub-crop in the currently displayed image space while keeping the cropped area anchored on the page.
    mutating func applySubCrop(_ sub: CGRect) {
        let rx = max(0, min(0.95, Double(sub.minX)))
        let ry = max(0, min(0.95, Double(sub.minY)))
        let rw = max(0.05, min(1 - rx, Double(sub.width)))
        let rh = max(0.05, min(1 - ry, Double(sub.height)))
        let current = normalizedCrop
        cropX = Double(current.minX) + rx * Double(current.width)
        cropY = Double(current.minY) + ry * Double(current.height)
        cropW = rw * Double(current.width)
        cropH = rh * Double(current.height)
        let oldCenter = center
        let localDx = (rx + rw / 2 - 0.5) * width
        let localDy = (ry + rh / 2 - 0.5) * height
        let c = cos(rotation), s = sin(rotation)
        let newCenterX = Double(oldCenter.x) + localDx * c - localDy * s
        let newCenterY = Double(oldCenter.y) + localDx * s + localDy * c
        width = max(24, width * rw)
        height = max(24, height * rh)
        x = newCenterX - width / 2
        y = newCenterY - height / 2
    }

    mutating func resetCrop() {
        let current = normalizedCrop
        guard isCropped, current.width > 0.01, current.height > 0.01 else { return }
        let oldCenter = center
        let newWidth = width / Double(current.width)
        let newHeight = height / Double(current.height)
        let localDx = (0.5 - Double(current.midX)) * newWidth
        let localDy = (0.5 - Double(current.midY)) * newHeight
        let c = cos(rotation), s = sin(rotation)
        let newCenterX = Double(oldCenter.x) + localDx * c - localDy * s
        let newCenterY = Double(oldCenter.y) + localDx * s + localDy * c
        width = newWidth; height = newHeight
        x = newCenterX - width / 2; y = newCenterY - height / 2
        cropX = 0; cropY = 0; cropW = 1; cropH = 1
    }

    func contains(point: CGPoint, padding: CGFloat = 6) -> Bool {
        let dx = point.x - center.x, dy = point.y - center.y
        let c = cos(-CGFloat(rotation)), s = sin(-CGFloat(rotation))
        let lx = dx * c - dy * s, ly = dx * s + dy * c
        return abs(lx) <= CGFloat(width) / 2 + padding && abs(ly) <= CGFloat(height) / 2 + padding
    }
}

enum PageImageDisk {
    static func invalidateRestoredFiles() { cache.removeAllObjects() }
    private static let cache: NSCache<NSString, UIImage> = {
        let c = NSCache<NSString, UIImage>()
        c.countLimit = 48
        c.totalCostLimit = 64 * 1024 * 1024
        return c
    }()

    static func url(_ directory: URL, _ pageID: String) -> URL {
        directory.appendingPathComponent(pageID + ".images.json")
    }

    static func load(_ directory: URL, _ pageID: String) throws -> [PageImage] {
        let file = url(directory, pageID)
        guard FileManager.default.fileExists(atPath: file.path) else { return [] }
        return try JSONDecoder().decode([PageImage].self, from: Data(contentsOf: file))
    }

    static func save(_ images: [PageImage], directory: URL, pageID: String) throws {
        try JSONEncoder().encode(images).write(to: url(directory, pageID), options: .atomic)
    }

    static func normalize(_ image: UIImage, maxPixels: CGFloat = 2400) -> UIImage {
        let rawSize = CGSize(width: image.size.width * image.scale, height: image.size.height * image.scale)
        guard rawSize.width > 0, rawSize.height > 0 else { return image }
        let longest = max(rawSize.width, rawSize.height)
        let ratio = longest > maxPixels ? maxPixels / longest : 1
        let target = CGSize(width: max(1, (rawSize.width * ratio).rounded()), height: max(1, (rawSize.height * ratio).rounded()))
        if image.imageOrientation == .up, ratio == 1, image.scale == 1, image.cgImage != nil { return image }
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = false
        return UIGraphicsImageRenderer(size: target, format: format).image { _ in
            image.draw(in: CGRect(origin: .zero, size: target))
        }
    }

    private static func hasAlpha(_ image: UIImage) -> Bool {
        guard let alpha = image.cgImage?.alphaInfo else { return false }
        switch alpha {
        case .first, .last, .premultipliedFirst, .premultipliedLast, .alphaOnly: return true
        default: return false
        }
    }

    static func writeAsset(_ image: UIImage, directory: URL, id: String = UUID().uuidString) throws -> String {
        let normalized = normalize(image)
        let usePNG = hasAlpha(normalized)
        let ext = usePNG ? "png" : "jpg"
        let filename = "img-\(id).\(ext)"
        let data: Data? = usePNG ? normalized.pngData() : normalized.jpegData(compressionQuality: 0.88)
        guard let data else { throw NotebookError.invalid("Bilddaten konnten nicht kodiert werden.") }
        let target = directory.appendingPathComponent(filename)
        try data.write(to: target, options: .atomic)
        let cost = Int(normalized.size.width * normalized.size.height * 4)
        cache.setObject(normalized, forKey: target.standardizedFileURL.path as NSString, cost: max(1024, cost))
        return filename
    }

    static func loadAsset(_ file: String, directory: URL) -> UIImage? {
        guard !file.contains("/"), !file.isEmpty else { return nil }
        let target = directory.appendingPathComponent(file)
        let key = target.standardizedFileURL.path as NSString
        if let hit = cache.object(forKey: key) { return hit }
        guard let data = try? Data(contentsOf: target) else { return nil }
        let loaded: UIImage?
        if let source = CGImageSourceCreateWithData(data as CFData, nil),
           let cg = CGImageSourceCreateThumbnailAtIndex(source, 0, [
               kCGImageSourceCreateThumbnailFromImageAlways: true,
               kCGImageSourceThumbnailMaxPixelSize: 2400,
               kCGImageSourceCreateThumbnailWithTransform: true
           ] as CFDictionary) {
            loaded = UIImage(cgImage: cg)
        } else {
            loaded = UIImage(data: data)
        }
        if let loaded {
            let cost = (loaded.cgImage.map { $0.bytesPerRow * $0.height }) ?? Int(loaded.size.width * loaded.size.height * 4)
            cache.setObject(loaded, forKey: key, cost: max(1024, cost))
        }
        return loaded
    }

    static func draw(_ images: [PageImage], directory: URL, in c: CGContext) {
        for item in images {
            guard let source = loadAsset(item.file, directory: directory) else { continue }
            let rendered = item.croppedImage(from: source)
            c.saveGState()
            c.translateBy(x: CGFloat(item.x + item.width / 2), y: CGFloat(item.y + item.height / 2))
            c.rotate(by: CGFloat(item.rotation))
            UIGraphicsPushContext(c)
            rendered.draw(in: CGRect(x: -CGFloat(item.width) / 2, y: -CGFloat(item.height) / 2, width: CGFloat(item.width), height: CGFloat(item.height)))
            UIGraphicsPopContext()
            c.restoreGState()
        }
    }
}

/// Passive image layer sitting below PencilKit ink so handwriting draws on top of placed images.
final class PageImageLayerView: UIView {
    private var views: [String: UIImageView] = [:]

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .clear
        isOpaque = false
        isUserInteractionEnabled = false
    }
    required init?(coder: NSCoder) { nil }

    func sync(_ items: [PageImage], directory: URL, hiddenID: String? = nil) {
        let ids = Set(items.map(\.id))
        for key in Array(views.keys) where !ids.contains(key) {
            views.removeValue(forKey: key)?.removeFromSuperview()
        }
        for item in items {
            let imageView = views[item.id] ?? {
                let v = UIImageView()
                v.contentMode = .scaleToFill
                v.clipsToBounds = true
                self.addSubview(v)
                self.views[item.id] = v
                return v
            }()
            if let source = PageImageDisk.loadAsset(item.file, directory: directory) {
                imageView.image = item.croppedImage(from: source)
            }
            imageView.transform = .identity
            imageView.bounds = CGRect(origin: .zero, size: CGSize(width: max(20, item.width), height: max(20, item.height)))
            imageView.center = item.center
            imageView.transform = CGAffineTransform(rotationAngle: CGFloat(item.rotation))
            imageView.isHidden = item.id == hiddenID
            bringSubviewToFront(imageView)
        }
    }
}

/// Interactive selection, move, resize, rotate, and crop overlay for on-page images.
final class PageImageOverlayView: UIView, UIGestureRecognizerDelegate {
    private static let accent = UIColor(red: 0.25, green: 0.56, blue: 0.97, alpha: 1)

    var directory: URL
    var itemsProvider: (() -> [PageImage])?
    var onCommit: (([PageImage], [PageImage]) -> Void)?
    var onSelectionChange: ((String?) -> Void)?
    var onInteraction: ((Bool) -> Void)?
    var tapSelectEnabled = false

    private(set) var selectedID: String? { didSet { if oldValue != selectedID { onSelectionChange?(selectedID) } } }
    private var activeImage: PageImage?
    private var snapshotBeforeEdit: [PageImage]?
    private var cropping = false
    private var cropRect = CGRect(x: 0, y: 0, width: 1, height: 1)

    private let previewView = UIImageView()
    private let borderLayer = CAShapeLayer()
    private let cropMaskLayer = CAShapeLayer()
    private let cropBorderLayer = CAShapeLayer()
    private let rotateStemLayer = CAShapeLayer()
    private var handleLayers: [CALayer] = []
    private let rotateHandleLayer = CALayer()
    private let menuBackground = UIView()
    private let menuStack = UIStackView()
    private let cropBarBackground = UIView()
    private let cropBarStack = UIStackView()

    private enum DragMode {
        case none
        case move(origin: CGPoint, initialX: Double, initialY: Double)
        case resize(corner: Int, oppositeLocal: CGPoint, initial: PageImage)
        case rotate(center: CGPoint, startAngle: CGFloat, initialRotation: Double)
        case cropHandle(corner: Int, initialCrop: CGRect)
        case cropMove(originLocal: CGPoint, initialCrop: CGRect)
    }
    private var dragMode: DragMode = .none

    private let pan = UIPanGestureRecognizer()
    private let tap = UITapGestureRecognizer()

    init(directory: URL) {
        self.directory = directory
        super.init(frame: .zero)
        backgroundColor = .clear
        isOpaque = false

        previewView.contentMode = .scaleToFill
        previewView.clipsToBounds = true
        previewView.isHidden = true
        addSubview(previewView)

        borderLayer.strokeColor = Self.accent.cgColor
        borderLayer.fillColor = nil
        borderLayer.lineWidth = 1.5
        layer.addSublayer(borderLayer)

        cropMaskLayer.fillColor = UIColor.black.withAlphaComponent(0.45).cgColor
        cropMaskLayer.fillRule = .evenOdd
        cropMaskLayer.isHidden = true
        layer.addSublayer(cropMaskLayer)

        cropBorderLayer.strokeColor = UIColor.white.cgColor
        cropBorderLayer.fillColor = nil
        cropBorderLayer.lineWidth = 1.5
        cropBorderLayer.isHidden = true
        layer.addSublayer(cropBorderLayer)

        rotateStemLayer.strokeColor = Self.accent.cgColor
        rotateStemLayer.fillColor = nil
        rotateStemLayer.lineWidth = 1.5
        layer.addSublayer(rotateStemLayer)

        for _ in 0..<4 {
            let dot = CALayer()
            dot.backgroundColor = UIColor.white.cgColor
            dot.borderColor = Self.accent.cgColor
            dot.borderWidth = 2
            dot.isHidden = true
            layer.addSublayer(dot)
            handleLayers.append(dot)
        }

        rotateHandleLayer.backgroundColor = UIColor.white.cgColor
        rotateHandleLayer.borderColor = Self.accent.cgColor
        rotateHandleLayer.borderWidth = 2
        rotateHandleLayer.isHidden = true
        layer.addSublayer(rotateHandleLayer)

        buildMenus()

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

    override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? {
        guard !isHidden, isUserInteractionEnabled else { return nil }
        if !menuBackground.isHidden, menuBackground.alpha > 0.01,
           let hit = menuBackground.hitTest(convert(point, to: menuBackground), with: event) { return hit }
        if !cropBarBackground.isHidden, cropBarBackground.alpha > 0.01,
           let hit = cropBarBackground.hitTest(convert(point, to: cropBarBackground), with: event) { return hit }
        if selectedID != nil { return self }
        if tapSelectEnabled, let items = itemsProvider?(), items.contains(where: { $0.contains(point: point) }) {
            return self
        }
        return nil
    }

    func select(_ id: String?) {
        cropping = false
        dragMode = .none
        let appearing = id != nil && id != selectedID
        selectedID = id
        if let id, let found = itemsProvider?().first(where: { $0.id == id }) {
            activeImage = found
            refreshVisuals()
            showMenu()
            if appearing { ChromeMotion.appear([borderLayer, rotateStemLayer, rotateHandleLayer] + handleLayers, views: [menuBackground]) }
        } else {
            activeImage = nil
            hideChrome()
        }
    }

    func refreshIfSelected() {
        guard let id = selectedID else { hideChrome(); return }
        if let found = itemsProvider?().first(where: { $0.id == id }) {
            activeImage = found
            refreshVisuals()
            if cropping { showCropBar() } else { showMenu() }
        } else {
            select(nil)
        }
    }

    func clearSelection() {
        guard selectedID != nil else { return }
        select(nil)
    }

    // MARK: Menus

    private func buildMenus() {
        func stylePill(_ bg: UIView, _ stack: UIStackView) {
            bg.backgroundColor = .white
            bg.layer.cornerRadius = 16
            bg.layer.shadowColor = UIColor.black.cgColor
            bg.layer.shadowOpacity = 0.16
            bg.layer.shadowRadius = 10
            bg.layer.shadowOffset = CGSize(width: 0, height: 3)
            bg.isHidden = true
            stack.axis = .horizontal
            stack.spacing = 2
            stack.alignment = .center
            stack.translatesAutoresizingMaskIntoConstraints = false
            bg.addSubview(stack)
            NSLayoutConstraint.activate([
                stack.leadingAnchor.constraint(equalTo: bg.leadingAnchor, constant: 6),
                stack.trailingAnchor.constraint(equalTo: bg.trailingAnchor, constant: -6),
                stack.topAnchor.constraint(equalTo: bg.topAnchor),
                stack.bottomAnchor.constraint(equalTo: bg.bottomAnchor)
            ])
            addSubview(bg)
        }
        stylePill(menuBackground, menuStack)
        menuStack.addArrangedSubview(iconButton("crop", "Zuschneiden") { [weak self] in self?.beginCrop() })
        menuStack.addArrangedSubview(iconButton("rotate.right", "90° drehen") { [weak self] in self?.rotateQuarterTurn() })
        menuStack.addArrangedSubview(iconButton("plus.square.on.square", "Duplizieren") { [weak self] in self?.duplicateSelected() })
        menuStack.addArrangedSubview(iconButton("trash", "Löschen", tint: UIColor(red: 0.89, green: 0.27, blue: 0.27, alpha: 1)) { [weak self] in self?.deleteSelected() })
        menuStack.addArrangedSubview(iconButton("checkmark", "Fertig", tint: Self.accent) { [weak self] in self?.clearSelection() })

        stylePill(cropBarBackground, cropBarStack)
        cropBarStack.addArrangedSubview(textButton("Abbrechen", tint: UIColor(white: 0.35, alpha: 1)) { [weak self] in self?.cancelCrop() })
        cropBarStack.addArrangedSubview(textButton("Zurücksetzen", tint: UIColor(white: 0.35, alpha: 1)) { [weak self] in self?.resetCrop() })
        cropBarStack.addArrangedSubview(textButton("Anwenden", tint: Self.accent, bold: true) { [weak self] in self?.commitCrop() })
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

    private func textButton(_ title: String, tint: UIColor, bold: Bool = false, action: @escaping () -> Void) -> UIButton {
        var config = UIButton.Configuration.plain()
        config.title = title
        config.baseForegroundColor = tint
        config.contentInsets = NSDirectionalEdgeInsets(top: 6, leading: 8, bottom: 6, trailing: 8)
        let font = UIFont.systemFont(ofSize: 13, weight: bold ? .semibold : .regular)
        config.titleTextAttributesTransformer = UIConfigurationTextAttributesTransformer { incoming in
            var outgoing = incoming
            outgoing.font = font
            return outgoing
        }
        let b = UIButton(configuration: config, primaryAction: UIAction { _ in action() })
        b.heightAnchor.constraint(equalToConstant: 34).isActive = true
        return b
    }

    private func placePill(_ pill: UIView, above image: PageImage) {
        let scale = screenScale
        pill.transform = .identity
        let size = pill.systemLayoutSizeFitting(UIView.layoutFittingCompressedSize)
        pill.bounds = CGRect(origin: .zero, size: CGSize(width: max(size.width, 80), height: 34))
        let box = transformedCorners(of: image).reduce(CGRect.null) { $0.union(CGRect(origin: $1, size: .zero)) }
        let gap = 34 / scale, half = 17 / scale
        let above = box.minY - gap - half
        let y = above > half ? above : box.maxY + 14 / scale + half
        pill.center = CGPoint(x: min(max(box.midX, 20), max(20, bounds.width - 20)), y: y)
        pill.transform = CGAffineTransform(scaleX: 1 / scale, y: 1 / scale)
    }

    private func showMenu() {
        cropBarBackground.isHidden = true
        guard let image = activeImage else { menuBackground.isHidden = true; return }
        placePill(menuBackground, above: image)
        menuBackground.alpha = 1
        menuBackground.isHidden = false
    }

    private func showCropBar() {
        menuBackground.isHidden = true
        guard let image = activeImage else { cropBarBackground.isHidden = true; return }
        placePill(cropBarBackground, above: image)
        cropBarBackground.alpha = 1
        cropBarBackground.isHidden = false
    }

    private func hideChrome() {
        ChromeMotion.disappear([borderLayer, rotateStemLayer, rotateHandleLayer] + handleLayers, views: [menuBackground, cropBarBackground], in: self)
        previewView.isHidden = true
        borderLayer.path = nil
        rotateStemLayer.path = nil
        cropMaskLayer.isHidden = true
        cropBorderLayer.isHidden = true
        for h in handleLayers { h.isHidden = true }
        rotateHandleLayer.isHidden = true
        menuBackground.isHidden = true
        cropBarBackground.isHidden = true
    }

    // MARK: Geometry & Rendering

    private func toPage(_ local: CGPoint, for image: PageImage) -> CGPoint {
        let c = cos(CGFloat(image.rotation)), s = sin(CGFloat(image.rotation))
        return CGPoint(x: image.center.x + local.x * c - local.y * s, y: image.center.y + local.x * s + local.y * c)
    }

    private func toLocal(_ page: CGPoint, for image: PageImage) -> CGPoint {
        let dx = page.x - image.center.x, dy = page.y - image.center.y
        let c = cos(-CGFloat(image.rotation)), s = sin(-CGFloat(image.rotation))
        return CGPoint(x: dx * c - dy * s, y: dx * s + dy * c)
    }

    private func transformedCorners(of image: PageImage) -> [CGPoint] {
        let hw = CGFloat(image.width) / 2, hh = CGFloat(image.height) / 2
        return [CGPoint(x: -hw, y: -hh), CGPoint(x: hw, y: -hh), CGPoint(x: hw, y: hh), CGPoint(x: -hw, y: hh)].map { toPage($0, for: image) }
    }

    private func cropCorners(of image: PageImage) -> [CGPoint] {
        let w = CGFloat(image.width), h = CGFloat(image.height)
        let x0 = (cropRect.minX - 0.5) * w, x1 = (cropRect.maxX - 0.5) * w
        let y0 = (cropRect.minY - 0.5) * h, y1 = (cropRect.maxY - 0.5) * h
        return [CGPoint(x: x0, y: y0), CGPoint(x: x1, y: y0), CGPoint(x: x1, y: y1), CGPoint(x: x0, y: y1)].map { toPage($0, for: image) }
    }

    private func rotationHandleCenter(of image: PageImage) -> CGPoint {
        let offset = 24 / screenScale
        return toPage(CGPoint(x: 0, y: -CGFloat(image.height) / 2 - offset), for: image)
    }

    private func refreshVisuals() {
        guard let image = activeImage else { hideChrome(); return }
        if let source = PageImageDisk.loadAsset(image.file, directory: directory) {
            previewView.image = image.croppedImage(from: source)
        }
        previewView.isHidden = false
        previewView.transform = .identity
        previewView.bounds = CGRect(origin: .zero, size: CGSize(width: max(20, image.width), height: max(20, image.height)))
        previewView.center = image.center
        previewView.transform = CGAffineTransform(rotationAngle: CGFloat(image.rotation))

        let scale = screenScale
        let corners = transformedCorners(of: image)
        let outerPath = CGMutablePath()
        outerPath.addLines(between: corners)
        outerPath.closeSubpath()

        CATransaction.begin()
        CATransaction.setDisableActions(true)
        borderLayer.lineWidth = 1.5 / scale
        borderLayer.path = outerPath

        let dotSize = 14 / scale
        if cropping {
            rotateStemLayer.path = nil
            rotateHandleLayer.isHidden = true
            let cCorners = cropCorners(of: image)
            let innerPath = CGMutablePath()
            innerPath.addLines(between: cCorners)
            innerPath.closeSubpath()
            let maskPath = CGMutablePath()
            maskPath.addPath(outerPath)
            maskPath.addPath(innerPath)
            cropMaskLayer.path = maskPath
            cropMaskLayer.isHidden = false
            cropBorderLayer.path = innerPath
            cropBorderLayer.lineWidth = 2 / scale
            cropBorderLayer.isHidden = false
            for (i, pt) in cCorners.enumerated() {
                let h = handleLayers[i]
                h.isHidden = false
                h.bounds = CGRect(origin: .zero, size: CGSize(width: dotSize, height: dotSize))
                h.position = pt
                h.cornerRadius = 2 / scale
                h.borderWidth = 2 / scale
                h.borderColor = Self.accent.cgColor
            }
        } else {
            cropMaskLayer.isHidden = true
            cropBorderLayer.isHidden = true
            for (i, pt) in corners.enumerated() {
                let h = handleLayers[i]
                h.isHidden = false
                h.bounds = CGRect(origin: .zero, size: CGSize(width: dotSize, height: dotSize))
                h.position = pt
                h.cornerRadius = dotSize / 2
                h.borderWidth = 2 / scale
                h.borderColor = Self.accent.cgColor
            }
            let topMid = toPage(CGPoint(x: 0, y: -CGFloat(image.height) / 2), for: image)
            let rotCenter = rotationHandleCenter(of: image)
            let stem = CGMutablePath()
            stem.move(to: topMid); stem.addLine(to: rotCenter)
            rotateStemLayer.lineWidth = 1.5 / scale
            rotateStemLayer.path = stem
            let rotSize = 16 / scale
            rotateHandleLayer.isHidden = false
            rotateHandleLayer.bounds = CGRect(origin: .zero, size: CGSize(width: rotSize, height: rotSize))
            rotateHandleLayer.position = rotCenter
            rotateHandleLayer.cornerRadius = rotSize / 2
            rotateHandleLayer.borderWidth = 2 / scale
        }
        CATransaction.commit()
    }

    // MARK: Actions

    private func beginCrop() {
        guard activeImage != nil else { return }
        cropping = true
        cropRect = CGRect(x: 0, y: 0, width: 1, height: 1)
        refreshVisuals()
        showCropBar()
    }

    private func cancelCrop() {
        cropping = false
        refreshVisuals()
        showMenu()
    }

    private func resetCrop() {
        guard var image = activeImage, let before = itemsProvider?(), let idx = before.firstIndex(where: { $0.id == image.id }) else { return }
        image.resetCrop()
        cropRect = CGRect(x: 0, y: 0, width: 1, height: 1)
        activeImage = image
        var after = before
        after[idx] = image
        onCommit?(before, after)
        cropping = false
        refreshVisuals()
        showMenu()
    }

    private func commitCrop() {
        guard var image = activeImage, let before = itemsProvider?(), let idx = before.firstIndex(where: { $0.id == image.id }) else { return }
        image.applySubCrop(cropRect)
        activeImage = image
        var after = before
        after[idx] = image
        onCommit?(before, after)
        cropping = false
        refreshVisuals()
        showMenu()
    }

    private func rotateQuarterTurn() {
        guard var image = activeImage, let before = itemsProvider?(), let idx = before.firstIndex(where: { $0.id == image.id }) else { return }
        image.rotation += .pi / 2
        activeImage = image
        var after = before
        after[idx] = image
        onCommit?(before, after)
        refreshVisuals()
        showMenu()
    }

    private func duplicateSelected() {
        guard let image = activeImage, let before = itemsProvider?() else { return }
        var copy = image
        copy.id = UUID().uuidString
        copy.x = min(max(0, image.x + 20), max(0, Double(bounds.width) - image.width))
        copy.y = min(max(0, image.y + 20), max(0, Double(bounds.height) - image.height))
        var after = before
        after.append(copy)
        onCommit?(before, after)
        select(copy.id)
    }

    private func deleteSelected() {
        guard let id = selectedID, let before = itemsProvider?() else { return }
        let after = before.filter { $0.id != id }
        onCommit?(before, after)
        select(nil)
    }

    // MARK: Gestures

    override func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
        if gestureRecognizer === pan || gestureRecognizer === tap {
            if !menuBackground.isHidden, menuBackground.bounds.contains(gestureRecognizer.location(in: menuBackground)) { return false }
            if !cropBarBackground.isHidden, cropBarBackground.bounds.contains(gestureRecognizer.location(in: cropBarBackground)) { return false }
        }
        return true
    }

    @objc private func handleTap(_ recognizer: UITapGestureRecognizer) {
        let p = recognizer.location(in: self)
        if let image = activeImage, image.contains(point: p, padding: 12 / screenScale) {
            return
        }
        if let items = itemsProvider?(), let hit = items.last(where: { $0.contains(point: p) }) {
            select(hit.id)
        } else {
            clearSelection()
        }
    }

    @objc private func handlePan(_ recognizer: UIPanGestureRecognizer) {
        guard var image = activeImage else { return }
        let p = recognizer.location(in: self)
        let hitRadius = max(22 / screenScale, 12)

        switch recognizer.state {
        case .began:
            snapshotBeforeEdit = itemsProvider?()
            if cropping {
                let corners = cropCorners(of: image)
                if let idx = corners.firstIndex(where: { hypot($0.x - p.x, $0.y - p.y) <= hitRadius }) {
                    dragMode = .cropHandle(corner: idx, initialCrop: cropRect)
                } else {
                    let local = toLocal(p, for: image)
                    dragMode = .cropMove(originLocal: local, initialCrop: cropRect)
                }
                onInteraction?(true)
                return
            }
            let rotCenter = rotationHandleCenter(of: image)
            if hypot(rotCenter.x - p.x, rotCenter.y - p.y) <= hitRadius {
                let startAngle = atan2(p.y - image.center.y, p.x - image.center.x)
                dragMode = .rotate(center: image.center, startAngle: startAngle, initialRotation: image.rotation)
            } else if let idx = transformedCorners(of: image).firstIndex(where: { hypot($0.x - p.x, $0.y - p.y) <= hitRadius }) {
                let hw = CGFloat(image.width) / 2, hh = CGFloat(image.height) / 2
                let locals = [CGPoint(x: -hw, y: -hh), CGPoint(x: hw, y: -hh), CGPoint(x: hw, y: hh), CGPoint(x: -hw, y: hh)]
                let opposite = locals[(idx + 2) % 4]
                dragMode = .resize(corner: idx, oppositeLocal: opposite, initial: image)
            } else if image.contains(point: p, padding: 8 / screenScale) {
                dragMode = .move(origin: p, initialX: image.x, initialY: image.y)
            } else {
                dragMode = .none
                return
            }
            menuBackground.isHidden = true
            onInteraction?(true)

        case .changed:
            switch dragMode {
            case .none: return
            case .move(let origin, let ix, let iy):
                image.x = ix + Double(p.x - origin.x)
                image.y = iy + Double(p.y - origin.y)
                activeImage = image
                refreshVisuals()
            case .resize(_, let oppositeLocal, let initial):
                let oppositePage = toPage(oppositeLocal, for: initial)
                let localP = toLocal(p, for: initial)
                let dx = abs(localP.x - oppositeLocal.x), dy = abs(localP.y - oppositeLocal.y)
                let aspect = max(0.05, initial.width / max(1, initial.height))
                var newW = max(32, Double(dx))
                var newH = newW / aspect
                if Double(dy) > newH { newH = max(32, Double(dy)); newW = newH * aspect }
                let sx: CGFloat = localP.x >= oppositeLocal.x ? 1 : -1
                let sy: CGFloat = localP.y >= oppositeLocal.y ? 1 : -1
                let newCenterLocal = CGPoint(x: oppositeLocal.x + sx * CGFloat(newW) / 2, y: oppositeLocal.y + sy * CGFloat(newH) / 2)
                let newCenterPage = toPage(newCenterLocal, for: initial)
                _ = oppositePage
                image.width = newW
                image.height = newH
                image.x = Double(newCenterPage.x) - newW / 2
                image.y = Double(newCenterPage.y) - newH / 2
                activeImage = image
                refreshVisuals()
            case .rotate(let center, let startAngle, let initialRotation):
                let angle = atan2(p.y - center.y, p.x - center.x)
                var next = initialRotation + Double(angle - startAngle)
                // Gentle snap to 90-degree multiples within 3 degrees.
                let quarter = (next / (.pi / 2)).rounded() * (.pi / 2)
                if abs(next - quarter) < 0.05 { next = quarter }
                image.rotation = next
                activeImage = image
                refreshVisuals()
            case .cropHandle(let corner, let initialCrop):
                let local = toLocal(p, for: image)
                let nx = min(1, max(0, local.x / CGFloat(image.width) + 0.5))
                let ny = min(1, max(0, local.y / CGFloat(image.height) + 0.5))
                var minX = initialCrop.minX, maxX = initialCrop.maxX, minY = initialCrop.minY, maxY = initialCrop.maxY
                switch corner {
                case 0: minX = min(nx, maxX - 0.08); minY = min(ny, maxY - 0.08)
                case 1: maxX = max(nx, minX + 0.08); minY = min(ny, maxY - 0.08)
                case 2: maxX = max(nx, minX + 0.08); maxY = max(ny, minY + 0.08)
                case 3: minX = min(nx, maxX - 0.08); maxY = max(ny, minY + 0.08)
                default: break
                }
                cropRect = CGRect(x: minX, y: minY, width: maxX - minX, height: maxY - minY)
                refreshVisuals()
            case .cropMove(let originLocal, let initialCrop):
                let local = toLocal(p, for: image)
                let dx = (local.x - originLocal.x) / CGFloat(image.width)
                let dy = (local.y - originLocal.y) / CGFloat(image.height)
                let x = min(1 - initialCrop.width, max(0, initialCrop.minX + dx))
                let y = min(1 - initialCrop.height, max(0, initialCrop.minY + dy))
                cropRect = CGRect(x: x, y: y, width: initialCrop.width, height: initialCrop.height)
                refreshVisuals()
            }

        case .ended, .cancelled, .failed:
            let wasActive: Bool
            switch dragMode { case .none: wasActive = false; default: wasActive = true }
            let wasCropping = cropping
            dragMode = .none
            guard wasActive else { return }
            if !wasCropping, recognizer.state == .ended,
               let before = snapshotBeforeEdit, let updated = activeImage,
               let idx = before.firstIndex(where: { $0.id == updated.id }), before[idx] != updated {
                var after = before
                after[idx] = updated
                onCommit?(before, after)
            } else if !wasCropping, let before = snapshotBeforeEdit, let id = selectedID,
                      let orig = before.first(where: { $0.id == id }) {
                activeImage = orig
                refreshVisuals()
            }
            snapshotBeforeEdit = nil
            if wasCropping { showCropBar() } else { showMenu() }
            onInteraction?(false)
        default: break
        }
    }
}
