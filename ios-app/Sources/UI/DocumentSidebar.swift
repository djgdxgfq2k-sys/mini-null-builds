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
    var readOnly = false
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
    @Namespace private var tabPillSpace
    static let moreMenuLabel = EditorChromeLabels.more
    static let closeSidebarLabel = "Seitenleiste schließen"

    // Sampled from the original page sidebar (Display P3).
    private static let drawerBackground = Theme.card
    private static let drawerBorder = Color(hex: "#323235")
    private static let segmentedBackground = Color(referenceHex: "#3C3D40")
    private static let segmentedActivePill = Color(referenceHex: "#707176")
    // Search panel (sRGB samples): near-black brown drawer, field and segmented control.
    private static let searchBackground = Color(hex: "#130D0C")
    private static let searchFieldFill = Color(hex: "#231C1B")
    private static let searchFieldEdge = Color(referenceHex: "#3E3230")
    private static let searchSegmentTrack = Color(hex: "#2A2628")
    private static let searchSegmentPill = Color(hex: "#636165")
    private static let filterPillBackground = Color(referenceHex: "#354554")
    private static let filterPillAccent = Color(referenceHex: "#6DB6F9")
    private static let activePageBlue = Color(referenceHex: "#3F8EF7")
    private static let addPageBlue = Color(referenceHex: "#3F8AEB")
    private static let secondaryLabel = Color(hex: "#AEAEB2")
    private static let searchPlaceholder = Color(hex: "#A6A4A3")
    static let searchHint = "Suche nach handschriftlichen und\neingetippten Notizen, PDF-Text, sowie\nDokumente und Ordner-Namen."

    private var headerTitle: String {
        if mode == .search { return "Suchen" }
        if selectedTab == 1 { return "Gliederung" }
        if mode == .bookmarks { return "Lesezeichen" }
        return "Seiten"
    }

    private var searchScopeControl: some View {
        ReferenceSegmentedControl(titles: ["Notizen", "Gliederungen"], selection: $searchScope, height: 29, track: Self.searchSegmentTrack, pill: Self.searchSegmentPill)
            .padding(.top, 6)
            .onChange(of: searchScope) { _, _ in search() }
    }

    /// Positions measured on the reference panel: artwork frame 250 pt and title centre 521.5 pt below its top.
    private var searchEmptyState: some View {
        ScrollView {
            VStack(spacing: 0) {
                SearchEmptyArtwork()
                    .padding(.top, 88.5)
                Text("Finde alles, was du brauchst")
                    .font(.reference(15, .semibold)).referenceTracking(15, .semibold)
                    .foregroundStyle(.white)
                    .frame(height: 18)
                    .padding(.top, 40.5)
                Text(Self.searchHint)
                    .font(.reference(13.75)).referenceTracking(13.75)
                    .lineSpacing(1.2)
                    .foregroundStyle(Self.searchPlaceholder)
                    .multilineTextAlignment(.center)
                    .fixedSize()
                    .padding(.top, 17)
            }
            .frame(maxWidth: .infinity)
        }
        .scrollIndicators(.hidden)
        .scrollBounceBehavior(.basedOnSize)
    }

    var body: some View {
        VStack(spacing: 12) {
            ZStack {
                Text(headerTitle)
                    .contentTransition(.opacity)
                    .font(.reference(15, .semibold)).referenceTracking(15, .semibold)
                    .foregroundStyle(.white)
                    .offset(y: mode == .search ? 0 : -0.5)
                HStack {
                    Menu {
                        Toggle("Nur Favoriten", isOn: $bookmarksOnly)
                        if !readOnly {
                            if canPastePage, let pastePage {
                                Button("Kopierte Seite einfügen", systemImage: "doc.on.clipboard", action: pastePage)
                            }
                            Button("Zuletzt entfernte Seite wiederherstellen", action: restorePage).disabled(item.deletedPages?.isEmpty != false)
                            if let purgeDeletedPages {
                                let deletedCount = item.deletedPages?.count ?? 0
                                Button(deletedCount > 0 ? "Entfernte Seiten leeren (\(deletedCount))" : "Entfernte Seiten leeren", role: .destructive) { confirmingPurge = true }.disabled(deletedCount == 0)
                            }
                        }
                    } label: {
                        CatalogIcon(name: "general/dots-horizontal") {
                            Image(systemName: "ellipsis")
                                .font(.system(size: 17, weight: .medium))
                                .frame(width: 24, height: 24)
                        }
                            .foregroundStyle(.white)
                            .frame(width: 44, height: 44, alignment: .leading)
                            .contentShape(Rectangle())
                    }
                    .accessibilityLabel(Self.moreMenuLabel)
                    Spacer()
                    Button(action: close) {
                        Image(systemName: "xmark")
                            .font(.system(size: 18, weight: .regular))
                            .foregroundStyle(.white)
                            .frame(width: 44, height: 44, alignment: .trailing)
                            .contentShape(Rectangle())
                    }
                    .accessibilityLabel(Self.closeSidebarLabel)
                }
                .padding(.leading, 14)
                .padding(.trailing, 16.5)
                // The page panel's header buttons sit 1 pt higher than the search panel's.
                .offset(y: mode == .search ? 0 : -1)
            }
            .frame(height: 44)
            .padding(.top, 10.5)
            .padding(.bottom, -4)
            if mode == .search {
                HStack(spacing: 9) {
                    Image(systemName: "magnifyingglass")
                        .resizable()
                        .scaledToFit()
                        .fontWeight(.medium)
                        .foregroundStyle(.white)
                        .frame(width: 14.5, height: 14.5)
                    TextField("Suchen", text: $query, prompt: Text("Suchen").foregroundColor(Self.searchPlaceholder))
                        .textFieldStyle(.plain)
                        .onSubmit { search() }
                }
                .font(.system(size: 15))
                .padding(.leading, 13.5)
                .padding(.trailing, 12)
                .frame(height: 40)
                .background(Self.searchFieldFill, in: Capsule())
                .overlay(Capsule().strokeBorder(Self.searchFieldEdge, lineWidth: 1).allowsHitTesting(false))
                searchScopeControl
                if query.isEmpty {
                    searchEmptyState
                } else {
                    if searching {
                        HStack(spacing: 8) { ProgressView().controlSize(.small); Text("Suche läuft …").font(.caption).foregroundStyle(Self.secondaryLabel) }
                    }
                    ScrollView {
                        VStack(alignment: .leading, spacing: 12) {
                            ForEach(Array(results.enumerated()), id: \.offset) { _, result in
                                Button { flush(); pageIndex = result.0 } label: {
                                    VStack(alignment: .leading, spacing: 5) {
                                        Text("Seite \(result.0 + 1)").font(.caption).foregroundStyle(Self.secondaryLabel)
                                        Text(result.1).font(.reference(13)).foregroundStyle(.white).lineLimit(4)
                                    }
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .padding(12)
                                    .background(Self.searchFieldFill, in: RoundedRectangle(cornerRadius: 10))
                                }
                            }
                        }
                    }
                    if !searching && results.isEmpty { Text("Keine Ergebnisse").foregroundStyle(Self.secondaryLabel); Spacer() }
                }
            } else {
                segmentedTabBar
                    .padding(.top, 7.5)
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
                                        Text(entry.1).multilineTextAlignment(.leading).foregroundStyle(.white)
                                        Spacer()
                                        Text("\(entry.0 + 1)").foregroundStyle(Self.secondaryLabel)
                                    }.font(.reference(15)).padding(.vertical, 14)
                                }
                                Divider().overlay(Self.drawerBorder)
                            }
                            if entries.isEmpty { Text("Keine Gliederung").foregroundStyle(Self.secondaryLabel).padding(.top, 40) }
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
                    ZStack(alignment: .topLeading) {
                        ScrollView {
                            LazyVGrid(
                                columns: [
                                    GridItem(.flexible(), spacing: 20.5, alignment: .top),
                                    GridItem(.flexible(), alignment: .top)
                                ],
                                spacing: 67
                            ) {
                                ForEach(Array(item.pages.enumerated()), id: \.element.id) { index, page in
                                    if !(bookmarksOnly || mode == .bookmarks) || page.bookmarked {
                                        let thumbWidth = thumbnailSize(for: page).width
                                        VStack(alignment: .leading, spacing: 6) {
                                            Button { flush(); pageIndex = index } label: {
                                                pageThumbnail(page, active: index == pageIndex)
                                            }
                                            .buttonStyle(.plain)
                                            .accessibilityLabel("Seite \(index + 1)")
                                            HStack(spacing: 4) {
                                                Text("\(index + 1)")
                                                    .font(.reference(10))
                                                    .foregroundStyle(.white)
                                                    .padding(.leading, -0.5)
                                                Spacer()
                                                Button { flush(); contextPage = page.id } label: {
                                                    Image(systemName: "chevron.down")
                                                        .font(.system(size: 11, weight: .semibold))
                                                        .foregroundStyle(.white)
                                                        .padding(.trailing, 1.5)
                                                        .frame(width: 44, height: 44, alignment: .trailing)
                                                        .contentShape(Rectangle())
                                                }
                                                .buttonStyle(.plain)
                                                .padding(.vertical, -13)
                                                .accessibilityLabel("Optionen für Seite \(index + 1)")
                                                .goodnotesPopover(isPresented: Binding(get: { contextPage == page.id }, set: { if !$0 { contextPage = nil } }), arrowEdge: .leading) {
                                                    PageContextPopover(readOnly: readOnly) { action in
                                                        contextPage = nil
                                                        PopoverSwitch.afterDismissal { pageAction(action, index) }
                                                    }
                                                }
                                            }
                                            .frame(width: thumbWidth)
                                            .frame(width: 135)
                                        }
                                        .frame(width: 135)
                                        .id(page.id)
                                        .opacity(draggedPageID == page.id ? 0.55 : 1)
                                        .onDrag {
                                            guard !readOnly else { return NSItemProvider() }
                                            draggedPageID = page.id
                                            return NSItemProvider(object: page.id as NSString)
                                        }
                                        .onDrop(of: [.text], delegate: PageReorderDropDelegate(
                                            targetPageID: page.id,
                                            targetIndex: index,
                                            draggedPageID: $draggedPageID,
                                            onMove: { sourceID, destIndex in
                                                guard !readOnly else { return }
                                                flush()
                                                onReorderPage?(sourceID, destIndex)
                                            }
                                        ))
                                    }
                                }
                                if !readOnly {
                                    Button(action: addPage) {
                                        DashStartOutline(radius: 7)
                                            .stroke(Self.addPageBlue, style: StrokeStyle(lineWidth: 1.5, dash: [4.35, 3.8]))
                                            .frame(width: 130, height: 175)
                                            .overlay {
                                                Image(systemName: "plus")
                                                    .font(.system(size: 19, weight: .regular))
                                                    .foregroundStyle(Self.addPageBlue)
                                            }
                                            .offset(x: 0.5)
                                    }
                                    .buttonStyle(.plain)
                                    .accessibilityLabel("Seite hinzufügen")
                                    .padding(.top, 2.5)
                                }
                            }
                            .padding(.leading, -0.5)
                            .padding(.top, 63)
                            .padding(.bottom, 30)
                        }
                        .modifier(FollowCurrentPage(pageID: visiblePageID))

                        floatingFilterPill
                            .padding(.top, 3)
                            .padding(.leading, 8)
                    }
                }
            }
        }
        .padding(.horizontal, 16)
        .modifier(SidebarMotion(mode: mode, selectedTab: selectedTab, noQuery: query.isEmpty, searching: searching,
                                resultCount: results.count, bookmarksOnly: bookmarksOnly, outlineCount: pdfFallbackOutline.count,
                                pageIDs: item.pages.map { $0.id }, bookmarks: item.pages.map { $0.bookmarked },
                                pageIndex: pageIndex, dragged: draggedPageID))
        .foregroundStyle(.white)
        .frame(maxHeight: .infinity)
        .background(mode == .search ? Self.searchBackground : Self.drawerBackground)
        .overlay(alignment: .trailing) {
            Rectangle()
                .fill(Self.drawerBorder)
                .frame(width: 0.5)
        }
        .onChange(of: item.pages.map(\.id)) { _, _ in searchTask?.cancel(); results = []; searching = false }
        .onChange(of: query) { _, _ in searchTask?.cancel(); searching = false; results = [] }
        .onDisappear { searchTask?.cancel(); searching = false }
        .confirmationDialog("\(item.deletedPages?.count ?? 0) entfernte Seiten endgültig löschen?", isPresented: $confirmingPurge, titleVisibility: .visible) {
            Button("Endgültig löschen", role: .destructive) { purgeDeletedPages?() }
            Button("Abbrechen", role: .cancel) {}
        } message: { Text("Das lässt sich nicht rückgängig machen.") }
    }

    private var visiblePageID: String? {
        guard item.pages.indices.contains(pageIndex) else { return nil }
        let page = item.pages[pageIndex]
        if (bookmarksOnly || mode == .bookmarks) && !page.bookmarked { return nil }
        return page.id
    }

    private var segmentedTabBar: some View {
        HStack(spacing: 0) {
            segmentButton(asset: "segmentedControl/file-04", label: "Seiten", isSelected: selectedTab == 0) {
                selectedTab = 0
            }
            segmentButton(asset: "segmentedControl/document-outline", label: "Gliederung", isSelected: selectedTab == 1) {
                selectedTab = 1
            }
            segmentButton(asset: "segmentedControl/Transcripts", label: "Aufnahmen", isSelected: false, action: showRecordings)
        }
        .frame(height: 32)
        .background(Self.segmentedBackground, in: Capsule())
    }

    private func segmentButton(asset: String, label: String, isSelected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            // Segmented-control art is natively 16 pt.
            OriginalIcon(name: asset, catalog: OriginalAssets.icons, size: 16)
                .foregroundStyle(.white)
                .frame(maxWidth: .infinity)
                .frame(height: 28)
                .background {
                    if isSelected {
                        Capsule()
                            .fill(Self.segmentedActivePill)
                            .matchedGeometryEffect(id: "tab", in: tabPillSpace)
                    }
                }
                .padding(2)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
    }

    private var floatingFilterPill: some View {
        Menu {
            Button("Alle Seiten") { bookmarksOnly = false }
            Button("Favoriten") { bookmarksOnly = true }
        } label: {
            HStack(spacing: 6) {
                Text(bookmarksOnly ? "Favoriten" : "Alle Seiten")
                    .contentTransition(.opacity)
                    .font(.reference(15)).referenceTracking(15)
                Image(systemName: "chevron.down")
                    .font(.system(size: 11, weight: .semibold))
            }
            .foregroundStyle(Self.filterPillAccent)
            .frame(width: 112, height: 28)
            .background(Self.filterPillBackground, in: Capsule())
        }
    }

    private func thumbnailSize(for page: NotebookPage) -> CGSize {
        let width = max(page.size.width, 1)
        let height = max(page.size.height, 1)
        let scale = min(135 / width, 173 / height)
        return CGSize(width: width * scale, height: height * scale)
    }

    private func pageThumbnail(_ page: NotebookPage, active: Bool) -> some View {
        let size = thumbnailSize(for: page)
        let shape = RoundedRectangle(cornerRadius: 4, style: .continuous)
        return ZStack(alignment: .topTrailing) {
            NotebookPreview(page: page, directory: directory)
                .frame(width: size.width, height: size.height)
                .background(Color.white)
                .clipShape(shape)
                .overlay(alignment: .topTrailing) {
                    bookmarkMark(filled: page.bookmarked)
                        .padding(.trailing, 0.5)
                }
                .overlay { pageFrame(shape: shape, active: active) }
        }
        .frame(width: 135, height: 173, alignment: .bottom)
    }
    /// 13 x 16.5 pt mark in a 20 pt box; the catalog only has the outline form.
    private func bookmarkMark(filled: Bool) -> some View {
        let fallback = Image(systemName: filled ? "bookmark.fill" : "bookmark")
            .resizable()
            .frame(width: 13, height: 16.5)
            .frame(width: 20, height: 20)
        return Group {
            if filled {
                fallback
            } else {
                CatalogIcon(name: "general/bookmark", size: 20) { fallback }
            }
        }
        .foregroundStyle(filled ? Self.activePageBlue : Color(hex: "#8E8E93"))
    }

    /// The selection frame has square corners and reaches 2.5 pt past the page.
    @ViewBuilder private func pageFrame(shape: RoundedRectangle, active: Bool) -> some View {
        if active {
            Rectangle()
                .strokeBorder(Self.activePageBlue, lineWidth: 2)
                .padding(-2.5)
                .allowsHitTesting(false)
        } else {
            shape.stroke(Color.white.opacity(0.08), lineWidth: 0.5)
        }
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

/// Only follow a page change. Dismissing a page menu or export must preserve manual scrolling.
private struct FollowCurrentPage: ViewModifier {
    let pageID: String?
    func body(content: Content) -> some View {
        ScrollViewReader { proxy in
            content
                .onAppear {
                    if let pageID { proxy.scrollTo(pageID, anchor: .center) }
                }
                .onChange(of: pageID) { _, target in
                    guard let target else { return }
                    withAnimation(EditorMotion.allowed(EditorMotion.selection)) {
                        proxy.scrollTo(target)
                    }
                }
        }
    }
}

/// Search field, results, tabs, filter, selection and page changes of the drawer. A type of its own, so the
/// long body stays quick to type-check.
private struct SidebarMotion: ViewModifier {
    let mode: EditorPanel
    let selectedTab: Int
    let noQuery: Bool
    let searching: Bool
    let resultCount: Int
    let bookmarksOnly: Bool
    let outlineCount: Int
    let pageIDs: [String]
    let bookmarks: [Bool]
    let pageIndex: Int
    let dragged: String?

    func body(content: Content) -> some View {
        content
            .editorAnimation(EditorMotion.subbar, value: mode)
            .editorAnimation(EditorMotion.options, value: selectedTab)
            .editorAnimation(EditorMotion.subbar, value: noQuery)
            .editorAnimation(EditorMotion.subbar, value: searching)
            .editorAnimation(EditorMotion.subbar, value: resultCount)
            .editorAnimation(EditorMotion.options, value: bookmarksOnly)
            .editorAnimation(EditorMotion.subbar, value: outlineCount)
            .editorAnimation(EditorMotion.options, value: pageIDs)
            .editorAnimation(EditorMotion.options, value: bookmarks)
            .editorAnimation(EditorMotion.selection, value: pageIndex)
            .editorAnimation(EditorMotion.selection, value: dragged)
    }
}

/// Rounded outline that starts after the top-left corner and runs clockwise, so a dash pattern begins there.
private struct DashStartOutline: Shape {
    let radius: CGFloat
    func path(in rect: CGRect) -> Path {
        var path: Path = Path()
        path.move(to: CGPoint(x: rect.minX + radius, y: rect.minY))
        path.addArc(tangent1End: CGPoint(x: rect.maxX, y: rect.minY), tangent2End: CGPoint(x: rect.maxX, y: rect.maxY), radius: radius)
        path.addArc(tangent1End: CGPoint(x: rect.maxX, y: rect.maxY), tangent2End: CGPoint(x: rect.minX, y: rect.maxY), radius: radius)
        path.addArc(tangent1End: CGPoint(x: rect.minX, y: rect.maxY), tangent2End: CGPoint(x: rect.minX, y: rect.minY), radius: radius)
        path.addArc(tangent1End: CGPoint(x: rect.minX, y: rect.minY), tangent2End: CGPoint(x: rect.maxX, y: rect.minY), radius: radius)
        path.closeSubpath()
        return path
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
        if let text = recognizedHandwriting,
           HandwritingRecognition.searchKey(text).contains(HandwritingRecognition.searchKey(needle)) {
            return String(text.prefix(180))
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
        let language = UserDefaults.standard.string(forKey: "nullmini.language") ?? "Deutsch"
        let cacheKey = "\(directory.standardizedFileURL.path)|\(page.id)|\(mtime)|\(page.sourceNotes ?? "")|\(page.quarterTurns)|\(language)"
        ocrLock.lock()
        if let hit = ocrCache[cacheKey] {
            ocrLock.unlock()
            return hit.isEmpty ? nil : hit
        }
        ocrLock.unlock()
        guard let image = try? NotebookThumbnail.render(page: page, directory: directory, width: 1800),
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
