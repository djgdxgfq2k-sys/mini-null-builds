import SwiftUI
import UIKit

/// The export window as the original shows it: a form sheet that fades in while growing from 96 % over the
/// dimmed screen, instead of sliding up, and leaves the same way. Size, dimming, keyboard handling, tap
/// outside and the sheets inside it stay the system's.
final class FadeSheetHost: UIHostingController<AnyView> {
    static let startScale: CGFloat = 0.96
    /// Initial expanded height before the SwiftUI size anchor attaches.
    static let size = CGSize(width: 540, height: 650)
    /// The window left the screen, however that happened.
    var gone: () -> Void = {}

    override init(rootView: AnyView) {
        super.init(rootView: rootView)
        modalPresentationStyle = .formSheet
        modalTransitionStyle = .crossDissolve
        preferredContentSize = Self.size
        overrideUserInterfaceStyle = .dark
        view.backgroundColor = UIColor(Theme.surface)
        sheetPresentationController?.preferredCornerRadius = PopoverMetrics.radius
    }
    @available(*, unavailable) required dynamic init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    override func viewIsAppearing(_ animated: Bool) {
        super.viewIsAppearing(animated)
        if animated && isBeingPresented { scale(from: Self.startScale, to: 1) }
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        // Full size once it is there, whatever became of the animation.
        presentationController?.presentedView?.transform = .identity
    }

    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        if animated && isBeingDismissed { scale(from: 1, to: Self.startScale) }
    }

    override func viewDidDisappear(_ animated: Bool) {
        super.viewDidDisappear(animated)
        // A sheet of its own may cover it, which is no reason to give up.
        if isBeingDismissed || presentingViewController == nil { gone() }
    }

    private func scale(from start: CGFloat, to end: CGFloat) {
        guard !UIAccessibility.isReduceMotionEnabled, let coordinator = transitionCoordinator,
              let card = presentationController?.presentedView else { return }
        UIView.performWithoutAnimation { card.transform = CGAffineTransform(scaleX: start, y: start) }
        let accepted = coordinator.animate(alongsideTransition: { _ in card.transform = CGAffineTransform(scaleX: end, y: end) },
                                           completion: { _ in card.transform = .identity })
        if !accepted { UIView.performWithoutAnimation { card.transform = .identity } }
    }
}

/// Presents and dismisses the `FadeSheetHost` of one item binding.
@MainActor final class FadeSheetPresenter {
    private(set) var host: FadeSheetHost?
    private var wanted: AnyHashable?
    private var generation: UInt = 0
    private weak var anchor: UIViewController?
    private var content: @MainActor () -> AnyView = { AnyView(EmptyView()) }
    private var reset: @MainActor () -> Void = {}

    func update(anchor: UIViewController, id: AnyHashable?, content: @escaping @MainActor () -> AnyView, reset: @escaping @MainActor () -> Void) {
        self.anchor = anchor
        self.content = content
        self.reset = reset
        guard id != wanted else { return }
        close()
        wanted = id
        if id != nil { present(generation: generation, attempt: 0) }
    }

    /// Takes the window away, after a sheet inside it that is just leaving.
    func close() {
        // Even a new request with the same ID gets its own wait budget.
        generation &+= 1
        wanted = nil
        guard let old = host else { return }
        host = nil
        Self.dismiss(old, attempt: 0)
    }

    // The SwiftUI anchor can disappear halfway through presentation. Finish dismissing
    // the outgoing host even when its coordinator has already been released.
    private static func dismiss(_ old: FadeSheetHost, attempt: Int) {
        DispatchQueue.main.async {
            guard let presenting = old.presentingViewController, !old.isBeingDismissed else { return }
            if attempt < 40 && (old.isBeingPresented || old.presentedViewController?.isBeingDismissed == true) {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) { Self.dismiss(old, attempt: attempt + 1) }
                return
            }
            presenting.dismiss(animated: true)
        }
    }

    private func present(generation: UInt, attempt: Int) {
        DispatchQueue.main.asyncAfter(deadline: .now() + (attempt == 0 ? 0 : 0.05)) { [weak self] in
            guard let self, self.generation == generation, self.wanted != nil, self.host == nil else { return }
            var top: UIViewController? = self.anchor?.view.window?.rootViewController
            // Stop at the outgoing export, even if it is covered by its own options sheet.
            while let next = top?.presentedViewController, !(top is FadeSheetHost) { top = next }
            // UIKit refuses a presentation while a menu, popover or alert is still leaving.
            let busy: Bool = top == nil || top?.isBeingDismissed == true || top?.isBeingPresented == true
                || top is UIAlertController || top is FadeSheetHost || GoodnotesPopoverHost.isAnyOnScreen
            guard let top, !busy else {
                if attempt < 40 { self.present(generation: generation, attempt: attempt + 1) }
                else { self.wanted = nil; self.reset() }
                return
            }
            let host = FadeSheetHost(rootView: self.content())
            host.gone = { [weak self, weak host] in
                // Dismissed by the system (tap outside, swipe): give the binding back.
                guard let self, let host, self.host === host else { return }
                self.host = nil
                self.wanted = nil
                self.reset()
            }
            self.host = host
            top.present(host, animated: true)
        }
    }
}

private struct FadeSheetAnchor: UIViewControllerRepresentable {
    let id: AnyHashable?
    let content: @MainActor () -> AnyView
    let reset: @MainActor () -> Void

    func makeCoordinator() -> FadeSheetPresenter { FadeSheetPresenter() }
    func makeUIViewController(context: Context) -> UIViewController {
        let controller = UIViewController()
        controller.view.isUserInteractionEnabled = false
        controller.view.backgroundColor = .clear
        return controller
    }
    func updateUIViewController(_ controller: UIViewController, context: Context) {
        context.coordinator.update(anchor: controller, id: id, content: content, reset: reset)
    }
    static func dismantleUIViewController(_ controller: UIViewController, coordinator: FadeSheetPresenter) {
        coordinator.close()
    }
}

@MainActor private struct ExportWindowModifier: ViewModifier {
    @Binding var request: ExportRequest?
    let store: LibraryStore

    func body(content: Content) -> some View {
        content.background {
            FadeSheetAnchor(id: request.map { AnyHashable($0.id) }, content: window, reset: { request = nil })
                .allowsHitTesting(false)
                .accessibilityHidden(true)
        }
    }

    private func window() -> AnyView {
        guard let request else { return AnyView(EmptyView()) }
        return AnyView(ExportFlowView(store: store, request: request, close: { self.request = nil })
            .environmentObject(store)
            .tint(Theme.accent))
    }
}

extension View {
    /// The export window of the editor and the library.
    func exportWindow(_ request: Binding<ExportRequest?>, store: LibraryStore) -> some View {
        modifier(ExportWindowModifier(request: request, store: store))
    }
}

/// Keep the same host and sidebar alive while the export options fold away.
struct ExportWindowSize: UIViewControllerRepresentable {
    let expanded: Bool

    final class Anchor: UIViewController {
        var expanded = true
        override func didMove(toParent parent: UIViewController?) {
            super.didMove(toParent: parent)
            resize(animated: false)
        }

        func resize(animated: Bool) {
            var ancestor = parent
            while let current = ancestor, !(current is FadeSheetHost) { ancestor = current.parent }
            guard let host = ancestor as? FadeSheetHost else { return }
            let size = CGSize(width: 540, height: expanded ? 650 : 338)
            guard host.preferredContentSize != size else { return }
            let change: () -> Void = {
                host.preferredContentSize = size
                host.presentationController?.containerView?.layoutIfNeeded()
            }
            if animated && !UIAccessibility.isReduceMotionEnabled {
                UIView.animate(withDuration: 0.24, delay: 0, options: [.beginFromCurrentState, .curveEaseInOut], animations: change)
            } else {
                UIView.performWithoutAnimation(change)
            }
        }
    }

    func makeUIViewController(context: Context) -> Anchor {
        let anchor = Anchor()
        anchor.expanded = expanded
        anchor.view.isUserInteractionEnabled = false
        anchor.view.backgroundColor = .clear
        return anchor
    }

    func updateUIViewController(_ anchor: Anchor, context: Context) {
        guard anchor.expanded != expanded else { return }
        anchor.expanded = expanded
        anchor.resize(animated: true)
    }
}
