import SwiftUI

struct NoteAddress: Codable, Hashable {
    var book: String
    var page: String?
    func resolve(in books: [LibraryItem]) -> (LibraryItem, Int)? {
        guard let item = books.first(where: { $0.id == book && !$0.folder && $0.trashed != true }),
              let index = item.pages.firstIndex(where: { page == nil || $0.id == page }) else { return nil }
        return (item, index)
    }
}

struct NoteLink: Codable, Hashable, Identifiable {
    var id = UUID()
    var to: NoteAddress
    var area: CGRect?
    var layer: UUID?
}

extension LibraryStore {
    func accessibleBooks(from book: String) -> [LibraryItem] {
        let settings = GoodnotesSettingsStore.shared.state
        let single = settings.documentPasscodeLockEnabled && settings.relockPolicy == .eachOpen
        return items.filter { !$0.folder && !isTrashed($0.id) && (!single || $0.id == book) }
    }
}

@MainActor struct NoteLinkPanel: View {
    @ObservedObject var store: LibraryStore
    let origin: NoteAddress
    let area: CGRect?
    let readOnly: Bool
    let open: (NoteAddress, Bool) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var query = ""
    var books: [LibraryItem] { store.accessibleBooks(from: origin.book) }
    var page: NotebookPage? { origin.resolve(in: books).map { $0.0.pages[$0.1] } }
    var incoming: [NoteAddress] {
        books.flatMap { book in
            book.pages.compactMap { p -> NoteAddress? in
                guard p.links?.contains(where: { $0.to == origin || ($0.to.book == origin.book && $0.to.page == nil) }) == true else { return nil }
                return NoteAddress(book: book.id, page: p.id)
            }
        }
    }
    var body: some View {
        NavigationStack {
            List {
                if let back = store.linkTrail.last {
                    Section("Zurück") { destination(back, back: true) }
                }
                Section("Verknüpfungen") {
                    ForEach(page?.links ?? []) { link in
                        destination(link.to, back: false)
                            .swipeActions {
                                if !readOnly {
                                    Button("Entfernen", role: .destructive) { edit { $0.removeAll { $0.id == link.id } } }
                                }
                            }
                    }
                }
                Section("Rückverweise") {
                    ForEach(incoming, id: \.self) { source in destination(source, back: false) }
                }
                if !readOnly {
                    Section(area == nil ? "Seite verknüpfen mit" : "Auswahl verknüpfen mit") {
                        TextField("Notizbuch suchen", text: $query)
                        ForEach(books.filter { query.isEmpty || $0.title.localizedCaseInsensitiveContains(query) }) { book in
                            DisclosureGroup(book.title) {
                                Button("Notizbuch") { add(book.id, nil) }
                                ForEach(Array(book.pages.enumerated()), id: \.element.id) { index, p in
                                    Button("Seite \(index + 1)  \(p.outlineTitle ?? "")") { add(book.id, p.id) }
                                }
                            }
                        }
                    }
                }
            }.navigationTitle("Verknüpfungen")
        }
    }
    @ViewBuilder func destination(_ address: NoteAddress, back: Bool) -> some View {
        if let (book, index) = address.resolve(in: books) {
            Button(address.page == nil ? book.title : "\(book.title) · Seite \(index + 1)") {
                dismiss()
                open(address, back)
            }
        } else {
            Text("Ziel fehlt oder ist gesperrt").foregroundStyle(.secondary)
            if back { Button("Überspringen") { _ = store.linkTrail.popLast() } }
        }
    }
    func add(_ book: String, _ id: String?) {
        let link = NoteLink(to: NoteAddress(book: book, page: id), area: area, layer: page?.selectedLayer.id)
        edit { $0.append(link) }
        dismiss()
    }
    func edit(_ change: (inout [NoteLink]) -> Void) {
        guard !readOnly, let (source, i) = origin.resolve(in: books) else { return }
        var copy = source
        var links = copy.pages[i].links ?? []
        change(&links)
        copy.pages[i].links = links
        copy.modified = Date()
        store.update(copy)
    }
}
