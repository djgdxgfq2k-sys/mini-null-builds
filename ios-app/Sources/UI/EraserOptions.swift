import SwiftUI

struct EraserContextToolbar: View {
    @Binding var settings: ToolSettings
    let selectType: () -> Void
    let clearPage: () -> Void
    @State private var typePopover = false
    @State private var advanced = false
    private var typeName: String { settings.eraserStyle == .stroke ? "Strich" : (settings.eraserStyle == .precision ? "Präzision" : "Standard") }
    private var typeAsset: String { "newToolbar/eraser/eraser_" + (settings.eraserStyle == .stroke ? "stroke" : (settings.eraserStyle == .precision ? "precision" : "standard")) }
    var body: some View {
        HStack(spacing: 0) {
            Button {
                advanced = false
                typePopover.toggle()
            } label: {
                HStack(spacing: 5) {
                    OriginalIcon(name: typeAsset, size: 24).foregroundStyle(.white)
                    Text(typeName).font(.system(size: 15))
                    Image(systemName: "chevron.down").font(.system(size: 11, weight: .medium)).foregroundStyle(Theme.secondary)
                }
                .frame(width: 118, height: 36).background(Color(hex: "#3A3A3D"), in: RoundedRectangle(cornerRadius: 13.5))
            }.accessibilityLabel("Radierertyp")
                .goodnotesPopover(isPresented: $typePopover, arrowEdge: .top) { ToolOptionsView(tool: .eraser, settings: $settings) }
            Button {
                typePopover = false
                advanced.toggle()
            } label: { OriginalIcon(name: "newToolbar/toggles-some", size: 24).foregroundStyle(.white).frame(width: 48, height: 45) }.accessibilityLabel("Erweiterte Einstellungen")
                .goodnotesPopover(isPresented: $advanced, arrowEdge: .top) { EraserAdvancedOptions(settings: $settings) { advanced = false; clearPage() } }
            ForEach(0..<3) { index in
                let name = ["small", "medium", "large"][index]
                Button { settings.eraserSize = index } label: {
                    OriginalIcon(name: "newToolbar/eraser_size/eraser_" + name + (settings.eraserSize == index ? "_selected" : ""), size: [18.0, 26.0, 34.0][index], original: true)
                        .frame(width: [40.0, 44.0, 48.0][index], height: 45)
                }.accessibilityLabel(["Kleiner Radierer", "Mittlerer Radierer", "Großer Radierer"][index]).accessibilityAddTraits(settings.eraserSize == index ? .isSelected : [])
            }
        }.padding(.horizontal, 8).frame(width: 316, height: 45).foregroundStyle(.white).buttonStyle(.solidPlain).clipped()
    }
}

struct EraserAdvancedOptions: View {
    @Binding var settings: ToolSettings
    let clearPage: () -> Void
    private let popoverSurface = Color(hex: "#1C1C1E")
    private let cardSurface = Color(hex: "#2A2A2D")
    private let dividerColor = Color(hex: "#3A3A3D")
    private let toggleTint = Color(hex: "#30D158")
    private let activeBlue = Color(hex: "#3DA6FF")
    private let destructiveRed = Color(hex: "#FF453A")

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
                .font(.system(size: 17, weight: .semibold))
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
            OriginalIcon(name: "newToolbar/writing_tools/tools/" + asset, size: 22).foregroundStyle(.white)
            Toggle(title, isOn: value).tint(toggleTint)
        }.padding(.horizontal, 16).frame(height: 48)
    }
    private func systemFilter(_ title: String, symbol: String, value: Binding<Bool>) -> some View {
        HStack(spacing: 12) {
            Image(systemName: symbol).font(.system(size: 17, weight: .light)).foregroundStyle(.white).frame(width: 22)
            Toggle(title, isOn: value).tint(toggleTint)
        }.padding(.horizontal, 16).frame(height: 48)
    }
    private func row(_ title: String) -> some View { Text(title).frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 16).frame(height: 52).contentShape(Rectangle()) }
    private func divider(_ leading: CGFloat, trailing: CGFloat = 16) -> some View { Rectangle().fill(dividerColor).frame(height: 0.5).padding(.leading, leading).padding(.trailing, trailing) }
}
