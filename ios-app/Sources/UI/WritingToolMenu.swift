import SwiftUI

struct WritingToolMenu: View {
    let pencil: () -> Void
    let customize: () -> Void
    var tape: () -> Void = {}
    private let popoverSurface = Color(hex: "#1C1C1E")
    private let cardSurface = Color(hex: "#2A2A2D")
    private let dividerColor = Color(hex: "#3A3A3D")

    var body: some View {
        VStack(spacing: 14) {
            Text("Schreibwerkzeug").font(.system(size: 17, weight: .semibold)).frame(height: 32)
            VStack(spacing: 0) {
                Button(action: pencil) { row("Bleistift", asset: "newToolbar/writing_tools/tools/pencil") }
                Rectangle().fill(dividerColor).frame(height: 0.5).padding(.leading, 48).padding(.trailing, 14)
                Button(action: tape) { row(EditorChromeLabels.tape, asset: "newToolbar/writing_tools/tools/tape") }
            }.background(cardSurface, in: RoundedRectangle(cornerRadius: 18))
            Button(action: customize) {
                HStack(spacing: 12) {
                    Image(systemName: "slider.horizontal.3").font(.system(size: 17, weight: .light)).foregroundStyle(.white).frame(width: 22)
                    Text("Werkzeugleiste anpassen").font(.system(size: 15))
                    Spacer()
                    Image(systemName: "chevron.right").font(.system(size: 12, weight: .medium)).foregroundStyle(Theme.secondary)
                }
                .padding(.horizontal, 14)
                .frame(height: 48)
                .contentShape(Rectangle())
            }.background(cardSurface, in: RoundedRectangle(cornerRadius: 18))
        }
        .padding(16)
        .frame(width: 320)
        .foregroundStyle(.white)
        .background(popoverSurface)
        .presentationBackground(popoverSurface)
        .presentationCompactAdaptation(.popover)
        .buttonStyle(.solidPlain)
    }
    private func row(_ label: String, asset: String) -> some View {
        HStack(spacing: 12) {
            OriginalIcon(name: asset, size: 22).foregroundStyle(.white)
            Text(label).font(.system(size: 15))
            Spacer()
        }
        .padding(.horizontal, 14)
        .frame(height: 48)
        .contentShape(Rectangle())
    }
}

struct ToolbarCustomizationView: View {
    @Environment(\.dismiss) private var dismiss
    @Binding var settings: ToolSettings
    private let tools: [EditorTool] = [.lasso, .pen, .eraser, .geometry, .laser]
    private let extras = [("text", "Text"), ("elements", "Elemente"), ("image", "Bilder"), ("sticky", "Notizzettel"), ("audio", "Aufnahmen"), ("accessories", "Zubehör")]
    private let popoverSurface = Color(hex: "#1C1C1E")
    private let cardSurface = Color(hex: "#2A2A2D")
    private let dividerColor = Color(hex: "#3A3A3D")
    private let toggleTint = Color(hex: "#30D158")
    private let activeBlue = Color(hex: "#3DA6FF")

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    Text("Werkzeuge")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(Theme.secondary)
                        .padding(.horizontal, 12)
                    VStack(spacing: 0) {
                        ForEach(Array(tools.enumerated()), id: \.element) { idx, tool in
                            Toggle(tool == .pen ? "Schreibwerkzeuge" : tool.label, isOn: Binding(get: { settings.toolbarTools.contains(tool) }, set: { if $0 { settings.toolbarTools.insert(tool) } else { settings.toolbarTools.remove(tool) } }))
                                .tint(toggleTint)
                                .padding(.horizontal, 16)
                                .frame(height: 50)
                            if idx < tools.count - 1 || !extras.isEmpty {
                                Rectangle().fill(dividerColor).frame(height: 0.5).padding(.horizontal, 16)
                            }
                        }
                        ForEach(Array(extras.enumerated()), id: \.element.0) { idx, extra in
                            Toggle(extra.1, isOn: Binding(get: { !settings.hiddenToolbarItems.contains(extra.0) }, set: { if $0 { settings.hiddenToolbarItems.remove(extra.0) } else { settings.hiddenToolbarItems.insert(extra.0) } }))
                                .tint(toggleTint)
                                .padding(.horizontal, 16)
                                .frame(height: 50)
                            if idx < extras.count - 1 {
                                Rectangle().fill(dividerColor).frame(height: 0.5).padding(.horizontal, 16)
                            }
                        }
                    }.background(cardSurface, in: RoundedRectangle(cornerRadius: 18))

                    VStack(alignment: .leading, spacing: 8) {
                        Button {
                            settings.toolbarTools = Set(tools)
                            settings.hiddenToolbarItems = []
                        } label: {
                            Text("Standard wiederherstellen")
                                .font(.system(size: 15, weight: .medium))
                                .foregroundStyle(activeBlue)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .padding(.horizontal, 16)
                                .frame(height: 50)
                                .contentShape(Rectangle())
                        }.background(cardSurface, in: RoundedRectangle(cornerRadius: 18))
                        Text("Tipp: Halte die Werkzeugleiste gedrückt, um sie jederzeit anzupassen.")
                            .font(.system(size: 12))
                            .foregroundStyle(Theme.secondary)
                            .padding(.horizontal, 12)
                    }
                }
                .padding(16)
            }
            .font(.system(size: 15))
            .foregroundStyle(.white)
            .background(popoverSurface)
            .navigationTitle("Werkzeugleiste")
            .navigationBarTitleDisplayMode(.inline)
            .toolbarBackground(popoverSurface, for: .navigationBar)
            .toolbarBackground(.visible, for: .navigationBar)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Fertig") { dismiss() }.foregroundStyle(activeBlue)
                }
            }
        }
        .tint(activeBlue)
        .preferredColorScheme(.dark)
        .presentationBackground(popoverSurface)
        .presentationDetents([.medium])
    }
}
