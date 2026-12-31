import SwiftUI
import UIKit

enum PaperAppearance: String, CaseIterable {
    case original = "Original"
    case automatic = "Automatisch"
    case light = "Hell"
    case dark = "Dunkel"

    static func key(_ id: String) -> String { "nullmini.paperAppearance." + id }

    func inverted(source: UIColor, systemDark: Bool) -> Bool {
        guard self != .original else { return false }
        let targetDark = self == .automatic ? systemDark : self == .dark
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        guard source.getRed(&r, green: &g, blue: &b, alpha: &a) else { return false }
        let brightness = 0.2126 * r + 0.7152 * g + 0.0722 * b
        return (brightness < 0.5) != targetDark
    }
}

/// Read the scene rather than the dark editor chrome. A scene can move between displays.
private struct SceneAppearanceProbe: UIViewRepresentable {
    @Binding var dark: Bool
    final class Probe: UIView {
        var changed: ((Bool) -> Void)?
        weak var observed: UIWindowScene?
        override func didMoveToWindow() {
            super.didMoveToWindow()
            guard let scene = window?.windowScene, scene !== observed else { return }
            observed = scene
            scene.registerForTraitChanges([UITraitUserInterfaceStyle.self]) { [weak self] (source: UIWindowScene, _: UITraitCollection) in
                guard self?.observed === source else { return }
                self?.changed?(source.traitCollection.userInterfaceStyle == .dark)
            }
            DispatchQueue.main.async { [weak self] in
                guard let self, let scene = self.observed else { return }
                self.changed?(scene.traitCollection.userInterfaceStyle == .dark)
            }
        }
    }
    func makeUIView(context: Context) -> Probe {
        let view = Probe()
        view.changed = { dark = $0 }
        view.isUserInteractionEnabled = false
        return view
    }
    func updateUIView(_ uiView: Probe, context: Context) {}
}

struct PaperDisplay: ViewModifier {
    let appearance: PaperAppearance
    let color: String?
    @State private var dark = false
    func body(content: Content) -> some View {
        let invert = appearance.inverted(source: UIColor(hex: color ?? "#FFFFFF"), systemDark: dark)
        content
            .background(SceneAppearanceProbe(dark: $dark).frame(width: 0, height: 0))
            .overlay {
                if invert {
                    // Difference against white reverses luminance without touching saved page or ink data.
                    Color.white.blendMode(.difference).allowsHitTesting(false).accessibilityHidden(true)
                }
            }
    }
}

enum SurfaceStyle {
    static let radius: CGFloat = 18
    static let gap: CGFloat = 12
    static let shadowRadius: CGFloat = 12
    static let shadowOffset: CGFloat = 4
    static let settle = Animation.spring(response: 0.33, dampingFraction: 0.94)
}
