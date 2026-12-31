import SwiftUI

/// The library invitation opens on request. Closing it permanently leaves the papers in Marketplace.
struct LibraryPaperBanner: View {
    let open: () -> Void
    let dismiss: () -> Void

    var body: some View {
        HStack(spacing: 0) {
            Button(action: open) {
                HStack(spacing: 12) {
                    Image(systemName: "square.stack.3d.up.fill")
                        .font(.system(size: 24)).foregroundStyle(Color(hex: "#C9B6FF"))
                    VStack(alignment: .leading, spacing: 3) {
                        Text("Papier auswählen").font(.reference(16, .semibold))
                        Text("Vorlagen für dein neues Notizbuch").font(.reference(13))
                            .foregroundStyle(.white.opacity(0.78))
                    }
                    Spacer(minLength: 0)
                    Image(systemName: "chevron.right").font(.system(size: 13, weight: .semibold))
                }
                .padding(.leading, 16).padding(.vertical, 14).contentShape(Rectangle())
            }
            Button(action: dismiss) {
                Image(systemName: "xmark").font(.system(size: 13, weight: .medium))
                    .frame(width: 44, height: 44).contentShape(Rectangle())
            }.accessibilityLabel("Vorlagenhinweis ausblenden")
        }
        .foregroundStyle(.white)
        .background(LinearGradient(colors: [Color(hex: "#2B2844"), Color(hex: "#1E3545")],
                                   startPoint: .leading, endPoint: .trailing),
                    in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .padding(.horizontal, 20).padding(.top, 14)
    }
}

@MainActor struct LibraryPaperSelection: View {
    let dismiss: () -> Void
    let create: (BuiltinPaperPreset) -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Namespace private var artwork
    @State private var selected: BuiltinPaperPreset?

    var body: some View {
        ZStack {
            Color.black.opacity(0.65).ignoresSafeArea().onTapGesture(perform: dismiss)
                .accessibilityHidden(true)
            panel
                .padding(16)
                .transition(reduceMotion ? .opacity : .scale(scale: 0.9).combined(with: .opacity))
        }
        .buttonStyle(.plain)
        .foregroundStyle(.white)
        .accessibilityElement(children: .contain)
        .accessibilityAddTraits(.isModal)
        .accessibilityAction(.escape) { close() }
    }

    private var panel: some View {
        VStack(spacing: 0) {
            HStack {
                if selected != nil {
                    Button(action: close) { icon("chevron.left") }
                        .accessibilityLabel("Alle Vorlagen")
                }
                Text(selected?.title ?? "Wähle dein Papier").font(.reference(21, .semibold))
                    .padding(.leading, selected == nil ? 12 : 0)
                Spacer(minLength: 4)
                Button(action: dismiss) { icon("xmark") }
                    .accessibilityLabel("Schließen").keyboardShortcut(.cancelAction)
            }.padding(10)
            ZStack {
                ScrollView {
                    let columns = [GridItem(.adaptive(minimum: 126, maximum: 200), spacing: 12)]
                    VStack {
                        // Only eight options. Keep the original frame available when zooming back.
                        LazyVGrid(columns: columns, spacing: 16) {
                            ForEach(BuiltinPaperPreset.all) { preset in
                                Button { choose(preset) } label: {
                                    VStack(spacing: 6) {
                                        if selected?.id == preset.id {
                                            Color.clear.frame(height: 114)
                                        } else {
                                            preview(preset, large: false)
                                        }
                                        Text(preset.title).font(.reference(13, .medium))
                                    }
                                    .frame(maxWidth: .infinity)
                                    .padding(.vertical, 10)
                                    .background(.white.opacity(0.055), in: RoundedRectangle(cornerRadius: 14))
                                }
                            }
                        }
                    }.padding(18)
                }
                .blur(radius: selected == nil ? 0 : 6)
                .allowsHitTesting(selected == nil)
                .accessibilityHidden(selected != nil)
                if let selected {
                    Color.black.opacity(0.55).onTapGesture(perform: close)
                        .accessibilityHidden(true)
                    ScrollView {
                        VStack(spacing: 18) {
                            preview(selected, large: true)
                            Text(selected.subtitle).font(.reference(15, .medium))
                            Button { create(selected) } label: {
                                Text("Notizbuch erstellen").font(.reference(16, .semibold))
                                    .padding(.horizontal, 24).frame(minHeight: 46)
                                    .background(Theme.libraryAccent, in: Capsule())
                            }
                        }.frame(maxWidth: .infinity).padding(.vertical, 22)
                    }
                    .transition(.opacity)
                }
            }
        }
        .frame(maxWidth: 536, maxHeight: 572)
        .background(LinearGradient(colors: [Color(hex: "#34313F"), Color(hex: "#202930")],
                                   startPoint: .topLeading, endPoint: .bottomTrailing))
        .clipShape(RoundedRectangle(cornerRadius: 28, style: .continuous))
        .overlay { RoundedRectangle(cornerRadius: 28, style: .continuous).strokeBorder(.white.opacity(0.12)).allowsHitTesting(false) }
        .shadow(color: .black.opacity(0.28), radius: 32, y: 12)
    }

    private func icon(_ symbol: String) -> some View {
        Image(systemName: symbol).font(.system(size: 15, weight: .semibold))
            .frame(width: 34, height: 34).background(.black.opacity(0.28), in: Circle())
            .frame(width: 44, height: 44).contentShape(Rectangle())
    }

    @ViewBuilder private func preview(_ preset: BuiltinPaperPreset, large: Bool) -> some View {
        let longest: CGFloat = large ? 258 : 106
        let ratio = CGFloat(preset.width / preset.height)
        let paper = PaperTemplatePreview(paper: preset.paper, color: preset.paperColor, notebookCorners: true)
            .frame(width: longest * min(1, ratio), height: longest / max(1, ratio))
            .shadow(color: .black.opacity(0.28), radius: 6, y: 5)
        Group {
            if reduceMotion { paper }
            else { paper.matchedGeometryEffect(id: preset.id, in: artwork) }
        }
        .frame(height: large ? 270 : 114)
        .accessibilityHidden(true)
    }

    private func choose(_ preset: BuiltinPaperPreset?) {
        withAnimation(LibraryMotion.resolve(LibraryMotion.reflow, reduceMotion: reduceMotion)) {
            selected = preset
        }
    }

    private func close() {
        if selected == nil { dismiss() } else { choose(nil) }
    }
}
