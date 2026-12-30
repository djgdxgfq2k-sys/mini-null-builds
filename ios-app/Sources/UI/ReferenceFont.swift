import SwiftUI
import UIKit
import CoreText

/// The original's interface typeface. The files are local-only (gitignored
/// `Resources/OriginalAssets/Fonts`); a build without them uses the system font.
enum ReferenceFont {
    static let folder: String = "OriginalAssets/Fonts"

    /// Registers the bundled files once (a `static let` is lazy and thread-safe).
    static let isAvailable: Bool = register(in: Bundle.main)

    /// Registers every TrueType file of `bundle` and reports whether the three used faces resolve.
    static func register(in bundle: Bundle) -> Bool {
        let urls: [URL] = bundle.urls(forResourcesWithExtension: "ttf", subdirectory: folder) ?? []
        if urls.isEmpty { return false }
        for url in urls {
            // Fails harmlessly when the face is already registered (UIAppFonts in a packaged build).
            _ = CTFontManagerRegisterFontsForURL(url as CFURL, .process, nil)
        }
        let names: [String] = ["Roobert-Regular", "Roobert-Medium", "Roobert-SemiBold"]
        return names.allSatisfy { UIFont(name: $0, size: 12) != nil }
    }

    static func postScriptName(for weight: UIFont.Weight) -> String {
        if weight.rawValue >= UIFont.Weight.semibold.rawValue { return "Roobert-SemiBold" }
        if weight.rawValue >= UIFont.Weight.medium.rawValue { return "Roobert-Medium" }
        return "Roobert-Regular"
    }

    static func uiWeight(_ weight: Font.Weight) -> UIFont.Weight {
        if weight == .medium { return .medium }
        if weight == .semibold { return .semibold }
        if weight == .bold || weight == .heavy || weight == .black { return .bold }
        return .regular
    }

    static func uiFont(size: CGFloat, weight: UIFont.Weight, available: Bool) -> UIFont {
        if available, let font = UIFont(name: postScriptName(for: weight), size: size) { return font }
        return UIFont.systemFont(ofSize: size, weight: weight)
    }

    /// Tracking that brings the system font's run widths closer to Roobert's; zero with Roobert.
    /// Fitted per size and weight to the run widths in the references; line metrics match.
    static func tracking(for size: CGFloat, available: Bool, weight: Font.Weight = .regular) -> CGFloat {
        if available { return 0 }
        let heavy: Bool = weight == .medium || weight == .semibold || weight == .bold
        if size >= 28 { return -0.28 }
        if size >= 18 { return 0 }
        if size >= 16.5 { return heavy ? -0.1 : 0.02 }
        if size >= 14 { return heavy ? -0.22 : 0.02 }
        if size >= 11 { return -0.15 }
        return 0
    }
}

extension Font {
    static func reference(_ size: CGFloat, _ weight: Font.Weight = .regular) -> Font {
        if ReferenceFont.isAvailable {
            let name: String = ReferenceFont.postScriptName(for: ReferenceFont.uiWeight(weight))
            return Font.custom(name, fixedSize: size)
        }
        return Font.system(size: size, weight: weight)
    }

    /// For measured strings whose system stand-in needs another size or weight than Roobert.
    static func reference(_ size: CGFloat, _ weight: Font.Weight, fallback: Font) -> Font {
        ReferenceFont.isAvailable ? Font.reference(size, weight) : fallback
    }
}

extension UIFont {
    static func reference(_ size: CGFloat, _ weight: UIFont.Weight = .regular) -> UIFont {
        ReferenceFont.uiFont(size: size, weight: weight, available: ReferenceFont.isAvailable)
    }
}

extension View {
    /// Only for the strings measured against the reference photos.
    func referenceTracking(_ size: CGFloat, _ weight: Font.Weight = .regular) -> some View {
        tracking(ReferenceFont.tracking(for: size, available: ReferenceFont.isAvailable, weight: weight))
    }
}
