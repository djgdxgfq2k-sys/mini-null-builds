import SwiftUI

/// The original's switch: a 63 x 28 capsule with a 37 x 24 capsule knob. Still a switch for VoiceOver;
/// tapping anywhere on the row flips it. Not for toggles inside a `Menu`.
struct ReferenceToggleStyle: ToggleStyle {
    /// False where the row draws its own title and only the switch is wanted.
    var showsLabel = true

    func makeBody(configuration: Configuration) -> some View {
        Button {
            configuration.isOn.toggle()
        } label: {
            HStack(spacing: 8) {
                if showsLabel {
                    configuration.label
                    Spacer(minLength: 8)
                }
                ReferenceSwitch(isOn: configuration.isOn)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(.isToggle)
        .accessibilityValue(configuration.isOn ? "Ein" : "Aus")
    }
}

extension ToggleStyle where Self == ReferenceToggleStyle {
    static var reference: ReferenceToggleStyle { ReferenceToggleStyle() }
}

struct ReferenceSwitch: View {
    static let size = CGSize(width: 63, height: 28)
    static let knob = CGSize(width: 37, height: 24)
    let isOn: Bool
    @Environment(\.isEnabled) private var isEnabled

    var body: some View {
        ZStack(alignment: isOn ? .trailing : .leading) {
            Capsule().fill(isOn ? Theme.toggleGreen : Color(referenceHex: "#636568"))
            Capsule().fill(Color.white)
                .frame(width: Self.knob.width, height: Self.knob.height)
                .padding(2)
        }
        .frame(width: Self.size.width, height: Self.size.height)
        .opacity(isEnabled ? 1 : 0.4)
        // Keep the knob and track in sync on external changes, without animating the entire form.
        .editorAnimation(.easeInOut(duration: 0.18), value: isOn)
    }
}

private struct SelectedSegmentBounds: PreferenceKey {
    static var defaultValue: Anchor<CGRect>? { nil }
    static func reduce(value: inout Anchor<CGRect>?, nextValue: () -> Anchor<CGRect>?) {
        value = nextValue() ?? value
    }
}

/// A full capsule with a capsule for the selected segment and no dividers.
struct ReferenceSegmentedControl: View {
    let titles: [String]
    @Binding var selection: Int
    var height: CGFloat = 33
    var track: Color = Color(hex: "#303135")
    var pill: Color = Color(hex: "#68696F")
    var font: Font = .reference(13, .medium)
    var tracking: CGFloat = ReferenceFont.tracking(for: 13, available: ReferenceFont.isAvailable, weight: .medium)

    var body: some View {
        // The 4 pt between pills and the 2 pt rim belong to the segments, so no tap falls between them.
        HStack(spacing: 0) {
            ForEach(Array(titles.enumerated()), id: \.offset) { index, title in
                segment(index, title: title)
            }
        }
        .frame(height: height)
        // One persistent pill behind every title. Tapping the far segment can no longer
        // paint over the middle label, even when the previous slide is still settling.
        .backgroundPreferenceValue(SelectedSegmentBounds.self) { anchor in
            GeometryReader { proxy in
                if let anchor {
                    let rect = proxy[anchor]
                    Capsule().fill(pill)
                        .frame(width: rect.width, height: rect.height)
                        .position(x: rect.midX, y: rect.midY)
                }
            }
            .allowsHitTesting(false)
        }
        .background(track, in: Capsule())
        // Also when the selection is set from outside.
        .editorAnimation(EditorMotion.options, value: selection)
    }

    private func segment(_ index: Int, title: String) -> some View {
        let selected: Bool = selection == index
        return Button {
            if !selected { selection = index }
        } label: {
            Text(title)
                .font(font)
                .tracking(tracking)
                .lineLimit(1)
                .frame(maxWidth: .infinity)
                .frame(height: height - 4)
                .anchorPreference(key: SelectedSegmentBounds.self, value: .bounds) { selected ? $0 : nil }
                .padding(2)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

/// Thin rim of the round sheet buttons: bright towards the top-left and bottom-right, dim across.
struct ReferenceButtonRing: View {
    let bright: Color
    let dim: Color
    private var stops: [Gradient.Stop] {
        [Gradient.Stop(color: bright, location: 0.15), Gradient.Stop(color: dim, location: 0.5), Gradient.Stop(color: bright, location: 0.85)]
    }
    var body: some View {
        Circle().strokeBorder(LinearGradient(stops: stops, startPoint: .topLeading, endPoint: .bottomTrailing), lineWidth: 0.5)
    }
}

/// UIKit drops a popover presented while another one is still on screen. A row that switches from one
/// of its popovers to another waits here until the first is gone.
@MainActor enum PopoverSwitch {
    /// For a popover row that closes its popover and then presents a sheet, alert or cover:
    /// UIKit refuses those while the popover is still leaving.
    static func afterDismissal(_ action: @escaping @MainActor () -> Void) {
        guard GoodnotesPopoverHost.isAnyOnScreen else {
            action()
            return
        }
        Task { @MainActor in
            for _ in 0..<60 {
                try? await Task.sleep(for: .milliseconds(25))
                if !GoodnotesPopoverHost.isAnyOnScreen { break }
            }
            action()
        }
    }

    /// Call before closing the old popover. Returns the waiting task, so a later close can cancel it.
    static func open(_ show: @escaping @MainActor () -> Void) -> Task<Void, Never>? {
        guard PopoverPassthrough.isPresenting else {
            show()
            return nil
        }
        GoodnotesPopoverHost.dismissAllImmediately()
        return Task { @MainActor in
            for _ in 0..<100 {
                try? await Task.sleep(for: .milliseconds(10))
                if Task.isCancelled { return }
                if !PopoverPassthrough.isPresenting {
                    show()
                    return
                }
            }
        }
    }
}
