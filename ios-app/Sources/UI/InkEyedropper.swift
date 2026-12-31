import SwiftUI

/// Keep sampling scoped to the very window that presented this palette, even in Stage Manager.
struct InkEyedropperButton: UIViewRepresentable {
    @Binding var color: String
    @Environment(\.closePopover) private var closePopover

    func makeUIView(context: Context) -> UIButton {
        let button = UIButton(type: .system)
        button.setImage(UIImage(systemName: "eyedropper"), for: .normal)
        button.tintColor = .white
        button.accessibilityLabel = "Farbe mit Pipette aufnehmen"
        button.addAction(UIAction { [weak button] _ in
            guard let window = button?.window else { return }
            closePopover?()
            PopoverSwitch.afterDismissal { [weak window] in
                guard let window, !window.isHidden, window.windowScene?.activationState == .foregroundActive else { return }
                InkEyedropper.present(in: window) { next in
                    color = next
                    InkPaletteStore.remember(next)
                }
            }
        }, for: .touchUpInside)
        return button
    }

    func updateUIView(_ uiView: UIButton, context: Context) {}
}

/// The snapshot lives only for the duration of a pick. The lens draws a small crop,
/// and the centre pixel is converted to sRGB once, on release.
final class InkEyedropper: UIView {
    private let image: CGImage
    private let scale: CGFloat
    private let pick: (String) -> Void
    private let lens = UIView()
    private let pixels = CALayer()
    private let cancel = UIButton(type: .system)
    private let side: CGFloat = 117
    private let cells = 13
    private var active: UITouch?

    static func present(in window: UIWindow, pick: @escaping (String) -> Void) {
        guard !window.bounds.isEmpty, !window.subviews.contains(where: { $0 is InkEyedropper }) else { return }
        window.endEditing(true)
        let format = UIGraphicsImageRendererFormat()
        format.scale = window.screen.scale
        format.opaque = true
        let renderer = UIGraphicsImageRenderer(size: window.bounds.size, format: format)
        let snapshot = renderer.image { _ in
            window.drawHierarchy(in: window.bounds, afterScreenUpdates: true)
        }
        guard let image = snapshot.cgImage else { return }
        let overlay = InkEyedropper(frame: window.bounds, image: image, scale: format.scale, pick: pick)
        window.addSubview(overlay)
    }

    private init(frame: CGRect, image: CGImage, scale: CGFloat, pick: @escaping (String) -> Void) {
        self.image = image
        self.scale = scale
        self.pick = pick
        super.init(frame: frame)
        autoresizingMask = [.flexibleWidth, .flexibleHeight]
        accessibilityViewIsModal = true
        lens.isUserInteractionEnabled = false
        lens.bounds = CGRect(x: 0, y: 0, width: side, height: side)
        lens.layer.cornerRadius = side / 2
        lens.clipsToBounds = true
        lens.layer.borderColor = UIColor.white.cgColor
        lens.layer.borderWidth = 2
        pixels.frame = lens.bounds
        pixels.magnificationFilter = .nearest
        pixels.contents = image
        lens.layer.addSublayer(pixels)
        let pitch = side / CGFloat(cells)
        let path = UIBezierPath()
        for i in 1..<cells {
            let offset = CGFloat(i) * pitch
            path.move(to: CGPoint(x: 0, y: offset))
            path.addLine(to: CGPoint(x: side, y: offset))
            path.move(to: CGPoint(x: offset, y: 0))
            path.addLine(to: CGPoint(x: offset, y: side))
        }
        let grid = CAShapeLayer()
        grid.path = path.cgPath
        grid.strokeColor = UIColor.white.withAlphaComponent(0.55).cgColor
        grid.lineWidth = 0.6
        lens.layer.addSublayer(grid)
        let center = CAShapeLayer()
        center.path = UIBezierPath(rect: lens.bounds.insetBy(dx: 6 * pitch, dy: 6 * pitch)).cgPath
        center.strokeColor = UIColor.white.cgColor
        center.fillColor = nil
        center.lineWidth = 2
        center.shadowOpacity = 1
        center.shadowRadius = 1
        center.shadowOffset = .zero
        lens.layer.addSublayer(center)
        addSubview(lens)
        lens.isHidden = true
        cancel.configuration = .filled()
        cancel.configuration?.title = "Abbrechen"
        cancel.configuration?.cornerStyle = .capsule
        cancel.configuration?.baseBackgroundColor = .darkGray
        cancel.addTarget(self, action: #selector(stop), for: .touchUpInside)
        addSubview(cancel)
        NotificationCenter.default.addObserver(self, selector: #selector(stop), name: UIApplication.willResignActiveNotification, object: nil)
    }

    required init?(coder: NSCoder) { nil }

    override func layoutSubviews() {
        super.layoutSubviews()
        guard abs(bounds.width * scale - CGFloat(image.width)) <= 1,
              abs(bounds.height * scale - CGFloat(image.height)) <= 1 else { stop(); return }
        cancel.frame = CGRect(x: bounds.midX - 72, y: bounds.maxY - safeAreaInsets.bottom - 58, width: 144, height: 44)
    }

    private func pixel(at point: CGPoint) -> CGPoint {
        CGPoint(x: min(CGFloat(image.width - 1), max(0, floor(point.x * scale))),
                y: min(CGFloat(image.height - 1), max(0, floor(point.y * scale))))
    }

    private func track(_ point: CGPoint) {
        let p = pixel(at: point)
        let w = CGFloat(image.width), h = CGFloat(image.height)
        let radius = CGFloat(cells / 2)
        let y = point.y < side + 34 ? point.y + 92 : point.y - 92
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        pixels.contentsRect = CGRect(x: (p.x - radius) / w, y: (p.y - radius) / h,
                                     width: CGFloat(cells) / w, height: CGFloat(cells) / h)
        lens.center = CGPoint(x: min(bounds.width - side / 2, max(side / 2, point.x)), y: y)
        lens.isHidden = false
        CATransaction.commit()
    }

    static func sample(_ image: CGImage, at pixel: CGPoint) -> String? {
        guard let crop = image.cropping(to: CGRect(origin: pixel, size: CGSize(width: 1, height: 1))),
              let space = CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(data: nil, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4,
                                      space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue),
              let bytes = context.data?.assumingMemoryBound(to: UInt8.self) else { return nil }
        context.draw(crop, in: CGRect(x: 0, y: 0, width: 1, height: 1))
        return String(format: "#%02X%02X%02X", bytes[0], bytes[1], bytes[2])
    }

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
        guard active == nil, let touch = touches.first else { return }
        active = touch
        cancel.isHidden = true
        track(touch.preciseLocation(in: self))
    }

    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent?) {
        guard let touch = active, touches.contains(touch) else { return }
        track(touch.preciseLocation(in: self))
    }

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent?) {
        guard let touch = active, touches.contains(touch) else { return }
        let point = touch.preciseLocation(in: self)
        stop()
        if bounds.contains(point), let hex = Self.sample(image, at: pixel(at: point)) { pick(hex) }
    }

    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent?) { stop() }
    override func accessibilityPerformEscape() -> Bool { stop(); return true }
    @objc private func stop() { active = nil; removeFromSuperview() }
}
