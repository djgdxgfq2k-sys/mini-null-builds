import UIKit

enum TextBoxAlignment: String, Codable, CaseIterable {
    case left, center, right
    var nsAlignment: NSTextAlignment {
        switch self {
        case .left: return .left
        case .center: return .center
        case .right: return .right
        }
    }
    var symbol: String {
        switch self {
        case .left: return "text.alignleft"
        case .center: return "text.aligncenter"
        case .right: return "text.alignright"
        }
    }
}

struct TextBox: Codable, Equatable {
    var text: String
    var x: Double
    var y: Double
    var width: Double
    var height: Double
    /// Sticky notes are text boxes with a paper colour and a fixed square size.
    var color: String? = nil
    /// Imported Goodnotes text keeps its size; boxes made here use the default.
    var fontSize: Double? = nil
    /// Explicit foreground text color hex; when nil, automatically contrasts with paper or sticky note background.
    var textColor: String? = nil
    /// Font design: "system", "serif", "rounded", "mono".
    var fontName: String? = nil
    var bold: Bool? = nil
    var italic: Bool? = nil
    var alignment: TextBoxAlignment? = nil
    var underline: Bool? = nil

    static let stickyInset = UIEdgeInsets(top: 14, left: 10, bottom: 14, right: 10)
    static let stickyFont: CGFloat = 17
    static let stickyColors: [(String, String)] = [
        ("Gelb", "#FFE36E"), ("Rosa", "#FFB8C6"), ("Blau", "#B8DCFF"),
        ("Grün", "#C3F0B8"), ("Lila", "#DEC7FF"), ("Orange", "#FFD29D")
    ]

    var effectiveFontSize: CGFloat {
        CGFloat(fontSize ?? (color == nil ? 20 : Double(Self.stickyFont)))
    }

    func resolvedFont() -> UIFont {
        let size = max(8, min(96, effectiveFontSize))
        let base = UIFont.systemFont(ofSize: size)
        let design: UIFontDescriptor.SystemDesign
        switch fontName {
        case "serif": design = .serif
        case "rounded": design = .rounded
        case "mono": design = .monospaced
        default: design = .default
        }
        var descriptor = base.fontDescriptor.withDesign(design) ?? base.fontDescriptor
        var traits: UIFontDescriptor.SymbolicTraits = []
        if bold == true { traits.insert(.traitBold) }
        if italic == true { traits.insert(.traitItalic) }
        if !traits.isEmpty, let styled = descriptor.withSymbolicTraits(traits) { descriptor = styled }
        return UIFont(descriptor: descriptor, size: size)
    }

    func resolvedTextColor(paperColor: String?) -> UIColor {
        if let hex = textColor, !hex.isEmpty { return UIColor(hex: hex) }
        if let bg = color { return UIColor(hex: bg).isLight ? UIColor(hex: "#1E1B1B") : UIColor(hex: "#F5F5F7") }
        if let paper = paperColor { return UIColor(hex: paper).isLight ? UIColor(hex: "#1E1B1B") : UIColor(hex: "#F5F5F7") }
        return UIColor(hex: "#1E1B1B")
    }

    func draw(in c: CGContext, paperColor: String?) {
        if let bg = color {
            c.saveGState()
            UIColor(hex: bg).setFill()
            UIBezierPath(roundedRect: CGRect(x: x, y: y, width: width, height: height), cornerRadius: 3).fill()
            c.restoreGState()
        }
        let inset = color == nil ? UIEdgeInsets(top: 8, left: 5, bottom: 0, right: 5) : Self.stickyInset
        let paragraph = NSMutableParagraphStyle()
        paragraph.alignment = (alignment ?? .left).nsAlignment
        var attrs: [NSAttributedString.Key: Any] = [
            .font: resolvedFont(),
            .foregroundColor: resolvedTextColor(paperColor: paperColor),
            .paragraphStyle: paragraph
        ]
        if underline == true { attrs[.underlineStyle] = NSUnderlineStyle.single.rawValue }
        (text as NSString).draw(
            in: CGRect(x: x + inset.left, y: y + inset.top, width: max(1, width - inset.left - inset.right), height: max(1, height - inset.top)),
            withAttributes: attrs
        )
    }
}

final class PageTextView: UITextView {
    var noteColor: String?
    var fontSize: Double?
    var customTextColor: String?
    var fontFamily: String?
    var isBold = false
    var isItalic = false
    var isUnderlined = false
    private var appliedUnderline = false
    var boxAlignment: TextBoxAlignment = .left

    func applyStyle(paperColor: String?) {
        let model = snapshot()
        font = model.resolvedFont()
        textColor = model.resolvedTextColor(paperColor: paperColor)
        textAlignment = boxAlignment.nsAlignment
        // Re-apply whenever underline is on: assigning `text` in configure(from:) drops the attribute again.
        if appliedUnderline != isUnderlined || isUnderlined {
            appliedUnderline = isUnderlined
            let underline = isUnderlined ? NSUnderlineStyle.single.rawValue : 0
            if textStorage.length > 0 { textStorage.addAttribute(.underlineStyle, value: underline, range: NSRange(location: 0, length: textStorage.length)) }
            typingAttributes[.underlineStyle] = underline
        }
        if let noteColor {
            backgroundColor = UIColor(hex: noteColor)
            textContainerInset = TextBox.stickyInset
            layer.cornerRadius = 3
            layer.borderColor = UIColor.black.withAlphaComponent(0.08).cgColor
            layer.borderWidth = 0.5
        } else {
            backgroundColor = .clear
            textContainerInset = UIEdgeInsets(top: 8, left: 0, bottom: 8, right: 0)
            layer.cornerRadius = 0
            layer.borderWidth = 0
        }
    }

    func configure(from box: TextBox, paperColor: String?) {
        frame = CGRect(x: box.x, y: box.y, width: max(40, box.width), height: max(32, box.height))
        text = box.text
        noteColor = box.color
        fontSize = box.fontSize
        customTextColor = box.textColor
        fontFamily = box.fontName
        isBold = box.bold == true
        isItalic = box.italic == true
        isUnderlined = box.underline == true
        boxAlignment = box.alignment ?? .left
        applyStyle(paperColor: paperColor)
    }

    func snapshot() -> TextBox {
        TextBox(
            text: text ?? "",
            x: frame.minX,
            y: frame.minY,
            width: frame.width,
            height: frame.height,
            color: noteColor,
            fontSize: fontSize,
            textColor: customTextColor,
            fontName: fontFamily,
            bold: isBold ? true : nil,
            italic: isItalic ? true : nil,
            alignment: boxAlignment == .left ? nil : boxAlignment,
            underline: isUnderlined ? true : nil
        )
    }
}

/// Interactive border, move bar, resize handle, and floating style/delete toolbar for the active text box or sticky note.
final class PageTextChromeView: UIView, UIGestureRecognizerDelegate {
    private static let accent = UIColor(red: 0.25, green: 0.56, blue: 0.97, alpha: 1)

    weak var activeBox: PageTextView? { didSet { refresh() } }
    var paperColorProvider: (() -> String?)?
    var onBeginGeometryChange: (() -> Void)?
    var onEndGeometryChange: (() -> Void)?
    var onStyleMutated: (() -> Void)?
    var onDeleteActive: (() -> Void)?
    var onInteraction: ((Bool) -> Void)?

    private let borderLayer = CAShapeLayer()
    private let moveHandleView = UIView()
    private let resizeHandleView = UIView()
    private let menuBackground = UIView()
    private let menuStack = UIStackView()

    private var boldButton: UIButton?
    private var italicButton: UIButton?
    private var underlineButton: UIButton?
    private var alignButton: UIButton?
    private var stickyColorButton: UIButton?

    private enum DragKind { case none, move(origin: CGPoint, initialFrame: CGRect), resize(origin: CGPoint, initialFrame: CGRect) }
    private var drag: DragKind = .none

    private let movePan = UIPanGestureRecognizer()
    private let resizePan = UIPanGestureRecognizer()

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .clear
        isOpaque = false

        borderLayer.strokeColor = Self.accent.cgColor
        borderLayer.fillColor = nil
        borderLayer.lineWidth = 1.5
        borderLayer.lineDashPattern = [4, 3]
        layer.addSublayer(borderLayer)

        moveHandleView.backgroundColor = Self.accent
        moveHandleView.isHidden = true
        let grip = UIView()
        grip.backgroundColor = .white
        grip.translatesAutoresizingMaskIntoConstraints = false
        moveHandleView.addSubview(grip)
        NSLayoutConstraint.activate([
            grip.centerXAnchor.constraint(equalTo: moveHandleView.centerXAnchor),
            grip.centerYAnchor.constraint(equalTo: moveHandleView.centerYAnchor),
            grip.widthAnchor.constraint(equalTo: moveHandleView.widthAnchor, multiplier: 0.45),
            grip.heightAnchor.constraint(equalToConstant: 2.5)
        ])
        addSubview(moveHandleView)

        resizeHandleView.backgroundColor = .white
        resizeHandleView.layer.borderColor = Self.accent.cgColor
        resizeHandleView.layer.borderWidth = 2
        resizeHandleView.isHidden = true
        addSubview(resizeHandleView)

        movePan.addTarget(self, action: #selector(handleMove(_:)))
        movePan.maximumNumberOfTouches = 1
        movePan.delegate = self
        moveHandleView.addGestureRecognizer(movePan)

        resizePan.addTarget(self, action: #selector(handleResize(_:)))
        resizePan.maximumNumberOfTouches = 1
        resizePan.delegate = self
        resizeHandleView.addGestureRecognizer(resizePan)

        buildMenu()
    }
    required init?(coder: NSCoder) { nil }

    private var screenScale: CGFloat {
        guard window != nil else { return 1 }
        let unit = convert(CGRect(x: 0, y: 0, width: 1, height: 1), to: nil)
        return max(0.05, unit.width)
    }

    override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? {
        guard !isHidden, isUserInteractionEnabled, activeBox != nil else { return nil }
        if !menuBackground.isHidden, let hit = menuBackground.hitTest(convert(point, to: menuBackground), with: event) { return hit }
        if !moveHandleView.isHidden, moveHandleView.frame.insetBy(dx: -12 / screenScale, dy: -12 / screenScale).contains(point) { return moveHandleView }
        if !resizeHandleView.isHidden, resizeHandleView.frame.insetBy(dx: -14 / screenScale, dy: -14 / screenScale).contains(point) { return resizeHandleView }
        // Let taps/drags inside the text box pass straight through to the UITextView.
        return nil
    }

    func refresh() {
        guard let box = activeBox else {
            ChromeMotion.disappear([borderLayer], views: [moveHandleView, resizeHandleView, menuBackground], in: self)
            borderLayer.path = nil
            moveHandleView.isHidden = true
            resizeHandleView.isHidden = true
            menuBackground.isHidden = true
            TextFormatCenter.shared.deactivate(owner: self)
            return
        }
        TextFormatCenter.shared.activate(owner: self, state: TextFormatState(box: box.snapshot()), perform: { [weak self] action in self?.applyFormat(action) }, resign: { [weak self] in self?.activeBox = nil })
        let appearing = borderLayer.path == nil
        let scale = screenScale
        let rect = box.frame.insetBy(dx: -2 / scale, dy: -2 / scale)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        borderLayer.lineWidth = 1.5 / scale
        borderLayer.lineDashPattern = [NSNumber(value: Float(4 / scale)), NSNumber(value: Float(3 / scale))]
        borderLayer.path = CGPath(rect: rect, transform: nil)
        CATransaction.commit()

        let handleW = min(max(36 / scale, rect.width * 0.35), 72 / scale)
        let handleH = 14 / scale
        moveHandleView.isHidden = false
        moveHandleView.frame = CGRect(x: rect.midX - handleW / 2, y: rect.minY - handleH / 2, width: handleW, height: handleH)
        moveHandleView.layer.cornerRadius = handleH / 2

        let dot = 15 / scale
        resizeHandleView.isHidden = false
        resizeHandleView.frame = CGRect(x: rect.maxX - dot / 2, y: rect.maxY - dot / 2, width: dot, height: dot)
        resizeHandleView.layer.cornerRadius = dot / 2
        resizeHandleView.layer.borderWidth = 2 / scale

        updateButtonStates(for: box)
        placeMenu(above: rect)
        if appearing { ChromeMotion.appear([borderLayer], views: [moveHandleView, resizeHandleView, menuBackground]) }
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

        let fontBtn = iconButton("textformat", "Schriftart") {}
        let families: [(String, String?)] = [("System", nil), ("Serif", "serif"), ("Abgerundet", "rounded"), ("Monospace", "mono")]
        fontBtn.menu = UIMenu(title: "Schriftart", children: families.map { title, value in
            UIAction(title: title) { [weak self] _ in self?.mutateActive { $0.fontFamily = value } }
        })
        fontBtn.showsMenuAsPrimaryAction = true
        menuStack.addArrangedSubview(fontBtn)

        menuStack.addArrangedSubview(iconButton("textformat.size.smaller", "Kleiner") { [weak self] in
            self?.mutateActive { box in
                let current = box.fontSize ?? Double(box.noteColor == nil ? 20 : TextBox.stickyFont)
                box.fontSize = max(10, current - 2)
            }
        })
        menuStack.addArrangedSubview(iconButton("textformat.size.larger", "Größer") { [weak self] in
            self?.mutateActive { box in
                let current = box.fontSize ?? Double(box.noteColor == nil ? 20 : TextBox.stickyFont)
                box.fontSize = min(72, current + 2)
            }
        })

        let bBtn = iconButton("bold", "Fett") { [weak self] in
            self?.mutateActive { $0.isBold.toggle() }
        }
        boldButton = bBtn
        menuStack.addArrangedSubview(bBtn)

        let iBtn = iconButton("italic", "Kursiv") { [weak self] in
            self?.mutateActive { $0.isItalic.toggle() }
        }
        italicButton = iBtn
        menuStack.addArrangedSubview(iBtn)

        let uBtn = iconButton("underline", "Unterstrichen") { [weak self] in
            self?.mutateActive { $0.isUnderlined.toggle() }
        }
        underlineButton = uBtn
        menuStack.addArrangedSubview(uBtn)

        let aBtn = iconButton("text.alignleft", "Ausrichtung") { [weak self] in
            self?.mutateActive { box in
                let all = TextBoxAlignment.allCases
                let next = all[((all.firstIndex(of: box.boxAlignment) ?? 0) + 1) % all.count]
                box.boxAlignment = next
            }
        }
        alignButton = aBtn
        menuStack.addArrangedSubview(aBtn)

        let colorBtn = iconButton("paintpalette", "Textfarbe") {}
        let textChoices: [(String, String?)] = [
            ("Automatisch", nil), ("Dunkel", "#1E1B1B"), ("Weiß", "#F5F5F7"),
            ("Rot", Theme.inks[0]), ("Blau", Theme.inks[1]), ("Grün", Theme.inks[2]), ("Gelb", Theme.inks[5])
        ]
        colorBtn.menu = UIMenu(title: "Textfarbe", children: textChoices.map { title, hex in
            let img = hex.flatMap { UIImage(systemName: "circle.fill")?.withTintColor(UIColor(hex: $0), renderingMode: .alwaysOriginal) } ?? UIImage(systemName: "circle.lefthalf.filled")
            return UIAction(title: title, image: img) { [weak self] _ in self?.mutateActive { $0.customTextColor = hex } }
        })
        colorBtn.showsMenuAsPrimaryAction = true
        menuStack.addArrangedSubview(colorBtn)

        let noteBtn = iconButton("note.text", "Notizzettel-Farbe") {}
        noteBtn.menu = UIMenu(title: "Notizzettel-Farbe", children: TextBox.stickyColors.map { title, hex in
            UIAction(title: title, image: UIImage(systemName: "circle.fill")?.withTintColor(UIColor(hex: hex), renderingMode: .alwaysOriginal)) { [weak self] _ in
                self?.mutateActive { $0.noteColor = hex }
            }
        })
        noteBtn.showsMenuAsPrimaryAction = true
        stickyColorButton = noteBtn
        menuStack.addArrangedSubview(noteBtn)

        menuStack.addArrangedSubview(iconButton("trash", "Löschen", tint: UIColor(red: 0.89, green: 0.27, blue: 0.27, alpha: 1)) { [weak self] in
            self?.onDeleteActive?()
        })

        addSubview(menuBackground)
    }

    private func iconButton(_ symbol: String, _ label: String, tint: UIColor = UIColor(white: 0.24, alpha: 1), action: @escaping () -> Void) -> UIButton {
        let b = UIButton(type: .system, primaryAction: UIAction { _ in action() })
        b.setImage(UIImage(systemName: symbol, withConfiguration: UIImage.SymbolConfiguration(pointSize: 14, weight: .regular)), for: .normal)
        b.tintColor = tint
        b.accessibilityLabel = label
        b.widthAnchor.constraint(equalToConstant: 32).isActive = true
        b.heightAnchor.constraint(equalToConstant: 32).isActive = true
        return b
    }

    private func updateButtonStates(for box: PageTextView) {
        let inactive = UIColor(white: 0.24, alpha: 1)
        boldButton?.tintColor = box.isBold ? Self.accent : inactive
        italicButton?.tintColor = box.isItalic ? Self.accent : inactive
        underlineButton?.tintColor = box.isUnderlined ? Self.accent : inactive
        alignButton?.setImage(UIImage(systemName: box.boxAlignment.symbol, withConfiguration: UIImage.SymbolConfiguration(pointSize: 14, weight: .regular)), for: .normal)
        stickyColorButton?.isHidden = box.noteColor == nil
    }

    private func placeMenu(above rect: CGRect) {
        let scale = screenScale
        menuBackground.transform = .identity
        let size = menuBackground.systemLayoutSizeFitting(UIView.layoutFittingCompressedSize)
        menuBackground.bounds = CGRect(origin: .zero, size: CGSize(width: max(size.width, 80), height: 34))
        let gap = 24 / scale, half = 17 / scale
        let above = rect.minY - gap - half
        let y = above > half ? above : rect.maxY + 18 / scale + half
        menuBackground.center = CGPoint(x: min(max(rect.midX, 20), max(20, bounds.width - 20)), y: y)
        menuBackground.transform = CGAffineTransform(scaleX: 1 / scale, y: 1 / scale)
        menuBackground.isHidden = false
    }

    /// Applies a change from the editor's text format bar to the active box (same path as the floating buttons).
    func applyFormat(_ action: TextFormatAction) {
        mutateActive { view in
            let updated = TextFormatting.apply(action, to: view.snapshot())
            view.fontFamily = updated.fontName
            view.fontSize = updated.fontSize
            view.isBold = updated.bold == true
            view.isItalic = updated.italic == true
            view.isUnderlined = updated.underline == true
            view.customTextColor = updated.textColor
            view.boxAlignment = updated.alignment ?? .left
        }
    }

    private func mutateActive(_ change: (PageTextView) -> Void) {
        guard let box = activeBox else { return }
        onBeginGeometryChange?()
        change(box)
        box.applyStyle(paperColor: paperColorProvider?())
        if box.noteColor == nil {
            let currentWidth = max(60, box.frame.width)
            let fitting = box.sizeThatFits(CGSize(width: currentWidth, height: .greatestFiniteMagnitude))
            box.frame.size = CGSize(width: currentWidth, height: max(36, fitting.height))
        }
        refresh()
        onStyleMutated?()
    }

    @objc private func handleMove(_ recognizer: UIPanGestureRecognizer) {
        guard let box = activeBox else { return }
        let p = recognizer.location(in: self)
        switch recognizer.state {
        case .began:
            drag = .move(origin: p, initialFrame: box.frame)
            menuBackground.isHidden = true
            onBeginGeometryChange?()
            onInteraction?(true)
        case .changed:
            guard case .move(let origin, let initial) = drag else { return }
            let nx = min(max(0, initial.minX + p.x - origin.x), max(0, bounds.width - initial.width))
            let ny = min(max(0, initial.minY + p.y - origin.y), max(0, bounds.height - initial.height))
            box.frame.origin = CGPoint(x: nx, y: ny)
            refresh()
            menuBackground.isHidden = true
        case .ended, .cancelled, .failed:
            guard case .move(_, let initial) = drag else { return }
            drag = .none
            if recognizer.state != .ended { box.frame = initial }
            refresh()
            onEndGeometryChange?()
            onInteraction?(false)
        default: break
        }
    }

    @objc private func handleResize(_ recognizer: UIPanGestureRecognizer) {
        guard let box = activeBox else { return }
        let p = recognizer.location(in: self)
        switch recognizer.state {
        case .began:
            drag = .resize(origin: p, initialFrame: box.frame)
            menuBackground.isHidden = true
            onBeginGeometryChange?()
            onInteraction?(true)
        case .changed:
            guard case .resize(let origin, let initial) = drag else { return }
            let newW = min(bounds.width - initial.minX, max(60, initial.width + p.x - origin.x))
            let newH = min(bounds.height - initial.minY, max(36, initial.height + p.y - origin.y))
            box.frame.size = CGSize(width: newW, height: newH)
            refresh()
            menuBackground.isHidden = true
        case .ended, .cancelled, .failed:
            guard case .resize(_, let initial) = drag else { return }
            drag = .none
            if recognizer.state != .ended { box.frame = initial }
            refresh()
            onEndGeometryChange?()
            onInteraction?(false)
        default: break
        }
    }
}
