import SwiftUI

/// Sub-bar of the text tool: font, size, bold / italic / underline, colour and alignment.
/// It formats the text box being edited; without an active box it sets the format of the next box.
struct TextFormatBar: View {
    @ObservedObject private var center = TextFormatCenter.shared
    private static let colors: [(String, String?)] = [
        ("Automatisch", nil), ("Schwarz", "#1E1B1B"), ("Weiß", "#F5F5F7"),
        ("Rot", Theme.inks[0]), ("Blau", Theme.inks[1]), ("Grün", Theme.inks[2]), ("Gelb", Theme.inks[5]), ("Marine", Theme.inks[6])
    ]
    private var state: TextFormatState { center.shown }

    var body: some View {
        HStack(spacing: 2) {
            Menu {
                ForEach(Array(TextFormatting.families.enumerated()), id: \.offset) { _, family in
                    Button { center.send(.fontFamily(family.value)) } label: {
                        if state.fontFamily == family.value { Label(family.title, systemImage: "checkmark") } else { Text(family.title) }
                    }
                }
            } label: {
                HStack(spacing: 4) { Text(TextFormatting.familyTitle(state.fontFamily)).font(.reference(14)).lineLimit(1); Image(systemName: "chevron.down").font(.system(size: 9)) }
                    .frame(width: 112, height: 36)
            }.accessibilityLabel("Schriftart")
            divider
            Button { center.send(.sizeStep(-TextFormatting.sizeStep)) } label: { Image(systemName: "minus").frame(width: 32, height: 36) }
                .disabled(state.fontSize <= TextFormatting.minSize).accessibilityLabel("Schrift kleiner")
            Text("\(Int(state.fontSize.rounded()))").contentTransition(.numericText()).editorAnimation(EditorMotion.selection, value: state.fontSize).font(.reference(15, .medium).monospacedDigit()).frame(width: 30).accessibilityLabel("Schriftgröße")
            Button { center.send(.sizeStep(TextFormatting.sizeStep)) } label: { Image(systemName: "plus").frame(width: 32, height: 36) }
                .disabled(state.fontSize >= TextFormatting.maxSize).accessibilityLabel("Schrift größer")
            divider
            toggle("bold", "Fett", on: state.bold) { center.send(.toggleBold) }
            toggle("italic", "Kursiv", on: state.italic) { center.send(.toggleItalic) }
            toggle("underline", "Unterstrichen", on: state.underline) { center.send(.toggleUnderline) }
            divider
            Menu {
                ForEach(Array(Self.colors.enumerated()), id: \.offset) { _, item in
                    Button { center.send(.textColor(item.1)) } label: {
                        if state.textColor == item.1 { Label(item.0, systemImage: "checkmark") } else { Text(item.0) }
                    }
                }
            } label: {
                Group {
                    if let hex = state.textColor { Circle().fill(Color(hex: hex)) }
                    else { Image(systemName: "circle.lefthalf.filled").resizable().foregroundStyle(.white) }
                }.frame(width: 20, height: 20)
                    .overlay { Circle().strokeBorder(.white.opacity(0.5), lineWidth: 1) }
                    .frame(width: 40, height: 36)
            }.accessibilityLabel("Textfarbe")
            Menu {
                ForEach(TextBoxAlignment.allCases, id: \.self) { alignment in
                    Button { center.send(.alignment(alignment)) } label: { Label(alignment == .left ? "Linksbündig" : (alignment == .center ? "Zentriert" : "Rechtsbündig"), systemImage: alignment.symbol) }
                }
            } label: { Image(systemName: state.alignment.symbol).frame(width: 40, height: 36) }.accessibilityLabel("Ausrichtung")
        }
        .padding(.horizontal, 6).foregroundStyle(.white).buttonStyle(.solidPlain)
        .opacity(center.hasActiveBox ? 1 : 0.85)
        .editorAnimation(EditorMotion.selection, value: center.hasActiveBox)
    }
    private var divider: some View { Rectangle().fill(.white.opacity(0.18)).frame(width: 0.5, height: 22).padding(.horizontal, 4) }
    private func toggle(_ symbol: String, _ label: String, on: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol).font(.system(size: 15, weight: .semibold)).frame(width: 36, height: 36)
                .background(on ? Theme.selectedRow : .clear, in: RoundedRectangle(cornerRadius: 10))
                .editorAnimation(EditorMotion.selection, value: on)
        }.accessibilityLabel(label).accessibilityAddTraits(on ? .isSelected : [])
    }
}
