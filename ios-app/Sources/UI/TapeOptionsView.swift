import SwiftUI

/// Width and colour buttons of the tape tool for the writing row (Goodnotes: 3.5 / 6.9 / 10.4 mm and tape colours).
struct TapePillSection: View {
    @Binding var settings: ToolSettings
    var body: some View {
        ForEach(Array(PenWidthModel.tapePresets.enumerated()), id: \.offset) { _, width in
            Button { settings.tapeWidth = width } label: {
                Capsule().fill(.white).frame(width: 17, height: min(14, max(3, width * 0.5)))
                    .frame(width: 37, height: 37)
                    .background(abs(settings.tapeWidth - width) < 0.01 ? Color(hex: "#484A4D") : .clear, in: RoundedRectangle(cornerRadius: 11))
                    .frame(width: 44, height: 45)
            }.accessibilityLabel("Tape-Breite \(PenWidthModel.label(points: width))")
        }
        ForEach(ToolPalettes.tape, id: \.self) { color in
            Button { settings.tapeColor = color } label: {
                Circle().fill(Color(hex: color)).frame(width: 20, height: 20)
                    .overlay { if settings.tapeColor == color { Image(systemName: "checkmark").font(.system(size: 9, weight: .bold)).foregroundStyle(.black) } }
                    .background { if settings.tapeColor == color { Circle().fill(Color(hex: "#484A4D")).frame(width: 30, height: 30) } }
                    .frame(width: 44, height: 45)
            }.accessibilityLabel("Tape-Farbe \(color)")
        }
    }
}

/// Options popover of the tape tool: preview, width, colour and "Alle Tapes entfernen".
struct TapeOptionsPanel: View {
    @Binding var settings: ToolSettings
    var removeAll: (() -> Void)?
    var body: some View {
        VStack(spacing: 0) {
            ZStack {
                RoundedRectangle(cornerRadius: 3).fill(Color(hex: settings.tapeColor).opacity(0.97))
                    .frame(width: 220, height: min(46, max(8, settings.tapeWidth * 1.4)))
            }.frame(maxWidth: .infinity).frame(height: 70)
            sectionTitle("Breite").padding(.top, 8)
            HStack(spacing: 8) {
                ForEach(Array(PenWidthModel.tapePresets.enumerated()), id: \.offset) { _, width in
                    let selected = abs(settings.tapeWidth - width) < 0.01
                    Button { settings.tapeWidth = width } label: {
                        VStack(spacing: 8) {
                            Capsule().fill(.white).frame(width: 36, height: min(18, max(4, width * 0.6)))
                            Text(PenWidthModel.label(points: width)).font(.system(size: 11))
                        }.frame(maxWidth: .infinity).frame(height: 72).background(selected ? Theme.pill : .clear, in: RoundedRectangle(cornerRadius: 22))
                    }.accessibilityAddTraits(selected ? .isSelected : [])
                }
            }.padding(.horizontal, 16).padding(.top, 8)
            sectionTitle("Farbe").padding(.top, 14)
            HStack(spacing: 14) {
                ForEach(ToolPalettes.tape, id: \.self) { color in
                    Button { settings.tapeColor = color } label: {
                        Circle().fill(Color(hex: color)).frame(width: 28, height: 28)
                            .overlay { Circle().strokeBorder(settings.tapeColor == color ? Theme.accent : .clear, lineWidth: 2.5).padding(-4) }
                    }.accessibilityLabel("Tape-Farbe \(color)")
                }
            }.frame(maxWidth: .infinity).padding(.top, 12)
            if let removeAll {
                Button(action: removeAll) {
                    Text("Alle Tapes entfernen").foregroundStyle(Color(referenceHex: "#E7492E")).frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 16).frame(height: 52).contentShape(Rectangle())
                }.background(Theme.pill, in: Capsule()).padding(.horizontal, 16).padding(.top, 18)
            }
        }.padding(.bottom, 20)
    }
    private func sectionTitle(_ title: String) -> some View {
        Text(title).font(.system(size: 15, weight: .semibold)).foregroundStyle(Theme.secondary).frame(maxWidth: .infinity, alignment: .leading).frame(height: 18).padding(.horizontal, 31)
    }
}
