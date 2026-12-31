import SwiftUI
import PDFKit

struct SubjectMemory: Codable {
    struct Entry: Codable, Identifiable {
        var id = UUID()
        var pageID: String
        var text: String
    }
    var entries: [Entry] = []

    static func location(_ directory: URL, subject: SubjectPreset) -> URL {
        directory.deletingLastPathComponent().appendingPathComponent(".subject-memory")
            .appendingPathComponent(directory.lastPathComponent).appendingPathComponent(subject.rawValue + ".json")
    }

    static func read(_ directory: URL, subject: SubjectPreset) throws -> Self {
        let url = location(directory, subject: subject)
        guard FileManager.default.fileExists(atPath: url.path) else { return Self() }
        return try JSONDecoder().decode(Self.self, from: Data(contentsOf: url))
    }

    func save(_ directory: URL, subject: SubjectPreset) throws {
        let url = Self.location(directory, subject: subject)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        let cleaned = Self(entries: entries.filter { !$0.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty })
        try JSONEncoder().encode(cleaned).write(to: url, options: [.atomic, .completeFileProtection])
    }

    func context(pages: [NotebookPage]) -> String {
        entries.compactMap { entry -> String? in
            guard let index = pages.firstIndex(where: { $0.id == entry.pageID }) else { return nil }
            return "Seite \(index + 1) · " + String(entry.text.prefix(600))
        }.joined(separator: "\n")
    }

    static func pageText(_ page: NotebookPage, directory: URL) -> String {
        var parts = NotebookTextSearch.textBoxContents(for: page.id, in: directory)
        if let file = page.pdf, SaveRecovery.validLeaf(file), page.pdfPage >= 0,
           let text = PDFDocument(url: directory.appendingPathComponent(file))?.page(at: page.pdfPage)?.string {
            parts.append(text)
        }
        return String(parts.joined(separator: "\n").prefix(4000))
    }
}

@MainActor struct SubjectMemoryEditor: View {
    let directory: URL
    let page: NotebookPage
    let pages: [NotebookPage]
    let subject: SubjectPreset
    @Environment(\.dismiss) private var dismiss
    @State private var memory = SubjectMemory()
    @State private var error = ""
    @State private var writable = false
    var body: some View {
        NavigationStack {
            List {
                Section {
                    Text("Nur in diesem Notizbuch auf diesem iPad. Bei aktiviertem Seitenkontext werden diese Einträge mit der Frage an den Server gesendet.")
                    if !error.isEmpty { Text(error).foregroundStyle(.red) }
                    Button("Notiz zur aktuellen Seite") { memory.entries.append(.init(pageID: page.id, text: "")) }
                    Button("Seitentext übernehmen") {
                        let text = SubjectMemory.pageText(page, directory: directory)
                        if !text.isEmpty { memory.entries.append(.init(pageID: page.id, text: String(text.prefix(600)))) }
                        else { error = "Kein getippter Text oder PDF-Text gefunden." }
                    }
                }
                ForEach($memory.entries) { $entry in
                    VStack(alignment: .leading) {
                        if let index = pages.firstIndex(where: { $0.id == entry.pageID }) {
                            Text("Seite \(index + 1)").font(.caption)
                        } else { Text("Quelle nicht mehr verfügbar").font(.caption) }
                        TextField("Merksatz", text: $entry.text, axis: .vertical)
                        Button("Entfernen", role: .destructive) {
                            let id = entry.id
                            memory.entries.removeAll { $0.id == id }
                        }
                    }
                }
            }
            .navigationTitle(subject.title + " · Gedächtnis")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Abbrechen") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Speichern") {
                        do { try memory.save(directory, subject: subject); dismiss() }
                        catch let failure { error = failure.localizedDescription }
                    }.disabled(!writable)
                }
            }
            .onAppear {
                do { memory = try SubjectMemory.read(directory, subject: subject); writable = true }
                catch let failure { error = failure.localizedDescription }
            }
        }
    }
}
