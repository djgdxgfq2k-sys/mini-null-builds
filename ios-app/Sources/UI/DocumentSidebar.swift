import SwiftUI
import PDFKit
import UniformTypeIdentifiers

@MainActor struct DocumentSidebar: View {
    let item: LibraryItem
    let directory: URL
    let mode: EditorPanel
    @Binding var pageIndex: Int
    let close: () -> Void
    let addPage: () -> Void
    let flush: () -> Void
    var pageAction: (PageMenuAction, Int) -> Void = { _, _ in }
    var onReorderPage: ((String, Int) -> Void)? = nil
    var canPastePage: Bool = false
    var pastePage: (() -> Void)? = nil
    var restorePage: () -> Void = {}
    var purgeDeletedPages: (() -> Void)? = nil
    var showRecordings: () -> Void = {}
    @State private var query = ""
    @State private var results: [(Int, String)] = []
    @State private var searching = false
    @State private var bookmarksOnly = false
    @State private var selectedTab = 0
    @State private var searchScope = 0
    @State private var contextPage: String?
    @State private var draggedPageID: String?
    @State private var pdfFallbackOutline: [(Int, String)] = []
    @State private var searchTask: Task<Void, Never>?
    @State private var confirmingPurge = false
    static let moreMenuLabel = EditorChromeLabels.more
    static let closeSidebarLabel = "Seitenleiste schließen"

    var body: some View {
        VStack(spacing: 16) {
            ZStack {
                Text(mode == .search ? "Suchen" : "Seiten").font(.system(size: 15, weight: .semibold))
                HStack {
                    Menu {
                        Toggle("Nur Lesezeichen", isOn: $bookmarksOnly)
                        if canPastePage, let pastePage {
                            Button("Kopierte Seite einfügen", systemImage: "doc.on.clipboard", action: pastePage)
                        }
                        Button("Zuletzt entfernte Seite wiederherstellen", action: restorePage).disabled(item.deletedPages?.isEmpty != false)
                        if let purgeDeletedPages {
                            let deletedCount = item.deletedPages?.count ?? 0
                            Button(deletedCount > 0 ? "Entfernte Seiten leeren (\(deletedCount))" : "Entfernte Seiten leeren", role: .destructive) { confirmingPurge = true }.disabled(deletedCount == 0)
                        }
                    } label: { Image(systemName: "ellipsis").frame(width: 50, height: 44) }
                        .accessibilityLabel(Self.moreMenuLabel)
                    Spacer()
                    Button(action: close) { Image(systemName: "xmark").font(.system(size: 19, weight: .light)).frame(width: 44, height: 44) }.accessibilityLabel(Self.closeSidebarLabel)
                }
            }.frame(height: 44).padding(.top, 10)
            if mode == .search {
                HStack { Image(systemName: "magnifyingglass"); TextField("Suchen", text: $query).textFieldStyle(.plain).onSubmit { search() } }.font(.system(size: 13)).padding(8).background(Theme.pill, in: Capsule())
                Picker("Suchen in", selection: $searchScope) { Text("Notizen").tag(0); Text("Gliederungen").tag(1) }.pickerStyle(.segmented).onChange(of: searchScope) { _, _ in search() }
                if query.isEmpty {
                    Spacer()
                    OriginalIcon(name: "files/file-search-02", catalog: OriginalAssets.icons, size: 108).foregroundStyle(Color(hex: "#A3B7DF"))
                    Text("Finde alles, was du brauchst").font(.system(size: 14, weight: .semibold)).padding(.top, 16)
                    Text("Suche in Textfeldern, Haftnotizen, PDF-Text, Handschrift und Gliederungen.").font(.system(size: 12)).foregroundStyle(Theme.secondary).multilineTextAlignment(.center).frame(width: 230)
                    Spacer(); Spacer()
                } else {
                    if searching {
                        HStack(spacing: 8) { ProgressView().controlSize(.small); Text("Suche läuft …").font(.caption).foregroundStyle(Theme.secondary) }
                    }
                    ScrollView { VStack(alignment: .leading, spacing: 12) { ForEach(Array(results.enumerated()), id: \.offset) { _, result in Button { flush(); pageIndex = result.0 } label: { VStack(alignment: .leading, spacing: 5) { Text("Seite \(result.0 + 1)").font(.caption); Text(result.1).font(.system(size: 13)).lineLimit(4) }.padding(12).background(Theme.pill, in: RoundedRectangle(cornerRadius: 10)) } } } }
                    if !searching && results.isEmpty { Text("Keine Ergebnisse").foregroundStyle(Theme.secondary); Spacer() }
                }
            } else {
                HStack(spacing: 0) {
                    Button { selectedTab = 0 } label: { OriginalIcon(name: "segmentedControl/file-04", catalog: OriginalAssets.icons, size: 20).frame(maxWidth: .infinity).frame(height: 32).background(selectedTab == 0 ? Color(hex: "#656569") : .clear, in: Capsule()) }.accessibilityLabel("Seiten")
                    Button { selectedTab = 1 } label: { OriginalIcon(name: "segmentedControl/document-outline", catalog: OriginalAssets.icons, size: 20).frame(maxWidth: .infinity).frame(height: 32).background(selectedTab == 1 ? Color(hex: "#656569") : .clear, in: Capsule()) }.accessibilityLabel("Gliederung")
                    Button(action: showRecordings) { OriginalIcon(name: "segmentedControl/Transcripts", catalog: OriginalAssets.icons, size: 20).frame(maxWidth: .infinity).frame(height: 32) }.accessibilityLabel("Aufnahmen")
                }.background(Color(hex: "#393B3E"), in: Capsule())
                HStack { Menu { Button("Alle Seiten") { bookmarksOnly = false }; Button("Lesezeichen") { bookmarksOnly = true } } label: { HStack { Text(bookmarksOnly ? "Lesezeichen" : "Alle Seiten"); Image(systemName: "chevron.down").font(.system(size: 10)) }.font(.system(size: 15)).padding(.horizontal, 10).padding(.vertical, 5).background(Color(referenceHex: "#354554"), in: Capsule()) }.foregroundStyle(Color(referenceHex: "#6DB6F9")); Spacer() }
                if selectedTab == 1 {
                    ScrollView {
                        VStack(spacing: 0) {
                            let entries: [(Int, String)] = {
                                let stored = item.pages.enumerated().compactMap { idx, p in p.outlineTitle.map { (idx, $0) } }
                                return stored.isEmpty ? pdfFallbackOutline : stored
                            }()
                            ForEach(Array(entries.enumerated()), id: \.offset) { _, entry in
                                Button { flush(); pageIndex = entry.0 } label: {
                                    HStack {
                                        Text(entry.1).multilineTextAlignment(.leading)
                                        Spacer()
                                        Text("\(entry.0 + 1)").foregroundStyle(Theme.secondary)
                                    }.font(.system(size: 15)).padding(.vertical, 14)
                                }
                                Divider().overlay(Theme.border)
                            }
                            if entries.isEmpty { Text("Keine Gliederung").foregroundStyle(Theme.secondary).padding(.top, 40) }
                        }
                    }
                    .task(id: "\(item.id)-\(item.pages.count)-\(selectedTab)") {
                        guard !item.pages.contains(where: { $0.outlineTitle != nil }) else { pdfFallbackOutline = []; return }
                        let pages = item.pages, dir = directory
                        pdfFallbackOutline = await Task.detached(priority: .utility) {
                            var loaded: [String: [Int: String]] = [:]
                            var out: [(Int, String)] = []
                            for (idx, p) in pages.enumerated() {
                                guard let name = p.pdf else { continue }
                                if loaded[name] == nil {
                                    loaded[name] = PDFDocument(url: dir.appendingPathComponent(name)).map { NotebookArchive.extractOutlineTitles(from: $0) } ?? [:]
                                }
                                if let title = loaded[name]?[p.pdfPage] { out.append((idx, title)) }
                            }
                            return out
                        }.value
                    }
                } else {
                ScrollView {
                    LazyVGrid(columns: [GridItem(.flexible(), spacing: 23, alignment: .top), GridItem(.flexible(), alignment: .top)], spacing: 64) {
                        ForEach(Array(item.pages.enumerated()), id: \.element.id) { index, page in
                            if !(bookmarksOnly || mode == .bookmarks) || page.bookmarked {
                                VStack(alignment: .leading, spacing: 10) {
                                    Button { flush(); pageIndex = index } label: {
                                        pageThumbnail(page, active: index == pageIndex)
                                    }.accessibilityLabel("Seite \(index + 1)")
                                    HStack { Text("\(index + 1)"); Spacer(); Button { flush(); contextPage = page.id } label: { Image(systemName: "chevron.down").frame(width: 20, height: 14) }.accessibilityLabel("Optionen für Seite \(index + 1)")
                                        .goodnotesPopover(isPresented: Binding(get: { contextPage == page.id }, set: { if !$0 { contextPage = nil } }), arrowEdge: .leading) { PageContextPopover { action in contextPage = nil; pageAction(action, index) } }
                                    }.font(.system(size: 11)).frame(width: min(135, 175 * page.size.width / page.size.height)).frame(width: 135)
                                }
                                .frame(width: 135)
                                .opacity(draggedPageID == page.id ? 0.55 : 1)
                                .onDrag {
                                    draggedPageID = page.id
                                    return NSItemProvider(object: page.id as NSString)
                                }
                                .onDrop(of: [.text], delegate: PageReorderDropDelegate(
                                    targetPageID: page.id,
                                    targetIndex: index,
                                    draggedPageID: $draggedPageID,
                                    onMove: { sourceID, destIndex in
                                        flush()
                                        onReorderPage?(sourceID, destIndex)
                                    }
                                ))
                            }
                        }
                        Button(action: addPage) { RoundedRectangle(cornerRadius: 4).stroke(Theme.accent, style: StrokeStyle(lineWidth: 1.5, dash: [4, 4])).frame(width: 130, height: 175).overlay { Image(systemName: "plus").font(.system(size: 25, weight: .light)).foregroundStyle(Theme.accent) } }.accessibilityLabel("Seite hinzufügen")
                    }.padding(.top, 14).padding(.bottom, 30)
                }.scrollIndicators(.hidden)
                }
            }
        }.padding(.horizontal, 17).foregroundStyle(.white).frame(maxHeight: .infinity).background(mode == .search ? Color(hex: "#140E0E") : Theme.pill)
            .overlay(alignment: .trailing) { Rectangle().fill(Theme.border).frame(width: 0.5) }
            .onChange(of: query) { _, _ in searchTask?.cancel(); searching = false; results = [] }
            .onDisappear { searchTask?.cancel(); searching = false }
            .confirmationDialog("\(item.deletedPages?.count ?? 0) entfernte Seiten endgültig löschen?", isPresented: $confirmingPurge, titleVisibility: .visible) {
                Button("Endgültig löschen", role: .destructive) { purgeDeletedPages?() }
                Button("Abbrechen", role: .cancel) {}
            } message: { Text("Das lässt sich nicht rückgängig machen.") }
    }
    private func pageThumbnail(_ page: NotebookPage, active: Bool) -> some View {
        let scale = min(135 / page.size.width, 175 / page.size.height)
        return NotebookPreview(page: page, directory: directory).frame(width: page.size.width * scale, height: page.size.height * scale)
            .overlay(alignment: .topTrailing) { OriginalIcon(name: page.bookmarked ? "thumbnails/bookmark-active" : "thumbnails/bookmark", size: 19).foregroundStyle(page.bookmarked ? Theme.accent : .gray) }
            .overlay { Rectangle().stroke(active ? Theme.accent : .clear, lineWidth: 2) }.frame(width: 135, height: 175, alignment: .bottom)
    }
    private func search() {
        searchTask?.cancel()
        results = []
        guard !query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { searching = false; return }
        searching = true
        let pages = item.pages, directory = directory, query = query, outlines = searchScope == 1
        searchTask = Task {
            let found = await NotebookTextSearch.search(pages: pages, directory: directory, query: query, outlines: outlines)
            if !Task.isCancelled {
                results = found
                searching = false
            }
        }
    }
}

/// PDFKit and Vision OCR instances belong to this worker, never to the canvas's tile-rendering threads.
enum NotebookTextSearch {
    private static let ocrLock = NSLock()
    private static var ocrCache: [String: String] = [:]

    static func textBoxContents(for pageID: String, in directory: URL) -> [String] {
        let url = directory.appendingPathComponent(pageID + ".texts.json")
        guard FileManager.default.fileExists(atPath: url.path),
              let data = try? Data(contentsOf: url),
              let boxes = try? JSONDecoder().decode([TextBox].self, from: data) else {
            return []
        }
        return boxes.map(\.text).filter { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
    }

    static func matchPageText(
        outline: String?,
        pdfText: String?,
        textBoxes: [String],
        recognizedHandwriting: String?,
        query: String,
        outlinesOnly: Bool
    ) -> String? {
        let needle = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !needle.isEmpty else { return nil }
        if outlinesOnly {
            if let outline, outline.localizedCaseInsensitiveContains(needle) {
                return LibraryOperations.excerpt(in: outline, matching: needle)
            }
            return nil
        }
        for boxText in textBoxes where boxText.localizedCaseInsensitiveContains(needle) {
            return LibraryOperations.excerpt(in: boxText, matching: needle)
        }
        if let outline, outline.localizedCaseInsensitiveContains(needle) {
            return LibraryOperations.excerpt(in: outline, matching: needle)
        }
        if let pdfText, pdfText.localizedCaseInsensitiveContains(needle) {
            return LibraryOperations.excerpt(in: pdfText, matching: needle)
        }
        if let recognizedHandwriting, recognizedHandwriting.localizedCaseInsensitiveContains(needle) {
            return LibraryOperations.excerpt(in: recognizedHandwriting, matching: needle)
        }
        return nil
    }

    private static func recognizeHandwritingCached(page: NotebookPage, directory: URL) -> String? {
        let drawingURL = DrawingDisk.url(directory, page.id)
        let hasDrawingFile = FileManager.default.fileExists(atPath: drawingURL.path)
        guard hasDrawingFile || page.sourceNotes != nil else { return nil }
        if hasDrawingFile, let drawing = try? DrawingDisk.load(directory, page.id), drawing.strokes.isEmpty, page.sourceNotes == nil {
            return nil
        }
        let mtime = (try? drawingURL.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate?.timeIntervalSince1970) ?? 0
        let cacheKey = "\(directory.standardizedFileURL.path)|\(page.id)|\(mtime)|\(page.sourceNotes ?? "")"
        ocrLock.lock()
        if let hit = ocrCache[cacheKey] {
            ocrLock.unlock()
            return hit.isEmpty ? nil : hit
        }
        ocrLock.unlock()
        guard let image = try? NotebookThumbnail.render(page: page, directory: directory, width: 1200),
              let cg = image.cgImage else { return nil }
        let recognized = PageAssistant.recognizeText(cg).joined(separator: "\n")
        ocrLock.lock()
        if ocrCache.count > 200 { ocrCache.removeAll(keepingCapacity: true) }
        ocrCache[cacheKey] = recognized
        ocrLock.unlock()
        return recognized.isEmpty ? nil : recognized
    }

    static func search(pages: [NotebookPage], directory: URL, query: String, outlines: Bool = false, includeHandwriting: Bool = true) async -> [(Int, String)] {
        let needle = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !needle.isEmpty else { return [] }
        let work = Task.detached(priority: .userInitiated) { () -> [(Int, String)] in
            var documents: [String: PDFDocument] = [:]
            var pdfOutlines: [String: [Int: String]] = [:]
            var results: [(Int, String)] = []
            for (index, page) in pages.enumerated() {
                if Task.isCancelled { break }
                if let name = page.pdf, documents[name] == nil {
                    documents[name] = PDFDocument(url: directory.appendingPathComponent(name))
                }
                let outlineTitle: String? = {
                    if let stored = page.outlineTitle, !stored.isEmpty { return stored }
                    guard let name = page.pdf, let doc = documents[name] else { return nil }
                    if pdfOutlines[name] == nil {
                        pdfOutlines[name] = NotebookArchive.extractOutlineTitles(from: doc)
                    }
                    return pdfOutlines[name]?[page.pdfPage]
                }()
                if outlines {
                    if let hit = matchPageText(outline: outlineTitle, pdfText: nil, textBoxes: [], recognizedHandwriting: nil, query: needle, outlinesOnly: true) {
                        results.append((index, hit))
                    }
                    continue
                }
                let boxes = textBoxContents(for: page.id, in: directory)
                let pdfText = page.pdf.flatMap { documents[$0]?.page(at: page.pdfPage)?.string }
                if let directHit = matchPageText(outline: outlineTitle, pdfText: pdfText, textBoxes: boxes, recognizedHandwriting: nil, query: needle, outlinesOnly: false) {
                    results.append((index, directHit))
                    continue
                }
                if includeHandwriting, !Task.isCancelled,
                   let handwritten = recognizeHandwritingCached(page: page, directory: directory),
                   let ocrHit = matchPageText(outline: nil, pdfText: nil, textBoxes: [], recognizedHandwriting: handwritten, query: needle, outlinesOnly: false) {
                    results.append((index, ocrHit))
                }
            }
            return results
        }
        return await withTaskCancellationHandler(operation: { await work.value }, onCancel: { work.cancel() })
    }
}

private struct PageReorderDropDelegate: DropDelegate {
    let targetPageID: String
    let targetIndex: Int
    @Binding var draggedPageID: String?
    let onMove: (String, Int) -> Void

    func dropEntered(info: DropInfo) {
        guard let dragged = draggedPageID, dragged != targetPageID else { return }
        onMove(dragged, targetIndex)
    }

    func dropUpdated(info: DropInfo) -> DropProposal? {
        DropProposal(operation: .move)
    }

    func performDrop(info: DropInfo) -> Bool {
        draggedPageID = nil
        return true
    }
}
