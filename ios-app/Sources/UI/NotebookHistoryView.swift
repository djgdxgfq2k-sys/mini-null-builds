import SwiftUI

@MainActor struct NotebookHistoryView: View {
    @EnvironmentObject private var store: LibraryStore
    @Environment(\.dismiss) private var dismiss
    let bookID: String
    let readOnly: Bool
    @State private var versions: [NotebookHistory.Version] = []
    @State private var failure: String?
    @State private var confirmDeleted: NotebookPage?

    var body: some View {
        NavigationStack {
            List {
                if !readOnly {
                    Section {
                        Button { saveVersion() } label: { Label("Version sichern", systemImage: "plus.circle") }
                    } footer: {
                        Text("Die letzten acht unterschiedlichen Öffnungsstände bleiben erhalten. Manuelle Sicherungen und Wiederherstellungskopien bleiben bis zum endgültigen Löschen des Notizbuchs erhalten.")
                    }
                }
                if let deleted = store.item(bookID)?.deletedPages, !deleted.isEmpty {
                    Section("Gelöschte Seiten") {
                        ForEach(Array(deleted.reversed())) { page in
                            HStack {
                                NotebookPreview(page: page, directory: store.directory(bookID), width: 240)
                                    .frame(width: 116, height: 142)
                                Text(page.outlineTitle ?? "Gelöschte Seite")
                                Spacer()
                                if !readOnly {
                                    Button("Wiederherstellen") { confirmDeleted = page }
                                        .buttonStyle(.borderless)
                                }
                            }
                        }
                    }
                }
                Section("Gesicherte Versionen") {
                    ForEach(versions) { version in
                        NavigationLink {
                            VersionPages(version: version, readOnly: readOnly, close: { dismiss() })
                        } label: {
                            HStack(spacing: 16) {
                                if let first = version.item.pages.first {
                                    NotebookPreview(page: first, directory: NotebookHistory.files(version, root: store.root))
                                        .frame(width: 56, height: 72)
                                }
                                VStack(alignment: .leading, spacing: 5) {
                                    Text(version.date.formatted(date: .abbreviated, time: .standard)).font(.headline)
                                    Text(version.reason.rawValue).foregroundStyle(version.reason == .recovery ? Color.orange : Color.secondary)
                                    Text("\(version.item.title) · \(version.item.pages.count) Seite(n)").font(.caption)
                                }
                            }
                        }
                    }
                }
            }
            .navigationTitle("Versionsverlauf")
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Fertig") { dismiss() } } }
            .onAppear { reload() }
            .confirmationDialog("Seite am Ende einfügen?", isPresented: Binding(get: { confirmDeleted != nil }, set: { if !$0 { confirmDeleted = nil } }), presenting: confirmDeleted) { page in
                Button("Seite wiederherstellen") {
                    do {
                        try NotebookHistory.restoreDeleted(page.id, bookID: bookID, store: store)
                        dismiss()
                    } catch { failure = error.localizedDescription }
                }
            }
            .alert("Versionsverlauf", isPresented: Binding(get: { failure != nil }, set: { if !$0 { failure = nil } })) {
                Button("OK") {}
            } message: { Text(failure ?? "") }
        }
    }

    private func reload() {
        do { versions = try NotebookHistory.versions(bookID, root: store.root) }
        catch { failure = error.localizedDescription }
    }

    private func saveVersion() {
        do {
            try store.flushForHistory(bookID)
            guard let item = store.item(bookID) else { throw NotebookError.invalid("Notizbuch fehlt.") }
            try NotebookHistory.capture(item, root: store.root, reason: .manual)
            reload()
        } catch { failure = error.localizedDescription }
    }
}

@MainActor private struct VersionPages: View {
    @EnvironmentObject private var store: LibraryStore
    let version: NotebookHistory.Version
    let readOnly: Bool
    let close: () -> Void
    @State private var chosen: NotebookPage?
    @State private var confirming = false
    @State private var failure: String?

    var body: some View {
        ScrollView {
            VStack(spacing: 12) {
                Text(version.date.formatted(date: .long, time: .standard)).font(.headline)
                if !readOnly {
                    Button("Gesamtes Notizbuch wiederherstellen") {
                        chosen = nil
                        confirming = true
                    }.buttonStyle(.borderedProminent)
                }
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 205), spacing: 20)], spacing: 24) {
                    ForEach(Array(version.item.pages.enumerated()), id: \.element.id) { index, page in
                        VStack {
                            NotebookPreview(page: page, directory: NotebookHistory.files(version, root: store.root), width: 440)
                                .aspectRatio(page.size.width / max(1, page.size.height), contentMode: .fit)
                            Text("Seite \(index + 1)").font(.caption)
                            if version.reason == .syncConflict,
                               let current = store.item(version.item.id)?.pages.first(where: { $0.id == page.id }) {
                                Text("Aktueller Stand").font(.caption)
                                NotebookPreview(page: current, directory: store.directory(version.item.id), width: 440)
                                    .aspectRatio(current.size.width / max(1, current.size.height), contentMode: .fit)
                            }
                            if !readOnly {
                                Button("Nur diese Seite") { chosen = page; confirming = true }
                                    .buttonStyle(.bordered)
                            }
                        }
                    }
                }
            }.padding()
        }
        .navigationTitle(version.reason.rawValue)
        .confirmationDialog(chosen == nil ? "Gesamtes Notizbuch wiederherstellen?" : "Diese Seite wiederherstellen?", isPresented: $confirming) {
            Button("Wiederherstellen", role: .destructive) {
                do {
                    try NotebookHistory.restore(version, pageID: chosen?.id, store: store)
                    close()
                } catch { failure = error.localizedDescription }
            }
        } message: {
            Text("Der aktuelle Stand wird vorher als eigene Version gesichert.")
        }
        .alert("Wiederherstellung fehlgeschlagen", isPresented: Binding(get: { failure != nil }, set: { if !$0 { failure = nil } })) {
            Button("OK") {}
        } message: { Text(failure ?? "") }
    }
}
