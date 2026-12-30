import SwiftUI

struct EraserContextToolbar: View {
    @Binding var settings: ToolSettings
    let selectType: () -> Void
    let clearPage: () -> Void
    /// Set from outside to open the type popover (capture hook).
    var typeRequest: Binding<Bool> = .constant(false)
    @State private var typePopover = false
    @State private var advanced = false
    @Environment(\.popoverEpoch) private var popoverEpoch
    private var typeName: String { settings.eraserStyle == .stroke ? "Strich" : (settings.eraserStyle == .precision ? "Präzision" : "Standard") }
    private var typeAsset: String { "newToolbar/eraser/eraser_" + (settings.eraserStyle == .stroke ? "stroke" : (settings.eraserStyle == .precision ? "precision" : "standard")) }
    var body: some View {
        HStack(spacing: 0) {
            Button {
                advanced = false
                typePopover.toggle()
                typeRequest.wrappedValue = false
            } label: {
                HStack(spacing: 5) {
                    OriginalIcon(name: typeAsset, size: 24).foregroundStyle(.white)
                    Text(typeName).font(.reference(14))
                    Image(systemName: "chevron.down").font(.system(size: 11, weight: .medium)).foregroundStyle(Theme.secondary)
                }
                .frame(width: 118, height: 36).background(Theme.divider, in: RoundedRectangle(cornerRadius: 13.5))
            }.accessibilityLabel("Radierertyp")
                .goodnotesPopover(isPresented: typeShown, arrowEdge: .top) { ToolOptionsView(tool: .eraser, settings: $settings) }
            .padding(.leading, 3)
            Button {
                typePopover = false
                advanced.toggle()
            } label: { OriginalIcon(name: "newToolbar/toggles-some", size: 24).foregroundStyle(.white).frame(width: 44, height: 45) }
                .accessibilityLabel("Erweiterte Einstellungen")
                .goodnotesPopover(isPresented: $advanced, arrowEdge: .top) { EraserAdvancedOptions(settings: $settings) { advanced = false; clearPage() } }
                .padding(.leading, 3.5)
            sizeButton(0, label: "Kleiner Radierer", art: 24, slot: 44)
            sizeButton(1, label: "Mittlerer Radierer", art: 36, slot: 56).padding(.leading, 2)
            // Native 72 pt art in a 45 pt pill: the large size is clipped, as in the original.
            sizeButton(2, label: "Großer Radierer", art: 72, slot: 72).padding(.leading, 10.5)
            Spacer(minLength: 0)
        }
        .frame(width: 362, height: 45).foregroundStyle(.white).buttonStyle(.solidPlain).clipped()
        .onChange(of: popoverEpoch) { _, _ in typePopover = false; advanced = false; typeRequest.wrappedValue = false }
    }

    private var typeShown: Binding<Bool> {
        Binding(get: { typePopover || typeRequest.wrappedValue },
                set: { typePopover = $0; if !$0 { typeRequest.wrappedValue = false } })
    }

    private func sizeButton(_ index: Int, label: String, art: CGFloat, slot: CGFloat) -> some View {
        let selected = settings.eraserSize == index
        return Button { settings.eraserSize = index } label: {
            sizeArt(index, selected: selected, size: art).frame(width: slot, height: 45)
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
    private let popoverSurface = Theme.surface
    private let cardSurface = Theme.card
    private let dividerColor = Theme.divider
    private let toggleTint = Theme.toggleGreen
    private let activeBlue = Theme.activeBlue
    private let destructiveRed = Theme.destructive

    var body: some View {
        ZStack(alignment: .top) {
            ScrollView {
                VStack(spacing: 0) {
                    Text("RADIERERFILTER")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(Theme.secondary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, 28)
                        .padding(.top, 8)
                        .padding(.bottom, 8)
                    VStack(spacing: 0) {
                        filter("Stift", asset: "fountain_pen", value: $settings.eraserFilters.pen); divider(52)
                        filter("Bleistift", asset: "pencil", value: $settings.eraserFilters.pencil); divider(52)
                        filter("Textmarker", asset: "highlighter", value: $settings.eraserFilters.marker); divider(52)
                        filter(EditorChromeLabels.tape, asset: "tape", value: $settings.eraserFilters.tape); divider(52)
                        systemFilter("Text & Notizzettel", symbol: "textformat", value: $settings.eraserFilters.text); divider(52)
                        systemFilter("Formen", symbol: "square.on.circle", value: $settings.eraserFilters.shapes); divider(52)
                        systemFilter("Importierte Ebene", symbol: "square.stack.3d.up", value: $settings.eraserFilters.original); divider(16)
                        Button { settings.eraserFilters = EraserFilters() } label: {
                            HStack {
                                Text("Alle auswählen")
                                Spacer()
                                if settings.eraserFilters.allEnabled {
                                    Image(systemName: "checkmark").font(.system(size: 13, weight: .semibold)).foregroundStyle(activeBlue)
                                }
                            }
                            .padding(.horizontal, 16)
                            .frame(height: 50)
                            .contentShape(Rectangle())
                            .foregroundStyle(settings.eraserFilters.allEnabled ? Theme.secondary : .white)
                        }.disabled(settings.eraserFilters.allEnabled)
                    }.background(cardSurface, in: RoundedRectangle(cornerRadius: 18)).padding(.horizontal, 16)
                    Text("Der Radierer ignoriert Eingaben aller hier deaktivierten Werkzeuge.")
                        .font(.system(size: 12))
                        .foregroundStyle(Theme.secondary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, 28)
                        .padding(.top, 8)
                    VStack(spacing: 0) {
                        Button(action: clearPage) {
                            HStack(spacing: 12) {
                                Image(systemName: "trash").font(.system(size: 17, weight: .light))
                                Text("Seite leeren")
                                Spacer()
                            }
                            .padding(.horizontal, 16)
                            .frame(height: 52)
                            .contentShape(Rectangle())
                            .foregroundStyle(destructiveRed)
                        }; divider(16)
                        Toggle("Automatisch abwählen", isOn: $settings.eraserAutoDeselect)
                            .tint(toggleTint)
                            .padding(.horizontal, 16)
                            .frame(height: 52); divider(16)
                        Button { settings.pencilConnected.toggle(); settings.finger = !settings.pencilConnected } label: {
                            row(settings.pencilConnected ? "Apple Pencil trennen" : "Apple Pencil verbinden")
                        }
                    }.background(cardSurface, in: RoundedRectangle(cornerRadius: 18)).padding(.horizontal, 16).padding(.top, 14).padding(.bottom, 18)
                }.padding(.top, 64)
            }
            Text("Erweiterte Einstellungen")
                .font(.reference(17, .semibold))
                .frame(maxWidth: .infinity)
                .frame(height: 64)
                .background(LinearGradient(stops: [.init(color: popoverSurface, location: 0), .init(color: popoverSurface, location: 0.72), .init(color: popoverSurface.opacity(0), location: 1)], startPoint: .top, endPoint: .bottom))
        }
        .font(.system(size: 15))
        .foregroundStyle(.white)
        .tint(toggleTint)
        .buttonStyle(.solidPlain)
        .frame(width: 393)
        .frame(idealHeight: 580, maxHeight: 580)
        .background(popoverSurface)
        .presentationBackground(popoverSurface)
        .presentationCompactAdaptation(.popover)
    }
    private func filter(_ title: String, asset: String, value: Binding<Bool>) -> some View {
        HStack(spacing: 12) {
            OriginalIcon(name: "newToolbar/writing_tools/tools/" + asset, size: 24).foregroundStyle(.white)
            Toggle(title, isOn: value).tint(toggleTint)
        }.padding(.horizontal, 16).frame(height: 48)
    }
    private func systemFilter(_ title: String, symbol: String, value: Binding<Bool>) -> some View {
        HStack(spacing: 12) {
            Image(systemName: symbol).font(.system(size: 17, weight: .light)).foregroundStyle(.white).frame(width: 24)
            Toggle(title, isOn: value).tint(toggleTint)
        }.padding(.horizontal, 16).frame(height: 48)
    }
    private func row(_ title: String) -> some View { Text(title).frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 16).frame(height: 52).contentShape(Rectangle()) }
    private func divider(_ leading: CGFloat, trailing: CGFloat = 16) -> some View { Rectangle().fill(dividerColor).frame(height: 0.5).padding(.leading, leading).padding(.trailing, trailing) }
}
