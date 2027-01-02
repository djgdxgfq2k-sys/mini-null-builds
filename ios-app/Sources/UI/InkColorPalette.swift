import SwiftUI

@MainActor final class InkPaletteStore: ObservableObject {
    @Published private(set) var saved: [String]
    @Published private(set) var recent: [String]
    private let defaults: UserDefaults
    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        saved = defaults.stringArray(forKey: "nullmini.inkPalette.saved") ?? []
        recent = defaults.stringArray(forKey: "nullmini.inkPalette.recent") ?? []
    }
    static func remember(_ color: String, defaults: UserDefaults = .standard) {
        var recent = defaults.stringArray(forKey: "nullmini.inkPalette.recent") ?? []
        recent.removeAll { $0 == color }
        recent.insert(color, at: 0)
        defaults.set(Array(recent.prefix(24)), forKey: "nullmini.inkPalette.recent")
    }
    func remember(_ color: String) {
        recent.removeAll { $0 == color }; recent.insert(color, at: 0)
        recent = Array(recent.prefix(24)); defaults.set(recent, forKey: "nullmini.inkPalette.recent")
    }
    func save(_ color: String) {
        if !saved.contains(color) { saved.append(color); defaults.set(saved, forKey: "nullmini.inkPalette.saved") }
        remember(color)
    }
    func remove(_ color: String) { saved.removeAll { $0 == color }; defaults.set(saved, forKey: "nullmini.inkPalette.saved") }
}

/// Circular Goodnotes ink swatch (24pt default) with crisp white/contrasting checkmark
/// (or chevron.down for shape color dot) and subtle outer halo ring when selected.
struct InkColorSwatch: View {
    let color: String
    let selected: Bool
    var diameter: CGFloat = 24
    var showChevron: Bool = false
    var showHaloWhenSelected: Bool = true
    /// The third row's selection: a plain ring with a chevron instead of halo and tick.
    var ring: Color? = nil

    private var uiColor: UIColor { UIColor(hex: color) }
    private var glyphColor: Color { uiColor.isLight ? Color.black.opacity(0.85) : .white }

    var body: some View {
        ZStack {
            if let ring {
                if selected { Circle().fill(ring).frame(width: diameter + 10, height: diameter + 10) }
            } else if selected && showHaloWhenSelected {
                Circle()
                    .fill(Color(hex: color).opacity(0.28))
                    .frame(width: diameter + 10, height: diameter + 10)
                Circle()
                    .strokeBorder(Color.white.opacity(0.42), lineWidth: 1.25)
                    .frame(width: diameter + 6, height: diameter + 6)
            }
            Circle()
                .fill(Color(hex: color))
                .frame(width: diameter, height: diameter)
                .overlay {
                    Circle()
                        .strokeBorder(Color.white.opacity(uiColor.isVeryDark ? 0.22 : 0.08), lineWidth: 0.75)
                }
            if showChevron || (selected && ring != nil) {
                Image(systemName: "chevron.down")
                    .font(.system(size: ring == nil ? 9 : 8, weight: .bold))
                    .foregroundStyle(glyphColor)
            } else if selected {
                Image(systemName: "checkmark")
                    .font(.system(size: 11, weight: .bold))
                    .foregroundStyle(glyphColor)
            }
        }
        .frame(width: diameter + 10, height: diameter + 10)
        // The selection ring and its mark fade to the chosen swatch.
        .editorAnimation(EditorMotion.selection, value: selected)
    }
}

/// Twelve colour slots per tool. Picking a new colour replaces the slot that was active, so the others stay.
enum InkColorSlots {
    static let count = 12
    static func key(_ tool: EditorTool, tape: Bool) -> String { "nullmini.colorSlots." + (tape ? "tape" : tool.rawValue) }

    static let penDefaults: [String] = [
        "#000000", "#F33E3E", "#53A9FF", "#4CC64D", "#FFFFFF", "#000001",
        "#F6C91C", "#FFFFFF", "#CCCCCB", "#5E5E5E", "#8FD3BD", "#273A49"
    ]
    static let highlighterDefaults: [String] = [
        "#8F902C", "#42942A", "#3B8695", "#000000", "#FE0100", "#933E7D",
        "#FF0000", "display-p3:#EFCB4A", "#FF9F40", "#FF6FA8", "#54AAFE", "#4CC74F"
    ]

    static func defaults(_ tool: EditorTool, tape: Bool) -> [String] {
        if tape { return filled(ToolPalettes.tape) }
        switch tool {
        case .marker: return highlighterDefaults
        case .pencil: return filled(ToolPalettes.pencil)
        default: return penDefaults
        }
    }
    private static func filled(_ base: [String]) -> [String] {
        Array((base + penDefaults).prefix(count))
    }

    /// The same colour, however it is written (sRGB hex or a Display P3 string).
    static func same(_ a: String, _ b: String) -> Bool {
        if a.caseInsensitiveCompare(b) == .orderedSame { return true }
        let x = components(a), y = components(b)
        return abs(x.red - y.red) < 0.015 && abs(x.green - y.green) < 0.015 && abs(x.blue - y.blue) < 0.015
    }
    private static func components(_ hex: String) -> (red: CGFloat, green: CGFloat, blue: CGFloat) {
        var red: CGFloat = 0, green: CGFloat = 0, blue: CGFloat = 0, alpha: CGFloat = 0
        UIColor(hex: hex).getRed(&red, green: &green, blue: &blue, alpha: &alpha)
        return (red, green, blue)
    }

    /// The slot holding this colour. The exact spelling wins: two slots may look the same.
    static func index(of color: String, in slots: [String]) -> Int? {
        if let exact = slots.firstIndex(where: { $0.caseInsensitiveCompare(color) == .orderedSame }) { return exact }
        return slots.firstIndex(where: { same($0, color) })
    }

    static func updated(_ slots: [String], from old: String?, to new: String, at preferred: Int? = nil) -> [String] {
        guard !slots.contains(where: { same($0, new) }) else { return slots }
        var next = slots
        let previous: Int? = old.flatMap { value in index(of: value, in: slots) }
        let slot: Int = preferred ?? previous ?? max(0, slots.count - 1)
        if next.indices.contains(slot) { next[slot] = new } else { next = [new] }
        return next
    }

    /// Keeps the colours of an earlier, shorter row in front and appends the defaults it lacks.
    static func migrated(_ saved: [String], fallback: [String]) -> [String] {
        var missing = fallback
        for color in saved {
            if let index = missing.firstIndex(where: { same($0, color) }) { missing.remove(at: index) }
        }
        return Array((saved + missing).prefix(count))
    }

    static func load(_ key: String, fallback: [String], from defaults: UserDefaults = .standard) -> [String] {
        guard let saved = defaults.stringArray(forKey: key), !saved.isEmpty else { return fallback }
        return saved.count == count ? saved : migrated(saved, fallback: fallback)
    }
}

/// The colour part of the floating capsule; only it scrolls. Give it `.id(InkColorSlots.key(…))` so each
/// tool keeps its own slots.
@MainActor struct InkColorSlotRow: View {
    @Binding var settings: ToolSettings
    private let isTape: Bool
    private let key: String
    private let width: CGFloat
    @Binding private var paletteOpen: Bool
    /// Closes the row's popovers and runs the action once they are gone.
    private let dismissRow: () -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    private let present: (@escaping @MainActor () -> Void) -> Void
    @State private var slots: [String]
    /// The slot last tapped; tells two slots of the same colour apart.
    @State private var picked: Int?
    /// The swatch the palette hangs on: it stays put while the palette changes the colour.
    @State private var paletteAnchor: Int?

    init(settings: Binding<ToolSettings>, isTape: Bool, width: CGFloat, paletteOpen: Binding<Bool>, dismissRow: @escaping () -> Void, present: @escaping (@escaping @MainActor () -> Void) -> Void) {
        _settings = settings; _paletteOpen = paletteOpen
        self.isTape = isTape; self.width = width; self.dismissRow = dismissRow; self.present = present
        let tool = settings.wrappedValue.tool
        let slotKey = InkColorSlots.key(tool, tape: isTape)
        key = slotKey
        let saved = InkColorSlots.load(slotKey, fallback: InkColorSlots.defaults(tool, tape: isTape))
        let current = isTape ? settings.wrappedValue.tapeColor : settings.wrappedValue.color
        _slots = State(initialValue: InkColorSlots.updated(saved, from: nil, to: current))
    }

    private var active: String { isTape ? settings.tapeColor : settings.color }

    private var selectedIndex: Int? {
        if let picked, slots.indices.contains(picked), InkColorSlots.same(slots[picked], active) { return picked }
        return InkColorSlots.index(of: active, in: slots)
    }

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 0) {
                    ForEach(Array(slots.enumerated()), id: \.offset) { index, color in
                        swatch(index, color: color).id(index)
                    }
                }.scrollTargetLayout()
            }
            .scrollTargetBehavior(.viewAligned)
            .frame(width: width, height: 44)
            .onAppear { revealSelection(proxy, animated: false) }
            .onChange(of: width) { _, _ in revealSelection(proxy, animated: false) }
            .onChange(of: selectedIndex) { _, _ in revealSelection(proxy, animated: true) }
            .onChange(of: paletteOpen) { _, open in
                if !open { revealSelection(proxy, animated: true) }
            }
        }
        .onChange(of: active) { old, new in
            // The tapped slot only counts while it still holds the colour that is being replaced.
            let held: Int? = picked.flatMap { slots.indices.contains($0) && InkColorSlots.same(slots[$0], old) ? $0 : nil }
            slots = InkColorSlots.updated(slots, from: old, to: new, at: held)
            UserDefaults.standard.set(slots, forKey: key)
        }
    }

    private func revealSelection(_ proxy: ScrollViewProxy, animated: Bool) {
        guard !paletteOpen, let index = selectedIndex else { return }
        // No explicit anchor means scroll only far enough to reveal the whole slot.
        withAnimation(animated && !reduceMotion ? EditorMotion.selection : nil) { proxy.scrollTo(index) }
    }

    private func swatch(_ index: Int, color: String) -> some View {
        let selected: Bool = selectedIndex == index
        let shown = Binding<Bool>(get: { paletteAnchor == index && paletteOpen && !isTape }, set: { if !$0 && paletteAnchor == index { paletteOpen = false } })
        return Button { tap(index, color: color, selected: selected) } label: {
            InkColorSwatch(color: color, selected: selected, diameter: 20, ring: EditorColors.selectedWidth)
                .frame(width: 44, height: 44)
        }
        .accessibilityLabel("Farbe \(color)")
        .accessibilityHint(selected && !isTape ? (paletteOpen ? "Schließt die Farbpalette" : "Öffnet die Farbpalette") : "")
        .accessibilityAddTraits(selected ? .isSelected : [])
        .goodnotesPopover(isPresented: shown) {
            InkColorPalette(settings: $settings, removeSlot: { removeSlot(index) })
        }
    }

    private func removeSlot(_ index: Int) {
        guard slots.indices.contains(index), slots.count > 1 else { return }
        let fallback = InkColorSlots.defaults(settings.tool, tape: isTape)
        var remaining = slots
        let removed = remaining.remove(at: index)
        let next = min(index, remaining.count - 1)
        let replacement = fallback.first { color in
            !InkColorSlots.same(color, removed) && !remaining.contains(where: { InkColorSlots.same(color, $0) })
        }
        remaining.append(replacement ?? removed)
        slots = remaining
        UserDefaults.standard.set(slots, forKey: key)
        picked = next
        settings.color = slots[next]
        paletteOpen = false
    }

    private func tap(_ index: Int, color: String, selected: Bool) {
        if selected {
            guard !isTape else { return }
            if paletteOpen && paletteAnchor == index { dismissRow(); return }
            picked = index
            present {
                paletteAnchor = index
                paletteOpen = true
            }
        } else {
            dismissRow()
            picked = index
            if isTape { settings.tapeColor = color } else { settings.color = color }
        }
    }
}

@MainActor struct InkColorPalette: View {
    @Binding var settings: ToolSettings
    var removeSlot: (() -> Void)? = nil
    @StateObject private var palette = InkPaletteStore()
    @State private var tab = 0
    @State private var editing = false
    @State private var customPage: Bool?
    private let popoverSurface = Theme.surface
    // Sampled from the tagged Display P3 capture IMG_0873; personal colors are loaded separately.
    static let presetColors = [
        "#E04F47", "#E78B42", "#F0CC4A", "#6FC35E", "#67B6D0", "#69A8F8", "#B18BE4", "#DE72AC",
        "#8E2E27", "#904424", "#8A5E1D", "#316F29", "#2B657E", "#3A5AAA", "#69469D", "#8A3B6D",
        "#FFFFFF", "#E4E2DC", "#A7A6A1", "#5D5C59", "#1D1B1B", "#FBFBFB", "#E3E5E8", "#CCCBCD"
    ].map { "display-p3:" + $0 }
    private var presets: [String] { Self.presetColors }
    private var presetsForTool: [String] {
        if settings.tool == .geometry { return ["#FFD9DC", "#FFE3CC", "#FFF1B6", "#DFF8D8", "#D3FCF5", "#E7F2FF", "#F3EAFF", "#FFE7F5"] + Array(presets.prefix(21)) }
        return presets
    }
    private var colors: [String] { tab == 0 ? presetsForTool + palette.saved.filter { !presetsForTool.contains($0) } : (tab == 1 ? palette.saved : palette.recent) }
    private var title: String {
        if settings.tool == .marker { return "Textmarker-Farbe" }
        if [.geometry, .elements].contains(settings.tool) { return "Farbe" }
        return "Füller-Farbe"
    }
    private func pickCustomColor() {
        customPage = true
    }

    private var header: some View {
        let fill = Color(referenceHex: "#232525")
        let bright = Color(referenceHex: "#444649")
        let rim = LinearGradient(colors: [bright, Color(referenceHex: "#282A2B"), bright],
                                 startPoint: .topLeading, endPoint: .bottomTrailing)
        // Equal side columns keep the title centred under the arrow with either button label.
        return HStack(spacing: 0) {
            Button(action: pickCustomColor) {
                OriginalIcon(name: "newToolbar/tool_settings", size: 24)
                    .frame(width: 44, height: 44)
                    .background(fill, in: Circle())
                    .overlay { Circle().strokeBorder(rim, lineWidth: 0.75) }
            }
            .accessibilityLabel("Eigene Farbe auswählen")
            .frame(width: 117, alignment: .leading)
            Text(title).font(.reference(17, .semibold)).referenceTracking(17, .semibold)
                .lineLimit(1).minimumScaleFactor(0.8)
                .foregroundStyle(.white)
                .frame(maxWidth: .infinity)
            Button {
                editing.toggle()
                if editing { tab = 1 }
            } label: {
                Text(editing ? "Fertig" : "Bearbeiten")
                    .contentTransition(.opacity)
                    .editorAnimation(EditorMotion.selection, value: editing)
                    .font(.reference(17, .medium)).referenceTracking(17, .medium)
                    .frame(width: 117, height: 44)
                    .background(fill, in: Capsule())
                    .overlay { Capsule().strokeBorder(rim, lineWidth: 0.75) }
            }
        }
        .foregroundStyle(Color(referenceHex: "#F3F4F5"))
        .padding(10)
    }

    private func colorButton(_ color: String, selected: Bool) -> some View {
        let removing = editing && tab == 1
        return Button {
            if removing { palette.remove(color) }
            else { settings.color = color; palette.remember(color) }
        } label: {
            Circle()
                .fill(Color(hex: color).shadow(.inner(color: .black.opacity(0.2), radius: 1, x: 0, y: 1)))
                .frame(width: 24, height: 24)
                .overlay {
                    if selected {
                        Image(systemName: "checkmark")
                            .font(.system(size: 11, weight: .bold))
                            .foregroundStyle(UIColor(hex: color).isLight ? Color.black.opacity(0.85) : .white)
                            .transition(.opacity)
                    }
                }
                .editorAnimation(EditorMotion.selection, value: selected)
                .overlay(alignment: .topTrailing) {
                    if removing {
                        Image(systemName: "minus.circle.fill").font(.system(size: 13))
                            .foregroundStyle(.white, .red).offset(x: 5, y: -5)
                    }
                }
                .frame(width: 44, height: 44)
                .contentShape(Rectangle())
        }
        .accessibilityLabel(removing ? "Farbe löschen \(color)" : color)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private var grid: some View {
        let items = colors
        let selected = InkColorSlots.index(of: settings.color, in: items)
        let count = items.count + (tab == 2 ? 0 : 1)
        // 44 pt targets on the measured 48 pt pitch. Swatch centres stay at x = 37, 85, ...
        return ScrollView {
            LazyVGrid(columns: Array(repeating: GridItem(.fixed(44), spacing: 4), count: 8), spacing: 4) {
                ForEach(Array(items.enumerated()), id: \.offset) { index, color in
                    colorButton(color, selected: index == selected)
                }
                if tab != 2 {
                    Button(action: pickCustomColor) {
                        Circle().strokeBorder(Theme.secondary, style: StrokeStyle(lineWidth: 1.5, dash: [3, 2]))
                            .frame(width: 24, height: 24)
                            .overlay { Image(systemName: "plus").font(.system(size: 12)).foregroundStyle(Theme.secondary) }
                            .frame(width: 44, height: 44)
                            .contentShape(Rectangle())
                    }.accessibilityLabel("Farbe hinzufügen")
                }
            }
            .padding(.horizontal, 15)
            .editorAnimation(EditorMotion.options, value: items)
            .editorAnimation(EditorMotion.options, value: editing)
        }
        .frame(height: max(176, min(320, CGFloat((count + 7) / 8) * 48 - 4)))
        .padding(.top, 19).padding(.bottom, 20)
    }

    private var collection: some View {
        VStack(spacing: 0) {
            header
            ReferenceSegmentedControl(titles: ["Voreinstellungen", "Angepasst", "Vorherige"], selection: $tab,
                                      font: .reference(12), tracking: ReferenceFont.tracking(for: 12, available: ReferenceFont.isAvailable))
                .padding(.horizontal, 25).padding(.top, 12)
            // Each collection opens at the top. Cross-fade it as a unit so the old
            // swatches never interpolate through colours that aren't in either list.
            grid.id(tab).transition(.opacity)
            if settings.tool == .geometry {
                VStack(spacing: 12) {
                    Toggle("Farbig ausfüllen", isOn: $settings.fillShapes).toggleStyle(.reference).frame(height: 32)
                    HStack { Text("Deckkraft"); Spacer(); Text("\(Int(settings.fillOpacity * 100))%").font(.system(size: 11)) }.frame(height: 14)
                    ReferenceSlider(value: $settings.fillOpacity, knobSize: CGSize(width: 36, height: 24), trackThickness: 2, ticks: 11).frame(height: 32)
                }.font(.reference(14)).padding(.horizontal, 34).padding(.top, 18).padding(.bottom, 22)
            }
        }.editorAnimation(EditorMotion.options, value: tab)
            .editorAnimation(EditorMotion.options, value: colors.count)
            .frame(width: 410)
    }

    var body: some View {
        PopoverPages(page: $customPage, root: collection) { _ in
            InkColorEditor(color: $settings.color, palette: palette, removeSlot: removeSlot)
        }
        .foregroundStyle(.white).background(popoverSurface).paintsPopover(popoverSurface).buttonStyle(.solidPlain)
    }
}

extension UIColor {
    var isLight: Bool {
        var white: CGFloat = 0, alpha: CGFloat = 0
        if getWhite(&white, alpha: &alpha) { return white > 0.7 }
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0
        getRed(&r, green: &g, blue: &b, alpha: &alpha)
        return r * 0.2126 + g * 0.7152 + b * 0.0722 > 0.7
    }
    var isVeryDark: Bool {
        var white: CGFloat = 0, alpha: CGFloat = 0
        if getWhite(&white, alpha: &alpha) { return white < 0.14 }
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0
        getRed(&r, green: &g, blue: &b, alpha: &alpha)
        return r * 0.2126 + g * 0.7152 + b * 0.0722 < 0.14
    }
    var displayP3Hex: String {
        guard let target = CGColorSpace(name: CGColorSpace.displayP3),
              let source = cgColor.converted(to: target, intent: .defaultIntent, options: nil),
              let values = source.components, values.count >= 3 else { return rgbHex }
        func byte(_ value: CGFloat) -> Int { Int((min(max(value, 0), 1) * 255).rounded()) }
        return String(format: "display-p3:#%02X%02X%02X", byte(values[0]), byte(values[1]), byte(values[2]))
    }
}
