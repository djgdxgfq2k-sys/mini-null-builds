import SwiftUI

/// The round chevron of row 3: the writing tools without a slot of their own.
struct WritingToolMenu: View {
    let pencil: () -> Void
    let customize: () -> Void
    var tape: () -> Void = {}
    /// Set while pencil or tape is the active tool: they have no slot whose second tap would open their options.
    var optionsTitle: String? = nil
    var options: () -> Void = {}

    var body: some View {
        EditorMenuPopover(title: "Schreibwerkzeug", rows: rows, customize: customize)
    }
    private var rows: [EditorMenuRow] {
        var rows: [EditorMenuRow] = [
            EditorMenuRow(title: "Bleistift", asset: "newToolbar/writing_tools/tools/pencil", action: pencil),
            EditorMenuRow(title: EditorChromeLabels.tape, asset: "newToolbar/writing_tools/tools/tape", action: tape)
        ]
        if let optionsTitle { rows.append(EditorMenuRow(title: optionsTitle, asset: "newToolbar/tool_settings", action: options)) }
        return rows
    }
}

struct ToolbarCustomizationView: View {
    @Environment(\.dismiss) private var dismiss
    @AppStorage(EditorBindings.key) private var bindingsData = Data()
    @AppStorage("nullmini.editor.toolbarPosition") private var position = EditorToolbarPosition.top.rawValue
    @Binding var settings: ToolSettings
    private let tools: [EditorTool] = [.lasso, .pen, .eraser, .geometry, .laser]
    private let extras = [("text", "Text"), ("elements", "Elemente"), ("image", "Bilder"), ("sticky", "Notizzettel"), ("audio", "Aufnahmen"), ("accessories", "Zubehör")]
    private let popoverSurface = Theme.surface
    private let cardSurface = Theme.card
    private let dividerColor = Theme.divider
    private let activeBlue = Theme.activeBlue

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    NavigationLink("Reihenfolge, Position & Tastatur") { EditorKeySettings(settings: settings) }
                        .foregroundStyle(activeBlue)
                    Text("Werkzeuge")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(Theme.secondary)
                        .padding(.horizontal, 12)
                    VStack(spacing: 0) {
                        ForEach(Array(tools.enumerated()), id: \.element) { idx, tool in
                            Toggle(tool == .pen ? "Schreibwerkzeuge" : tool.label, isOn: Binding(get: { settings.toolbarTools.contains(tool) }, set: { if $0 { settings.toolbarTools.insert(tool) } else { settings.toolbarTools.remove(tool) } }))
                                .toggleStyle(.reference)
                                .padding(.horizontal, 16)
                                .frame(height: 50)
                            if idx < tools.count - 1 || !extras.isEmpty {
                                Rectangle().fill(dividerColor).frame(height: 0.5).padding(.horizontal, 16)
                            }
                        }
                        ForEach(Array(extras.enumerated()), id: \.element.0) { idx, extra in
                            Toggle(extra.1, isOn: Binding(get: { !settings.hiddenToolbarItems.contains(extra.0) }, set: { if $0 { settings.hiddenToolbarItems.remove(extra.0) } else { settings.hiddenToolbarItems.insert(extra.0) } }))
                                .toggleStyle(.reference)
                                .padding(.horizontal, 16)
                                .frame(height: 50)
                            if idx < extras.count - 1 {
                                Rectangle().fill(dividerColor).frame(height: 0.5).padding(.horizontal, 16)
                            }
                        }
                    }.background(cardSurface, in: RoundedRectangle(cornerRadius: 18))

                    VStack(alignment: .leading, spacing: 8) {
                        Button {
                            bindingsData = Data()
                            position = EditorToolbarPosition.top.rawValue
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
