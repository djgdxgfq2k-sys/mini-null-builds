import SwiftUI
import UIKit

/// The one popover form of the original, measured on the reference photos (2 px per point).
enum PopoverMetrics {
    static let radius: CGFloat = 34
    /// Cards inside popovers.
    static let cardRadius: CGFloat = 26
    static let arrowBase: CGFloat = 30
    static let arrowHeight: CGFloat = 13
}

/// The popover grows out of its arrow tip and shrinks back into it. Measured on the original's recording
/// (60 fps): from 13 % to full size in 0.2 s, 2 % over at 0.25 s, at rest by 0.45 s; closing takes 0.2 s.
enum PopoverMotion {
    static let openScale: CGFloat = 0.13
    static let closedScale: CGFloat = 0.12
    /// Spring of the growth; bounce 0.22 is a damping fraction of 0.78, about 2 % overshoot.
    static let openDuration: TimeInterval = 0.3
    static let openBounce: CGFloat = 0.22
    static let fadeIn: TimeInterval = 0.12
    static let closeDuration: TimeInterval = 0.2
    /// Reduce Motion: a plain fade both ways.
    static let plainFade: TimeInterval = 0.15
    /// Pause before the next look at a popover that is still leaving.
    static let retryDelay: TimeInterval = 0.02

    /// A quick second tap should reverse a fade-in immediately, without a flash at full opacity.
    static func fadeOutDelay(interruptedOpening: Bool) -> TimeInterval {
        interruptedOpening ? 0 : closeDuration / 2
    }

    /// Scales a view with these bounds about `tip`, a point in its own coordinates.
    static func transform(scale: CGFloat, tip: CGPoint, in bounds: CGRect) -> CGAffineTransform {
        let dx: CGFloat = tip.x - bounds.midX
        let dy: CGFloat = tip.y - bounds.midY
        return CGAffineTransform(a: scale, b: 0, c: 0, d: scale, tx: (1 - scale) * dx, ty: (1 - scale) * dy)
    }
}

/// Rounded rectangle and arrow as one outline.
enum PopoverShape {
    /// The card without its arrow.
    static func card(in bounds: CGRect, arrow: UIPopoverArrowDirection) -> CGRect {
        let height: CGFloat = PopoverMetrics.arrowHeight
        var body: CGRect = bounds
        if arrow == .up { body.origin.y += height; body.size.height -= height }
        else if arrow == .down { body.size.height -= height }
        else if arrow == .left { body.origin.x += height; body.size.width -= height }
        else if arrow == .right { body.size.width -= height }
        return body
    }

    /// Where the arrow points, on the edge of `bounds`; the centre without an arrow.
    static func tip(in bounds: CGRect, arrow: UIPopoverArrowDirection, offset: CGFloat) -> CGPoint {
        let body: CGRect = PopoverShape.card(in: bounds, arrow: arrow)
        let vertical: Bool = arrow == .up || arrow == .down
        guard vertical || arrow == .left || arrow == .right else { return CGPoint(x: bounds.midX, y: bounds.midY) }
        let length: CGFloat = vertical ? body.width : body.height
        let start: CGFloat = vertical ? body.minX : body.minY
        // Keeps the foot of the arrow off the rounded corner.
        let margin: CGFloat = min(PopoverMetrics.radius + 4, length / 2)
        let middle: CGFloat = (vertical ? bounds.midX : bounds.midY) + offset
        let center: CGFloat = min(max(middle, start + margin), start + length - margin)
        if arrow == .up { return CGPoint(x: center, y: bounds.minY) }
        if arrow == .down { return CGPoint(x: center, y: bounds.maxY) }
        if arrow == .left { return CGPoint(x: bounds.minX, y: center) }
        return CGPoint(x: bounds.maxX, y: center)
    }

    static func path(in bounds: CGRect, arrow: UIPopoverArrowDirection, offset: CGFloat) -> CGPath {
        let height: CGFloat = PopoverMetrics.arrowHeight
        let body: CGRect = PopoverShape.card(in: bounds, arrow: arrow)
        guard body.width > 0, body.height > 0 else { return CGPath(rect: .zero, transform: nil) }
        let radius: CGFloat = min(PopoverMetrics.radius, body.width / 2, body.height / 2)
        let card: CGPath = Path(roundedRect: body, cornerRadius: radius, style: .continuous).cgPath
        let vertical: Bool = arrow == .up || arrow == .down
        guard vertical || arrow == .left || arrow == .right else { return card }

        let point: CGPoint = PopoverShape.tip(in: bounds, arrow: arrow, offset: offset)
        let transform: CGAffineTransform
        if arrow == .up {
            transform = CGAffineTransform(a: 1, b: 0, c: 0, d: 1, tx: point.x, ty: point.y)
        } else if arrow == .down {
            transform = CGAffineTransform(a: -1, b: 0, c: 0, d: -1, tx: point.x, ty: point.y)
        } else if arrow == .left {
            transform = CGAffineTransform(a: 0, b: -1, c: 1, d: 0, tx: point.x, ty: point.y)
        } else {
            transform = CGAffineTransform(a: 0, b: 1, c: -1, d: 0, tx: point.x, ty: point.y)
        }
        // Tip at the origin, pointing up; the last points reach into the card so both merge.
        let tip = CGMutablePath()
        tip.move(to: CGPoint(x: -15, y: 13), transform: transform)
        tip.addQuadCurve(to: CGPoint(x: -11, y: 11.3), control: CGPoint(x: -12.5, y: 13), transform: transform)
        tip.addLine(to: CGPoint(x: -2.75, y: 1.8), transform: transform)
        tip.addQuadCurve(to: CGPoint(x: 2.75, y: 1.8), control: CGPoint(x: 0, y: -1.4), transform: transform)
        tip.addLine(to: CGPoint(x: 11, y: 11.3), transform: transform)
        tip.addQuadCurve(to: CGPoint(x: 15, y: 13), control: CGPoint(x: 12.5, y: 13), transform: transform)
        tip.addLine(to: CGPoint(x: 11, y: 15), transform: transform)
        tip.addLine(to: CGPoint(x: -11, y: 15), transform: transform)
        tip.closeSubpath()
        return card.union(tip)
    }

    /// The arrow edge asked for, plus its opposite when the popover only fits there.
    static func directions(for edge: Edge, anchor: CGRect, bounds: CGRect, size: CGSize) -> UIPopoverArrowDirection {
        let preferred: UIPopoverArrowDirection
        let opposite: UIPopoverArrowDirection
        let room: CGFloat
        let otherRoom: CGFloat
        let needed: CGFloat
        switch edge {
        case .top:
            preferred = .up; opposite = .down
            room = bounds.maxY - anchor.maxY; otherRoom = anchor.minY - bounds.minY; needed = size.height
        case .bottom:
            preferred = .down; opposite = .up
            room = anchor.minY - bounds.minY; otherRoom = bounds.maxY - anchor.maxY; needed = size.height
        case .leading:
            preferred = .left; opposite = .right
            room = bounds.maxX - anchor.maxX; otherRoom = anchor.minX - bounds.minX; needed = size.width
        case .trailing:
            preferred = .right; opposite = .left
            room = anchor.minX - bounds.minX; otherRoom = bounds.maxX - anchor.maxX; needed = size.width
        }
        if room >= needed + PopoverMetrics.arrowHeight || room >= otherRoom { return preferred }
        return [preferred, opposite]
    }
}

/// The popover's soft shadow as a picture. A live layer shadow this wide is blurred again in every frame
/// of the presentation. Sigma and opacity give the luminance of the reference photos on a white page.
enum PopoverShadow {
    static let sigma: CGFloat = 82
    static let opacity: CGFloat = 0.18
    static let padding: CGFloat = 3 * sigma
    /// Points per pixel; the picture is all blur.
    private static let step: CGFloat = 8
    private static let cache = NSCache<NSString, UIImage>()

    /// The shadow of a card of this size, `padding` larger on every side. One picture per size, because a
    /// stretched nine-patch is only right for cards larger than the blur.
    static func image(card: CGSize) -> UIImage? {
        let key = "\(Int(card.width))x\(Int(card.height))" as NSString
        if let cached = cache.object(forKey: key) { return cached }
        // A Gaussian blurred rectangle is the product of one profile per axis; the corners vanish in it.
        func profile(_ length: CGFloat) -> [CGFloat] {
            let total: CGFloat = length + 2 * padding
            let count: Int = max(1, Int((total / step).rounded(.up)))
            let scale: CGFloat = sigma * CGFloat(2).squareRoot()
            return (0..<count).map { index in
                let position: CGFloat = (CGFloat(index) + 0.5) * total / CGFloat(count) - padding
                return (erf(position / scale) - erf((position - length) / scale)) / 2
            }
        }
        let columns: [CGFloat] = profile(card.width), rows: [CGFloat] = profile(card.height)
        // Premultiplied black: only the alpha bytes are set.
        var pixels = [UInt8](repeating: 0, count: columns.count * rows.count * 4)
        for (y, row) in rows.enumerated() {
            for (x, column) in columns.enumerated() {
                pixels[(y * columns.count + x) * 4 + 3] = UInt8((opacity * row * column * 255).rounded())
            }
        }
        guard let provider = CGDataProvider(data: Data(pixels) as CFData),
              let picture = CGImage(width: columns.count, height: rows.count, bitsPerComponent: 8, bitsPerPixel: 32,
                                    bytesPerRow: columns.count * 4, space: CGColorSpaceCreateDeviceRGB(),
                                    bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue),
                                    provider: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent)
        else { return nil }
        let image = UIImage(cgImage: picture)
        cache.setObject(image, forKey: key)
        return image
    }
}

/// UIKit gives the background view's layer a shadow of its own, which would darken ours.
private final class ShadowlessLayer: CALayer {
    override var shadowOpacity: Float {
        get { super.shadowOpacity }
        set { super.shadowOpacity = 0 }
    }
}

/// Draws the popover's card, arrow and shadow in the surface colour of its content.
final class GoodnotesPopoverBackground: UIPopoverBackgroundView {
    static let cornerRadius: CGFloat = PopoverMetrics.radius
    /// Colour for the next instance; UIKit creates it itself.
    static var nextSurface: UIColor = UIColor(Theme.popover)

    private let shape = CAShapeLayer()
    private let shadow = UIImageView()
    private var offsetValue: CGFloat = 0
    private var directionValue: UIPopoverArrowDirection = .up
    private struct Geometry: Equatable {
        let bounds: CGRect
        let arrow: UIPopoverArrowDirection
        let offset: CGFloat
    }
    private var drawnGeometry: Geometry?

    var surface: UIColor = .black {
        didSet {
            // A standalone shape layer otherwise trails the page's background with an implicit fade.
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            shape.fillColor = surface.cgColor
            CATransaction.commit()
        }
    }
    /// The drawn card with its arrow, in this view's coordinates.
    var outline: CGPath? { shape.path }

    override var arrowOffset: CGFloat {
        get { offsetValue }
        set { offsetValue = newValue; setNeedsLayout() }
    }
    override var arrowDirection: UIPopoverArrowDirection {
        get { directionValue }
        set { directionValue = newValue; setNeedsLayout() }
    }
    override class func arrowBase() -> CGFloat { PopoverMetrics.arrowBase }
    override class func arrowHeight() -> CGFloat { PopoverMetrics.arrowHeight }
    override class func contentViewInsets() -> UIEdgeInsets { .zero }
    override class var wantsDefaultContentAppearance: Bool { false }
    override class var layerClass: AnyClass { ShadowlessLayer.self }

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .clear
        surface = Self.nextSurface
        shape.fillColor = surface.cgColor
        addSubview(shadow)
        layer.addSublayer(shape)
    }
    @available(*, unavailable) required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    override func layoutSubviews() {
        super.layoutSubviews()
        // UIKit can lay out the same target repeatedly while a page changes size.
        // Reinstalling the path animation on each pass would restart its easing.
        let geometry = Geometry(bounds: bounds, arrow: directionValue, offset: offsetValue)
        guard drawnGeometry != geometry else { return }
        let sameEdge = drawnGeometry?.arrow == directionValue
        drawnGeometry = geometry
        let next: CGPath = PopoverShape.path(in: bounds, arrow: directionValue, offset: offsetValue)
        let previous: CGPath? = shape.presentation()?.path ?? shape.path
        shape.removeAnimation(forKey: "path")
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        shape.frame = bounds
        shape.path = next
        CATransaction.commit()
        let card: CGRect = PopoverShape.card(in: bounds, arrow: directionValue)
        if card.width > 0, card.height > 0 {
            shadow.image = PopoverShadow.image(card: card.size)
            let frame: CGRect = card.insetBy(dx: -PopoverShadow.padding, dy: -PopoverShadow.padding)
            // The first frame appears in place; later size changes animate it.
            if shadow.frame.isEmpty { UIView.performWithoutAnimation { shadow.frame = frame } }
            else { shadow.frame = frame }
        } else {
            shadow.image = nil
        }
        // A size change animates the view; the outline follows with the same timing.
        let resize: CAAnimation? = layer.animation(forKey: "bounds.size") ?? layer.animation(forKey: "bounds")
        guard sameEdge, !bounds.isEmpty, let timing = resize as? CABasicAnimation,
              let previous, !previous.boundingBoxOfPath.isEmpty else { return }
        guard let animation = timing.copy() as? CABasicAnimation else { return }
        animation.keyPath = "path"
        animation.isAdditive = false
        animation.fromValue = previous
        animation.toValue = next
        shape.add(animation, forKey: "path")
    }
}

private struct PopoverSurfaceKey: PreferenceKey {
    static var defaultValue: Color? = nil
    static func reduce(value: inout Color?, nextValue: () -> Color?) { value = nextValue() ?? value }
}

private struct InGoodnotesPopoverKey: EnvironmentKey { static let defaultValue = false }
private struct ClosePopoverKey: EnvironmentKey { static let defaultValue: (() -> Void)? = nil }

extension EnvironmentValues {
    /// True inside the content of a `goodnotesPopover`.
    var isInGoodnotesPopover: Bool {
        get { self[InGoodnotesPopoverKey.self] }
        set { self[InGoodnotesPopoverKey.self] = newValue }
    }
    /// Closes the popover around this view. Content must use this and not `dismiss`, which is the anchor's
    /// and would close the screen behind the popover. Nil outside a popover and to be cleared for its sheets.
    var closePopover: (() -> Void)? {
        get { self[ClosePopoverKey.self] }
        set { self[ClosePopoverKey.self] = newValue }
    }
}

/// Colour of popover content, which its arrow shares. Outside our presenter it styles the system presentation.
private struct PopoverSurfaceModifier: ViewModifier {
    @Environment(\.isInGoodnotesPopover) private var inPopover
    let color: Color

    @ViewBuilder func body(content: Content) -> some View {
        if inPopover {
            content.preference(key: PopoverSurfaceKey.self, value: color)
        } else {
            content.presentationBackground(color).presentationCompactAdaptation(.popover)
        }
    }
}

struct PopoverHostRoot: View {
    let content: AnyView
    let environment: EnvironmentValues
    let close: () -> Void
    let surfaceChanged: (Color) -> Void

    var body: some View {
        content
            .clipShape(RoundedRectangle(cornerRadius: PopoverMetrics.radius, style: .continuous))
            .onPreferenceChange(PopoverSurfaceKey.self) { color in if let color { surfaceChanged(color) } }
            .environment(\.isInGoodnotesPopover, true)
            .environment(\.closePopover, close)
            .environment(\.colorScheme, .dark)
            .environment(\.horizontalSizeClass, .compact)
            // Outermost, so the values above win over the anchor's.
            .environment(\.self, environment)
    }
}

final class GoodnotesPopoverHost: UIHostingController<PopoverHostRoot> {
    private static let all = NSHashTable<GoodnotesPopoverHost>.weakObjects()
    /// True until the last popover has left the screen.
    static var isAnyOnScreen: Bool { all.allObjects.contains { $0.presentingViewController != nil } }

    enum Phase { case waiting, opening, open, closing, closed }

    weak var presenter: GoodnotesPopoverPresenter?
    private(set) var phase: Phase = .waiting
    /// Run once the popover has left the screen.
    private var closed: [() -> Void] = []
    /// The view hidden for the first frame; UIKit may hand out another one as `motionView` later.
    private weak var hiddenView: UIView?

    private func reveal() {
        hiddenView?.alpha = 1
        hiddenView = nil
    }

    /// Closes every popover without its animation, so that another one can take its place at once.
    static func dismissAllImmediately() {
        for host in all.allObjects where host.presentingViewController != nil {
            // A closing one has reset its binding already, which may since be set again.
            if host.phase != .closing { host.presenter?.requestClose() }
            host.close(animated: false)
        }
    }

    /// What is scaled and faded: card, content and shadow together.
    private var motionView: UIView? {
        guard let popover = popoverPresentationController else { return nil }
        if let container = popover.containerView, container !== view.window { return container }
        return popover.presentedView
    }

    /// The arrow tip in the coordinates of `target`, which has to be untransformed.
    private func arrowTip(in target: UIView) -> CGPoint {
        if let background = GoodnotesPopoverPresenter.background(in: target), !background.bounds.isEmpty {
            let tip: CGPoint = PopoverShape.tip(in: background.bounds, arrow: background.arrowDirection, offset: background.arrowOffset)
            return background.convert(tip, to: target)
        }
        if let popover = popoverPresentationController, let source = popover.sourceView {
            return source.convert(CGPoint(x: popover.sourceRect.midX, y: popover.sourceRect.midY), to: target)
        }
        return CGPoint(x: target.bounds.midX, y: target.bounds.midY)
    }

    override func viewIsAppearing(_ animated: Bool) {
        super.viewIsAppearing(animated)
        guard phase == .waiting else { return }
        // Presented without the system's animation: unseen until ours starts on the next turn.
        hiddenView = motionView
        hiddenView?.alpha = 0
        DispatchQueue.main.async { [weak self] in self?.animateIn() }
    }

    func animateIn() {
        guard phase == .waiting else { return }
        guard let target = motionView else {
            reveal()
            phase = .open
            return
        }
        // The animation below takes `target` to full opacity; any other hidden view gets it back now.
        if hiddenView !== target { reveal() }
        hiddenView = nil
        phase = .opening
        target.layoutIfNeeded()
        let settle: (Bool) -> Void = { [weak self] _ in
            if self?.phase == .opening { self?.phase = .open }
        }
        if UIAccessibility.isReduceMotionEnabled {
            target.alpha = 0
            UIView.animate(withDuration: PopoverMotion.plainFade, delay: 0, options: [.allowUserInteraction], animations: { target.alpha = 1 }, completion: settle)
            return
        }
        let start: CGAffineTransform = PopoverMotion.transform(scale: PopoverMotion.openScale, tip: arrowTip(in: target), in: target.bounds)
        UIView.performWithoutAnimation {
            target.transform = start
            target.alpha = 0
        }
        // The model value is the final one, so a touch during the growth already meets the full popover.
        UIView.animate(springDuration: PopoverMotion.openDuration, bounce: PopoverMotion.openBounce, initialSpringVelocity: 0, delay: 0,
                       options: [.allowUserInteraction], animations: { target.transform = .identity }, completion: settle)
        UIView.animate(withDuration: PopoverMotion.fadeIn, delay: 0, options: [.curveLinear, .allowUserInteraction], animations: { target.alpha = 1 }, completion: nil)
    }

    /// Shrinks back into the arrow and leaves. Safe to call again; `animated: false` leaves at once.
    func close(animated: Bool, completion: @escaping () -> Void = {}) {
        if phase == .closed && presentingViewController == nil {
            completion()
            return
        }
        closed.append(completion)
        if phase == .closing {
            if !animated { leave() }
            return
        }
        let unseen: Bool = phase == .waiting
        let interruptedOpening = phase == .opening
        if !unseen { reveal() }
        phase = .closing
        // A sheet opened from the popover covers it, so only the system can take both away.
        guard animated, !unseen, presentedViewController == nil, presentingViewController != nil, let target = motionView else {
            leave()
            return
        }
        // Touches meant for what lies behind go there at once.
        target.isUserInteractionEnabled = false
        // It leaves when the animation ends; this also does it if that end is never reported.
        DispatchQueue.main.asyncAfter(deadline: .now() + PopoverMotion.closeDuration + 0.3) { self.leave() }
        if UIAccessibility.isReduceMotionEnabled {
            UIView.animate(withDuration: PopoverMotion.plainFade, delay: 0, options: [.beginFromCurrentState], animations: { target.alpha = 0 }) { [weak self] _ in self?.leave() }
            return
        }
        // Opening sets the model transform to identity. Reassigning it here can cancel
        // the in-flight spring before beginFromCurrentState samples the visible scale.
        let end: CGAffineTransform = PopoverMotion.transform(scale: PopoverMotion.closedScale, tip: arrowTip(in: target), in: target.bounds)
        UIView.animate(withDuration: PopoverMotion.closeDuration, delay: 0, options: [.curveEaseInOut, .beginFromCurrentState], animations: { target.transform = end }) { [weak self] _ in self?.leave() }
        let delay = PopoverMotion.fadeOutDelay(interruptedOpening: interruptedOpening)
        UIView.animate(withDuration: PopoverMotion.closeDuration - delay, delay: delay, options: [.curveEaseIn, .beginFromCurrentState], animations: { target.alpha = 0 }, completion: nil)
    }

    private func leave() {
        guard phase == .closing else { return }
        guard let presenting = presentingViewController else {
            finish()
            return
        }
        if isBeingPresented {
            DispatchQueue.main.asyncAfter(deadline: .now() + PopoverMotion.retryDelay) { [weak self] in self?.leave() }
            return
        }
        if isBeingDismissed { return }
        // Kept alive until it has gone: the anchor that owned it may be gone already.
        presenting.dismiss(animated: presentedViewController != nil) { self.finish() }
    }

    private func finish() {
        guard phase != .closed else { return }
        phase = .closed
        reveal()
        let actions: [() -> Void] = closed
        closed = []
        for action in actions { action() }
    }

    /// The system repositions the popover on rotation, which needs it untransformed.
    override func viewWillTransition(to size: CGSize, with coordinator: UIViewControllerTransitionCoordinator) {
        super.viewWillTransition(to: size, with: coordinator)
        if phase == .opening, let target = motionView {
            target.layer.removeAllAnimations()
            target.transform = .identity
            target.alpha = 1
            phase = .open
        } else if phase == .closing {
            leave()
        }
    }

    override init(rootView: PopoverHostRoot) {
        super.init(rootView: rootView)
        Self.all.add(self)
    }
    @available(*, unavailable) required dynamic init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    override func accessibilityPerformEscape() -> Bool {
        presenter?.requestClose()
        return true
    }
}

/// Owns the presentation of one anchor. A request made while another popover is still
/// on screen waits for it instead of being dropped.
@MainActor final class GoodnotesPopoverPresenter: NSObject, UIPopoverPresentationControllerDelegate {
    struct Request {
        var content: AnyView
        var environment: EnvironmentValues
        var arrowEdge: Edge
        var anchorPoint: UnitPoint?
        var passthrough: Bool
        var surface: Color
    }

    private(set) var host: GoodnotesPopoverHost?
    private var request: Request?
    private var surface: Color = Theme.popover
    private var dismissed: () -> Void = {}
    private weak var anchor: UIView?
    private var scheduled = false
    private var attempts = 0

    func update(anchor: UIView, request: Request?, dismissed: @escaping () -> Void) {
        self.anchor = anchor
        self.dismissed = dismissed
        if request != nil && self.request == nil { attempts = 0 }
        self.request = request
        if let request {
            if let host, !host.isBeingDismissed, host.phase != .closing { host.rootView = root(request) }
            schedule()
        } else if host != nil {
            schedule()
        }
    }

    /// Closes from inside (escape, or another popover taking its place) and resets the binding.
    func requestClose() {
        request = nil
        dismissed()
        schedule()
    }

    /// The anchor left the hierarchy.
    func tearDown() {
        request = nil
        guard let host else { return }
        self.host = nil
        host.close(animated: true)
    }

    func anchorMoved() { if request != nil { schedule() } }

    private func schedule(after delay: TimeInterval = 0) {
        guard !scheduled else { return }
        scheduled = true
        DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
            guard let self else { return }
            self.scheduled = false
            self.reconcile()
        }
    }

    private func reconcile() {
        guard let request else {
            guard let host else { return }
            if host.presentingViewController == nil { self.host = nil }
            else if host.phase == .closing { return }
            else if host.isBeingPresented || host.isBeingDismissed { schedule(after: PopoverMotion.retryDelay) }
            else { host.close(animated: true) { [weak self] in self?.schedule() } }
            return
        }
        guard let anchor, let window = anchor.window else { return }
        if let host {
            if host.presentingViewController != nil && host.phase == .closing {
                // Asked for again while still shrinking.
                host.close(animated: false)
                retry()
                return
            }
            if host.isBeingDismissed { retry(); return }
            if host.presentingViewController != nil { return }
            self.host = nil
        }
        var responder: UIResponder? = anchor
        while let current = responder, !(current is UIViewController) { responder = current.next }
        guard var top = (responder as? UIViewController) ?? window.rootViewController else { retry(); return }
        while let parent = top.parent { top = parent }
        if let other = top.presentedViewController {
            // The old one goes at once and the new one grows, as in the original.
            if !other.isBeingDismissed, let old = other as? GoodnotesPopoverHost {
                if old.phase != .closing { old.presenter?.requestClose() }
                old.close(animated: false)
            }
            retry()
            return
        }
        if top.isBeingDismissed || top.isBeingPresented { retry(); return }
        present(request, from: top, anchor: anchor, window: window)
    }

    private func retry() {
        attempts += 1
        if attempts > 100 {
            // Something else keeps the screen: give the flag back rather than leaving it set.
            request = nil
            dismissed()
            return
        }
        schedule(after: PopoverMotion.retryDelay)
    }

    private func root(_ request: Request) -> PopoverHostRoot {
        PopoverHostRoot(content: request.content, environment: request.environment, close: { [weak self] in self?.requestClose() }) { [weak self] color in
            self?.apply(surface: color)
        }
    }

    private func apply(surface color: Color) {
        surface = color
        GoodnotesPopoverBackground.nextSurface = UIColor(color)
        if let container = host?.popoverPresentationController?.containerView {
            Self.background(in: container)?.surface = UIColor(color)
        }
    }

    static func background(in view: UIView) -> GoodnotesPopoverBackground? {
        if let found = view as? GoodnotesPopoverBackground { return found }
        for child in view.subviews {
            if let found = background(in: child) { return found }
        }
        return nil
    }

    private func present(_ request: Request, from presenting: UIViewController, anchor: UIView, window: UIWindow) {
        attempts = 0
        surface = request.surface
        let host = GoodnotesPopoverHost(rootView: root(request))
        host.presenter = self
        host.modalPresentationStyle = .popover
        host.sizingOptions = [.preferredContentSize, .intrinsicContentSize]
        host.overrideUserInterfaceStyle = .dark
        host.view.backgroundColor = .clear
        let ideal: CGSize = host.view.intrinsicContentSize
        if ideal.width > 0 && ideal.height > 0 && ideal.width < 10_000 && ideal.height < 10_000 {
            host.preferredContentSize = ideal
        }
        guard let popover = host.popoverPresentationController else { return }
        let rect: CGRect = sourceRect(in: anchor, point: request.anchorPoint)
        popover.sourceView = anchor
        popover.sourceRect = rect
        popover.permittedArrowDirections = PopoverShape.directions(
            for: request.arrowEdge, anchor: anchor.convert(rect, to: window),
            bounds: window.bounds.inset(by: window.safeAreaInsets), size: host.preferredContentSize)
        popover.popoverBackgroundViewClass = GoodnotesPopoverBackground.self
        if request.passthrough, let scene = window.windowScene {
            popover.passthroughViews = PopoverPassthrough.regions(in: scene)
        }
        popover.delegate = self
        self.host = host
        GoodnotesPopoverBackground.nextSurface = UIColor(surface)
        // Our own animation replaces the system's; see `GoodnotesPopoverHost.animateIn`.
        presenting.present(host, animated: false) { [weak self, weak host] in
            host?.animateIn()
            guard let self else { return }
            self.apply(surface: self.surface)
            self.schedule()
        }
    }

    private func sourceRect(in view: UIView, point: UnitPoint?) -> CGRect {
        guard let point else { return view.bounds }
        return CGRect(x: view.bounds.width * point.x, y: view.bounds.height * point.y, width: 1, height: 1)
    }

    func adaptivePresentationStyle(for controller: UIPresentationController, traitCollection: UITraitCollection) -> UIModalPresentationStyle { .none }

    /// A tap outside and the escape key: closed by us, with our animation, instead of the system's.
    func presentationControllerShouldDismiss(_ presentationController: UIPresentationController) -> Bool {
        guard presentationController.presentedViewController === host else { return true }
        requestClose()
        return false
    }

    func presentationControllerDidDismiss(_ presentationController: UIPresentationController) {
        guard presentationController.presentedViewController === host else { return }
        host = nil
        request = nil
        dismissed()
    }

    func popoverPresentationController(_ popoverPresentationController: UIPopoverPresentationController, willRepositionPopoverTo rect: UnsafeMutablePointer<CGRect>, in view: AutoreleasingUnsafeMutablePointer<UIView>) {
        guard let anchor else { return }
        rect.pointee = sourceRect(in: anchor, point: request?.anchorPoint)
        view.pointee = anchor
    }
}

final class PopoverAnchorView: UIView {
    var moved: (() -> Void)?
    override func didMoveToWindow() {
        super.didMoveToWindow()
        if window != nil { moved?() }
    }
}

private struct GoodnotesPopoverAnchor: UIViewRepresentable {
    let request: GoodnotesPopoverPresenter.Request?
    let dismissed: () -> Void

    func makeCoordinator() -> GoodnotesPopoverPresenter { GoodnotesPopoverPresenter() }
    func makeUIView(context: Context) -> PopoverAnchorView {
        let view = PopoverAnchorView(frame: .zero)
        view.isUserInteractionEnabled = false
        view.backgroundColor = .clear
        let coordinator = context.coordinator
        view.moved = { [weak coordinator] in coordinator?.anchorMoved() }
        return view
    }
    func updateUIView(_ view: PopoverAnchorView, context: Context) {
        context.coordinator.update(anchor: view, request: request, dismissed: dismissed)
    }
    static func dismantleUIView(_ view: PopoverAnchorView, coordinator: GoodnotesPopoverPresenter) {
        coordinator.tearDown()
    }
}

private struct GoodnotesPopover<PopoverContent: View>: ViewModifier {
    @Environment(\.self) private var environment
    @Binding var isPresented: Bool
    let arrowEdge: Edge
    let anchorPoint: UnitPoint?
    let popoverContent: () -> PopoverContent

    func body(content: Content) -> some View {
        // Built here, so that what the content reads keeps this view (and the popover) up to date.
        let request: GoodnotesPopoverPresenter.Request? = isPresented
            ? GoodnotesPopoverPresenter.Request(content: AnyView(popoverContent()), environment: environment, arrowEdge: arrowEdge,
                                                anchorPoint: anchorPoint, passthrough: environment.popoverPassthrough, surface: Theme.popover)
            : nil
        let shown: Binding<Bool> = $isPresented
        return content.background {
            GoodnotesPopoverAnchor(request: request, dismissed: { shown.wrappedValue = false })
                .allowsHitTesting(false)
        }
    }
}

extension View {
    /// Every popover looks like the original: dark card of one radius with an arrow, never a full-screen sheet.
    func goodnotesPopover<Content: View>(isPresented: Binding<Bool>, arrowEdge: Edge = .top, anchorPoint: UnitPoint? = nil, @ViewBuilder content: @escaping () -> Content) -> some View {
        modifier(GoodnotesPopover(isPresented: isPresented, arrowEdge: arrowEdge, anchorPoint: anchorPoint, popoverContent: content))
    }

    func paintsPopover(_ color: Color) -> some View { modifier(PopoverSurfaceModifier(color: color)) }
}

// MARK: - Pages inside one popover

enum PopoverBackSwipe {
    static func progress(_ translation: CGSize, rtl: Bool) -> CGFloat {
        let travel = rtl ? -translation.width : translation.width
        guard travel > 1.5 * abs(translation.height) else { return 0 }
        return min(1, max(0, travel / 88))
    }

    static func shouldReturn(_ drag: CGSize, predicted: CGSize, rtl: Bool) -> Bool {
        let actual = progress(drag, rtl: rtl)
        return actual >= 0.75 || (actual >= 0.32 && progress(predicted, rtl: rtl) >= 1)
    }
}

/// The original never stacks popovers: a detail page replaces the content of the same one.
/// The root stays alive underneath, so going back finds its scroll position.
struct PopoverPages<Page: Hashable, Root: View, Detail: View>: View {
    @Binding var page: Page?
    let root: Root
    let detail: (Page) -> Detail
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    @Environment(\.layoutDirection) private var direction
    @GestureState private var swipe: CGFloat = 0

    // Restrict navigation to the margin so sliders keep their drag gestures.
    private var backEdge: some View {
        Color.clear.frame(width: 16)
            .contentShape(Rectangle())
            .accessibilityHidden(true)
            .gesture(DragGesture(minimumDistance: 10, coordinateSpace: .global)
                .updating($swipe) { value, state, _ in
                    state = PopoverBackSwipe.progress(value.translation, rtl: direction == .rightToLeft)
                }
                .onEnded { value in
                    if PopoverBackSwipe.shouldReturn(value.translation, predicted: value.predictedEndTranslation,
                                                    rtl: direction == .rightToLeft) { page = nil }
                })
    }

    init(page: Binding<Page?>, root: Root, @ViewBuilder detail: @escaping (Page) -> Detail) {
        _page = page
        self.root = root
        self.detail = detail
    }

    var body: some View {
        let atRoot: Bool = page == nil
        ActivePageLayout(active: atRoot ? 0 : 1) {
            root
                .opacity(atRoot ? 1 : (reduceMotion ? 0 : Double(swipe)))
                .offset(x: atRoot || reduceMotion ? 0 : (direction == .rightToLeft ? 24 : -24) * (1 - swipe))
                .allowsHitTesting(atRoot)
                .accessibilityHidden(!atRoot)
            ZStack(alignment: .topLeading) {
                if let page {
                    detail(page)
                        .overlay(alignment: .topLeading) {
                            PopoverBackButton { self.page = nil }.padding(.leading, 12).padding(.top, 10)
                        }
                        .opacity(reduceMotion ? 1 : 1 - Double(swipe) * 0.65)
                        .offset(x: reduceMotion ? 0 : (direction == .rightToLeft ? -32 : 32) * swipe)
                        .overlay(alignment: .leading) { backEdge.padding(.top, 60) }
                        .accessibilityAction(.escape) { self.page = nil }
                        .transition(reduceMotion ? .identity : AnyTransition.offset(x: direction == .rightToLeft ? -24 : 24).combined(with: .opacity))
                }
            }
            .allowsHitTesting(!atRoot)
            .accessibilityHidden(atRoot)
        }
        .clipped()
        .editorAnimation(EditorMotion.popoverPage, value: page)
    }
}

struct PopoverBackButton: View {
    let action: () -> Void
    var body: some View {
        Button(action: action) {
            Image(systemName: "chevron.left")
                .font(.system(size: 17, weight: .medium))
                .foregroundStyle(.white)
                .frame(width: 44, height: 44)
                .background(Theme.card, in: Circle())
                .overlay { Circle().stroke(.white.opacity(0.14), lineWidth: 0.75) }
        }
        .buttonStyle(.solidPlain)
        .accessibilityLabel("Zurück")
    }
}

/// Takes the size of the active page only, while all pages stay in the hierarchy.
private struct ActivePageLayout: Layout {
    let active: Int

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        guard subviews.indices.contains(active) else { return .zero }
        return subviews[active].sizeThatFits(proposal)
    }
    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        for index in subviews.indices {
            let size: ProposedViewSize = index == active ? ProposedViewSize(bounds.size) : .unspecified
            subviews[index].place(at: bounds.origin, anchor: .topLeading, proposal: size)
        }
    }
}
