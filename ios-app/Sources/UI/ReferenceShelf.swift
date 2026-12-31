import SwiftUI

extension LassoClipboardBundle {
    mutating func collectAssets(in directory: URL) throws {
        var data: [String: Data] = [:]
        for name in Set(images.map(\.file)) {
            guard SaveRecovery.validLeaf(name), name.hasPrefix("img-") else { throw CocoaError(.fileReadInvalidFileName) }
            let bytes = try Data(contentsOf: directory.appendingPathComponent(name))
            guard UIImage(data: bytes) != nil else { throw CocoaError(.fileReadCorruptFile) }
            data[name] = bytes
        }
        assets = data
    }
    mutating func installAssets(in directory: URL) throws {
        var written: [URL] = []
        do {
            for i in images.indices {
                let name = images[i].file
                guard SaveRecovery.validLeaf(name), name.hasPrefix("img-") else { throw CocoaError(.fileReadInvalidFileName) }
                let bytes = try assets?[name] ?? Data(contentsOf: directory.appendingPathComponent(name))
                guard let image = UIImage(data: bytes) else { throw CocoaError(.fileReadCorruptFile) }
                let file = try PageImageDisk.writeAsset(image, directory: directory)
                written.append(directory.appendingPathComponent(file))
                images[i].file = file
            }
        } catch {
            for url in written { try? FileManager.default.removeItem(at: url) }
            throw error
        }
    }
}

struct SelectionClip: Identifiable, Codable {
    var id = UUID()
    let book: String
    let bundle: LassoClipboardBundle
    var name: String
}

@MainActor final class SelectionShelf: ObservableObject {
    @Published var recent: [SelectionClip] = []
    @Published var saved: [SelectionClip] = []
    let file: URL
    private var readable = true
    init(root: URL) {
        file = root.appendingPathComponent(".saved-sections")
        if FileManager.default.fileExists(atPath: file.path) {
            do { saved = try JSONDecoder().decode([SelectionClip].self, from: Data(contentsOf: file)) }
            catch { readable = false }
        }
    }
    func remember(_ bundle: LassoClipboardBundle, book: String) {
        let title = bundle.texts.first?.text.prefix(24).description ?? "Auswahl"
        recent.insert(SelectionClip(book: book, bundle: bundle, name: title), at: 0)
        recent = Array(recent.prefix(10))
    }
    func write(_ items: [SelectionClip]) throws {
        guard readable else { throw CocoaError(.fileReadCorruptFile) }
        try JSONEncoder().encode(items).write(to: file, options: [.atomic, .completeFileProtection])
        saved = items
    }
}

@MainActor struct ReferencePanel: View {
    @ObservedObject var store: LibraryStore
    @ObservedObject var shelf: SelectionShelf
    let bookID: String
    let canPaste: Bool
    let paste: (LassoClipboardBundle) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var naming: SelectionClip?
    @State private var name = ""
    var body: some View {
        NavigationStack {
            List {
                Section("Zwischenablage") {
                    ForEach(shelf.recent.filter(allowed)) { clip in
                        row(clip)
                            .swipeActions {
                                Button("Sichern") { name = clip.name; naming = clip }
                                Button("Löschen", role: .destructive) { shelf.recent.removeAll { $0.id == clip.id } }
                            }
                    }
                    Text("Lasso → Kopieren. Nach links wischen, um einen Ausschnitt dauerhaft zu sichern.").font(.caption)
                }
                Section("Gesicherte Ausschnitte") {
                    ForEach(shelf.saved.filter(allowed)) { clip in
                        row(clip).swipeActions {
                            Button("Löschen", role: .destructive) { save(shelf.saved.filter { $0.id != clip.id }) }
                        }
                    }
                }
                Section("Referenz anheften") {
                    ForEach(store.accessibleBooks(from: bookID)) { book in
                        DisclosureGroup(book.title) {
                            ForEach(Array(book.pages.enumerated()), id: \.element.id) { index, p in
                                Button("Seite \(index + 1)") {
                                    store.referencePage = NoteAddress(book: book.id, page: p.id)
                                    dismiss()
                                }
                            }
                        }
                    }
                }
            }.navigationTitle("Referenz & Ausschnitte")
                .alert("Ausschnitt sichern", isPresented: Binding(get: { naming != nil }, set: { if !$0 { naming = nil } })) {
                    TextField("Name", text: $name)
                    Button("Sichern") {
                        if var clip = naming {
                            clip.id = UUID()
                            clip.name = name
                            save([clip] + shelf.saved)
                        }
                    }
                    Button("Abbrechen", role: .cancel) {}
                }
        }
    }
    func allowed(_ clip: SelectionClip) -> Bool {
        let s = GoodnotesSettingsStore.shared.state
        return clip.book == bookID || !s.documentPasscodeLockEnabled || s.relockPolicy != .eachOpen
    }
    func save(_ items: [SelectionClip]) {
        do { try shelf.write(items) } catch { store.error = error.localizedDescription }
    }
    func row(_ clip: SelectionClip) -> some View {
        Button {
            dismiss()
            paste(clip.bundle)
        } label: {
            let b = clip.bundle
            VStack(alignment: .leading) {
                Text(clip.name)
                Text("\(b.drawingData == nil ? "" : "Tinte · ")\(b.images.count) Bilder · \(b.texts.count) Texte · \(b.shapes.count) Formen").font(.caption)
            }
        }.disabled(!canPaste)
    }
}

struct ReferenceWindow: View {
    @ObservedObject var store: LibraryStore
    let bookID: String
    @State private var point = CGPoint(x: 0.8, y: 0.32)
    @GestureState private var delta = CGSize.zero
    @State private var expanded = false
    var body: some View {
        if let (book, index) = store.referencePage?.resolve(in: store.accessibleBooks(from: bookID)) {
            GeometryReader { geo in
                let w = min(geo.size.width, expanded ? 440 : 246)
                let h = min(geo.size.height, expanded ? 565 : 310)
                let x = point.x * geo.size.width
                let y = point.y * geo.size.height
                VStack {
                    HStack {
                        Text("\(book.title) · \(index + 1)").lineLimit(1).frame(maxWidth: .infinity)
                            .contentShape(Rectangle())
                            .gesture(DragGesture(coordinateSpace: .global).updating($delta) { v, d, _ in d = v.translation }
                                .onEnded { v in
                                    point = CGPoint(x: min(1, max(0, (x + v.translation.width) / max(1, geo.size.width))),
                                                    y: min(1, max(0, (y + v.translation.height) / max(1, geo.size.height))))
                                })
                        Button { expanded.toggle() } label: { Image(systemName: "arrow.up.left.and.arrow.down.right") }
                        Button { store.referencePage = nil } label: { Image(systemName: "xmark") }
                    }
                    NotebookPreview(page: book.pages[index], directory: store.directory(book.id), width: w, sharedCache: false)
                        .id(book.pages[index].id)
                }.padding(10).frame(width: w, height: h).background(.regularMaterial, in: RoundedRectangle(cornerRadius: 16)).shadow(radius: 6)
                    .position(x: min(geo.size.width - w / 2, max(w / 2, x + delta.width)),
                              y: min(geo.size.height - h / 2, max(h / 2, y + delta.height)))
            }
        }
    }
}
