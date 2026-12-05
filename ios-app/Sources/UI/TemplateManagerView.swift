import PhotosUI
import SwiftUI
import UIKit
import UniformTypeIdentifiers

@MainActor struct TemplateManagerView: View {
    @Environment(\.dismiss) private var dismiss
    @ObservedObject var customStore: CustomTemplateStore
    @ObservedObject var settings: GoodnotesSettingsStore

    @State private var editMode: EditMode = .inactive
    @State private var selectedCategory: Category = .custom
    @State private var importingPDF = false
    @State private var importingPhoto = false
    @State private var photoItem: PhotosPickerItem?
    @State private var localError: String?

    enum Category: String, CaseIterable, Identifiable {
        case custom = "Eigene Vorlagen"
        case paper = "Papier"
        case covers = "Umschläge"
        var id: String { rawValue }
    }

    private struct PaperPreset: Identifiable {
        let id: String
        let title: String
        let paper: String
        let color: String
    }

    private let builtInPapers: [PaperPreset] = [
        PaperPreset(id: "blank-white", title: "Leer (Weiß)", paper: "blank", color: "#FFFFFF"),
        PaperPreset(id: "dotted-white", title: "Gepunktet (Weiß)", paper: "dotted", color: "#FFFFFF"),
        PaperPreset(id: "grid-white", title: "Kariert (Weiß)", paper: "grid", color: "#FFFFFF"),
        PaperPreset(id: "lined-white", title: "Liniert schmal", paper: "lined", color: "#FFFFFF"),
        PaperPreset(id: "wide-white", title: "Liniert breit", paper: "wide", color: "#FFFFFF"),
        PaperPreset(id: "lined-yellow", title: "Liniert (Gelb)", paper: "lined", color: "display-p3:#EEEEC5"),
        PaperPreset(id: "grid-dark", title: "Kariert (Dunkel)", paper: "grid", color: "display-p3:#3F3B3B"),
        PaperPreset(id: "dotted-dark", title: "Gepunktet (Dunkel)", paper: "dotted", color: "display-p3:#3F3B3B")
    ]

    private let builtInCovers: [(title: String, hex: String)] = [
        ("Mitternachtsblau", "#2E4A7D"),
        ("Karmesinrot", "#C0392B"),
        ("Tannengrün", "#2F7D4A"),
        ("Violett", "#8E5BB5"),
        ("Ocker", "#E9B949"),
        ("Kastanie", "#754000"),
        ("Graphit", "#1D1B1B"),
        ("Eisblau", "#57D9F5")
    ]

    init(customStore: CustomTemplateStore = .shared, settings: GoodnotesSettingsStore = .shared) {
        self.customStore = customStore
        self.settings = settings
    }

    private var orderedCustomTemplates: [CustomTemplate] {
        settings.orderedTemplates(from: customStore.templates)
    }

    private var isEditing: Bool {
        editMode == .active
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                Picker("Kategorie", selection: $selectedCategory) {
                    ForEach(Category.allCases) { category in
                        Text(category.rawValue).tag(category)
                    }
                }
                .pickerStyle(.segmented)
                .padding(.horizontal, 20)
                .padding(.vertical, 12)

                if let localError {
                    Text(localError)
                        .font(.system(size: 12))
                        .foregroundStyle(.red)
                        .padding(.horizontal, 20)
                        .padding(.bottom, 8)
                }

                switch selectedCategory {
                case .custom:
                    customTemplatesContent
                case .paper:
                    builtInPapersContent
                case .covers:
                    builtInCoversContent
                }
            }
            .goodnotesSheet()
            .navigationTitle("Notizbuch-Vorlagen verwalten")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Schließen") { dismiss() }
                }
                ToolbarItemGroup(placement: .primaryAction) {
                    if selectedCategory == .custom {
                        Menu {
                            Button {
                                importingPDF = true
                            } label: {
                                Label("PDF importieren", systemImage: "doc.badge.plus")
                            }
                            Button {
                                importingPhoto = true
                            } label: {
                                Label("Bild importieren", systemImage: "photo.badge.plus")
                            }
                        } label: {
                            Label("Importieren", systemImage: "square.and.arrow.down")
                        }
                        .accessibilityLabel("Importieren")

                        Button(isEditing ? "Fertig" : "Bearbeiten") {
                            withAnimation(.easeInOut(duration: 0.2)) {
                                editMode = isEditing ? .inactive : .active
                            }
                        }
                    }
                }
            }
            .environment(\.editMode, $editMode)
            .fileImporter(isPresented: $importingPDF, allowedContentTypes: [.pdf]) { result in
                switch result {
                case .success(let url):
                    do {
                        _ = try customStore.importPDF(from: url)
                        localError = nil
                    } catch {
                        localError = error.localizedDescription
                    }
                case .failure(let error):
                    if (error as NSError).code != NSUserCancelledError {
                        localError = error.localizedDescription
                    }
                }
            }
            .photosPicker(isPresented: $importingPhoto, selection: $photoItem, matching: .images)
            .onChange(of: photoItem) { _, selected in
                guard let selected else { return }
                Task {
                    do {
                        guard let data = try await selected.loadTransferable(type: Data.self),
                              let image = UIImage(data: data) else {
                            throw NotebookError.invalid("Bild konnte nicht geladen werden.")
                        }
                        _ = try customStore.importImage(image)
                        localError = nil
                    } catch {
                        localError = error.localizedDescription
                    }
                    photoItem = nil
                }
            }
        }
        .presentationDetents([.large])
    }

    @ViewBuilder private var customTemplatesContent: some View {
        let templates = orderedCustomTemplates
        if templates.isEmpty {
            VStack(spacing: 16) {
                Spacer()
                Image(systemName: "doc.on.doc")
                    .font(.system(size: 40))
                    .foregroundStyle(Theme.accent)
                Text("Keine eigenen Vorlagen")
                    .font(.system(size: 17, weight: .semibold))
                Text("Importiere eigene PDF- oder Bildvorlagen, um sie in neuen Notizbüchern und beim Vorlagenwechsel zu verwenden.")
                    .font(.system(size: 13))
                    .foregroundStyle(Theme.secondary)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: 340)
                HStack(spacing: 12) {
                    Button {
                        importingPDF = true
                    } label: {
                        Label("PDF importieren", systemImage: "doc.badge.plus")
                            .font(.system(size: 14, weight: .medium))
                            .padding(.horizontal, 16)
                            .frame(height: 38)
                            .background(Theme.libraryAccent, in: Capsule())
                    }
                    .buttonStyle(.solidPlain)

                    Button {
                        importingPhoto = true
                    } label: {
                        Label("Bild importieren", systemImage: "photo.badge.plus")
                            .font(.system(size: 14, weight: .medium))
                            .padding(.horizontal, 16)
                            .frame(height: 38)
                            .background(Theme.pill, in: Capsule())
                    }
                    .buttonStyle(.solidPlain)
                }
                Spacer()
            }
            .padding(24)
        } else {
            List {
                Section {
                    ForEach(templates) { template in
                        HStack(spacing: 14) {
                            CustomTemplateThumbnail(url: customStore.fileURL(for: template))
                                .frame(width: 44, height: 60)
                                .clipShape(RoundedRectangle(cornerRadius: 4))
                                .overlay {
                                    RoundedRectangle(cornerRadius: 4).stroke(Theme.border, lineWidth: 0.75)
                                }

                            VStack(alignment: .leading, spacing: 4) {
                                Text(template.title)
                                    .font(.system(size: 15, weight: .medium))
                                    .foregroundStyle(.white)
                                Text("\(Int(template.width.rounded())) × \(Int(template.height.rounded())) pt")
                                    .font(.system(size: 12))
                                    .foregroundStyle(Theme.secondary)
                            }
                            Spacer()

                            if isEditing {
                                Button(role: .destructive) {
                                    deleteTemplate(template)
                                } label: {
                                    Label("Löschen", systemImage: "trash")
                                        .labelStyle(.iconOnly)
                                        .foregroundStyle(.red)
                                }
                                .buttonStyle(.borderless)
                                .accessibilityLabel("Löschen")
                            }
                        }
                        .padding(.vertical, 4)
                        .listRowBackground(Theme.pill)
                    }
                    .onDelete { offsets in
                        for index in offsets {
                            deleteTemplate(templates[index])
                        }
                    }
                    .onMove { source, destination in
                        settings.moveTemplates(fromOffsets: source, toOffset: destination, current: customStore.templates)
                    }
                } header: {
                    Text(isEditing ? "Ziehen zum Neuordnen oder zum Löschen tippen" : "Eigene Vorlagen (\(templates.count))")
                }
            }
            .listStyle(.insetGrouped)
        }
    }

    private var builtInPapersContent: some View {
        ScrollView {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 130, maximum: 165), spacing: 16)], spacing: 18) {
                ForEach(builtInPapers) { preset in
                    VStack(spacing: 8) {
                        PaperTemplatePreview(paper: preset.paper, color: preset.color, notebookCorners: true)
                            .frame(width: 84, height: 116)
                            .overlay {
                                RoundedRectangle(cornerRadius: 6).stroke(Theme.border.opacity(0.6), lineWidth: 0.75)
                            }
                        Text(preset.title)
                            .font(.system(size: 13, weight: .medium))
                            .foregroundStyle(.white)
                            .lineLimit(1)
                    }
                    .padding(12)
                    .frame(maxWidth: .infinity)
                    .background(Theme.pill, in: RoundedRectangle(cornerRadius: 14))
                }
            }
            .padding(20)
        }
    }

    private var builtInCoversContent: some View {
        ScrollView {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 130, maximum: 165), spacing: 16)], spacing: 18) {
                ForEach(builtInCovers, id: \.hex) { cover in
                    VStack(spacing: 8) {
                        RoundedRectangle(cornerRadius: 8)
                            .fill(Color(hex: cover.hex))
                            .frame(width: 84, height: 116)
                            .overlay(alignment: .leading) {
                                Rectangle()
                                    .fill(.black.opacity(0.18))
                                    .frame(width: 10)
                            }
                            .clipShape(RoundedRectangle(cornerRadius: 8))
                            .overlay {
                                RoundedRectangle(cornerRadius: 8).stroke(.white.opacity(0.18), lineWidth: 0.75)
                            }
                        Text(cover.title)
                            .font(.system(size: 13, weight: .medium))
                            .foregroundStyle(.white)
                            .lineLimit(1)
                    }
                    .padding(12)
                    .frame(maxWidth: .infinity)
                    .background(Theme.pill, in: RoundedRectangle(cornerRadius: 14))
                }
            }
            .padding(20)
        }
    }

    private func deleteTemplate(_ template: CustomTemplate) {
        customStore.delete(template.id)
        settings.removeTemplateIDFromOrder(template.id)
    }
}
