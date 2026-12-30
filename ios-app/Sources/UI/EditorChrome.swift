import SwiftUI
import UIKit

/// What a tap on a tool in the blue toolbar does.
enum ToolTap: Equatable {
    case select, toggleRow, openOptions, closeOptions, none

    /// A selected tool with a floating third row shows or hides that row; only the others have a popover of their own.
    static func resolve(selected: Bool, hasRow: Bool = false, hasOptions: Bool, optionsOpen: Bool) -> ToolTap {
        guard selected else { return .select }
        guard !hasRow else { return .toggleRow }
        guard hasOptions else { return .none }
        return optionsOpen ? .closeOptions : .openOptions
    }
}

/// The floating third row. Tools without one (lasso, hand, elements, laser) keep their options in popovers.
enum ContextRow: Hashable {
    case ink, eraser, shapes, text

    /// `hidden`: the row was put away by tapping its tool again.
    static func resolve(tool: EditorTool, readOnly: Bool, hidden: Bool = false) -> ContextRow? {
        guard !readOnly, !hidden else { return nil }
        switch tool {
        case .pen, .pencil, .marker, .shapes: return .ink
        case .eraser: return .eraser
        case .geometry: return .shapes
        case .text: return .text
        case .lasso, .hand, .elements, .laser: return nil
        }
    }
    var width: CGFloat {
        switch self {
        case .ink: return InkRowLayout.fullWidth
        case .eraser: return 362
        case .shapes: return 459
        case .text: return 500
        }
    }
}

enum EditorTabLayout {
    static let flare: CGFloat = 8.5

    static func width(available: CGFloat, count: Int) -> CGFloat {
        min(552, max(196, available / CGFloat(max(count, 1))))
    }
    /// The hairline left of a tab only separates two resting neighbours (or the first tab from the home button).
    static func showsSeparator(at index: Int, tabs: [String], active: String) -> Bool {
        guard tabs.indices.contains(index), tabs[index] != active else { return false }
        return index == 0 || tabs[index - 1] != active
    }
}

/// The active tab: rounded on top, its feet flaring outwards into the toolbar below.
struct ActiveTabShape: Shape {
    func path(in rect: CGRect) -> Path {
        let flare = EditorTabLayout.flare, radius: CGFloat = 8.5
        var path = Path()
        path.move(to: CGPoint(x: rect.minX - flare, y: rect.maxY))
        path.addQuadCurve(to: CGPoint(x: rect.minX, y: rect.maxY - flare), control: CGPoint(x: rect.minX, y: rect.maxY))
        path.addLine(to: CGPoint(x: rect.minX, y: rect.minY + radius))
        path.addQuadCurve(to: CGPoint(x: rect.minX + radius, y: rect.minY), control: CGPoint(x: rect.minX, y: rect.minY))
        path.addLine(to: CGPoint(x: rect.maxX - radius, y: rect.minY))
        path.addQuadCurve(to: CGPoint(x: rect.maxX, y: rect.minY + radius), control: CGPoint(x: rect.maxX, y: rect.minY))
        path.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY - flare))
        path.addQuadCurve(to: CGPoint(x: rect.maxX + flare, y: rect.maxY), control: CGPoint(x: rect.maxX, y: rect.maxY))
        path.closeSubpath()
        return path
    }
}

/// A tab switch asks for one short fade of the next canvas. It is only an added animation: the layer's
/// opacity stays 1, so the page is there even if the animation never runs.
@MainActor enum TabCrossFade {
    static let duration: CFTimeInterval = 0.15
    private static var gate = Gate()

    static func request() { gate.request(at: CACurrentMediaTime()) }

    static func consume() -> Bool {
        gate.consume(at: CACurrentMediaTime(), reduceMotion: UIAccessibility.isReduceMotionEnabled)
    }

    /// During a burst of switches, show each new page immediately instead of repeatedly
    /// fading up from a blank canvas. A consumed request can never affect a later page.
    @MainActor struct Gate {
        private var requested: CFTimeInterval?
        private var lastSwitch: CFTimeInterval?

        mutating func request(at time: CFTimeInterval) { requested = time }

        mutating func consume(at time: CFTimeInterval, reduceMotion: Bool) -> Bool {
            defer { requested = nil }
            guard let requested, time - requested < 1 else { return false }
            defer { lastSwitch = time }
            guard !reduceMotion else { return false }
            guard let lastSwitch else { return true }
            return time - lastSwitch >= TabCrossFade.duration
        }
    }
}

/// Carries the active tab's title into the view hierarchy, where tests can read it back; SwiftUI text cannot be.
struct ActiveTabMarker: UIViewRepresentable {
    let title: String

    final class Marker: UIView { var title = "" }

    func makeUIView(context: Context) -> Marker {
        let view = Marker()
        view.isUserInteractionEnabled = false
        view.backgroundColor = .clear
        return view
    }
    func updateUIView(_ view: Marker, context: Context) { view.title = title }
}

/// Visibility of the page counter: shown on `poke()`, hidden again after `linger` without one.
@MainActor final class PageIndicatorState: ObservableObject {
    @Published private(set) var visible = false
    private let linger: Duration
    private var deadline = ContinuousClock().now
    private var waiting: Task<Void, Never>?

    init(linger: Duration = .milliseconds(1800)) { self.linger = linger }

    /// Called for every scroll event: publishes only on change and keeps a single sleeping task.
    func poke() {
        deadline = ContinuousClock().now.advanced(by: linger)
        if !visible { visible = true }
        guard waiting == nil else { return }
        waiting = Task { [weak self] in
            while let end = self?.deadline, end > ContinuousClock().now {
                try? await Task.sleep(until: end, clock: .continuous)
            }
            self?.hide()
        }
    }
    private func hide() {
        waiting = nil
        if visible { visible = false }
    }
}

/// Observes the indicator on its own, so showing and hiding it never re-renders the editor.
@MainActor struct PageIndicatorFade<Content: View>: View {
    @ObservedObject var state: PageIndicatorState
    let content: Content

    var body: some View {
        content
            .opacity(state.visible ? 1 : 0)
            .allowsHitTesting(state.visible)
            .editorAnimation(.easeOut(duration: state.visible ? 0.15 : 0.25), value: state.visible)
    }
}

// MARK: - One tap on the toolbar closes a popover and acts

/// Regions of the editor that stay usable while a popover is open.
@MainActor enum PopoverPassthrough {
    private static let views = NSHashTable<PopoverPassthroughView>.weakObjects()

    static func register(_ view: PopoverPassthroughView) { views.add(view) }
    static func regions(in scene: UIWindowScene) -> [UIView] {
        views.allObjects.filter { $0.window?.windowScene === scene }
    }
    static func presentsPopover(_ window: UIWindow?) -> Bool {
        window?.rootViewController?.presentedViewController?.presentationController is UIPopoverPresentationController
    }
    /// True while a popover is on screen (including its dismissal) in a window that has an editor toolbar.
    static var isPresenting: Bool { views.allObjects.contains { presentsPopover($0.window) } }
}

/// Invisible area behind the toolbar. As a popover's passthrough view it forwards the touch to whatever
/// the window shows there; at any other time it is not hit.
final class PopoverPassthroughView: UIView {
    private var forwarding = false

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .clear
        PopoverPassthrough.register(self)
    }
    @available(*, unavailable) required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? {
        // The forwarded hit test walks over this view again.
        guard !forwarding, bounds.contains(point), PopoverPassthrough.presentsPopover(window),
              let root = window?.rootViewController?.view else { return nil }
        forwarding = true
        defer { forwarding = false }
        return root.hitTest(convert(point, to: root), with: event)
    }
}

struct PopoverPassthroughRegion: UIViewRepresentable {
    func makeUIView(context: Context) -> PopoverPassthroughView { PopoverPassthroughView(frame: .zero) }
    func updateUIView(_ view: PopoverPassthroughView, context: Context) {}
}

private struct PopoverEpochKey: EnvironmentKey { static let defaultValue = 0 }
private struct PopoverPassthroughKey: EnvironmentKey { static let defaultValue = false }

extension EnvironmentValues {
    /// Counts up whenever the editor closes its popovers; views with their own popover state observe it.
    var popoverEpoch: Int {
        get { self[PopoverEpochKey.self] }
        set { self[PopoverEpochKey.self] = newValue }
    }
    /// Set on the editor chrome only: popovers elsewhere keep swallowing the outside tap.
    var popoverPassthrough: Bool {
        get { self[PopoverPassthroughKey.self] }
        set { self[PopoverPassthroughKey.self] = newValue }
    }
}
