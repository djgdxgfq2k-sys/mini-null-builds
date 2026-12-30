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

    static func path(in bounds: CGRect, arrow: UIPopoverArrowDirection, offset: CGFloat) -> CGPath {
        let height: CGFloat = PopoverMetrics.arrowHeight
        let body: CGRect = PopoverShape.card(in: bounds, arrow: arrow)
        guard body.width > 0, body.height > 0 else { return CGPath(rect: .zero, transform: nil) }
        let radius: CGFloat = min(PopoverMetrics.radius, body.width / 2, body.height / 2)
        let card: CGPath = Path(roundedRect: body, cornerRadius: radius, style: .continuous).cgPath
        let vertical: Bool = arrow == .up || arrow == .down
        guard vertical || arrow == .left || arrow == .right else { return card }

        let length: CGFloat = vertical ? body.width : body.height
        let start: CGFloat = vertical ? body.minX : body.minY
        // Keeps the foot of the arrow off the rounded corner.
        let margin: CGFloat = min(PopoverMetrics.radius + 4, length / 2)
        let middle: CGFloat = (vertical ? bounds.midX : bounds.midY) + offset
        let center: CGFloat = min(max(middle, start + margin), start + length - margin)

        let transform: CGAffineTransform
        if arrow == .up {
            transform = CGAffineTransform(a: 1, b: 0, c: 0, d: 1, tx: center, ty: bounds.minY)
        } else if arrow == .down {
            transform = CGAffineTransform(a: -1, b: 0, c: 0, d: -1, tx: center, ty: bounds.maxY)
        } else if arrow == .left {
            transform = CGAffineTransform(a: 0, b: -1, c: 1, d: 0, tx: bounds.minX, ty: center)
        } else {
            transform = CGAffineTransform(a: 0, b: 1, c: -1, d: 0, tx: bounds.maxX, ty: center)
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

    var surface: UIColor = .black { didSet { shape.fillColor = surface.cgColor } }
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
        let next: CGPath = PopoverShape.path(in: bounds, arrow: directionValue, offset: offsetValue)
        let previous: CGPath? = shape.presentation()?.path ?? shape.path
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
        }
        // A size change animates the view; the outline follows with the same timing.
        let resize: CAAnimation? = layer.animation(forKey: "bounds.size") ?? layer.animation(forKey: "bounds")
        guard let timing = resize as? CABasicAnimation, let previous else { return }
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

    weak var presenter: GoodnotesPopoverPresenter?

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
            if let host, !host.isBeingDismissed { host.rootView = root(request) }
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
        Self.dismiss(host)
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
            else if host.isBeingPresented || host.isBeingDismissed { schedule(after: 0.05) }
            else { Self.dismiss(host); schedule(after: 0.05) }
            return
        }
        guard let anchor, let window = anchor.window else { return }
        if let host {
            if host.isBeingDismissed { retry(); return }
            if host.presentingViewController != nil { return }
            self.host = nil
        }
        var responder: UIResponder? = anchor
        while let current = responder, !(current is UIViewController) { responder = current.next }
        guard var top = (responder as? UIViewController) ?? window.rootViewController else { retry(); return }
        while let parent = top.parent { top = parent }
        if let other = top.presentedViewController {
            if !other.isBeingDismissed, let old = other as? GoodnotesPopoverHost {
                if let owner = old.presenter { owner.requestClose() } else { Self.dismiss(old) }
            }
            retry()
            return
        }
        if top.isBeingDismissed || top.isBeingPresented { retry(); return }
        present(request, from: top, anchor: anchor, window: window)
    }

    private func retry() {
        attempts += 1
        if attempts > 40 {
            // Something else keeps the screen: give the flag back rather than leaving it set.
            request = nil
            dismissed()
            return
        }
        schedule(after: 0.05)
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
        presenting.present(host, animated: true) { [weak self] in
            guard let self else { return }
            self.apply(surface: self.surface)
            self.schedule()
        }
    }

    private func sourceRect(in view: UIView, point: UnitPoint?) -> CGRect {
        guard let point else { return view.bounds }
        return CGRect(x: view.bounds.width * point.x, y: view.bounds.height * point.y, width: 1, height: 1)
    }

    /// Dismisses through the presenter, which also takes down a sheet opened from the popover.
    private static func dismiss(_ host: GoodnotesPopoverHost) {
        if host.isBeingPresented, let coordinator = host.transitionCoordinator {
            coordinator.animate(alongsideTransition: nil) { _ in host.presentingViewController?.dismiss(animated: true) }
        } else {
            host.presentingViewController?.dismiss(animated: true)
        }
    }

    func adaptivePresentationStyle(for controller: UIPresentationController, traitCollection: UITraitCollection) -> UIModalPresentationStyle { .none }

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

/// The original never stacks popovers: a detail page replaces the content of the same one.
/// The root stays alive underneath, so going back finds its scroll position.
struct PopoverPages<Page: Hashable, Root: View, Detail: View>: View {
    @Binding var page: Page?
    let root: Root
    let detail: (Page) -> Detail
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    init(page: Binding<Page?>, root: Root, @ViewBuilder detail: @escaping (Page) -> Detail) {
        _page = page
        self.root = root
        self.detail = detail
    }

    var body: some View {
        let atRoot: Bool = page == nil
        ActivePageLayout(active: atRoot ? 0 : 1) {
            root
                .opacity(atRoot ? 1 : 0)
                .offset(x: atRoot || reduceMotion ? 0 : -24)
                .allowsHitTesting(atRoot)
                .accessibilityHidden(!atRoot)
            ZStack(alignment: .topLeading) {
                if let page {
                    detail(page)
                        .overlay(alignment: .topLeading) {
                            PopoverBackButton { self.page = nil }.padding(.leading, 12).padding(.top, 10)
                        }
                        .transition(reduceMotion ? AnyTransition.opacity : AnyTransition.offset(x: 24).combined(with: .opacity))
                }
            }
        }
        .clipped()
        .animation(EditorMotion.popoverPage, value: page)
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
