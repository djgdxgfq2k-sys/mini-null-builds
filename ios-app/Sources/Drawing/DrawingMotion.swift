import UIKit
import PencilKit

/// Short fades for things that used to appear or vanish in one frame. Only animations are added, so model
/// values (hidden, path, frame) change immediately. Nothing moves with "Reduce Motion" on.
@MainActor enum ChromeMotion {
    static let duration: CFTimeInterval = 0.15
    static var enabled: Bool { !UIAccessibility.isReduceMotionEnabled }

    private static let retiring = "nullmini.retiringSelection"
    static func interrupt(in host: UIView) {
        for view in host.subviews where view.layer.name == retiring { view.removeFromSuperview() }
        for layer in host.layer.sublayers ?? [] where layer.name == retiring { layer.removeFromSuperlayer() }
    }

    static func appear(_ layers: [CALayer], views: [UIView] = []) {
        guard enabled else { return }
        for layer in layers + views.filter({ !$0.isHidden }).map({ $0.layer }) { layer.add(opacity(from: 0, to: 1), forKey: "appear") }
    }

    /// Call before hiding: fading copies of what is visible stay behind for a moment.
    static func disappear(_ layers: [CALayer], views: [UIView], in host: UIView) {
        interrupt(in: host)
        guard enabled, host.window != nil else { return }
        for layer in layers where !layer.isHidden {
            if let copy = copy(of: layer) { copy.name = retiring; fadeAway(copy, in: host.layer) }
        }
        for view in views where !view.isHidden && view.alpha > 0.01 {
            guard let ghost = view.snapshotView(afterScreenUpdates: false) else { continue }
            ghost.bounds = view.bounds; ghost.center = view.center; ghost.transform = view.transform
            ghost.isUserInteractionEnabled = false
            ghost.layer.name = retiring
            host.addSubview(ghost)
            UIView.animate(withDuration: duration, animations: { ghost.alpha = 0 }, completion: { _ in ghost.removeFromSuperview() })
        }
    }

    /// Adds `layer`, fades it out and removes it.
    static func fadeAway(_ layer: CALayer, in host: CALayer) {
        CATransaction.begin(); CATransaction.setDisableActions(true)
        host.addSublayer(layer)
        layer.opacity = 0
        CATransaction.commit()
        layer.add(opacity(from: 1, to: 0), forKey: "away")
        DispatchQueue.main.asyncAfter(deadline: .now() + duration + 0.02) { layer.removeFromSuperlayer() }
    }

    /// A new page rises into place while it fades in.
    static func slideIn(_ layer: CALayer) {
        let fade = opacity(from: 0, to: 1)
        let rise = CABasicAnimation(keyPath: "transform.translation.y")
        rise.fromValue = 32; rise.toValue = 0
        let group = CAAnimationGroup()
        group.animations = [fade, rise]; group.duration = 0.25
        group.timingFunction = CAMediaTimingFunction(name: .easeOut)
        layer.add(group, forKey: "slide-in")
    }

    private static func opacity(from: Float, to: Float) -> CABasicAnimation {
        let animation = CABasicAnimation(keyPath: "opacity")
        animation.fromValue = from; animation.toValue = to; animation.duration = duration
        return animation
    }

    private static func copy(of layer: CALayer) -> CALayer? {
        if let shape = layer as? CAShapeLayer {
            guard let path = shape.path else { return nil }
            let result = CAShapeLayer()
            result.path = path; result.strokeColor = shape.strokeColor; result.fillColor = shape.fillColor
            result.lineWidth = shape.lineWidth; result.lineDashPattern = shape.lineDashPattern
            result.contentsScale = shape.contentsScale
            return result
        }
        let result = CALayer()
        result.frame = layer.frame; result.backgroundColor = layer.backgroundColor
        result.borderColor = layer.borderColor; result.borderWidth = layer.borderWidth
        result.cornerRadius = layer.cornerRadius
        return result
    }
}

/// The finished look of a stroke as vector layers, shown while the Pencil is down (straight highlighter,
/// dashed and dotted pens, tape) and kept until PencilKit has drawn the committed strokes.
final class LiveStrokePreviewView: UIView {
    private(set) var current = CALayer()
    private(set) var retired: [CALayer] = []
    var renderScale: CGFloat = max(UIScreen.main.scale, 2)

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .clear; isOpaque = false; isUserInteractionEnabled = false
        layer.addSublayer(current)
    }
    required init?(coder: NSCoder) { nil }

    var strokeLayers: [CAShapeLayer] { (current.sublayers ?? []).compactMap { $0 as? CAShapeLayer } }

    private weak var movingTip: CAShapeLayer?
    func showSection(_ stroke: PKStroke, freeze: Bool) {
        CATransaction.begin(); CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }
        let shape = movingTip ?? CAShapeLayer()
        if shape.superlayer !== current { current.addSublayer(shape) }
        Self.configure(shape, stroke: stroke, scale: renderScale)
        movingTip = freeze ? nil : shape
    }

    func show(_ strokes: [PKStroke]) {
        movingTip = nil
        CATransaction.begin(); CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }
        var existing = strokeLayers
        var index = 0
        for stroke in strokes {
            // A tape tap probe is invisible ink.
            if TapeInk.isProbe(stroke) { continue }
            let shape: CAShapeLayer
            if index < existing.count { shape = existing[index] }
            else { shape = CAShapeLayer(); current.addSublayer(shape); existing.append(shape) }
            Self.configure(shape, stroke: stroke, scale: renderScale)
            index += 1
        }
        for extra in existing.dropFirst(index) { extra.removeFromSuperlayer() }
        // The highlighter darkens what is under it like PencilKit's marker, so black writing stays black.
        if let first = strokes.first { layer.compositingFilter = first.ink.inkType == .marker ? "multiplyBlendMode" : nil }
    }

    /// The stroke is committed: keep showing it until the canvas has drawn it.
    func retire() {
        guard !strokeLayers.isEmpty else { return }
        movingTip = nil
        let done = current
        retired.append(done)
        current = CALayer()
        layer.addSublayer(current)
        // Covers a canvas that never reports (off screen).
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { [weak self] in self?.remove(done) }
    }

    func canvasDidRender() {
        let done = retired
        guard !done.isEmpty else { return }
        // One more frame, so the canvas is on screen before the preview goes.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.02) { [weak self] in for item in done { self?.remove(item) } }
    }

    /// The preview gives way to a snapped shape.
    func dissolve() {
        movingTip = nil
        let done = current
        current = CALayer()
        layer.addSublayer(current)
        if ChromeMotion.enabled && window != nil { ChromeMotion.fadeAway(done, in: layer) } else { done.removeFromSuperlayer() }
    }

    func clear() {
        movingTip = nil
        for item in retired { item.removeFromSuperlayer() }
        retired.removeAll()
        CATransaction.begin(); CATransaction.setDisableActions(true)
        current.sublayers?.forEach { $0.removeFromSuperlayer() }
        CATransaction.commit()
    }

    private func remove(_ item: CALayer) {
        item.removeFromSuperlayer()
        retired.removeAll { $0 === item }
    }

    /// The line PencilKit draws for `stroke`: along its spline, not through its control points.
    static func outline(_ stroke: PKStroke) -> [(point: CGPoint, width: CGFloat)] {
        var points: [PKStrokePoint] = Array(stroke.path.interpolatedPoints(by: .distance(1)))
        if let last = stroke.path.last { points.append(last) }
        return points.indices.map { i in
            let p = points[i]
            var width = p.size.width
            if stroke.ink.inkType == .fountainPen {
                // Project the rotating elliptical nib onto the normal to the spline.
                let a = points[max(0, i - 1)].location
                let b = points[min(points.count - 1, i + 1)].location
                let angle = atan2(b.y - a.y, b.x - a.x) - p.azimuth
                width = hypot(p.size.width * sin(angle), p.size.height * cos(angle))
            }
            return (point: p.location.applying(stroke.transform), width: width)
        }
    }

    private static func configure(_ shape: CAShapeLayer, stroke: PKStroke, scale: CGFloat) {
        let points = outline(stroke)
        guard let first = points.first else { shape.path = nil; return }
        let widths: [CGFloat] = points.map(\.width)
        let narrowest: CGFloat = widths.min() ?? 0
        let widest: CGFloat = widths.max() ?? 0
        let color: CGColor = stroke.ink.color.cgColor
        shape.contentsScale = scale
        shape.lineCap = .round; shape.lineJoin = .round
        let path = CGMutablePath()
        if widest - narrowest < 0.05 {
            path.move(to: first.point)
            for item in points.dropFirst() { path.addLine(to: item.point) }
            shape.fillColor = nil; shape.strokeColor = color; shape.lineWidth = widest
        } else {
            // Changing widths: one filled outline, piece by piece.
            for i in points.indices.dropFirst() {
                let segment = CGMutablePath()
                segment.move(to: points[i - 1].point); segment.addLine(to: points[i].point)
                path.addPath(segment.copy(strokingWithWidth: (points[i - 1].width + points[i].width) / 2, lineCap: .round, lineJoin: .round, miterLimit: 10))
            }
            shape.fillColor = color; shape.fillRule = .nonZero; shape.strokeColor = nil; shape.lineWidth = 0
        }
        shape.path = path
    }
}

/// Pull past the last page: a ring with an arrow follows the pull and turns into a filled blue disc once
/// letting go adds a page.
final class PullAddPageIndicator: UIView {
    static let side: CGFloat = 44
    private let disc = CAShapeLayer()
    private let ring = CAShapeLayer()
    private let icon = UIImageView()
    private(set) var armed = false
    private var horizontal = false

    override init(frame: CGRect) {
        super.init(frame: CGRect(x: 0, y: 0, width: Self.side, height: Self.side))
        let box = CGRect(x: 0, y: 0, width: Self.side, height: Self.side)
        disc.path = UIBezierPath(ovalIn: box).cgPath
        disc.fillColor = UIColor(hex: "#1C1C1E").withAlphaComponent(0.92).cgColor
        disc.shadowColor = UIColor.black.cgColor; disc.shadowOpacity = 0.28; disc.shadowRadius = 10; disc.shadowOffset = CGSize(width: 0, height: 4)
        ring.path = UIBezierPath(arcCenter: CGPoint(x: box.midX, y: box.midY), radius: Self.side / 2 - 4, startAngle: -.pi / 2, endAngle: .pi * 3 / 2, clockwise: true).cgPath
        ring.fillColor = nil; ring.strokeColor = UIColor.white.cgColor; ring.lineWidth = 2.5; ring.lineCap = .round; ring.strokeEnd = 0
        layer.addSublayer(disc); layer.addSublayer(ring)
        icon.frame = box; icon.contentMode = .center; icon.tintColor = .white
        addSubview(icon)
        isAccessibilityElement = true
        setIcon()
    }
    required init?(coder: NSCoder) { nil }

    func update(progress: CGFloat, armed next: Bool, horizontal sideways: Bool) {
        let changed = next != armed || sideways != horizontal
        armed = next; horizontal = sideways
        CATransaction.begin(); CATransaction.setDisableActions(true)
        ring.strokeEnd = min(1, max(0, progress))
        CATransaction.commit()
        guard changed else { return }
        CATransaction.begin(); CATransaction.setAnimationDuration(ChromeMotion.enabled ? ChromeMotion.duration : 0)
        disc.fillColor = armed ? UIColor(hex: "#0A84FF").cgColor : UIColor(hex: "#1C1C1E").withAlphaComponent(0.92).cgColor
        ring.opacity = armed ? 0 : 1
        CATransaction.commit()
        setIcon()
    }

    private func setIcon() {
        let name = armed ? "plus" : (horizontal ? "arrow.left" : "arrow.up")
        icon.image = UIImage(systemName: name, withConfiguration: UIImage.SymbolConfiguration(pointSize: 16, weight: .semibold))
        accessibilityLabel = armed ? "Loslassen für neue Seite" : "Ziehen für neue Seite"
    }
}
