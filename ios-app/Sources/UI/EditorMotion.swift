import SwiftUI
import UIKit

/// Timings measured frame by frame from the original toolbar.mp4 (25 fps).
enum EditorMotion {
    static func press(_ pressed: Bool) -> Animation {
        .easeOut(duration: pressed ? 0.08 : 0.25)
    }

    /// Selected-tool highlight cross-fades from the old to the new tool in about 3–4 frames.
    static let selection = Animation.easeInOut(duration: 0.15)
    /// The floating sub-toolbar fades in, cross-fades its contents and resizes its width in about 4 frames, without sliding.
    static let subbar = Animation.easeInOut(duration: 0.16)
    /// Read-only / Bearbeitungsmodus toggle collapses and restores the drawing tool strip smoothly.
    static let editMode = Animation.easeInOut(duration: 0.22)
    /// The third row slides out from under the toolbar when the tool group changes.
    static let row = Animation.easeOut(duration: 0.25)
    /// "Seiten" / "Suchen" drawers slide in from the leading edge, without bounce.
    static let sidebar = SurfaceStyle.settle
    /// A detail page replacing the content of a popover.
    static let popoverPage = Animation.easeInOut(duration: 0.25)
    /// Choosing inside a popover (pen type, eraser type, pattern, segment): preview cross-fades, rows glide.
    static let options = Animation.easeInOut(duration: 0.3)
    /// Panels entering from the bottom edge.
    static let bottomBar = SurfaceStyle.settle

    /// The one Reduce Motion rule: with it on, state changes are applied at once.
    static func allowed(_ animation: Animation, reduceMotion: Bool) -> Animation? {
        reduceMotion ? nil : animation
    }
    /// For `withAnimation`, where no environment is at hand.
    @MainActor static func allowed(_ animation: Animation) -> Animation? {
        allowed(animation, reduceMotion: UIAccessibility.isReduceMotionEnabled)
    }
}

private struct EditorAnimationModifier<Value: Equatable>: ViewModifier {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let animation: Animation
    let value: Value

    func body(content: Content) -> some View {
        content.animation(EditorMotion.allowed(animation, reduceMotion: reduceMotion), value: value)
    }
}

extension View {
    /// `animation(_:value:)` that respects Reduce Motion. Like it, nothing moves on first appearance.
    func editorAnimation<Value: Equatable>(_ animation: Animation, value: Value) -> some View {
        modifier(EditorAnimationModifier(animation: animation, value: value))
    }
}

/// Canonical German labels for the Goodnotes-parity editor chrome, sidebars, and popovers.
enum EditorChromeLabels {
    static let home = "Startseite"
    static let documentOptions = "Dokumentoptionen"
    static let sidebar = "Seitenleiste"
    static let pageGrid = "Seitenraster-Ansicht"
    static let searchDocument = "Dokument durchsuchen"
    static let bookmarks = "Lesezeichen"
    static let assistant = "KI-Assistent"
    static let editMode = "Bearbeitungsmodus"
    static let readOnlyMode = "Nur lesen"
    static let editingActive = "Aktiv"
    static let enableEditing = "Bearbeiten einschalten"
    static let addPage = "Neue Seite"
    static let share = "Teilen"
    static let shareAndExport = "Teilen und Exportieren"
    static let more = "Mehr"
    static let fillBucket = "Fülleimer"
    static let drawShape = "Formen zeichnen"
    static let tape = "Tape"
    static let moreTools = "Weitere Werkzeuge"
    static let audioRecording = "Audioaufnahme"
}

/// Position of the editor drawing toolbar (`Oben` / `Unten`).
enum EditorToolbarPosition: String, CaseIterable, Codable, Equatable, Identifiable {
    case top = "Oben"
    case bottom = "Unten"
    var id: String { rawValue }
}

/// Horizontal placement of the floating Undo/Redo capsule (`Links` / `Rechts`).
enum EditorUndoRedoPosition: String, CaseIterable, Codable, Equatable, Identifiable {
    case leading = "Links"
    case trailing = "Rechts"
    var id: String { rawValue }
}

/// Pure state-transition model for toggling Goodnotes `Bearbeitungsmodus` (edit vs. read-only mode).
struct EditorEditModeTransition: Equatable {
    var readOnly: Bool
    var showsDrawingTools: Bool { !readOnly }
    var showsFloatingControls: Bool { !readOnly }
    /// The page-with-eye button, which is also the icon of the "Nur lesen" pill.
    var toolbarAssetName: String { "newToolbar/document_mode" }
    var accessibilityLabel: String { EditorChromeLabels.editMode }
    var accessibilityValue: String { readOnly ? EditorChromeLabels.readOnlyMode : EditorChromeLabels.editingActive }

    mutating func toggle() {
        readOnly.toggle()
    }

    @discardableResult
    static func applyToggle(to settings: inout ToolSettings) -> EditorEditModeTransition {
        settings.readOnly.toggle()
        return EditorEditModeTransition(readOnly: settings.readOnly)
    }
}

/// Top-bar buttons show a translucent rounded highlight while pressed, then fade it out.
struct ToolbarPressStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .background {
                RoundedRectangle(cornerRadius: 11, style: .continuous)
                    .fill(Color.white.opacity(configuration.isPressed ? 0.28 : 0))
                    .frame(width: 36, height: 36)
                    .editorAnimation(EditorMotion.press(configuration.isPressed), value: configuration.isPressed)
            }
            .contentShape(Rectangle())
    }
}

/// Writing-tool artwork as the original composes it: an unselected outline, or when selected the
/// `_selected_body` artwork with the `_selected_color_*` nib layer tinted in the current ink color.
struct WritingToolIcon: View {
    let base: String
    let selected: Bool
    let color: String
    let colorLayer: String
    var size: CGFloat = 24
    var body: some View {
        ZStack {
            if selected && !colorLayer.isEmpty && OriginalAssets.image(base + "_selected_body", in: OriginalAssets.toolbar) != nil {
                OriginalIcon(name: base + "_selected_body", size: size, original: true)
                OriginalIcon(name: base + colorLayer, size: size).foregroundStyle(Color(hex: color))
            } else if selected, OriginalAssets.image(base + "_selected", in: OriginalAssets.toolbar) != nil {
                OriginalIcon(name: base + "_selected", size: size, original: true)
            } else {
                OriginalIcon(name: base, size: size)
            }
        }.frame(width: 32, height: 32)
    }
}

/// `.plain` only hit-tests the drawn pixels of a label, so taps between the thin lines of an icon or
/// beside a title were lost. This style keeps the plain look but makes the whole label frame tappable.
struct SolidPlainButtonStyle: ButtonStyle {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func makeBody(configuration: Configuration) -> some View {
        let feedback = EditorMotion.allowed(EditorMotion.press(configuration.isPressed), reduceMotion: reduceMotion)
        // A release can coincide with a tab or tool change. Animate just the finger feedback.
        return configuration.label
            .contentShape(Rectangle())
            .animation(feedback) { $0.opacity(configuration.isPressed ? 0.55 : 1) }
    }
}
extension ButtonStyle where Self == SolidPlainButtonStyle { static var solidPlain: SolidPlainButtonStyle { SolidPlainButtonStyle() } }

/// Each request supersedes any presentation still waiting for UIKit to dismiss.
@MainActor final class EditorPresentationQueue: ObservableObject {
    private var waiting: Task<Void, Never>?
    private(set) var generation: UInt = 0

    func cancel() {
        generation &+= 1
        waiting?.cancel()
        waiting = nil
    }

    func replace(busy: @escaping @MainActor () -> Bool, present: @escaping @MainActor () -> Void) {
        cancel()
        guard busy() else { present(); return }
        let ticket = generation
        waiting = Task { @MainActor [weak self] in
            for _ in 0..<100 {
                do { try await Task.sleep(for: .milliseconds(10)) } catch { return }
                guard let self, self.generation == ticket else { return }
                if !busy() {
                    self.waiting = nil
                    present()
                    return
                }
            }
        }
    }
}
