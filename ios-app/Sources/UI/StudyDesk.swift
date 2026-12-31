import SwiftUI

@MainActor struct StudyDesk: View {
    @ObservedObject var store: LibraryStore
    let bookID: String
    let pageID: String
    let transcript: String
    let jump: (String, Int) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var records: [String: StudyRecords] = [:]
    @State private var sources: [StudyPage] = []
    @State private var scanning = false
    @State private var work: Task<Void, Never>?
    @State private var message = ""
    @State private var section = 0
    @State private var unreadable = Set<String>()

    private var books: [LibraryItem] {
        let settings = GoodnotesSettingsStore.shared.state
        let single = settings.documentPasscodeLockEnabled && settings.relockPolicy == .eachOpen
        return store.items.filter { !$0.folder && !store.isTrashed($0.id) && (!single || $0.id == bookID) }
    }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    HStack {
                        if scanning {
                            ProgressView()
                            Button("Abbrechen") { work?.cancel() }
                        } else {
                            Button("Diese Seite lesen") { scan(all: false) }
                            Spacer()
                            Button("Bibliothek lesen") { scan(all: true) }
                        }
                    }.buttonStyle(.borderless)
                    Text(message.isEmpty ? "Texterkennung und Vorschläge bleiben auf dem iPad." : message).font(.caption)
                }
                Picker("Lernbereich", selection: $section) {
                    Text("Aufgaben").tag(0)
                    Text("Stunde").tag(1)
                    Text("Üben").tag(2)
                    Text("Prüfung").tag(3)
                }.pickerStyle(.segmented)
                if section == 0 { assignments }
                if section == 1 { summary }
                if section == 3 {
                    ExamPlanView(plan: records[bookID]?.exam ?? ExamPlan(), sources: sources.filter { $0.book == bookID },
                                 reviews: records[bookID]?.reviews ?? [], save: { plan in
                        var updated = records[bookID] ?? StudyRecords()
                        updated.exam = plan
                        persist(updated, bookID)
                    }, open: { source in
                        guard let i = store.item(source.book)?.pages.firstIndex(where: { $0.id == source.page.id }) else { return }
                        dismiss()
                        jump(source.book, i)
                    })
                }
                if section == 2 {
                    PracticeView(entries: records[bookID]?.reviews ?? [], pageID: pageID) { entries in
                        var updated = records[bookID] ?? StudyRecords()
                        updated.reviews = entries
                        persist(updated, bookID)
                    }
                }
            }
            .navigationTitle("Lernplan")
            .toolbar { Button("Fertig") { dismiss() } }
        }
        .onAppear {
            for book in books {
                do { records[book.id] = try StudyRecords.read(store.root, book: book.id) }
                catch { unreadable.insert(book.id); message = error.localizedDescription }
            }
        }
        .onDisappear { work?.cancel() }
    }

    @ViewBuilder private var summary: some View {
        let digest = LessonDigest(sources: sources, book: bookID, page: pageID, transcript: transcript)
        Section("Kernaussagen aus den Seiten") {
            if digest.lesson.isEmpty { Text("Aktuelle Seite lesen. Für Verbindungen die Bibliothek lesen.") }
            ForEach(digest.lesson) { finding in evidence(finding) }
        }
        Section("Letzter Transkriptausschnitt") {
            if let text = digest.transcript { Text(text).textSelection(.enabled) }
            else { Text("Kein passender Ausschnitt verfügbar.").foregroundStyle(.secondary) }
        }
        Section("Mögliche Verbindungen") {
            if digest.related.isEmpty { Text("Keine anderen Seiten mit genügend gemeinsamen Fachbegriffen.").foregroundStyle(.secondary) }
            ForEach(digest.related) { finding in evidence(finding) }
        }
    }

    private func evidence(_ finding: LessonDigest.Finding) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(finding.excerpt).textSelection(.enabled)
            HStack {
                Text(finding.source.title).font(.caption)
                sourceButton(finding.source.book, finding.source.page.id)
            }
            Text(finding.common.prefix(5).joined(separator: " · ")).font(.caption).foregroundStyle(.secondary)
        }
    }

    @ViewBuilder private var assignments: some View {
        ForEach(books) { book in
            let tasks = (records[book.id]?.tasks ?? []).filter { $0.status != .dismissed }
                .sorted { ($0.due ?? .distantFuture) < ($1.due ?? .distantFuture) }
            if !tasks.isEmpty {
                Section(book.title) {
                    ForEach(tasks) { task in
                        VStack(alignment: .leading, spacing: 8) {
                            Text(task.title).strikethrough(task.status == .finished)
                            if let due = task.due { Text(due, style: .date).font(.caption) }
                            HStack {
                                sourceButton(book.id, task.pageID)
                                Spacer()
                                switch task.status {
                                case .proposed:
                                    Button("Übernehmen") { update(task, book.id, .accepted) }
                                    Button("Verwerfen") { update(task, book.id, .dismissed) }
                                case .accepted: Button("Erledigt") { update(task, book.id, .finished) }
                                case .finished: Button("Wieder öffnen") { update(task, book.id, .accepted) }
                                case .dismissed: EmptyView()
                                }
                            }.buttonStyle(.borderless)
                        }
                    }
                }
            }
        }
    }

    @ViewBuilder private func sourceButton(_ book: String, _ page: String) -> some View {
        if let index = store.item(book)?.pages.firstIndex(where: { $0.id == page }) {
            Button("Seite \(index + 1)") { dismiss(); jump(book, index) }
        } else { Text("Quelle fehlt").foregroundStyle(.secondary) }
    }

    private func persist(_ updated: StudyRecords, _ book: String) {
        guard !unreadable.contains(book), store.item(book) != nil else { return }
        do { try updated.save(store.root, book: book); records[book] = updated }
        catch { message = error.localizedDescription }
    }

    private func update(_ task: StudyAssignment, _ book: String, _ status: StudyAssignment.Status) {
        guard var record = records[book], let index = record.tasks.firstIndex(where: { $0.id == task.id }) else { return }
        record.tasks[index].status = status
        persist(record, book)
    }

    private func scan(all: Bool) {
        guard !scanning else { return }
        scanning = true
        sources = []
        work = Task {
            defer { scanning = false }
            for book in books where all || book.id == bookID {
                let directory = store.directory(book.id)
                for i in book.pages.indices where all || book.pages[i].id == pageID {
                    guard !Task.isCancelled else { message = "Suche abgebrochen."; return }
                    message = "\(book.title) · Seite \(i + 1) von \(book.pages.count)"
                    let source = await Task.detached(priority: .utility) {
                        autoreleasepool { StudyPage.read(book: book, index: i, directory: directory) }
                    }.value
                    guard !Task.isCancelled else { message = "Suche abgebrochen."; return }
                    sources.append(source)
                    let found = StudyAssignment.extract(source.text, pageID: source.page.id)
                    if !found.isEmpty {
                        var record = records[book.id] ?? StudyRecords()
                        record.merge(found)
                        persist(record, book.id)
                    }
                }
            }
            message = "\(sources.count) Seiten geprüft. Nur ausdrücklich datierte Fristen werden übernommen."
        }
    }
}
