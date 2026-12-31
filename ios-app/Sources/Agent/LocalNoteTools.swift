import SwiftUI

@MainActor struct LocalNoteTools: View {
    let page: NotebookPage
    let pages: [NotebookPage]
    let directory: URL
    let navigate: ((String) -> Void)?
    @Environment(\.dismiss) private var dismiss
    @State private var query = ""
    @State private var hits: [(Int, String)] = []
    @State private var recognized = ""
    @State private var running = false
    @State private var work: Task<Void, Never>?

    var body: some View {
        NavigationStack {
            List {
                Section("Auf diesem iPad") {
                    Button("Aktuelle Seite lesen") {
                        running = true
                        work = Task {
                            let text = await Task.detached(priority: .userInitiated) { () -> String in
                                guard let image = try? NotebookThumbnail.render(page: page, directory: directory, width: 1800),
                                      let cg = image.cgImage else { return "" }
                                return PageAssistant.recognizeText(cg).joined(separator: "\n")
                            }.value
                            guard !Task.isCancelled else { return }
                            recognized = text.isEmpty ? "Kein Text erkannt." : text
                            running = false
                        }
                    }.disabled(running)
                    if !recognized.isEmpty { Text(recognized).textSelection(.enabled) }
                }
                Section("Notizbuch durchsuchen") {
                    TextField("Suchbegriff", text: $query)
                        .onChange(of: query) { _, _ in hits = []; work?.cancel(); running = false }
                    Button("Suchen") {
                        running = true
                        work = Task {
                            let found = await NotebookTextSearch.search(pages: pages, directory: directory, query: query)
                            guard !Task.isCancelled else { return }
                            hits = found
                            running = false
                        }
                    }.disabled(query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || running)
                    if running { ProgressView() }
                    ForEach(Array(hits.enumerated()), id: \.offset) { _, hit in
                        if pages.indices.contains(hit.0) {
                            Button("Seite \(hit.0 + 1) · \(hit.1)") { navigate?(pages[hit.0].id); dismiss() }
                        }
                    }
                }
            }
            .navigationTitle("Offline-Werkzeuge")
            .toolbar { Button("Fertig") { dismiss() } }
            .onDisappear { work?.cancel() }
            .onChange(of: pages.map(\.id)) { _, _ in work?.cancel(); hits = []; running = false }
        }
    }
}
