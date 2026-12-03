import UIKit

/// Presents the iOS print panel for a PDF file. The SwiftUI share popover is still dismissing when the
/// button is tapped, and UIKit refuses to present the print panel during that transition, so the
/// presentation is delayed and anchored to the top-right corner (where the Share button lives) on iPad.
@MainActor enum PrintPresenter {
    static func present(pdf url: URL, jobName: String, completion: @escaping () -> Void = {}) {
        let info = UIPrintInfo(dictionary: nil)
        info.outputType = .general
        info.jobName = jobName
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 600_000_000)
            let controller = UIPrintInteractionController.shared
            controller.printInfo = info
            controller.printingItem = url
            controller.showsNumberOfCopies = true
            var shown = false
            if let host = topViewController() {
                let view: UIView = host.view
                let anchor = CGRect(x: max(0, view.bounds.maxX - 56), y: view.safeAreaInsets.top + 24, width: 1, height: 1)
                shown = controller.present(from: anchor, in: view, animated: true) { _, _, _ in completion() }
            }
            if !shown { shown = controller.present(animated: true) { _, _, _ in completion() } }
            if !shown { completion() }
        }
    }

    private static func topViewController() -> UIViewController? {
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        let scene = scenes.first(where: { $0.activationState == .foregroundActive }) ?? scenes.first
        let window = scene?.windows.first(where: { $0.isKeyWindow }) ?? scene?.windows.first
        var top = window?.rootViewController
        while let presented = top?.presentedViewController { top = presented }
        return top
    }
}
