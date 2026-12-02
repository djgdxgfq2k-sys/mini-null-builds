import Foundation
import PDFKit
import PhotosUI
import SwiftUI
import UIKit
import UniformTypeIdentifiers

/// User-imported reusable PDF or image page template stored under `Documents/CustomTemplates/`.
struct CustomTemplate: Identifiable, Codable, Equatable {
    var id = UUID().uuidString
    var title: String
    var fileName: String
    var width: Double
    var height: Double
    var created = Date()
}

@MainActor final class CustomTemplateStore: ObservableObject {
    static let shared = CustomTemplateStore()

    @Published private(set) var templates: [CustomTemplate] = []
    @Published var error: String?
    let root: URL

    init(root: URL? = nil) {
        self.root = root ?? FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("CustomTemplates", isDirectory: true)
        try? FileManager.default.createDirectory(at: self.root, withIntermediateDirectories: true)
        load()
    }

    private var indexURL: URL { root.appendingPathComponent("templates.json") }

    func fileURL(for template: CustomTemplate) -> URL {
        root.appendingPathComponent(template.fileName)
    }

    func load() {
        guard FileManager.default.fileExists(atPath: indexURL.path) else { templates = []; return }
        do {
            templates = try JSONDecoder().decode([CustomTemplate].self, from: Data(contentsOf: indexURL))
        } catch {
            self.error = "Eigene Vorlagen konnten nicht geladen werden: \(error.localizedDescription)"
        }
    }

    private func save() throws {
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        try JSONEncoder().encode(templates).write(to: indexURL, options: .atomic)
    }

    @discardableResult func importPDF(from url: URL, title: String? = nil) throws -> CustomTemplate {
        let access = url.startAccessingSecurityScopedResource()
        defer { if access { url.stopAccessingSecurityScopedResource() } }
        let data = try Data(contentsOf: url, options: .mappedIfSafe)
        guard data.count <= NotebookArchive.maxEntry, let pdf = PDFDocument(data: data), let first = pdf.page(at: 0) else {
            throw NotebookError.invalid("Die PDF-Vorlage konnte nicht gelesen werden.")
        }
        let box = first.bounds(for: .cropBox)
        guard box.width.isFinite, box.height.isFinite, box.width > 10, box.height > 10 else {
            throw NotebookError.invalid("Ungültige Seitengröße in der PDF-Vorlage.")
        }
        let id = UUID().uuidString
        let fileName = "tpl-\(id).pdf"
        let dest = root.appendingPathComponent(fileName)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        // Store single first page so the template stays lightweight.
        if pdf.pageCount > 1 {
            let single = PDFDocument()
            single.insert(first, at: 0)
            if let singleData = single.dataRepresentation() {
                try singleData.write(to: dest, options: .atomic)
            } else {
                try data.write(to: dest, options: .atomic)
            }
        } else {
            try data.write(to: dest, options: .atomic)
        }
        return try register(id: id, title: title ?? url.deletingPathExtension().lastPathComponent, fileName: fileName, size: box.size)
    }

    @discardableResult func importImage(_ image: UIImage, title: String = "Bild-Vorlage") throws -> CustomTemplate {
        let tempURL = try DocumentMediaPDF.write([image])
        defer { try? FileManager.default.removeItem(at: tempURL) }
        return try importPDF(from: tempURL, title: title)
    }

    private func register(id: String, title: String, fileName: String, size: CGSize) throws -> CustomTemplate {
        let cleanTitle = title.trimmingCharacters(in: .whitespacesAndNewlines)
        let tpl = CustomTemplate(id: id, title: cleanTitle.isEmpty ? "Eigene Vorlage" : cleanTitle, fileName: fileName, width: Double(size.width), height: Double(size.height))
        templates.append(tpl)
        do {
            try save()
            return tpl
        } catch {
            templates.removeAll { $0.id == id }
            try? FileManager.default.removeItem(at: root.appendingPathComponent(fileName))
            throw error
        }
    }

    func delete(_ id: String) {
        guard let index = templates.firstIndex(where: { $0.id == id }) else { return }
        let removed = templates.remove(at: index)
        try? FileManager.default.removeItem(at: fileURL(for: removed))
        try? save()
    }
}

/// Full page-template switcher for existing pages: paper pattern, paper color (presets + custom),
/// page size/orientation, and custom PDF/image template manager.
@MainActor struct PageTemplateEditorSheet: View {
    @Environment(\.dismiss) private var dismiss
    @ObservedObject private var customStore = CustomTemplateStore.shared

    let currentPage: NotebookPage
    let onApply: (_ paper: String, _ paperColor: String, _ size: CGSize, _ customTemplateURL: URL?) -> Void

    @State private var paper: String
    @State private var paperColor: String
    @State private var customColor: Color
    @State private var selectedSizePreset: SizePreset
    @State private var landscape: Bool
    @State private var importingPDF = false
    @State private var importingPhoto = false
    @State private var photoItem: PhotosPickerItem?
    @State private var localError: String?

    private enum SizePreset: String, CaseIterable, Identifiable {
        case current = "Aktuell"
        case a4 = "A4"
        case a5 = "A5"
        case letter = "Letter"
        case square = "Quadrat"
        var id: String { rawValue }
        func portraitSize(fallback: CGSize) -> CGSize {
            switch self {
            case .current: return CGSize(width: min(fallback.width, fallback.height), height: max(fallback.width, fallback.height))
            case .a4: return CGSize(width: 595, height: 842)
            case .a5: return CGSize(width: 420, height: 595)
            case .letter: return CGSize(width: 612, height: 792)
            case .square: return CGSize(width: 640, height: 640)
            }
        }
    }

    private let papers = [("blank", "Leer"), ("dotted", "Gepunktet"), ("grid", "Kariert"), ("lined", "Liniert schmal"), ("wide", "Liniert breit")]
    private let colorChoices: [(String, String)] = [
        ("Weiß", "#FFFFFF"),
        ("Gelb", "display-p3:#EEEEC5"),
        ("Dunkel", "display-p3:#3F3B3B")
    ]

    init(currentPage: NotebookPage, onApply: @escaping (String, String, CGSize, URL?) -> Void) {
        self.currentPage = currentPage
        self.onApply = onApply
        _paper = State(initialValue: currentPage.paper)
        let color = currentPage.paperColor ?? "#FFFFFF"
        _paperColor = State(initialValue: color)
        _customColor = State(initialValue: Color(hex: color))
        _selectedSizePreset = State(initialValue: .current)
        _landscape = State(initialValue: currentPage.width > currentPage.height)
    }

    private var targetSize: CGSize {
        let base = selectedSizePreset.portraitSize(fallback: currentPage.nativeSize)
        return landscape ? CGSize(width: max(base.width, base.height), height: min(base.width, base.height)) : CGSize(width: min(base.width, base.height), height: max(base.width, base.height))
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 22) {
                    // Built-in paper patterns
                    VStack(alignment: .leading, spacing: 12) {
                        Text("PAPIERVORLAGE").font(.system(size: 11, weight: .semibold)).foregroundStyle(Theme.secondary)
                        LazyVGrid(columns: [GridItem(.adaptive(minimum: 92), spacing: 14)], spacing: 14) {
                            ForEach(papers, id: \.0) { value, label in
                                Button { paper = value } label: {
                                    VStack(spacing: 8) {
                                        PaperTemplatePreview(paper: value, color: paperColor)
                                            .frame(width: landscape ? 90 : 68, height: landscape ? 68 : 96)
                                            .overlay { RoundedRectangle(cornerRadius: 4).stroke(paper == value ? Theme.accent : .clear, lineWidth: 2) }
                                        Text(label).font(.system(size: 12)).lineLimit(1)
                                    }
                                }
                            }
                        }
                    }

                    // Paper color
                    VStack(alignment: .leading, spacing: 10) {
                        Text("PAPIERFARBE").font(.system(size: 11, weight: .semibold)).foregroundStyle(Theme.secondary)
                        HStack(spacing: 12) {
                            ForEach(colorChoices, id: \.1) { label, hex in
                                Button { paperColor = hex; customColor = Color(hex: hex) } label: {
                                    HStack(spacing: 6) {
                                        Circle().fill(Color(hex: hex)).frame(width: 18, height: 18).overlay { Circle().stroke(.white.opacity(0.35), lineWidth: 1) }
                                        Text(label).font(.system(size: 14))
                                    }
                                    .padding(.horizontal, 12).frame(height: 36)
                                    .background(paperColor == hex ? Theme.libraryAccent.opacity(0.35) : Theme.pill, in: Capsule())
                                    .overlay { Capsule().stroke(paperColor == hex ? Theme.accent : .clear, lineWidth: 1.5) }
                                }
                            }
                            ColorPicker("", selection: $customColor, supportsOpacity: false)
                                .labelsHidden()
                                .onChange(of: customColor) { _, next in paperColor = UIColor(next).displayP3Hex }
                        }
                    }

                    // Page size & orientation
                    VStack(alignment: .leading, spacing: 10) {
                        Text("SEITENGRÖSSE & AUSRICHTUNG").font(.system(size: 11, weight: .semibold)).foregroundStyle(Theme.secondary)
                        Picker("Größe", selection: $selectedSizePreset) {
                            ForEach(SizePreset.allCases) { preset in Text(preset.rawValue).tag(preset) }
                        }.pickerStyle(.segmented)
                        Picker("Ausrichtung", selection: $landscape) {
                            Text("Hochformat").tag(false)
                            Text("Querformat").tag(true)
                        }.pickerStyle(.segmented)
                    }

                    // Custom PDF/Image Templates Manager
                    VStack(alignment: .leading, spacing: 12) {
                        HStack {
                            Text("EIGENE VORLAGEN (PDF / BILD)").font(.system(size: 11, weight: .semibold)).foregroundStyle(Theme.secondary)
                            Spacer()
                            Button { importingPDF = true } label: { Label("PDF", systemImage: "doc.badge.plus").font(.system(size: 13)) }
                            Button { importingPhoto = true } label: { Label("Bild", systemImage: "photo.badge.plus").font(.system(size: 13)) }
                        }
                        if customStore.templates.isEmpty {
                            Text("Importiere eigene PDF- oder Bildvorlagen (z. B. Millimeterpapier, Vokabeltabellen), um sie jederzeit auf Seiten anzuwenden.")
                                .font(.system(size: 12)).foregroundStyle(Theme.secondary)
                                .padding(12).frame(maxWidth: .infinity, alignment: .leading)
                                .background(Theme.pill, in: RoundedRectangle(cornerRadius: 12))
                        } else {
                            LazyVGrid(columns: [GridItem(.adaptive(minimum: 110), spacing: 14)], spacing: 14) {
                                ForEach(customStore.templates) { tpl in
                                    VStack(spacing: 6) {
                                        Button {
                                            let url = customStore.fileURL(for: tpl)
                                            onApply("blank", paperColor, CGSize(width: tpl.width, height: tpl.height), url)
                                            dismiss()
                                        } label: {
                                            CustomTemplateThumbnail(url: customStore.fileURL(for: tpl))
                                                .frame(width: 88, height: 116)
                                                .clipShape(RoundedRectangle(cornerRadius: 4))
                                                .overlay { RoundedRectangle(cornerRadius: 4).stroke(Theme.border, lineWidth: 1) }
                                        }
                                        HStack(spacing: 4) {
                                            Text(tpl.title).font(.system(size: 12)).lineLimit(1)
                                            Button(role: .destructive) { customStore.delete(tpl.id) } label: {
                                                Image(systemName: "trash").font(.system(size: 11)).foregroundStyle(.red)
                                            }.accessibilityLabel("Vorlage löschen")
                                        }
                                    }
                                }
                            }
                        }
                    }

                    if let localError {
                        Text(localError).font(.system(size: 12)).foregroundStyle(.red)
                    }
                }.padding(20)
            }
            .goodnotesSheet()
            .navigationTitle("Vorlage wechseln")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Abbrechen") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Anwenden") {
                        onApply(paper, paperColor, targetSize, nil)
                        dismiss()
                    }
                }
            }
            .fileImporter(isPresented: $importingPDF, allowedContentTypes: [.pdf]) { result in
                switch result {
                case .success(let url):
                    do { _ = try customStore.importPDF(from: url); localError = nil }
                    catch { localError = error.localizedDescription }
                case .failure(let error):
                    if (error as NSError).code != NSUserCancelledError { localError = error.localizedDescription }
                }
            }
            .photosPicker(isPresented: $importingPhoto, selection: $photoItem, matching: .images)
            .onChange(of: photoItem) { _, selected in
                guard let selected else { return }
                Task {
                    do {
                        guard let data = try await selected.loadTransferable(type: Data.self),
                              let image = UIImage(data: data) else { throw NotebookError.invalid("Bild konnte nicht geladen werden.") }
                        _ = try customStore.importImage(image)
                        localError = nil
                    } catch { localError = error.localizedDescription }
                    photoItem = nil
                }
            }
        }.presentationDetents([.large])
    }
}

struct CustomTemplateThumbnail: View {
    let url: URL
    @State private var image: UIImage?
    var body: some View {
        Group {
            if let image { Image(uiImage: image).resizable().scaledToFit() }
            else { Rectangle().fill(.white).overlay { Image(systemName: "doc.richtext").foregroundStyle(.gray) } }
        }
        .task(id: url) {
            image = await Task.detached(priority: .utility) {
                PDFDocument(url: url)?.page(at: 0)?.thumbnail(of: CGSize(width: 180, height: 240), for: .cropBox)
            }.value
        }
    }
}
