import SwiftUI

@MainActor struct BackupRestoreList: View {
    @Environment(\.dismiss) private var dismiss
    let store: LibraryStore
    @State private var archives: [URL] = []
    @State private var status = "Sicherungen werden gesucht …"
    @State private var busy = false
    var body: some View {
        NavigationStack {
            List {
                Text(status)
                ForEach(archives, id: \.self) { url in
                    Button(url.lastPathComponent) {
                        busy = true
                        status = "Sicherung wird geprüft …"
                        Task {
                            defer { busy = false }
                            do {
                                try await Task.detached(priority: .userInitiated) { try VerifiedBackup.verify(url) }.value
                                let copy = try await NotebookArchive.importAsync(url, into: store, parent: nil)
                                status = "Als neues Notizbuch wiederhergestellt · " + copy.title
                            } catch { status = "Wiederherstellung fehlgeschlagen · " + error.localizedDescription }
                        }
                    }.disabled(busy)
                }
            }
            .navigationTitle("Sicherung auswählen")
            .toolbar { Button("Fertig") { dismiss() }.disabled(busy) }
            .interactiveDismissDisabled(busy)
            .task {
                let root = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0].appendingPathComponent("NullMini-Backups")
                archives = await Task.detached(priority: .utility) { VerifiedBackup.list(in: root) }.value
                status = archives.isEmpty ? "Keine Sicherungen gefunden." : "Eine Sicherung prüfen und als neues Notizbuch öffnen."
            }
        }
    }
}
