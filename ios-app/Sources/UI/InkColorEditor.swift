import SwiftUI

enum InkSpectrum {
    static let columns = 13
    static let rows = 10
    static let side: CGFloat = 24
    static let colors: [String] = (0..<(columns * rows)).map { i in
        let column = i % columns
        let row = i / columns
        let level = CGFloat(row) / CGFloat(rows - 1)
        if column == 0 { return UIColor(white: level, alpha: 1).rgbHex }
        let hue = CGFloat(column - 1) / CGFloat(columns - 1)
        let brightness = min(1, 0.26 + 1.65 * level)
        let saturation = min(1, 1.84 - 1.77 * level)
        return UIColor(hue: hue, saturation: saturation, brightness: brightness, alpha: 1).rgbHex
    }

    static func index(at point: CGPoint) -> Int {
        let col = min(columns - 1, max(0, Int(point.x / side)))
        let row = min(rows - 1, max(0, Int(point.y / side)))
        return row * columns + col
    }

    static func hex(_ input: String) -> String? {
        var value = input.trimmingCharacters(in: .whitespacesAndNewlines)
        if value.first == "#" { value.removeFirst() }
        guard value.count == 6, value.allSatisfy({ $0.isASCII && $0.isHexDigit }) else { return nil }
        return "#" + value.uppercased()
    }
}

@MainActor struct InkColorEditor: View {
    @Binding var color: String
    @ObservedObject var palette: InkPaletteStore
    var removeSlot: (() -> Void)?
    @State private var hex = ""
    @State private var hover: Int?
    @FocusState private var enteringHex: Bool

    private var displayed: String { hover.map { InkSpectrum.colors[$0] } ?? color }
    private var saved: Bool { palette.saved.contains(color) }

    private func pick(_ next: String) {
        color = next
        hex = String(UIColor(hex: next).rgbHex.dropFirst())
        enteringHex = false
        palette.remember(next)
    }

    private var grid: some View {
        let selected = hover ?? InkColorSlots.index(of: color, in: InkSpectrum.colors)
        let side = InkSpectrum.side
        return Canvas { context, _ in
            for (index, item) in InkSpectrum.colors.enumerated() {
                let x = CGFloat(index % InkSpectrum.columns) * side
                let y = CGFloat(index / InkSpectrum.columns) * side
                let rect = CGRect(x: x, y: y, width: side, height: side)
                context.fill(Path(rect), with: .color(Color(hex: item)))
                if index == selected {
                    let outline = Path(roundedRect: rect.insetBy(dx: 1.5, dy: 1.5), cornerRadius: 4)
                    context.stroke(outline, with: .color(.black.opacity(0.65)), lineWidth: 3)
                    context.stroke(outline, with: .color(.white), lineWidth: 2)
                }
            }
        }
        .frame(width: CGFloat(InkSpectrum.columns) * side, height: CGFloat(InkSpectrum.rows) * side)
        .clipShape(RoundedRectangle(cornerRadius: 15))
        .contentShape(Rectangle())
        .gesture(DragGesture(minimumDistance: 0)
            .onChanged { hover = InkSpectrum.index(at: $0.location) }
            .onEnded {
                hover = nil
                pick(InkSpectrum.colors[InkSpectrum.index(at: $0.location)])
            })
        .accessibilityLabel("Farbraster")
        .accessibilityValue(UIColor(hex: displayed).rgbHex)
        .accessibilityAdjustableAction { direction in
            let next = (selected ?? 0) + (direction == .increment ? 1 : -1)
            if InkSpectrum.colors.indices.contains(next) { pick(InkSpectrum.colors[next]) }
        }
    }

    private var hexEntry: some View {
        HStack(spacing: 5) {
            Text("HEX").foregroundStyle(Theme.secondary)
            TextField("000000", text: $hex)
                .textInputAutocapitalization(.characters).autocorrectionDisabled()
                .focused($enteringHex).submitLabel(.done).accessibilityLabel("HEX-Farbwert")
                .foregroundStyle(InkSpectrum.hex(hex) == nil ? Color.orange : Color.white)
                .onSubmit { if let next = InkSpectrum.hex(hex) { pick(next) } }
                .onChange(of: enteringHex) { _, focused in
                    if !focused, let next = InkSpectrum.hex(hex), next != UIColor(hex: color).rgbHex { pick(next) }
                }
        }
        .font(.system(size: 12, design: .monospaced))
        .padding(.horizontal, 10).frame(width: 108, height: 40)
        .background(EditorColors.card, in: Capsule())
    }

    var body: some View {
        VStack(spacing: 12) {
            HStack {
                Spacer()
                InkEyedropperButton(color: $color)
                    .frame(width: 44, height: 44)
                    .background(EditorColors.card, in: Circle())
            }.padding(.horizontal, 12).frame(height: 64)
            grid
            HStack(spacing: 10) {
                Button {
                    if saved { palette.remove(color) } else { palette.save(color) }
                } label: {
                    HStack(spacing: 6) {
                        InkColorSwatch(color: displayed, selected: saved, diameter: 25)
                        Text(saved ? "Gespeichert" : "Zu Voreinstellungen hinzufügen")
                            .font(.reference(12)).lineLimit(1).minimumScaleFactor(0.8)
                    }
                }
                Spacer(minLength: 0)
                hexEntry
                ColorPicker("Farbkreis", selection: Binding(
                    get: { Color(hex: color) },
                    set: { pick(UIColor($0).displayP3Hex) }
                ), supportsOpacity: false).labelsHidden()
            }.padding(.horizontal, 24)
            if let removeSlot {
                Button("Farbe entfernen", role: .destructive, action: removeSlot)
                    .foregroundStyle(.red).font(.reference(15)).frame(height: 44)
            }
        }
        .frame(width: 410).padding(.bottom, 12)
        .onAppear { hex = String(UIColor(hex: color).rgbHex.dropFirst()) }
        .onChange(of: color) { _, next in hex = String(UIColor(hex: next).rgbHex.dropFirst()) }
    }
}
