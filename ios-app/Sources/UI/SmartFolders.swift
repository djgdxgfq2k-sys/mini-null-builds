import SwiftUI

struct SmartFolder: Identifiable, Codable, Equatable {
    var id = UUID()
    var name = ""
    var subject = ""
    var tags = ""
    var since: Date?
    var favorites = false
    static func parse(_ raw: String) -> [String] {
        var seen = Set<String>()
        return raw.split(separator: ",").map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty && seen.insert($0.lowercased()).inserted }
    }
    func matches(_ item: LibraryItem, page: NotebookPage? = nil) -> Bool {
        guard !item.folder, !favorites || item.favorite || page?.bookmarked == true,
              since.map({ item.modified >= $0 }) ?? true else { return false }
        let subject = self.subject.trimmingCharacters(in: .whitespacesAndNewlines)
        guard subject.isEmpty || item.subject?.localizedCaseInsensitiveCompare(subject) == .orderedSame else { return false }
        let required = Self.parse(tags)
        guard !required.isEmpty else { return true }
        let pageTags = page.map { $0.tags ?? [] } ?? item.pages.flatMap { $0.tags ?? [] }
        let available = Set(((item.tags ?? []) + pageTags).map { $0.lowercased() })
        return required.allSatisfy { available.contains($0.lowercased()) }
    }
}

struct SmartFolders: View {
    @Binding var saved: Data
    @Binding var active: SmartFolder?
    @Environment(\.dismiss) private var dismiss
    @State private var draft = SmartFolder()
    var rules: [SmartFolder] { (try? JSONDecoder().decode([SmartFolder].self, from: saved)) ?? [] }
    var body: some View {
        NavigationStack {
            List {
                Button("Filter aufheben") { active = nil; dismiss() }
                ForEach(rules) { rule in
                    Button(rule.name) { active = rule; dismiss() }
                        .swipeActions {
                            Button("Löschen", role: .destructive) {
                                if rule.id == active?.id { active = nil }
                                write(rules.filter { $0.id != rule.id })
                            }
                            Button("Ändern") { draft = rule }
                        }
                }
                Section("Regeln im aktuellen Bereich") {
                    TextField("Name", text: $draft.name)
                    TextField("Fach", text: $draft.subject)
                    TextField("Alle Tags, mit Komma trennen", text: $draft.tags)
                    Toggle("Nur Favoriten", isOn: $draft.favorites)
                    Toggle("Änderungsdatum eingrenzen", isOn: Binding(get: { draft.since != nil }, set: {
                        draft.since = $0 ? Calendar.current.startOfDay(for: Date()) : nil
                    }))
                    if draft.since != nil {
                        DatePicker("Geändert ab", selection: Binding(get: { draft.since ?? Date() }, set: {
                            draft.since = Calendar.current.startOfDay(for: $0)
                        }), displayedComponents: .date)
                    }
                    Button("Speichern und anwenden") {
                        write(rules.filter { $0.id != draft.id } + [draft])
                        active = draft
                        dismiss()
                    }.disabled(draft.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }.navigationTitle("Intelligente Ordner")
        }
    }
    func write(_ rules: [SmartFolder]) {
        if let data = try? JSONEncoder().encode(rules) { saved = data }
    }
}

struct TagsEditor: View {
    @State var subject: String
    @State var document: String
    @State var page: String
    let save: (String, [String], [String]) -> Void
    @Environment(\.dismiss) private var dismiss
    var body: some View {
        NavigationStack {
            Form {
                Section("Notizbuch") {
                    TextField("Fach", text: $subject)
                    TextField("Tags mit Komma trennen", text: $document)
                }
                Section("Aktuelle Seite") { TextField("Tags mit Komma trennen", text: $page) }
            }.navigationTitle("Fach & Tags")
                .toolbar { Button("Sichern") {
                    save(subject.trimmingCharacters(in: .whitespacesAndNewlines), SmartFolder.parse(document), SmartFolder.parse(page))
                    dismiss()
                } }
        }
    }
}
