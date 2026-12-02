import PDFKit
import PencilKit
import UIKit

/// Interactive PDF overlay active in hand / read-only mode:
/// - Tapping PDF link annotations jumps to internal pages or opens external URLs.
/// - Long-pressing & dragging selects PDF text with blue line highlights and a floating Copy / Highlight menu.
final class PDFInteractionOverlayView: UIView, UIGestureRecognizerDelegate {
    private static let selectionFill = UIColor(red: 0.25, green: 0.56, blue: 0.97, alpha: 0.28)
    private static let accent = UIColor(red: 0.25, green: 0.56, blue: 0.97, alpha: 1)

    var pdfDocument: PDFDocument?
    var pdfPageIndex: Int = 0
    var onNavigateToPDFPage: ((Int) -> Void)?
    var onHighlightRects: (([CGRect]) -> Void)?

    private var activeSelection: PDFSelection?
    private var selectionStartPDF: CGPoint?
    private let highlightLayer = CAShapeLayer()
    private let menuBackground = UIView()
    private let menuStack = UIStackView()

    private let tap = UITapGestureRecognizer()
    private let longPress = UILongPressGestureRecognizer()

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .clear
        isOpaque = false

        highlightLayer.fillColor = Self.selectionFill.cgColor
        highlightLayer.strokeColor = nil
        layer.addSublayer(highlightLayer)

        buildMenu()

        tap.addTarget(self, action: #selector(handleTap(_:)))
        tap.delegate = self
        addGestureRecognizer(tap)

        longPress.addTarget(self, action: #selector(handleLongPress(_:)))
        longPress.minimumPressDuration = 0.35
        longPress.delegate = self
        addGestureRecognizer(longPress)
    }
    required init?(coder: NSCoder) { nil }

    private var currentPDFPage: PDFPage? {
        pdfDocument?.page(at: pdfPageIndex)
    }

    private var screenScale: CGFloat {
        guard window != nil else { return 1 }
        let unit = convert(CGRect(x: 0, y: 0, width: 1, height: 1), to: nil)
        return max(0.05, unit.width)
    }

    // MARK: Coordinate Conversion (View top-left <-> PDF cropBox bottom-left)

    private func viewToPDF(_ point: CGPoint, page: PDFPage) -> CGPoint {
        let box = page.bounds(for: .cropBox)
        guard bounds.width > 0, bounds.height > 0, box.width > 0, box.height > 0 else { return .zero }
        let nx = point.x / bounds.width
        let ny = 1 - (point.y / bounds.height)
        return CGPoint(x: box.minX + nx * box.width, y: box.minY + ny * box.height)
    }

    private func pdfToView(_ rect: CGRect, page: PDFPage) -> CGRect {
        let box = page.bounds(for: .cropBox)
        guard bounds.width > 0, bounds.height > 0, box.width > 0, box.height > 0 else { return .zero }
        let sx = bounds.width / box.width
        let sy = bounds.height / box.height
        let x = (rect.minX - box.minX) * sx
        let y = bounds.height - (rect.maxY - box.minY) * sy
        return CGRect(x: x, y: y, width: rect.width * sx, height: rect.height * sy)
    }

    // MARK: Hit-Testing

    override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? {
        guard !isHidden, isUserInteractionEnabled, currentPDFPage != nil else { return nil }
        if !menuBackground.isHidden, menuBackground.alpha > 0.01,
           let hit = menuBackground.hitTest(convert(point, to: menuBackground), with: event) { return hit }
        return self
    }

    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool {
        // Allow scrolling/panning when not actively dragging a text selection.
        if gestureRecognizer === tap { return true }
        return activeSelection == nil && gestureRecognizer.state == .possible
    }

    override func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
        if !menuBackground.isHidden, menuBackground.bounds.contains(gestureRecognizer.location(in: menuBackground)) { return false }
        return true
    }

    // MARK: Menu

    private func buildMenu() {
        menuBackground.backgroundColor = .white
        menuBackground.layer.cornerRadius = 16
        menuBackground.layer.shadowColor = UIColor.black.cgColor
        menuBackground.layer.shadowOpacity = 0.16
        menuBackground.layer.shadowRadius = 10
        menuBackground.layer.shadowOffset = CGSize(width: 0, height: 3)
        menuBackground.isHidden = true

        menuStack.axis = .horizontal
        menuStack.spacing = 4
        menuStack.alignment = .center
        menuStack.translatesAutoresizingMaskIntoConstraints = false
        menuBackground.addSubview(menuStack)
        NSLayoutConstraint.activate([
            menuStack.leadingAnchor.constraint(equalTo: menuBackground.leadingAnchor, constant: 8),
            menuStack.trailingAnchor.constraint(equalTo: menuBackground.trailingAnchor, constant: -8),
            menuStack.topAnchor.constraint(equalTo: menuBackground.topAnchor),
            menuStack.bottomAnchor.constraint(equalTo: menuBackground.bottomAnchor)
        ])

        menuStack.addArrangedSubview(pillButton("Kopieren", symbol: "doc.on.doc") { [weak self] in self?.copySelectedText() })
        menuStack.addArrangedSubview(pillButton("Markieren", symbol: "highlighter") { [weak self] in self?.highlightSelectedText() })
        menuStack.addArrangedSubview(pillButton("Fertig", symbol: "xmark", tint: UIColor(white: 0.45, alpha: 1)) { [weak self] in self?.clearSelection() })
        addSubview(menuBackground)
    }

    private func pillButton(_ title: String, symbol: String, tint: UIColor = UIColor(white: 0.16, alpha: 1), action: @escaping () -> Void) -> UIButton {
        var config = UIButton.Configuration.plain()
        config.title = title
        config.image = UIImage(systemName: symbol, withConfiguration: UIImage.SymbolConfiguration(pointSize: 12, weight: .medium))
        config.imagePadding = 5
        config.contentInsets = NSDirectionalEdgeInsets(top: 6, leading: 8, bottom: 6, trailing: 8)
        config.baseForegroundColor = tint
        config.titleTextAttributesTransformer = UIConfigurationTextAttributesTransformer { incoming in
            var outgoing = incoming
            outgoing.font = UIFont.systemFont(ofSize: 13, weight: .medium)
            return outgoing
        }
        let b = UIButton(configuration: config, primaryAction: UIAction { _ in action() })
        b.heightAnchor.constraint(equalToConstant: 34).isActive = true
        return b
    }

    func clearSelection() {
        activeSelection = nil
        selectionStartPDF = nil
        highlightLayer.path = nil
        menuBackground.isHidden = true
    }

    private func updateSelectionVisuals(showMenu: Bool) {
        guard let page = currentPDFPage, let selection = activeSelection else { clearSelection(); return }
        let lineRects = selection.selectionsByLine().map { pdfToView($0.bounds(for: page), page: page) }.filter { !$0.isEmpty }
        guard !lineRects.isEmpty else { clearSelection(); return }
        let path = CGMutablePath()
        var union = CGRect.null
        for rect in lineRects {
            let padded = rect.insetBy(dx: -1.5, dy: -1.5)
            path.addRoundedRect(in: padded, cornerWidth: 3, cornerHeight: 3)
            union = union.union(padded)
        }
        CATransaction.begin(); CATransaction.setDisableActions(true)
        highlightLayer.path = path
        CATransaction.commit()

        guard showMenu, !union.isNull else { menuBackground.isHidden = true; return }
        let scale = screenScale
        menuBackground.transform = .identity
        let size = menuBackground.systemLayoutSizeFitting(UIView.layoutFittingCompressedSize)
        menuBackground.bounds = CGRect(origin: .zero, size: CGSize(width: max(size.width, 120), height: 34))
        let gap = 16 / scale, half = 17 / scale
        let above = union.minY - gap - half
        let y = above > half ? above : union.maxY + gap + half
        menuBackground.center = CGPoint(x: min(max(union.midX, 40 / scale), max(40 / scale, bounds.width - 40 / scale)), y: y)
        menuBackground.transform = CGAffineTransform(scaleX: 1 / scale, y: 1 / scale)
        menuBackground.alpha = 1
        menuBackground.isHidden = false
    }

    private func copySelectedText() {
        if let text = activeSelection?.string, !text.isEmpty {
            UIPasteboard.general.string = text
        }
        clearSelection()
    }

    private func highlightSelectedText() {
        guard let page = currentPDFPage, let selection = activeSelection else { return }
        let rects = selection.selectionsByLine().map { pdfToView($0.bounds(for: page), page: page) }.filter { !$0.isEmpty }
        clearSelection()
        if !rects.isEmpty { onHighlightRects?(rects) }
    }

    // MARK: Gestures

    @objc private func handleTap(_ recognizer: UITapGestureRecognizer) {
        guard let page = currentPDFPage else { return }
        if activeSelection != nil {
            clearSelection()
            return
        }
        let viewPoint = recognizer.location(in: self)
        let pdfPoint = viewToPDF(viewPoint, page: page)
        if let link = linkAnnotation(at: pdfPoint, on: page) {
            if let url = link.url ?? (link.action as? PDFActionURL)?.url {
                UIApplication.shared.open(url)
                return
            }
            let targetPage = link.destination?.page ?? (link.action as? PDFActionGoTo)?.destination.page
            if let targetPage, let doc = pdfDocument {
                let targetIndex = doc.index(for: targetPage)
                if targetIndex != NSNotFound {
                    onNavigateToPDFPage?(targetIndex)
                }
            }
        }
    }

    private func linkAnnotation(at point: CGPoint, on page: PDFPage) -> PDFAnnotation? {
        if let exact = page.annotation(at: point), exact.type == "Link" { return exact }
        for annotation in page.annotations where annotation.type == "Link" {
            if annotation.bounds.insetBy(dx: -4, dy: -4).contains(point) { return annotation }
        }
        return nil
    }

    @objc private func handleLongPress(_ recognizer: UILongPressGestureRecognizer) {
        guard let page = currentPDFPage else { return }
        let pdfPoint = viewToPDF(recognizer.location(in: self), page: page)
        switch recognizer.state {
        case .began:
            selectionStartPDF = pdfPoint
            if let word = page.selectionForWord(at: pdfPoint), !(word.string ?? "").isEmpty {
                activeSelection = word
                UIImpactFeedbackGenerator(style: .light).impactOccurred()
                updateSelectionVisuals(showMenu: false)
            } else {
                activeSelection = nil
            }
        case .changed:
            guard let start = selectionStartPDF else { return }
            if let range = page.selection(from: start, to: pdfPoint), !(range.string ?? "").isEmpty {
                activeSelection = range
                updateSelectionVisuals(showMenu: false)
            }
        case .ended:
            if activeSelection != nil {
                updateSelectionVisuals(showMenu: true)
            } else {
                clearSelection()
            }
        default:
            clearSelection()
        }
    }
}
