import SwiftUI

@MainActor struct EraserContextToolbar: View {
    @Binding var settings: ToolSettings
    let selectType: () -> Void
    let clearPage: () -> Void
    /// Set from outside to open the type popover (capture hook).
    var typeRequest: Binding<Bool> = .constant(false)
    @State private var typePopover = false
    @State private var advanced = false
    @State private var pending: Task<Void, Never>?
    @Environment(\.popoverEpoch) private var popoverEpoch
    private var typeName: String { settings.eraserStyle == .stroke ? "Strich" : (settings.eraserStyle == .precision ? "Präzision" : "Standard") }
    private var typeAsset: String { "newToolbar/eraser/eraser_" + (settings.eraserStyle == .stroke ? "stroke" : (settings.eraserStyle == .precision ? "precision" : "standard")) }
    var body: some View {
        HStack(spacing: 0) {
            Button {
                if typeShown.wrappedValue { closeAll() } else { present { typePopover = true } }
            } label: {
                HStack(spacing: 5) {
                    ZStack {
                        OriginalIcon(name: typeAsset, size: 24).foregroundStyle(.white)
                            .id(typeAsset)
                            .transition(.opacity)
                    }
                    Text(typeName).contentTransition(.opacity).font(.reference(14))
                    Image(systemName: "chevron.down").font(.system(size: 11, weight: .medium)).foregroundStyle(Theme.secondary)
                }
                .frame(width: 118, height: 36).background(Theme.divider, in: RoundedRectangle(cornerRadius: 13.5))
            }.accessibilityLabel("Radierertyp")
                .goodnotesPopover(isPresented: typeShown, arrowEdge: .top) { ToolOptionsView(tool: .eraser, settings: $settings) }
            .padding(.leading, 3)
            Button {
                if advanced { closeAll() } else { present { advanced = true } }
            } label: { OriginalIcon(name: "newToolbar/toggles-some", size: 24).foregroundStyle(.white).frame(width: 44, height: 45) }
                .accessibilityLabel("Erweiterte Einstellungen")
                .goodnotesPopover(isPresented: $advanced, arrowEdge: .top) { EraserAdvancedOptions(settings: $settings) { advanced = false; PopoverSwitch.afterDismissal { clearPage() } } }
                .padding(.leading, 3.5)
            sizeButton(0, label: "Kleiner Radierer", art: 24, slot: 44)
            sizeButton(1, label: "Mittlerer Radierer", art: 36, slot: 56).padding(.leading, 2)
            // Native 72 pt art in a 45 pt pill: the large size is clipped, as in the original.
            sizeButton(2, label: "Großer Radierer", art: 72, slot: 72).padding(.leading, 10.5)
            Spacer(minLength: 0)
        }
        .editorAnimation(EditorMotion.options, value: settings.eraserStyle)
        .editorAnimation(EditorMotion.selection, value: settings.eraserSize)
        .frame(width: 362, height: 45).foregroundStyle(.white).buttonStyle(.solidPlain).clipped()
        .onChange(of: popoverEpoch) { _, _ in closeAll() }
    }

    private func closeAll() {
        pending?.cancel()
        typePopover = false
        advanced = false
        typeRequest.wrappedValue = false
    }

    private func present(_ show: @escaping @MainActor () -> Void) {
        closeAll()
        pending = PopoverSwitch.open(show)
    }

    private var typeShown: Binding<Bool> {
        Binding(get: { typePopover || typeRequest.wrappedValue },
                set: { typePopover = $0; if !$0 { typeRequest.wrappedValue = false } })
    }

    private func sizeButton(_ index: Int, label: String, art: CGFloat, slot: CGFloat) -> some View {
        let selected = settings.eraserSize == index
        return Button { settings.eraserSize = index } label: {
            ZStack {
                sizeArt(index, selected: selected, size: art)
                    .id(selected)
                    .transition(.opacity)
            }
            .frame(width: slot, height: 45)
        }
        .accessibilityLabel(label)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    @ViewBuilder private func sizeArt(_ index: Int, selected: Bool, size: CGFloat) -> some View {
        let name = "newToolbar/eraser_size/eraser_" + ["small", "medium", "large"][index] + (selected ? "_selected" : "")
        if OriginalAssets.image(name, in: OriginalAssets.toolbar) != nil {
            OriginalIcon(name: name, size: size, original: true)
        } else {
            let diameter: CGFloat = [24, 28.5, 64][index]
            Circle().fill(Color.white)
                .overlay { if selected { Circle().strokeBorder(Color(referenceHex: "#0072CD"), lineWidth: 4) } }
                .frame(width: diameter, height: diameter)
        }
    }
}

struct EraserAdvancedOptions: View {
    @Binding var settings: ToolSettings
    let clearPage: () -> Void
    static let size = CGSize(width: 393, height: 584)
    private static let rowHeight: CGFloat = 52.5
    private let cardSurface = Theme.card
    private let dividerColor = Color(referenceHex: "#515355")
    private let destructiveRed = Theme.destructive

    var body: some View {
        ZStack(alignment: .top) {
            ScrollView {
                VStack(spacing: 0) {
                    sectionHeader("RADIERERFILTER")
                    filterCard
                    footnote
                    actionCard
                    moreFilters
                }.padding(.top, 7.5)
            }
            // The first card starts 93.5 below the popover's top; rows scroll away under the title.
            .padding(.top, 62)
            Text("Erweiterte Einstellungen")
                .font(.reference(17, .semibold))
                .frame(maxWidth: .infinity)
                .frame(height: 62)
        }
        .font(.reference(15))
        .foregroundStyle(.white)
        .buttonStyle(.solidPlain)
        .frame(width: Self.size.width)
        .frame(idealHeight: Self.size.height, maxHeight: Self.size.height)
        .background(Color.black)
        .paintsPopover(Color.black)
    }

    private func sectionHeader(_ title: String) -> some View {
        Text(title)
            .font(.reference(12))
            .foregroundStyle(Theme.secondary)
            .frame(maxWidth: .infinity, alignment: .leading)
            .frame(height: 16)
            .padding(.horizontal, 32)
    }

    private var filterCard: some View {
        VStack(spacing: 0) {
            filter("Stift", asset: "fountain_pen", value: $settings.eraserFilters.pen); divider(52)
            filter("Bleistift", asset: "pencil", value: $settings.eraserFilters.pencil); divider(52)
            filter("Textmarker", asset: "highlighter", value: $settings.eraserFilters.marker); divider(52)
            filter(EditorChromeLabels.tape, asset: "tape", value: $settings.eraserFilters.tape); divider(0, trailing: 0)
            Button { settings.eraserFilters = EraserFilters() } label: {
                row("Alle auswählen")
                    .foregroundStyle(settings.eraserFilters.allEnabled ? Color(hex: "#5F6062") : Color.white)
                    .editorAnimation(EditorMotion.options, value: settings.eraserFilters.allEnabled)
            }.allowsHitTesting(!settings.eraserFilters.allEnabled)
        }
        .background(cardSurface, in: RoundedRectangle(cornerRadius: 26, style: .continuous))
        .padding(.horizontal, 16)
        .padding(.top, 8)
    }

    private var footnote: some View {
        Text("Der Radierer ignoriert Eingaben aller hier deaktivierten Werkzeuge.")
            .font(.reference(11))
            .foregroundStyle(Theme.secondary)
            .frame(maxWidth: .infinity, alignment: .leading)
            .frame(height: 29, alignment: .top)
            .padding(.horizontal, 32)
            .padding(.top, 10)
    }

    private var actionCard: some View {
        VStack(spacing: 0) {
            Button(action: clearPage) {
                row("Seite leeren").foregroundStyle(destructiveRed)
            }
            divider(16)
            Toggle("Automatisch abwählen", isOn: $settings.eraserAutoDeselect)
                .toggleStyle(.reference)
                .padding(.leading, 16)
                .padding(.trailing, 14)
                .frame(height: Self.rowHeight)
            divider(16)
            Button { settings.pencilConnected.toggle(); settings.finger = !settings.pencilConnected } label: {
                row(settings.pencilConnected ? "Apple Pencil trennen" : "Apple Pencil verbinden")
                    .contentTransition(.opacity)
                    .editorAnimation(EditorMotion.options, value: settings.pencilConnected)
            }
        }
        .background(cardSurface, in: RoundedRectangle(cornerRadius: 26, style: .continuous))
        .padding(.horizontal, 16)
        .padding(.top, 12)
    }

    /// Filters the original does not list. They cannot be reached anywhere else, so they come last.
    private var moreFilters: some View {
        VStack(spacing: 0) {
            systemFilter("Text & Notizzettel", symbol: "textformat", value: $settings.eraserFilters.text); divider(52)
            systemFilter("Formen", symbol: "square.on.circle", value: $settings.eraserFilters.shapes); divider(52)
            systemFilter("Importierte Ebene", symbol: "square.stack.3d.up", value: $settings.eraserFilters.original)
        }
        .background(cardSurface, in: RoundedRectangle(cornerRadius: 26, style: .continuous))
        .padding(.horizontal, 16)
        .padding(.top, 20)
        .padding(.bottom, 18)
    }

    private func filter(_ title: String, asset: String, value: Binding<Bool>) -> some View {
        HStack(spacing: 11.5) {
            OriginalIcon(name: "newToolbar/writing_tools/tools/" + asset, size: 24).foregroundStyle(.white)
            Toggle(title, isOn: value).toggleStyle(.reference)
        }.padding(.leading, 16).padding(.trailing, 14).frame(height: Self.rowHeight)
    }
    private func systemFilter(_ title: String, symbol: String, value: Binding<Bool>) -> some View {
        HStack(spacing: 11.5) {
            Image(systemName: symbol).font(.system(size: 17, weight: .light)).foregroundStyle(.white).frame(width: 24)
            Toggle(title, isOn: value).toggleStyle(.reference)
        }.padding(.leading, 16).padding(.trailing, 14).frame(height: Self.rowHeight)
    }
    private func row(_ title: String) -> some View { Text(title).frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 16).frame(height: Self.rowHeight).contentShape(Rectangle()) }
    private func divider(_ leading: CGFloat, trailing: CGFloat = 16) -> some View { Rectangle().fill(dividerColor).frame(height: 0.5).padding(.leading, leading).padding(.trailing, trailing) }
}
