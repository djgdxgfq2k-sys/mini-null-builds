import Combine
import SwiftUI
import PDFKit
import UniformTypeIdentifiers
import PhotosUI

@MainActor struct LibraryView: View {
    @EnvironmentObject private var store: LibraryStore
    @State private var folder: String?
    @State private var sidebarShown = true
    @State private var compactSidebarShown = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var newPopover = false
    @State private var notebookCreation = false
    @State private var whiteboardCreation = false
    @State private var notifications = false
    @State private var librarySection: String?
    @State private var scanning = false
    @State private var takingPhoto = false
    @State private var choosingImage = false
    @State private var photoItem: PhotosPickerItem?
    @State private var favorites = false
    @State private var trash = false
    @State private var query = ""
    @State private var contentMatchSnippets: [String: String] = [:]
    @State private var contentMatchPageIndices: [String: Int] = [:]
    @State private var contentSearchTask: Task<Void, Never>?
    @State private var searchShown = false
    @State private var importing = false
    @State private var importBusy = false
    @State private var importProgress: ImportProgress?
    private struct ImportProgress: Equatable { var fraction: Double; var label: String }
    @State private var creatingFolder = false
    @State private var title = ""
    @State private var color = Theme.folders[0]
    @State private var sort = LibrarySort.title
    @State private var ascending = true
    @State private var smart: SmartFolder?
    @State private var choosingRule = false
    @AppStorage("nullmini.smartFolders.v1") private var savedRules = Data()
    @State private var filter = "Alle"
    @AppStorage("nullmini.library.listLayout") private var listLayout = false
    @AppStorage("nullmini.library.hidePaperSelection") private var hidePaperSelection = false
    @State private var showingPapers = false
    @State private var layoutAnchor: LibraryReturnPosition?
    @State private var dropHighlight: String?
    @State private var activeMenu: LibraryMenuKind?
    @State private var selecting = false
    @State private var selectedIDs = Set<String>()
    @State private var contextID: String?
    @State private var editItem: LibraryItem?
    @State private var editing: LibraryEdit?
    @State private var renaming = false
    @State private var motion = LibraryPageMotion.fade
    @State private var titleCollapsed = false
    @State private var returnPositions: [String: LibraryReturnPosition] = [:]
    @State private var restore: LibraryReturnPosition?
    @State private var openingID: String?
    @State private var profileMenuShown = false
    @State private var flight: LibraryFolderFlight?
    @State private var landingID: String?
    @State private var thumbnailRevision = 0
    @State private var navigationGeneration = 0
    @StateObject private var librarySync = LibrarySyncService()
    @State private var syncPopover = false
    @State private var pendingPermanentDelete: LibraryItem?
    @State private var confirmingEmptyTrash = false
    @State private var confirmingDeleteSelected = false
    @State private var exportRequest: ExportRequest?
    @State private var pressedID: String?
    init(showFolderCreation: Bool = false, sidebarShown: Bool = true, menu: LibraryMenuKind? = nil, folderID: String? = nil, showFavorites: Bool = false) {
        _favorites = State(initialValue: showFavorites)
        _creatingFolder = State(initialValue: showFolderCreation)
        _sidebarShown = State(initialValue: sidebarShown)
        _activeMenu = State(initialValue: menu)
        _folder = State(initialValue: folderID)
    }
    /// Selected items that are still shown; batch actions must not touch items hidden by a search or filter change.
    private var visibleSelectedIDs: Set<String> { Set(visible.map(\.id).filter { selectedIDs.contains($0) }) }
    private func inScope(_ item: LibraryItem) -> Bool {
        guard let folder else { return true }
        var parent = item.parent
        var seen = Set<String>()
        while let id = parent, seen.insert(id).inserted {
            if id == folder { return true }
            parent = store.item(id)?.parent
        }
        return false
    }
    private func tagMatch(_ item: LibraryItem) -> Bool {
        if item.subject?.localizedCaseInsensitiveContains(query) == true { return true }
        if item.tags?.contains(where: { $0.localizedCaseInsensitiveContains(query) }) == true { return true }
        return item.pages.contains { $0.tags?.contains(where: { $0.localizedCaseInsensitiveContains(query) }) == true }
    }
    private var visible: [LibraryItem] {
        sort.ordered(store.items.filter { item in
            if librarySection != nil { return false }
            let scoped = favorites || smart != nil || !query.isEmpty ? inScope(item) : item.parent == folder
            let location = trash ? item.trashed == true : (!store.isTrashed(item.id) && scoped && (!favorites || item.favorite) && (smart?.matches(item) ?? true))
            let matchesQuery: Bool
            if query.isEmpty {
                matchesQuery = true
            } else {
                let path = LibraryOperations.folderPathLabel(for: item.parent, lookup: { store.item($0) })
                matchesQuery = LibraryOperations.matchesMetadata(item: item, query: query, folderPath: path) || contentMatchSnippets[item.id] != nil || tagMatch(item)
            }
            return location && matchesQuery && (filter == "Alle" || (filter == "Ordner" ? item.folder : !item.folder))
        }, ascending: ascending)
    }
    /// Bookmarked pages, shown only in the favourites grid and list.
    private var favoritePages: [FavoritePage] {
        guard favorites, !trash, librarySection == nil, !selecting, filter != "Ordner" else { return [] }
        let books: [LibraryItem] = store.items.filter { !$0.folder && !store.isTrashed($0.id) }
        let pages = FavoritePage.list(in: books).filter { entry in
            guard let item = store.item(entry.bookID) else { return false }
            return inScope(item) && (smart?.matches(item, page: entry.page) ?? true)
        }
        guard !query.isEmpty else { return pages }
        return pages.filter { $0.title.localizedCaseInsensitiveContains(query) || $0.page.tags?.contains(where: { $0.localizedCaseInsensitiveContains(query) }) == true }
    }
    private func open(_ entry: FavoritePage) {
        let book: LibraryItem? = store.item(entry.bookID)
        let pages: [NotebookPage] = book?.pages ?? []
        let page: NotebookPage? = pages.indices.contains(entry.pageIndex) ? pages[entry.pageIndex] : nil
        prepareCover(bookID: entry.bookID, page: page, sourceKey: "fav/" + entry.id, cover: false)
        store.open(entry.bookID, pageIndex: entry.pageIndex)
    }
    private var selectedNotebookIDs: [String] {
        visible.filter { selectedIDs.contains($0.id) && !$0.folder }.map(\.id)
    }
    private var breadcrumbs: [LibraryItem] {
        var result: [LibraryItem] = []; var cursor = folder; var seen = Set<String>()
        while let id = cursor, let item = store.item(id), seen.insert(id).inserted { result.insert(item, at: 0); cursor = item.parent }
        return result
    }
    private var heading: String { if let librarySection { return librarySection }; return trash ? "Papierkorb" : (favorites ? "Favoriten" : (store.item(folder)?.title ?? "Dokumente")) }
    private var permanentDeleteShown: Binding<Bool> {
        Binding(get: { pendingPermanentDelete != nil }, set: { if !$0 { pendingPermanentDelete = nil } })
    }
    var body: some View {
        libraryBody
            .exportWindow($exportRequest, store: store)
            .alert("Umbenennen", isPresented: $renaming) {
                TextField("Name", text: $title); Button("Abbrechen", role: .cancel) {}
                Button("Sichern") { if var item = editItem, !title.trimmingCharacters(in: .whitespaces).isEmpty { item.title = title.trimmingCharacters(in: .whitespaces); store.update(item, deferred: true) } }
            }
            .confirmationDialog("Endgültig löschen?", isPresented: permanentDeleteShown, titleVisibility: .visible, presenting: pendingPermanentDelete) { (target: LibraryItem) in
                Button("Endgültig löschen", role: .destructive) {
                    store.deletePermanently(target.id)
                    pendingPermanentDelete = nil
                }
                Button("Abbrechen", role: .cancel) { pendingPermanentDelete = nil }
            } message: { (target: LibraryItem) in
                Text("„\(target.title)“ wird dauerhaft vom Gerät gelöscht. Dies kann nicht rückgängig gemacht werden.")
            }
            .confirmationDialog("Papierkorb leeren?", isPresented: $confirmingEmptyTrash, titleVisibility: .visible) {
                Button("Papierkorb leeren", role: .destructive) { store.emptyTrash() }
                Button("Abbrechen", role: .cancel) {}
            } message: {
                Text("Alle Dokumente und Ordner im Papierkorb werden endgültig vom Gerät gelöscht und der Speicherplatz wird freigegeben.")
            }
            .confirmationDialog("Auswahl endgültig löschen?", isPresented: $confirmingDeleteSelected, titleVisibility: .visible) {
                Button("Endgültig löschen", role: .destructive) {
                    for id in visibleSelectedIDs { store.deletePermanently(id) }
                    selectedIDs.removeAll(); selecting = false
                }
                Button("Abbrechen", role: .cancel) {}
            } message: {
                Text("\(visibleSelectedIDs.count) ausgewählte Elemente werden dauerhaft vom Gerät gelöscht.")
            }
    }
    private var libraryBody: some View {
        ZStack {
            libraryContent
                .blur(radius: creatingFolder ? 30 : 0)
                .allowsHitTesting(!creatingFolder && !showingPapers)
                .accessibilityHidden(creatingFolder || activeMenu != nil || showingPapers)
            if showingPapers {
                LibraryPaperSelection(dismiss: { showingPapers = false }) { preset in
                    if preset.createNotebook(in: store) { showingPapers = false }
                }
                .transition(.opacity)
                .zIndex(3)
            }
            if creatingFolder {
                FolderCreationView(onDismiss: { creatingFolder = false }) { name, color, symbol in
                    if var item = store.add(title: name, parent: folder, folder: true, color: color) { item.symbol = symbol; store.update(item, deferred: true); land(item.id, color: color, symbol: symbol) }
                }
                .transition(.opacity)
                .zIndex(1)
            }
            if let flight {
                LibraryFolderFlightView(flight: flight) { finishLanding(flight.id) }
                    .id(flight.id)
                    .transition(.identity)
                    .zIndex(2)
            }
        }
        .animation(LibraryMotion.animation(LibraryMotion.overlay), value: creatingFolder)
        .animation(LibraryMotion.resolve(LibraryMotion.overlay, reduceMotion: reduceMotion), value: showingPapers)
        .onChange(of: canFly) { _, enabled in
            if !enabled, let landingID { finishLanding(landingID) }
        }
        .overlayPreferenceValue(LibraryMenuAnchorKey.self) { anchors in
            menuOverlay(anchors)
                .allowsHitTesting(activeMenu != nil)
                .animation(LibraryMotion.resolve(LibraryMotion.menuOpen, reduceMotion: reduceMotion), value: activeMenu)
        }
        .fileImporter(isPresented: $importing, allowedContentTypes: [.pdf, .zip, .folder, UTType(importedAs: "com.goodnotesapp.goodnotes.v5"), UTType(exportedAs: "studio.nullmini.notebook")], allowsMultipleSelection: true) { result in
            Task { await importSelection(result) }
        }
        .overlay {
            if importBusy {
                VStack(spacing: 10) {
                    if let importProgress { ProgressView(value: importProgress.fraction) { Text("Bibliothek importieren …") } currentValueLabel: { Text(importProgress.label).lineLimit(1) }.frame(width: 300) }
                    else { ProgressView("Notizbuch importieren …") }
                }
                .padding(24).background(Theme.pill, in: RoundedRectangle(cornerRadius: 16)).overlay { RoundedRectangle(cornerRadius: 16).stroke(Theme.border) }
                .transition(LibraryMotion.transition(.opacity.combined(with: .scale(scale: 0.96))))
            }
        }
        .animation(LibraryMotion.animation(LibraryMotion.cross), value: importBusy)
        .sheet(isPresented: $choosingRule) { SmartFolders(saved: $savedRules, active: $smart) }
        .sheet(isPresented: $notebookCreation) {
            NotebookCreationView { name, paper, paperColor, size, cover in
                if var item = store.add(title: name, parent: folder, color: "#FFFFFF") {
                    item.pages[0].paper = paper; item.pages[0].paperColor = paperColor; item.pages[0].width = Double(size.width); item.pages[0].height = Double(size.height)
                    if let cover, let data = NotebookCover.make(color: cover) { try? data.write(to: NotebookCover.url(store.directory(item.id)), options: .atomic) }
                    store.update(item, deferred: true); store.open(item.id)
                }
            }
        }
        .sheet(isPresented: $whiteboardCreation) {
            WhiteboardCreationView { name, paper, color, template in
                if let template {
                    Task {
                        do { try await WhiteboardTemplate.create(template, dark: color == "#1B1C1C", title: name, store: store, parent: folder) }
                        catch { store.error = error.localizedDescription }
                    }
                } else if var item = store.add(title: name, parent: folder, color: color) {
                    item.kind = .whiteboard; item.pages[0].width = 1122; item.pages[0].height = 842
                    item.pages[0].paper = paper; item.pages[0].paperColor = color
                    store.update(item, deferred: true); store.open(item.id)
                }
            }
        }
        .photosPicker(isPresented: $choosingImage, selection: $photoItem, matching: .images)
        .onChange(of: photoItem) { _, value in
            guard let value else { return }
            Task {
                do {
                    guard let data = try await value.loadTransferable(type: Data.self), let image = UIImage(data: data) else { throw NotebookError.invalid("Das Bild konnte nicht geladen werden.") }
                    await importImages([image], title: "Bild")
                } catch { store.error = error.localizedDescription }
            }
        }
        .fullScreenCover(isPresented: $scanning) {
            DocumentScanner { result in
                scanning = false
                switch result { case .success(let images): Task { await importImages(images, title: "Dokumentenscan") }; case .failure(let error): store.error = error.localizedDescription }
            }.ignoresSafeArea()
        }
        .fullScreenCover(isPresented: $takingPhoto) { DocumentCamera { images in takingPhoto = false; Task { await importImages(images, title: "Foto") } }.ignoresSafeArea() }
        .sheet(item: $editing) { action in editSheet(action) }
        .onAppear { AutoBackupCoordinator.shared.start(); librarySync.resume(store: store) }
        .onReceive(store.$items.debounce(for: .seconds(1), scheduler: RunLoop.main)) { _ in librarySync.resume(store: store) }
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.didBecomeActiveNotification)) { _ in
            librarySync.resume(store: store)
        }
        .onChange(of: store.active) { _, active in
            showingPapers = false
            if let landingID { finishLanding(landingID) }
            if active == nil {
                librarySync.resume(store: store)
                thumbnailRevision += 1
                openingID = nil
            }
        }
    }
    /// The control whose menu is open; every other one dims until it closes.
    private var openControl: LibraryControl? {
        if newPopover { return .new }
        if syncPopover { return .sync }
        if notifications { return .notifications }
        if profileMenuShown { return .profile }
        if contextID != nil { return .item }
        if let activeMenu { return activeMenu == .filter ? .filter : .layout }
        return nil
    }
    private func menuOverlay(_ anchors: [LibraryMenuKind: Anchor<CGRect>]) -> some View {
        GeometryReader { geometry in
            if let activeMenu, let anchor = anchors[activeMenu], !creatingFolder {
                let placement = LibraryMenuPlacement(menu: activeMenu, button: geometry[anchor], available: geometry.size)
                Color.clear.contentShape(Rectangle()).onTapGesture { self.activeMenu = nil }
                    .accessibilityHidden(true)
                Group {
                    if activeMenu == .filter {
                        LibraryFilterMenu(selected: filter) { filter = $0; self.activeMenu = nil }
                    } else {
                        LibraryLayoutMenu(listLayout: listLayout, sort: sort, ascending: ascending, selectObjects: { selecting = true; selectedIDs.removeAll(); self.activeMenu = nil }, setLayout: switchLayout, setSort: { criterion in
                            if sort == criterion { ascending.toggle() } else { sort = criterion; ascending = criterion == .title || criterion == .kind }
                            self.activeMenu = nil
                        })
                    }
                }
                .libraryMenuSurface(size: placement.frame.size)
                .accessibilityElement(children: .contain)
                .accessibilityAddTraits(.isModal)
                .accessibilityAction(.escape) { self.activeMenu = nil }
                .id(activeMenu)
                .transition(LibraryMotion.menuTransition(anchor: placement.anchor, reduceMotion: reduceMotion))
                .position(x: placement.frame.midX, y: placement.frame.midY)
            }
        }
    }
    private var inlineSearchField: some View {
        HStack { Image(systemName: "magnifyingglass"); TextField("Titel, Ordner oder Inhalt suchen", text: $query).textFieldStyle(.plain); Button { query = ""; searchShown = false } label: { Image(systemName: "xmark.circle.fill") } }
            .padding(10).background(Theme.pill, in: Capsule()).padding(.horizontal, 20).padding(.top, 15)
    }
    private func favoriteRow(_ entry: FavoritePage) -> some View {
        Button { open(entry) } label: { Label(entry.title, systemImage: "bookmark.fill").frame(maxWidth: .infinity, alignment: .leading).padding(.vertical, 14) }
    }
    @ViewBuilder private func movable<Content: View>(_ item: LibraryItem, content: Content) -> some View {
        if trash || selecting { content }
        else if item.folder {
            content.overlay {
                RoundedRectangle(cornerRadius: 14)
                    .stroke(Theme.accent, lineWidth: 2)
                    .opacity(dropHighlight == item.id ? 1 : 0)
                    .allowsHitTesting(false)
            }
            .dropDestination(for: String.self) { tokens, _ in moveDropped(tokens, into: item.id) } isTargeted: { hovering in
                if hovering { dropHighlight = item.id }
                else if dropHighlight == item.id { dropHighlight = nil }
            }
        } else {
            content.draggable(LibraryOpening.shared.dragToken(item.id))
        }
    }

    private func moveDropped(_ tokens: [String], into destination: String?) -> Bool {
        dropHighlight = nil
        guard !trash, !selecting, !tokens.isEmpty else { return false }
        if let destination {
            guard store.item(destination)?.folder == true, !store.isTrashed(destination) else { return false }
        }
        let ids = tokens.compactMap { LibraryOpening.shared.draggedID($0) }
        guard ids.count == tokens.count, ids.allSatisfy({ id in
            guard let item = store.item(id) else { return false }
            return !item.folder && !store.isTrashed(id) && item.parent != destination
        }) else { return false }
        withAnimation(LibraryMotion.animation(LibraryMotion.reflow)) { store.move(ids, into: destination) }
        return ids.allSatisfy { store.item($0)?.parent == destination }
    }

    private func documentRows(_ visible: [LibraryItem], favoritePages: [FavoritePage]) -> some View {
        LazyVStack(spacing: 0) {
            ForEach(favoritePages) { entry in
                favoriteRow(entry)
                Divider().overlay(Theme.border)
            }
            ForEach(visible) { item in
                VStack(spacing: 0) { movable(item, content: itemRow(item)); Divider().overlay(Theme.border) }
                    .libraryFrame("cell/" + item.id)
                    .transition(.opacity)
            }
        }.padding(.horizontal, 20).padding(.top, 20)
    }
    private func documentGrid(_ visible: [LibraryItem], favoritePages: [FavoritePage], docked: Bool) -> some View {
        // Columns touch: 4 x 212.5 beside the sidebar, 6 x 193.67 without. Rows repeat every 287 pt.
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 160, maximum: 224), spacing: 0, alignment: .top)], alignment: .leading, spacing: 84) {
            ForEach(favoritePages) { entry in
                FavoritePageCard(entry: entry, directory: store.directory(entry.bookID), revision: thumbnailRevision) { open(entry) }
            }
            ForEach(visible) { item in movable(item, content: itemCard(item)) }
        }.padding(.horizontal, docked ? 0 : 9).padding(.top, 24).padding(.bottom, 40)
    }
    private var libraryContent: some View {
        let visible = self.visible
        let favoritePages = self.favoritePages
        return GeometryReader { geo in
            let layout = LibrarySidebarLayout(width: geo.size.width, pinned: sidebarShown, drawerOpen: compactSidebarShown)
            HStack(spacing: 0) {
                if layout.docked { sidebarPanel(layout) }
                VStack(alignment: .leading, spacing: 0) {
                    topChrome(layout)
                    // The whole surface below the top buttons pushes, fades and scrolls as one.
                    ZStack(alignment: .top) {
                        libraryPage(visible, favoritePages: favoritePages, docked: layout.docked)
                            .id(locationKey)
                            .transition(motion.transition(reduceMotion: reduceMotion))
                    }
                    .clipped()
                    // Both pages exist during a push. Only the stationary clip
                    // describes which covers are visible during an interrupted push.
                    .libraryFrame("viewport")
                }.frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            .accessibilityHidden(layout.floating)
            .overlay(alignment: .leading) {
                if layout.floating {
                    sidebarDrawer(layout)
                }
            }
            .foregroundStyle(.white).tint(Theme.accent).buttonStyle(.solidPlain)
            .animation(reduceMotion ? nil : LibraryMotion.animation(EditorMotion.sidebar), value: sidebarShown)
            .animation(LibraryMotion.resolve(EditorMotion.sidebar, reduceMotion: reduceMotion), value: compactSidebarShown)
            .onChange(of: layout.compact) { _, _ in compactSidebarShown = false }
            .onChange(of: query) { _, next in scheduleContentSearch(for: next) }
            .onDisappear { contentSearchTask?.cancel() }
        }.background(Theme.library.ignoresSafeArea())
    }

    @ViewBuilder private func sidebarDrawer(_ layout: LibrarySidebarLayout) -> some View {
        Color.black.opacity(0.42).ignoresSafeArea()
            .onTapGesture { compactSidebarShown = false }
            .accessibilityHidden(true)
            .transition(.opacity)
        sidebarPanel(layout)
            .shadow(color: .black.opacity(0.35), radius: 24, x: 8)
            .accessibilityAction(.escape) { compactSidebarShown = false }
    }

    private func sidebarPanel(_ layout: LibrarySidebarLayout) -> some View {
        sidebar
            .frame(width: layout.panelWidth)
            .background(sidebarBackground)
            .overlay { RoundedRectangle(cornerRadius: 26).strokeBorder(.white.opacity(0.2), lineWidth: 0.75).allowsHitTesting(false) }
            .padding(.leading, 10).padding(.bottom, 10)
            .transition(reduceMotion ? AnyTransition.opacity : AnyTransition.move(edge: .leading))
    }
    @ViewBuilder private func libraryPage(_ visible: [LibraryItem], favoritePages: [FavoritePage], docked: Bool) -> some View {
        if librarySection == "Marketplace" || librarySection == "Geteilt" {
            VStack(alignment: .leading, spacing: 0) {
                largeTitle
                pageHeader
                if librarySection == "Marketplace" {
                    LibraryTemplatesView(store: store, openWhiteboardCreator: { whiteboardCreation = true })
                } else {
                    LibrarySharedView(store: store, sync: librarySync, openSyncSettings: { syncPopover = true }, onSynced: { thumbnailRevision += 1 })
                }
            }.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        } else {
            documentPage(visible, favoritePages: favoritePages, docked: docked)
        }
    }
    private func switchLayout(_ list: Bool) {
        activeMenu = nil
        guard list != listLayout else { return }
        // Keep the first visible document in view even when hundreds of rows collapse into a grid.
        let opening = LibraryOpening.shared
        if titleCollapsed || folder != nil, let viewport = opening.frame("viewport") {
            if let top = visible.first(where: { item in
                guard let frame = opening.frame("cell/" + item.id) else { return false }
                return frame.intersects(viewport) && frame.midY >= viewport.minY + 44
            }), let rect = opening.frame("cell/" + top.id) {
                layoutAnchor = LibraryReturnPosition(itemID: top.id, anchor: LibraryMotion.restoreAnchor(itemTop: rect.minY - viewport.minY, itemHeight: rect.height, viewport: viewport.height))
            }
        }
        listLayout = list
    }

    private func documentPage(_ visible: [LibraryItem], favoritePages: [FavoritePage], docked: Bool) -> some View {
        let arrangement = LibraryArrangement(ids: favoritePages.map(\.id) + visible.map(\.id), list: listLayout)
        let location = locationKey
        return ScrollViewReader { reader in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0, pinnedViews: [.sectionHeaders]) {
                    if folder == nil { scrollingTitle }
                    Section {
                        VStack(spacing: 0) {
                            if shouldOfferPapers {
                                LibraryPaperBanner(open: { showingPapers = true }, dismiss: {
                                    withAnimation(LibraryMotion.animation(LibraryMotion.cross)) { hidePaperSelection = true }
                                })
                            }
                            if listLayout {
                                documentRows(visible, favoritePages: favoritePages).transition(.opacity)
                            } else {
                                documentGrid(visible, favoritePages: favoritePages, docked: docked).transition(.opacity)
                            }
                            if visible.isEmpty && favoritePages.isEmpty { emptyState.padding(.top, 92).transition(.opacity) }
                        }
                        .frame(maxWidth: .infinity)
                        .animation(LibraryMotion.animation(LibraryMotion.reflow), value: arrangement)
                    } header: {
                        pageHeader
                    }
                }
            }.scrollIndicators(.hidden)
            .scrollBounceBehavior(.always)
            .onChange(of: listLayout) { _, _ in
                guard let id = layoutAnchor, location == locationKey else { return }
                layoutAnchor = nil
                var instant = Transaction(animation: nil)
                instant.disablesAnimations = true
                withTransaction(instant) { reader.scrollTo(id.itemID, anchor: UnitPoint(x: 0.5, y: id.anchor)) }
            }
            .onAppear {
                guard location == locationKey, let target = restore else { return }
                // Once only: a later reappearance must not jump the grid.
                restore = nil
                guard arrangement.ids.contains(target.itemID) else { return }
                // Place the parent immediately. Only its horizontal slide should animate.
                var transaction = Transaction(animation: nil)
                transaction.disablesAnimations = true
                withTransaction(transaction) {
                    reader.scrollTo(target.itemID, anchor: UnitPoint(x: 0.5, y: target.anchor))
                }
            }
        }
    }
    private var shouldOfferPapers: Bool {
        !hidePaperSelection && !LibraryMotion.captureRun && folder == nil && !trash && !favorites &&
            smart == nil && !selecting && !searchShown && query.isEmpty && filter == "Alle"
    }

    private var largeTitle: some View {
        Text(heading).font(.reference(32, .medium, fallback: .system(size: 32, weight: .bold))).referenceTracking(32, .medium).padding(.top, 15).padding(.bottom, 20.5).padding(.horizontal, 20)
    }
    /// The large title shrinks and fades as it scrolls away; a small one then appears beside the buttons.
    private var scrollingTitle: some View {
        let shrink: CGFloat = reduceMotion ? 0 : 0.12
        let location = locationKey
        return largeTitle
            .visualEffect { content, proxy in
                let progress: CGFloat = LibraryMotion.titleProgress(minY: proxy.frame(in: .scrollView(axis: .vertical)).minY)
                return content.opacity(Double(1 - progress)).scaleEffect(1 - shrink * progress, anchor: .leading)
            }
            .onGeometryChange(for: Bool.self) { proxy in
                LibraryMotion.titleProgress(minY: proxy.frame(in: .scrollView(axis: .vertical)).minY) >= 1
            } action: { collapsed in
                guard location == locationKey else { return }
                titleCollapsed = collapsed
            }
    }
    /// Filter row and search field; they stay reachable at the top of a long list.
    private var pageHeader: some View {
        VStack(alignment: .leading, spacing: 0) {
            libraryToolbar.padding(.top, folder == nil ? 0 : 22)
            if searchShown {
                inlineSearchField.transition(LibraryMotion.transition(AnyTransition.opacity.combined(with: .move(edge: .top))))
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Theme.library)
        .animation(LibraryMotion.animation(LibraryMotion.expand), value: searchShown)
    }
    /// Flat #0F0F0F panel with the faint glow the original shows at its right edge: 300 pt down the screen,
    /// and in the favourites growing towards the bottom.
    private var sidebarBackground: some View {
        let shape = RoundedRectangle(cornerRadius: 26)
        return shape.fill(Theme.sidebar)
            .overlay {
                Group {
                    if favorites {
                        favoritesGlow
                    } else {
                        RadialGradient(colors: [Color.white.opacity(0.055), Color.white.opacity(0)], center: UnitPoint(x: 1, y: 0.4), startRadius: 0, endRadius: 190)
                    }
                }
                .clipShape(shape)
                .allowsHitTesting(false)
            }
    }
    private func glowStop(_ opacity: Double, at location: CGFloat) -> Gradient.Stop {
        Gradient.Stop(color: Color.white.opacity(opacity), location: location)
    }
    private var favoritesGlow: some View {
        let across: [Gradient.Stop] = [glowStop(0, at: 0), glowStop(0.013, at: 0.19), glowStop(0.021, at: 0.39), glowStop(0.029, at: 0.58), glowStop(0.05, at: 0.77), glowStop(0.06, at: 0.87), glowStop(0.075, at: 0.94), glowStop(0.092, at: 1)]
        let down: [Gradient.Stop] = [glowStop(0.1, at: 0), glowStop(0.27, at: 0.11), glowStop(0.55, at: 0.24), glowStop(0.73, at: 0.37), glowStop(0.86, at: 0.6), glowStop(1, at: 1)]
        return LinearGradient(stops: across, startPoint: .leading, endPoint: .trailing)
            .frame(width: 210)
            .mask { LinearGradient(stops: down, startPoint: .top, endPoint: .bottom) }
            .frame(maxWidth: .infinity, alignment: .trailing)
    }
    private func topChrome(_ layout: LibrarySidebarLayout) -> some View {
        HStack(spacing: 12) {
            if !layout.docked {
                Button {
                    if layout.compact { compactSidebarShown = true } else { sidebarShown = true }
                } label: {
                    sidebarToggleIcon.frame(width: 44, height: 44)
                        .background(Color(hex: "#181818"), in: Circle())
                        .overlay { Circle().stroke(.white.opacity(0.1), lineWidth: 0.75) }
                }
                .accessibilityLabel("Seitenleiste einblenden")
                .transition(.opacity)
            }
            if folder != nil { Button { go(to: store.item(folder)?.parent, forward: false) } label: { roundChromeLabel("chevron.left") }.dropDestination(for: String.self) { tokens, _ in moveDropped(tokens, into: store.item(folder)?.parent) }.accessibilityLabel("Zurück").libraryDimmed(.back, open: openControl).transition(.opacity) }
            Spacer()
            HStack(spacing: 0) {
                // The reference favourites header has no search; it stays reachable under "Dokumente".
                if !favorites {
                    Button {
                        if searchShown { query = ""; searchShown = false } else { searchShown = true }
                    } label: { OriginalIcon(name: "general/search-lg", catalog: OriginalAssets.icons, size: 24).frame(width: 46, height: 44) }.accessibilityLabel("Suchen").libraryDimmed(.search, open: openControl).transition(.opacity)
                }
                Button { notifications.toggle() } label: { CatalogIcon(name: "alertsAndFeedback/bell-01") { Image(systemName: "bell").font(.system(size: 22, weight: .medium)) }.offset(x: favorites ? -4 : 0).frame(width: favorites ? 54 : 62, height: 44) }.accessibilityLabel("Benachrichtigungen").libraryDimmed(.notifications, open: openControl)
                    .goodnotesPopover(isPresented: $notifications) {
                        NotificationsSheetView(store: .shared) { notifications = false }
                    }
                LibraryProfileMenuButton(
                    store: store,
                    sync: librarySync,
                    onNavigateDocuments: { navigate() },
                    onNavigateTrash: { navigate(trash: true) },
                    onSynced: { thumbnailRevision += 1 },
                    onPresentedChange: { profileMenuShown = $0 }
                ).libraryDimmed(.profile, open: openControl)
            }.background(Color(hex: "#181818"), in: Capsule()).overlay { Capsule().strokeBorder(.white.opacity(0.1), lineWidth: 1) }
        }.padding(.horizontal, 10).frame(height: 44)
        // Centred on the whole bar, not between the unequal button groups.
        .overlay { headerTitle(docked: layout.docked) }
        .overlay(alignment: .leading) { collapsedTitle(docked: layout.docked) }
    }
    private func headerTitle(docked: Bool) -> some View {
        GeometryReader { proxy in
            // Slide the name in the clear space between the two button groups.
            // In a narrow window give up centring before clipping the name.
            let leading: CGFloat = proxy.size.width >= 480 ? 180 : (docked ? 66 : 122)
            ZStack {
                if let folder {
                    Text(heading).font(.reference(17, .semibold)).referenceTracking(17, .semibold)
                        .lineLimit(1).truncationMode(.middle)
                        .frame(maxWidth: .infinity)
                        .id(folder)
                        .transition(motion.transition(reduceMotion: reduceMotion))
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .clipped()
            .padding(.leading, leading).padding(.trailing, 180)
        }
        .allowsHitTesting(false)
    }
    private func collapsedTitle(docked: Bool) -> some View {
        let shown: Bool = titleCollapsed && folder == nil && librarySection == nil
        return Text(heading).font(.reference(15, .semibold)).referenceTracking(15, .semibold).lineLimit(1)
            .padding(.leading, docked ? 20 : 66).padding(.trailing, favorites ? 130 : 180)
            .opacity(shown ? 1 : 0)
            .animation(LibraryMotion.animation(LibraryMotion.cross), value: shown)
            .allowsHitTesting(false).accessibilityHidden(!shown)
    }
    private var sidebarToggleIcon: some View {
        CatalogIcon(name: "navbar/sidebar", catalog: OriginalAssets.toolbar) { Image(systemName: "sidebar.left").font(.system(size: 19.5, weight: .medium)) }
    }
    private func roundChromeLabel(_ symbol: String) -> some View {
        Image(systemName: symbol).frame(width: 44, height: 44).background(Color(hex: "#181818"), in: Circle())
            .overlay { Circle().stroke(.white.opacity(0.1), lineWidth: 0.75) }
    }
    private var libraryToolbar: some View {
        Group {
            if selecting { selectionToolbar.padding(.horizontal, 20).transition(.opacity) } else { browsingToolbar.transition(.opacity) }
        }.frame(height: 36)
            .animation(LibraryMotion.animation(LibraryMotion.cross), value: selecting)
    }
    /// Positions at 1180 pt: filter icon at content + 22, "Neu" 971-1059, layout 1085, separator 1111.5, cloud 1138.
    private var browsingToolbar: some View {
        HStack(spacing: 0) {
            filterButton.libraryDimmed(.filter, open: openControl)
            if !trash && !LibraryMotion.captureRun {
                Button { choosingRule = true } label: {
                    Label(smart?.name ?? "Intelligente Ordner", systemImage: smart == nil ? "folder.badge.gearshape" : "folder.fill.badge.gearshape")
                        .labelStyle(.iconOnly).frame(width: 38, height: 36)
                }.accessibilityLabel(smart?.name ?? "Intelligente Ordner")
            }
            Spacer(minLength: 16)
            if trash && !visible.isEmpty { emptyTrashButton.padding(.trailing, 16) }
            if !trash && !favorites && librarySection == nil { newButton.libraryDimmed(.new, open: openControl).padding(.trailing, 12) }
            Button { activeMenu = activeMenu == .layout ? nil : .layout } label: { layoutIcon.frame(width: 28, height: 36) }.accessibilityLabel("Ansicht und Sortierung")
                .anchorPreference(key: LibraryMenuAnchorKey.self, value: .bounds) { [.layout: $0] }
                .libraryDimmed(.layout, open: openControl)
            Rectangle().fill(Theme.border).frame(width: 0.5, height: 28).padding(.horizontal, 12.25)
            syncButton.libraryDimmed(.sync, open: openControl)
        }.padding(.leading, 22).padding(.trailing, 28).frame(height: 36)
    }
    private var filterButton: some View {
        Button { activeMenu = activeMenu == .filter ? nil : .filter } label: {
            HStack(spacing: 12) {
                filterIcon.frame(width: 20)
                Text(filter).font(.reference(15)).referenceTracking(15)
            }.frame(height: 36).contentShape(Rectangle())
        }
        .anchorPreference(key: LibraryMenuAnchorKey.self, value: .bounds) { [.filter: $0] }
    }
    private var filterIcon: some View {
        CatalogIcon(name: "general/filter-lines") { Image(systemName: "line.3.horizontal.decrease").resizable().scaledToFit().fontWeight(.medium).frame(width: 20, height: 20) }
    }
    private var emptyTrashButton: some View {
        Button { confirmingEmptyTrash = true } label: {
            Label("Papierkorb leeren", systemImage: "trash.slash").font(.reference(14, .medium))
                .padding(.horizontal, 12).frame(height: 36)
                .background(Color(hex: "#8E2E27"), in: Capsule())
        }
    }
    private var newButton: some View {
        Button { newPopover.toggle() } label: {
            HStack(spacing: 8.5) {
                Image(systemName: "plus").resizable().scaledToFit().frame(width: 16, height: 16).accessibilityHidden(true)
                Text("Neu").font(.reference(15)).referenceTracking(15)
            }.frame(width: 88, height: 36).background(Theme.libraryAccent, in: Capsule())
        }
        .goodnotesPopover(isPresented: $newPopover, arrowEdge: .top) { newDocumentMenu }
    }
    private var syncButton: some View {
        Button { syncPopover.toggle() } label: {
            Group {
                if librarySync.isSyncing {
                    ProgressView().controlSize(.small).tint(.white)
                } else {
                    syncIcon.foregroundStyle(syncIconColor)
                }
            }.frame(width: 28, height: 36)
                .animation(LibraryMotion.animation(LibraryMotion.cross), value: syncIconName)
        }.accessibilityLabel("Mit Server synchronisieren")
            .goodnotesPopover(isPresented: $syncPopover, arrowEdge: .top) {
                LibrarySyncPopover(sync: librarySync, store: store) { thumbnailRevision += 1 }
            }
    }
    @ViewBuilder private var layoutIcon: some View {
        if listLayout { Image(systemName: "list.bullet").resizable().scaledToFit().frame(width: 18, height: 18) }
        else { CatalogIcon(name: "layout/grid-01") { Image(systemName: "square.grid.2x2").resizable().scaledToFit().fontWeight(.medium).frame(width: 18, height: 18) } }
    }
    @ViewBuilder private var syncIcon: some View {
        let symbol = Image(systemName: syncIconName).resizable().scaledToFit().fontWeight(.medium).frame(width: 22, height: 22)
        // The catalog cloud fills its canvas; 20.5 pt draws it 22 pt wide.
        if syncIconName == "icloud" { CatalogIcon(name: "general/cloud-blank-01", size: 20.5) { symbol } }
        else { symbol }
    }
    private var syncIconName: String {
        switch librarySync.state {
        case .idle: return "icloud"
        case .syncing: return "arrow.triangle.2.circlepath.icloud"
        case .synced: return "checkmark.icloud"
        case .failed: return "exclamationmark.icloud"
        }
    }
    private var syncIconColor: Color {
        switch librarySync.state {
        case .synced: return Color(hex: "#6FC35D")
        case .failed: return Color(hex: "#E04E47")
        default: return .white
        }
    }
    private var selectionToolbar: some View {
        HStack(spacing: 16) {
            Button("Abbrechen") { selecting = false; selectedIDs.removeAll() }
            Text("\(visibleSelectedIDs.count) ausgewählt").font(.reference(13)).foregroundStyle(Theme.secondary).contentTransition(reduceMotion ? .opacity : .numericText()).animation(LibraryMotion.animation(LibraryMotion.cross), value: visibleSelectedIDs.count)
            Spacer()
            Button("Alle auswählen") { selectedIDs = Set(visible.map(\.id)) }
            if trash {
                Button { for id in visibleSelectedIDs { store.restore(id) }; selectedIDs.removeAll(); selecting = false } label: { Image(systemName: "arrow.uturn.backward") }.disabled(visibleSelectedIDs.isEmpty).accessibilityLabel("Auswahl wiederherstellen")
                Button(role: .destructive) { confirmingDeleteSelected = true } label: { Image(systemName: "trash.slash").foregroundStyle(.red) }.disabled(visibleSelectedIDs.isEmpty).accessibilityLabel("Auswahl endgültig löschen")
            } else {
                Button {
                    let selected = store.items.filter { visibleSelectedIDs.contains($0.id) }
                    let favorite = !selected.allSatisfy(\.favorite)
                    for var item in selected { item.favorite = favorite; store.update(item, deferred: true) }
                } label: { Image(systemName: "star") }.disabled(visibleSelectedIDs.isEmpty).accessibilityLabel("Favoriten ändern")
                Button {
                    let ids = selectedNotebookIDs
                    guard !ids.isEmpty else { return }
                    _ = store.duplicateNotebooks(ids)
                    thumbnailRevision += 1
                    selectedIDs.removeAll()
                    selecting = false
                } label: { Image(systemName: "doc.on.doc") }.disabled(selectedNotebookIDs.isEmpty).accessibilityLabel("Auswahl duplizieren")
                Button {
                    editItem = nil
                    editing = .batchMove
                } label: { Image(systemName: "folder") }.disabled(visibleSelectedIDs.isEmpty).accessibilityLabel("Auswahl bewegen")
                Button {
                    let ids = visible.map(\.id).filter { visibleSelectedIDs.contains($0) }
                    exportRequest = ExportRequest(bookIDs: ids)
                } label: { Image(systemName: "square.and.arrow.up") }.disabled(visibleSelectedIDs.isEmpty).accessibilityLabel("Auswahl exportieren")
                Button { for id in visibleSelectedIDs { store.trash(id) }; selectedIDs.removeAll(); selecting = false } label: { Image(systemName: "trash") }.disabled(visibleSelectedIDs.isEmpty).accessibilityLabel("Auswahl in Papierkorb")
            }
        }.font(.reference(15)).foregroundStyle(Theme.accent)
    }
    private var sidebar: some View {
        VStack(spacing: 0) {
            HStack {
                Spacer()
                Button {
                    if compactSidebarShown { compactSidebarShown = false } else { sidebarShown = false }
                } label: { sidebarToggleIcon.frame(width: 44, height: 44) }
                    .accessibilityLabel("Seitenleiste ausblenden")
            }.padding(.horizontal, 10).padding(.bottom, 10)
            sideButton("Dokumente", symbol: "folder.fill", selected: !favorites && !trash && librarySection == nil) { navigate() }
            sideButton("Favoriten", symbol: "bookmark", selected: favorites) { navigate(favorites: true) }
            sideButton("Geteilt", symbol: "person.2", selected: librarySection == "Geteilt") { navigate(section: "Geteilt") }
            sideButton("Marketplace", symbol: "storefront", selected: librarySection == "Marketplace") { navigate(section: "Marketplace") }
            Spacer()
        }.frame(maxHeight: .infinity)
    }
    private func sideButton(_ title: String, symbol: String, selected: Bool, action: @escaping () -> Void) -> some View {
        Button {
            compactSidebarShown = false
            action()
        } label: {
            HStack(spacing: 8.5) {
                if let asset = ["Dokumente": "documents", "Favoriten": "favorite", "Geteilt": "shared-documents", "Marketplace": "marketplace"][title] {
                    // The tint only reaches the system-symbol fallback; catalog art keeps its own colours.
                    sidebarIcon(title, asset: "tabbar/" + asset + (selected ? "-active" : ""), selected: selected)
                        .foregroundStyle(selected ? Self.sidebarTint(title) : Color.white)
                } else { Image(systemName: symbol).font(.system(size: 22, weight: .medium)).frame(width: 23) }
                Text(title).font(.reference(15, selected ? .medium : .regular)).referenceTracking(15, selected ? .medium : .regular); Spacer()
            }.padding(.horizontal, 17).frame(height: 48).foregroundStyle(.white).background(selected ? Theme.selectedRow : .clear, in: Capsule())
                // The selection pill and its coloured icon change at once; only the content fades.
                .animation(nil, value: selected)
        }.padding(.horizontal, 16)
            .accessibilityAddTraits(selected ? .isSelected : [])
    }
    /// Catalog art when available. The favourites stand-in adds the star that SF's bookmark lacks.
    private func sidebarIcon(_ title: String, asset: String, selected: Bool) -> some View {
        Group {
            if title == "Favoriten" && OriginalAssets.image(asset, in: OriginalAssets.icons) == nil {
                ZStack {
                    Image(systemName: selected ? "bookmark.fill" : "bookmark").font(.system(size: 20, weight: .light))
                    Image(systemName: "star.fill").font(.system(size: 8)).foregroundStyle(selected ? Color(referenceHex: "#F6CBD3") : Color.white).offset(y: -2.5)
                }.frame(width: 24, height: 24).accessibilityHidden(true)
            } else {
                OriginalIcon(name: asset, catalog: OriginalAssets.icons, size: 24, original: true)
            }
        }
    }
    private static func sidebarTint(_ title: String) -> Color {
        switch title {
        case "Dokumente": return Color(referenceHex: "#6DD9F2")
        case "Favoriten": return Color(referenceHex: "#EB513C")
        case "Geteilt": return Color(referenceHex: "#D4B7EA")
        default: return Color(referenceHex: "#C2B06D")
        }
    }
    private func navigate(favorites: Bool = false, trash: Bool = false, section: String? = nil) {
        relocate(.fade) {
            self.favorites = favorites; self.trash = trash; librarySection = section; folder = nil; filter = "Alle"; query = ""; searchShown = false; selecting = false; selectedIDs.removeAll(); activeMenu = nil
            restore = nil; titleCollapsed = false; openingID = nil
        }
    }
    private var locationKey: String { (folder ?? "root") + (trash ? "/trash" : "") + (favorites ? "/favorites" : "") + (librarySection ?? "") }
    /// The motion is set one turn before the location, so the leaving page already knows which way to go.
    private func relocate(_ next: LibraryPageMotion, _ apply: @escaping @MainActor () -> Void) {
        if let landingID { finishLanding(landingID) }
        pressedID = nil
        motion = next
        navigationGeneration += 1
        let generation = navigationGeneration
        DispatchQueue.main.async {
            MainActor.assumeIsolated {
                guard navigationGeneration == generation else { return }
                let animation = LibraryMotion.resolve(next == .fade ? LibraryMotion.section : LibraryMotion.push, reduceMotion: reduceMotion)
                withAnimation(animation) { apply() }
            }
        }
    }
    /// Folders push like Goodnotes; going back puts the grid where it was left.
    private func go(to target: String?, forward: Bool) {
        if forward, let target { rememberPosition(of: target) }
        if !forward { openingID = nil }
        let position: LibraryReturnPosition? = forward ? nil : returnPositions[target ?? "root"]
        relocate(forward ? .push : .back) {
            restore = position; titleCollapsed = false
            folder = target; favorites = false; query = ""; searchShown = false; activeMenu = nil; contextID = nil
        }
    }
    private func rememberPosition(of itemID: String) {
        let key: String = folder ?? "root"
        returnPositions[key] = nil
        guard !favorites, query.isEmpty,
              let cell = LibraryOpening.shared.frame("cell/" + itemID),
              let viewport = LibraryOpening.shared.frame("viewport") else { return }
        let anchor = LibraryMotion.restoreAnchor(itemTop: cell.minY - viewport.minY, itemHeight: cell.height, viewport: viewport.height)
        returnPositions[key] = LibraryReturnPosition(itemID: itemID, anchor: anchor)
    }
    private var canFly: Bool {
        LibraryMotion.canFly(listLayout: listLayout, reduceMotion: reduceMotion)
    }

    /// Hands the picture shown in the library to the root view, which grows it over the opening editor.
    private func prepareCover(bookID: String, page: NotebookPage?, sourceKey: String, cover: Bool) {
        guard !reduceMotion, !LibraryMotion.captureRun else { LibraryOpening.shared.forget(); return }
        let image: UIImage? = page.flatMap { NotebookThumbnail.lastShown(page: $0, directory: store.directory(bookID), cover: cover) }
        LibraryOpening.shared.begin(itemID: bookID, sourceKey: sourceKey, image: image, visible: LibraryOpening.shared.frame("viewport") ?? .zero)
    }
    /// A delayed layout or interrupted spring must never clear a newer folder.
    private func finishLanding(_ id: String) {
        guard landingID == id else { return }
        landingID = nil
        flight = nil
    }

    /// The new folder shrinks from the creation screen into its place in the grid.
    private func land(_ id: String, color: String, symbol: String?) {
        if let landingID { finishLanding(landingID) }
        guard canFly, let from = LibraryOpening.shared.frame("new-folder") else { return }
        landingID = id
        // The new cell is hidden while the folder flies to it, and must show even if the flight never runs.
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(1))
            finishLanding(id)
        }
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(80))
            guard landingID == id else { return }
            guard canFly, let to = LibraryMotion.coverSource(frame: LibraryOpening.shared.frame(id), visible: LibraryOpening.shared.frame("viewport") ?? .zero) else { finishLanding(id); return }
            flight = LibraryFolderFlight(id: id, color: color, symbol: symbol, from: from, to: to)
        }
    }
    private var newDocumentMenu: some View {
        NewDocumentPopover(
            notebook: { newPopover = false; PopoverSwitch.afterDismissal { notebookCreation = true } },
            whiteboard: { newPopover = false; PopoverSwitch.afterDismissal { whiteboardCreation = true } },
            importFile: { newPopover = false; PopoverSwitch.afterDismissal { importing = true } },
            quickNote: { newPopover = false; if let item = store.add(title: "Unbenannt", parent: folder) { store.open(item.id) } },
            scan: { newPopover = false; PopoverSwitch.afterDismissal { scanning = true } },
            image: { newPopover = false; PopoverSwitch.afterDismissal { choosingImage = true } },
            camera: { newPopover = false; PopoverSwitch.afterDismissal { takingPhoto = true } },
            folder: { newPopover = false; creatingFolder = true },
            textDocument: { newPopover = false; if let item = StudyDocuments.createTextDocument(store: store, parent: folder) { store.open(item.id) } },
            quickRecording: {
                newPopover = false
                let stamp = Date().formatted(.dateTime.day().month().hour().minute())
                if let item = store.add(title: "Schnellaufnahme " + stamp, parent: folder) { store.openRecorder = true; PopoverSwitch.afterDismissal { store.open(item.id) } }
            },
            flashcards: { newPopover = false; if let item = StudyDocuments.createFlashcards(store: store, parent: folder) { store.open(item.id) } },
            canScan: DocumentMediaPDF.canScan,
            canUseCamera: DocumentMediaPDF.canUseCamera
        )
    }
    /// One notebook opens right away; a backup ZIP, a folder or several files import as a library
    /// with their folder tree and stay in the current folder.
    private func importSelection(_ result: Result<[URL], Error>) async {
        let urls: [URL]
        do { urls = try result.get() } catch { store.error = error.localizedDescription; return }
        guard !urls.isEmpty else { return }
        importBusy = true; defer { importBusy = false; importProgress = nil }
        let libraries = urls.filter { LibraryImport.isFolder($0) || LibraryImport.isLibraryBackup($0) }
        if urls.count == 1, libraries.isEmpty, let url = urls.first {
            do { let item = try await NotebookArchive.importAsync(url, into: store, parent: folder); store.open(item.id) }
            catch { store.error = error.localizedDescription }
            return
        }
        var total = LibraryImport.Summary()
        importProgress = ImportProgress(fraction: 0, label: "")
        for (index, url) in urls.enumerated() {
            if libraries.contains(url) {
                let summary = await LibraryImport.importLibrary(url, into: store, parent: folder) { done, count, name in
                    let part = count == 0 ? 1 : Double(done) / Double(count)
                    importProgress = ImportProgress(fraction: (Double(index) + part) / Double(urls.count), label: name)
                }
                total.imported += summary.imported; total.folders += summary.folders; total.failed += summary.failed
            } else {
                importProgress = ImportProgress(fraction: Double(index) / Double(urls.count), label: url.lastPathComponent)
                do { _ = try await NotebookArchive.importAsync(url, into: store, parent: folder); total.imported += 1 }
                catch { total.failed.append("\(url.lastPathComponent): \(error.localizedDescription)") }
            }
        }
        if !total.failed.isEmpty {
            let list = total.failed.prefix(8).joined(separator: "\n") + (total.failed.count > 8 ? "\n… und \(total.failed.count - 8) weitere" : "")
            store.error = "\(total.imported) Notizbücher und \(total.folders) Ordner importiert. Nicht importiert:\n" + list
        }
    }
    private func importImages(_ images: [UIImage], title: String) async {
        guard !images.isEmpty else { return }
        importBusy = true; defer { importBusy = false }
        do {
            let url = try DocumentMediaPDF.write(images)
            defer { try? FileManager.default.removeItem(at: url) }
            var item = try await NotebookArchive.importAsync(url, into: store, parent: folder)
            item.title = title; store.update(item, deferred: true); store.open(item.id)
        } catch { store.error = error.localizedDescription }
    }
    private func open(_ item: LibraryItem) {
        pressedID = nil
        if selecting { if selectedIDs.contains(item.id) { selectedIDs.remove(item.id) } else { selectedIDs.insert(item.id) }; return }
        if trash { return }
        openingID = item.id
        if item.folder {
            go(to: item.id, forward: true)
            return
        }
        let targetPageIndex: Int?
        if !query.isEmpty {
            if let matchedPage = contentMatchPageIndices[item.id] {
                targetPageIndex = matchedPage
            } else {
                let needle = query.trimmingCharacters(in: .whitespacesAndNewlines)
                targetPageIndex = needle.isEmpty ? nil : item.pages.firstIndex {
                    $0.outlineTitle?.localizedCaseInsensitiveContains(needle) == true
                }
            }
        } else {
            targetPageIndex = nil
        }
        prepareCover(bookID: item.id, page: item.pages.first, sourceKey: listLayout ? "row/" + item.id : item.id, cover: listLayout || item.kind != .whiteboard)
        store.open(item.id, pageIndex: targetPageIndex)
    }
    private func itemCard(_ item: LibraryItem) -> some View {
        VStack(spacing: 0) {
            ZStack(alignment: .topTrailing) {
                Button { open(item) } label: {
                    // The padding proposes 134 pt to page previews; the whole cell opens the item.
                    cardArtwork(item)
                        .anchorPreference(key: CardArtworkBoundsKey.self, value: .bounds) { $0 }
                        .libraryFrame(item.id)
                        .padding(.horizontal, 6)
                        .frame(width: 146, height: 152, alignment: .bottom)
                        .contentShape(Rectangle())
                }
                .buttonStyle(LibraryCardPressStyle { down in setPressed(item.id, down) })
                // Above the open button, placed from the artwork's bounds so it sits on the artwork, not the cell.
                .overlayPreferenceValue(CardArtworkBoundsKey.self) { anchor in
                    GeometryReader { proxy in
                        if !selecting, let anchor { starButton(item, on: proxy[anchor]).transition(.opacity) }
                    }
                }
                if selecting { selectionButton(item).transition(LibraryMotion.transition(AnyTransition.scale(scale: 0.6).combined(with: .opacity))) }
            }.frame(width: 146, height: 152).frame(maxWidth: .infinity)
                .animation(LibraryMotion.animation(LibraryMotion.cross), value: selecting)
            cardTitle(item)
            if !query.isEmpty, let snippet = contentMatchSnippets[item.id] {
                Text(snippet).font(.reference(10)).foregroundStyle(Theme.accent).lineLimit(1).frame(maxWidth: 160)
            }
            Text(Theme.libraryDate.string(from: item.modified)).font(.reference(9.75, .regular, fallback: .system(size: 8.75))).foregroundStyle(Color(hex: "#8A8989")).lineLimit(1).frame(height: 10.5).padding(.top, 4)
        }
        .background(alignment: .top) { pressedCard(item) }
        .libraryFrame("cell/" + item.id)
        .opacity(landingID == item.id ? 0 : 1)
        .contextMenu { if !selecting { contextActions(item) } }
        .transition(LibraryMotion.transition(AnyTransition.scale(scale: 0.85).combined(with: .opacity)))
    }
    /// The title alone is centred on the cell; the chevron hangs 7 pt to its right.
    private func cardTitle(_ item: LibraryItem) -> some View {
        // The title and chevron share press feedback, but the arrow stays on the chevron.
        Button {
            if selecting { open(item) } else { contextID = item.id }
        } label: {
            Text(item.title).font(.reference(13.5)).lineLimit(2).lineSpacing(3.4).multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
                .frame(minHeight: 16.5, alignment: .top)
                .overlay(alignment: .trailing) {
                    if !selecting { optionsAnchor(item, card: true).offset(x: 24) }
                }
                .frame(maxWidth: 132)
                .padding(.horizontal, 24)
                .padding(.top, 20)
        }
        .accessibilityLabel(selecting ? item.title : "Optionen für \(item.title)")
        .accessibilityAddTraits(selecting && selectedIDs.contains(item.id) ? .isSelected : [])
    }
    @ViewBuilder private func cardArtwork(_ item: LibraryItem) -> some View {
        if item.folder {
            // 160.5 pt canvas makes the cover 144 pt wide; the layout box is the cover only.
            FolderArtwork(color: item.color, symbol: item.symbol).frame(width: 160.5, height: 140).frame(width: 144, height: 124, alignment: .top)
        } else if let page = item.pages.first {
            if item.kind == .whiteboard { WhiteboardArtwork(page: page, directory: store.directory(item.id), revision: thumbnailRevision).frame(width: 162, height: 122) }
            else { NotebookPreview(page: page, directory: store.directory(item.id), cover: true, revision: thumbnailRevision, stacked: item.pages.count > 1).compositingGroup().shadow(color: .black.opacity(0.32), radius: 5, y: 3) }
        }
    }
    private func starButton(_ item: LibraryItem, on artwork: CGRect) -> some View {
        Button { store.toggleFavorite(item.id) } label: {
            starGlyph(item).font(.system(size: 18)).shadow(color: .black.opacity(0.3), radius: 1, y: 1)
                .animation(LibraryMotion.animation(LibraryMotion.cross), value: item.favorite)
                .frame(width: 30, height: 30).contentShape(Rectangle())
        }
        // Star centre from the artwork's top right: folders 17 / 35, documents 20 / 17, whiteboards 22 / 20.5.
        .accessibilityLabel(item.favorite ? "Aus Favoriten entfernen" : "Zu Favoriten hinzufügen")
        .position(x: artwork.maxX - starInset(item).width, y: artwork.minY + starInset(item).height)
    }
    private func starInset(_ item: LibraryItem) -> CGSize {
        if item.folder { return CGSize(width: 17, height: 35) }
        if item.kind == .whiteboard { return CGSize(width: 22, height: 20.5) }
        return CGSize(width: 20, height: 17)
    }
    @ViewBuilder private func starGlyph(_ item: LibraryItem) -> some View {
        if item.favorite { Image(systemName: "star.fill").foregroundStyle(Color(referenceHex: "#C2513D")) }
        else if item.folder { Image(systemName: "star.fill").foregroundStyle(.white.opacity(0.6)) }
        else { Image(systemName: "star").foregroundStyle(Color(referenceHex: "#BDBDBD")) }
    }
    private func selectionButton(_ item: LibraryItem) -> some View {
        Button { open(item) } label: {
            Image(systemName: selectedIDs.contains(item.id) ? "checkmark.circle.fill" : "circle")
                .font(.system(size: 19))
                .foregroundStyle(Theme.accent)
                .contentTransition(reduceMotion ? .opacity : .symbolEffect(.replace))
                .animation(LibraryMotion.animation(LibraryMotion.cross), value: selectedIDs.contains(item.id))
                .frame(width: 30, height: 30)
        }
        .padding(.trailing, item.folder ? 10 : 12)
        .padding(.top, item.folder ? 39 : 5)
        .accessibilityLabel(selectedIDs.contains(item.id) ? "Auswahl aufheben" : "Auswählen")
    }
    private func setPressed(_ id: String, _ down: Bool) {
        if down { pressedID = id } else if pressedID == id { pressedID = nil }
    }
    /// Soft blue box behind the touched card; it stays while the card leaves with the pushed page.
    private func pressedCard(_ item: LibraryItem) -> some View {
        let lit: Bool = pressedID == item.id || openingID == item.id
        return RoundedRectangle(cornerRadius: 16).fill(Color(referenceHex: "#0D1720")).frame(width: 180, height: 248).offset(y: -20)
            .opacity(lit ? 1 : 0)
            .animation(LibraryMotion.animation(lit ? LibraryMotion.pressIn : LibraryMotion.pressOut), value: lit)
            .allowsHitTesting(false)
    }
    private func itemRow(_ item: LibraryItem) -> some View {
        let selected = selectedIDs.contains(item.id)
        let checkmark = selected ? "checkmark.circle.fill" : "circle"
        let star = item.favorite ? "star.fill" : "star"
        let starColor = item.favorite ? Color(referenceHex: "#C2513D") : Theme.secondary
        let selectionAction = selected ? "Auswahl aufheben" : "Auswählen"
        let favoriteAction = item.favorite ? "Aus Favoriten entfernen" : "Zu Favoriten hinzufügen"
        return HStack(spacing: 4) {
            Button { open(item) } label: {
                HStack(spacing: SurfaceStyle.gap) {
                    if item.folder {
                        FolderArtwork(color: item.color, symbol: item.symbol)
                            .frame(width: 42, height: 37).offset(y: 2)
                    } else if let page = item.pages.first {
                        NotebookPreview(page: page, directory: store.directory(item.id), cover: true, revision: thumbnailRevision, width: 96)
                            .frame(width: 38, height: 50)
                            .libraryFrame("row/" + item.id)
                    } else {
                        Image(systemName: item.kind == .whiteboard ? "rectangle.on.rectangle" : "book.closed.fill")
                            .font(.system(size: 26)).foregroundStyle(Color(hex: item.color))
                            .frame(width: 42, height: 37)
                    }
                    VStack(alignment: .leading, spacing: 4) {
                        Text(item.title).font(.reference(15, .medium)).lineLimit(2)
                        if !query.isEmpty, let snippet = contentMatchSnippets[item.id] {
                            Text(snippet).font(.reference(12)).foregroundStyle(Theme.accent).lineLimit(1)
                        }
                        Text(Theme.libraryDate.string(from: item.modified))
                            .font(.reference(12)).foregroundStyle(Theme.secondary)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.vertical, 14)
            }
            .accessibilityAddTraits(selecting && selected ? .isSelected : [])
            Button {
                if selecting { open(item) } else { store.toggleFavorite(item.id) }
            } label: {
                Image(systemName: selecting ? checkmark : star)
                    .font(.system(size: 18))
                    .foregroundStyle(selecting ? Theme.accent : starColor)
                    .contentTransition(.opacity)
                    .frame(width: 44, height: 44)
                    .animation(LibraryMotion.animation(LibraryMotion.cross), value: selecting ? selected : item.favorite)
            }
            .accessibilityLabel(selecting ? selectionAction : favoriteAction)
            if !selecting {
                Button { contextID = item.id } label: {
                    optionsAnchor(item, card: false).frame(width: 44, height: 44)
                }
                .accessibilityLabel("Optionen für \(item.title)")
                .transition(.opacity)
            }
        }
        .animation(LibraryMotion.animation(LibraryMotion.cross), value: selecting)
        .contextMenu { if !selecting { contextActions(item) } }
    }
    @ViewBuilder private func chevronLabel(card: Bool) -> some View {
        if card {
            Image(systemName: "chevron.down").resizable().fontWeight(.semibold).foregroundStyle(Color(referenceHex: "#454444"))
                .frame(width: 6, height: 4).frame(width: 28, height: 36).contentShape(Rectangle())
        } else {
            Image(systemName: "chevron.down").font(.system(size: 10, weight: .semibold)).foregroundStyle(Theme.secondary).frame(width: 24, height: 32)
        }
    }
    private func optionsAnchor(_ item: LibraryItem, card: Bool) -> some View {
        chevronLabel(card: card)
            .goodnotesPopover(isPresented: Binding(get: { contextID == item.id }, set: { if !$0 && contextID == item.id { contextID = nil } }), arrowEdge: .top) {
                FolderMenuPopover(item: item, store: store) { show in itemOptions(item, show: show) }
            }
    }
    private func itemOptions(_ item: LibraryItem, show: @escaping (FolderMenuPage) -> Void) -> some View {
        VStack(spacing: 12) {
            if trash {
                HStack {
                    Text(item.title)
                        .font(.reference(16, .semibold))
                        .foregroundStyle(.white)
                        .lineLimit(1)
                    Spacer(minLength: 0)
                }
                .padding(.horizontal, 16)
                .frame(height: 46)
                .background(Theme.card, in: RoundedRectangle(cornerRadius: 20))

                VStack(spacing: 0) {
                    menuRow("Wiederherstellen", symbol: "arrow.uturn.backward") { store.restore(item.id); contextID = nil }
                    contextDivider
                    menuRow("Endgültig löschen", symbol: "trash.slash", destructive: true) { contextID = nil; PopoverSwitch.afterDismissal { pendingPermanentDelete = item } }
                }
                .background(Theme.card, in: RoundedRectangle(cornerRadius: 20))
            } else {
                Button {
                    editItem = item
                    title = item.title
                    contextID = nil
                    PopoverSwitch.afterDismissal { renaming = true }
                } label: {
                    HStack {
                        Text(item.title)
                            .font(.reference(16, .semibold))
                            .foregroundStyle(.white)
                            .lineLimit(1)
                        Spacer(minLength: 0)
                    }
                    .padding(.horizontal, 16)
                    .frame(height: 46)
                    .background(Theme.card, in: RoundedRectangle(cornerRadius: 20))
                    .contentShape(RoundedRectangle(cornerRadius: 20))
                }
                .buttonStyle(.solidPlain)
                .accessibilityLabel("Umbenennen: \(item.title)")

                if item.folder {
                    VStack(spacing: 0) {
                        menuRow("Farbe anpassen", symbol: "paintpalette") { show(.color) }
                        contextDivider
                        menuRow("Symbol festlegen", symbol: "face.smiling") { show(.symbol) }
                    }
                    .background(Theme.card, in: RoundedRectangle(cornerRadius: 20))
                }

                VStack(spacing: 0) {
                    menuRow(item.favorite ? "Aus Favoriten entfernen" : "Zu Favoriten", symbol: item.favorite ? "star.slash" : "star") {
                        store.toggleFavorite(item.id)
                        contextID = nil
                    }
                    contextDivider
                    if !item.folder {
                        menuRow("Umbenennen", symbol: "pencil") {
                            editItem = item
                            title = item.title
                            contextID = nil
                            PopoverSwitch.afterDismissal { renaming = true }
                        }
                        contextDivider
                        menuRow("Duplizieren", symbol: "doc.on.doc") {
                            _ = store.duplicate(item.id)
                            thumbnailRevision += 1
                            contextID = nil
                        }
                        contextDivider
                    }
                    menuRow("Bewegen", symbol: "arrow.right.square") { contextID = nil; PopoverSwitch.afterDismissal { edit(item, action: .move) } }
                    contextDivider
                    if item.folder {
                        menuRow("In neuem Fenster öffnen", symbol: "rectangle.split.2x1") {
                            contextID = nil
                            FolderWindowLauncher.openInNewWindow(folderID: item.id, title: item.title)
                        }
                        contextDivider
                    }
                    menuRow("Exportieren", symbol: "arrow.up.doc") {
                        contextID = nil
                        PopoverSwitch.afterDismissal { exportRequest = ExportRequest(bookIDs: [item.id]) }
                    }
                    contextDivider
                    menuRow("In den Papierkorb", symbol: "trash", destructive: true) {
                        store.trash(item.id)
                        contextID = nil
                    }
                }
                .background(Theme.card, in: RoundedRectangle(cornerRadius: 20))
            }
        }
        .padding(12)
        .frame(width: 284)
        .foregroundStyle(.white)
        .background(Theme.surface)
        .paintsPopover(Theme.surface)
    }
    private var contextDivider: some View {
        Rectangle()
            .fill(Theme.divider)
            .frame(height: 0.5)
            .padding(.horizontal, 16)
    }
    private func menuRow(_ label: String, symbol: String, destructive: Bool = false, action: @escaping () -> Void) -> some View {
        let foreground = destructive ? Theme.destructive : Color.white
        return Button(action: action) {
            HStack(spacing: 14) {
                Image(systemName: symbol)
                    .font(.system(size: 19, weight: .regular))
                    .foregroundStyle(foreground)
                    .frame(width: 24, alignment: .center)
                Text(label)
                    .font(.reference(15.5))
                    .foregroundStyle(foreground)
                    .lineLimit(1)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 16)
            .frame(height: 50)
            .contentShape(Rectangle())
        }
        .buttonStyle(.solidPlain)
    }
    @ViewBuilder private func contextActions(_ item: LibraryItem) -> some View {
        if trash {
            Button("Wiederherstellen", systemImage: "arrow.uturn.backward") { store.restore(item.id) }
            Button("Endgültig löschen", systemImage: "trash.slash", role: .destructive) { pendingPermanentDelete = item }
        }
        else {
            if item.folder { Button("Farbe anpassen", systemImage: "paintpalette") { edit(item, action: .color) }; Button("Symbol festlegen", systemImage: "star.square") { edit(item, action: .symbol) } }
            Button(item.favorite ? "Aus Favoriten entfernen" : "Zu Favoriten", systemImage: item.favorite ? "star.slash" : "star") { store.toggleFavorite(item.id) }
            Button("Umbenennen", systemImage: "pencil") { editItem = item; title = item.title; renaming = true }
            if !item.folder { Button("Duplizieren", systemImage: "doc.on.doc") { _ = store.duplicate(item.id); thumbnailRevision += 1 } }
            Button("Bewegen", systemImage: "folder") { edit(item, action: .move) }
            Button("Exportieren", systemImage: "square.and.arrow.up") { exportRequest = ExportRequest(bookIDs: [item.id]) }
            Button("In Papierkorb", systemImage: "trash", role: .destructive) { store.trash(item.id) }
        }
    }
    private func edit(_ item: LibraryItem, action: LibraryEdit) { editItem = item; contextID = nil; editing = action }
    @ViewBuilder private var emptyState: some View {
        if librarySection == "Geteilt" {
            LibraryEmptyState(kind: .shared, title: "Möchtest du ein Dokument teilen?", detail: "Tippe bei einem Dokument auf Teilen, um gemeinsam daran zu arbeiten.")
        } else if favorites {
            LibraryEmptyState(kind: .favorites, title: "Bessere Übersicht mit Favoriten", detail: "Markiere wichtige Dokumente und Ordner mit einem Stern.")
        } else if trash {
            LibraryEmptyState(kind: .trash, title: "Papierkorb ist leer", detail: "Gelöschte Dokumente und Ordner werden hier angezeigt.")
        } else if !query.isEmpty {
            LibraryEmptyState(kind: .search, title: "Keine Ergebnisse", detail: "Keine Dokumente für diese Suche.")
        } else if folder != nil {
            LibraryEmptyState(kind: .folder, title: "Dieser Ordner ist leer", detail: "Erstelle ein neues Dokument oder verschiebe vorhandene Dokumente hierher.")
        } else {
            LibraryEmptyState(kind: .documents, title: "Noch keine Dokumente", detail: "Tippe auf Neu, um dein erstes Dokument zu erstellen.")
        }
    }
    private func colorChoices(selected: String, action: @escaping (String) -> Void) -> some View {
        FolderColorGrid(selected: selected, action: action)
    }
    private func scheduleContentSearch(for text: String) {
        contentSearchTask?.cancel()
        contentMatchSnippets = [:]
        contentMatchPageIndices = [:]
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.count >= 2 else { return }
        let itemsSnapshot = store.items.filter { !$0.folder && !store.isTrashed($0.id) }
        let root = store.root
        contentSearchTask = Task {
            try? await Task.sleep(nanoseconds: 150_000_000)
            guard !Task.isCancelled else { return }
            let found = await Task.detached(priority: .utility) { () -> (snippets: [String: String], pageIndices: [String: Int]) in
                var snippets: [String: String] = [:]
                var pageIndices: [String: Int] = [:]
                let fm = FileManager.default
                let decoder = JSONDecoder()
                for item in itemsSnapshot {
                    if Task.isCancelled { break }
                    let directory = root.appendingPathComponent(item.id, isDirectory: true)
                    var pdfCache: [String: PDFDocument] = [:]
                    pageLoop: for (index, page) in item.pages.enumerated() {
                        if Task.isCancelled { break }
                        if let outline = page.outlineTitle, outline.localizedCaseInsensitiveContains(trimmed) {
                            snippets[item.id] = "S. \(index + 1) · \(LibraryOperations.excerpt(in: outline, matching: trimmed))"
                            pageIndices[item.id] = index
                            break pageLoop
                        }
                        let textURL = directory.appendingPathComponent(page.id + ".texts.json")
                        if fm.fileExists(atPath: textURL.path),
                           let data = try? Data(contentsOf: textURL),
                           let boxes = try? decoder.decode([TextBox].self, from: data) {
                            for box in boxes where box.text.localizedCaseInsensitiveContains(trimmed) {
                                snippets[item.id] = "S. \(index + 1) · \(LibraryOperations.excerpt(in: box.text, matching: trimmed))"
                                pageIndices[item.id] = index
                                break pageLoop
                            }
                        }
                        if let pdfName = page.pdf {
                            if pdfCache[pdfName] == nil {
                                pdfCache[pdfName] = PDFDocument(url: directory.appendingPathComponent(pdfName))
                            }
                            if let pdfText = pdfCache[pdfName]?.page(at: page.pdfPage)?.string,
                               pdfText.localizedCaseInsensitiveContains(trimmed) {
                                snippets[item.id] = "S. \(index + 1) · \(LibraryOperations.excerpt(in: pdfText, matching: trimmed))"
                                pageIndices[item.id] = index
                                break pageLoop
                            }
                        }
                    }
                }
                return (snippets, pageIndices)
            }.value
            if !Task.isCancelled {
                contentMatchSnippets = found.snippets
                contentMatchPageIndices = found.pageIndices
            }
        }
    }
    @ViewBuilder
    private func editSheet(_ action: LibraryEdit) -> some View {
        if action == .batchMove {
            LibraryMoveSheet(
                store: store,
                item: nil,
                selectedIDs: visibleSelectedIDs,
                thumbnailRevision: thumbnailRevision,
                onCancel: { editing = nil },
                onMove: { destination in
                    store.move(Array(visibleSelectedIDs), into: destination)
                    selectedIDs.removeAll()
                    selecting = false
                    editing = nil
                }
            )
        } else if action == .move, let item = editItem {
            LibraryMoveSheet(
                store: store,
                item: item,
                selectedIDs: [item.id],
                thumbnailRevision: thumbnailRevision,
                onCancel: { editing = nil },
                onMove: { destination in
                    store.move(item.id, into: destination)
                    editing = nil
                }
            )
        } else {
            NavigationStack {
                Form {
                    if let item = editItem {
                        if action == .color { colorChoices(selected: item.color) { c in var updated = item; updated.color = c; store.update(updated, deferred: true); editing = nil } }
                        if action == .symbol {
                            LazyVGrid(columns: [GridItem(.adaptive(minimum: 48))], spacing: 18) {
                                ForEach(["folder", "star", "leaf", "flask", "book", "globe", "clock", "paintpalette", "function", "atom", "graduationcap", "heart"], id: \.self) { symbol in Button { var updated = item; updated.symbol = symbol == "folder" ? nil : symbol; store.update(updated, deferred: true); editing = nil } label: { Image(systemName: symbol).font(.system(size: 25)).frame(width: 44, height: 44).foregroundStyle(Theme.accent) } }
                            }
                        }
                    }
                }.goodnotesSheet().navigationTitle(action.rawValue).navigationBarTitleDisplayMode(.inline).toolbar { ToolbarItem(placement: .cancellationAction) { Button("Abbrechen") { editing = nil } } }
            }.presentationDetents([.medium]).preferredColorScheme(.dark)
        }
    }
}

@MainActor private struct LibraryMoveSheet: View {
    @ObservedObject var store: LibraryStore
    let item: LibraryItem?
    let selectedIDs: Set<String>
    let thumbnailRevision: Int
    let onCancel: () -> Void
    let onMove: (String?) -> Void

    @State private var searchQuery = ""

    private struct Destination: Identifiable {
        let id: String
        let folderID: String?
        let title: String
    }

    private var currentParentID: String? {
        if let item { return item.parent }
        let parents = Set(selectedIDs.compactMap { store.item($0) }.map(\.parent))
        return parents.count == 1 ? parents.first ?? nil : nil
    }

    private var hasUniformParent: Bool {
        if item != nil { return true }
        let items = selectedIDs.compactMap { store.item($0) }
        guard !items.isEmpty else { return false }
        return Set(items.map(\.parent)).count == 1
    }

    private var currentLocationLabel: String {
        if let item {
            let path = LibraryOperations.folderPathLabel(for: item.parent, lookup: { store.item($0) })
            return path.isEmpty ? "Dokumente" : path
        }
        if hasUniformParent {
            let path = LibraryOperations.folderPathLabel(for: currentParentID, lookup: { store.item($0) })
            return path.isEmpty ? "Dokumente" : path
        }
        return "Mehrere Speicherorte"
    }

    private var destinations: [Destination] {
        let validFolders = LibraryOperations.validMoveDestinations(for: selectedIDs, in: store.items, isTrashed: { store.isTrashed($0) })
        var list = [Destination(id: "__root__", folderID: nil, title: "Dokumente")]
        for target in validFolders {
            let path = LibraryOperations.folderPathLabel(for: target.id, lookup: { store.item($0) })
            list.append(Destination(id: target.id, folderID: target.id, title: path.isEmpty ? target.title : path))
        }
        let trimmed = searchQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return list }
        return list.filter { $0.title.localizedCaseInsensitiveContains(trimmed) }
    }

    var body: some View {
        VStack(spacing: 0) {
            ZStack {
                Text("Speicherort wählen")
                    .font(.reference(17, .semibold))
                    .foregroundStyle(.white)
                HStack {
                    Button(action: onCancel) {
                        Image(systemName: "xmark")
                            .font(.system(size: 17, weight: .medium))
                            .foregroundStyle(.white)
                            .frame(width: 44, height: 44)
                            .background(Theme.card, in: Circle())
                            .overlay {
                                Circle().stroke(.white.opacity(0.14), lineWidth: 0.75)
                            }
                    }
                    .buttonStyle(.solidPlain)
                    .accessibilityLabel("Abbrechen")
                    Spacer()
                }
            }
            .padding(.horizontal, 16)
            .padding(.top, 16)
            .padding(.bottom, 12)

            HStack(spacing: 16) {
                itemPreview
                VStack(alignment: .leading, spacing: 3) {
                    Text(item?.title ?? "\(selectedIDs.count) Elemente")
                        .font(.reference(16, .semibold))
                        .foregroundStyle(.white)
                        .lineLimit(2)
                    Text(currentLocationLabel)
                        .font(.reference(13))
                        .foregroundStyle(Color(hex: "#8E8E93"))
                        .lineLimit(1)
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 18)
            .padding(.vertical, 8)

            HStack(spacing: 10) {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 16, weight: .regular))
                    .foregroundStyle(Color(hex: "#8E8E93"))
                TextField("", text: $searchQuery, prompt: Text("Suchen").foregroundStyle(Color(hex: "#8E8E93")))
                    .textFieldStyle(.plain)
                    .font(.reference(16))
                    .foregroundStyle(.white)
                    .autocorrectionDisabled()
                if !searchQuery.isEmpty {
                    Button { searchQuery = "" } label: {
                        Image(systemName: "xmark.circle.fill")
                            .font(.system(size: 16))
                            .foregroundStyle(Color(hex: "#D1D1D6"))
                    }
                    .buttonStyle(.solidPlain)
                    .accessibilityLabel("Suche löschen")
                }
            }
            .padding(.horizontal, 14)
            .frame(height: 42)
            .background(Color(hex: "#252528"), in: Capsule())
            .overlay {
                Capsule().stroke(.white.opacity(0.1), lineWidth: 0.75)
            }
            .padding(.horizontal, 16)
            .padding(.top, 10)
            .padding(.bottom, 14)

            ScrollView {
                LazyVStack(spacing: 8) {
                    if destinations.isEmpty {
                        Text("Keine Ordner gefunden")
                            .font(.reference(15))
                            .foregroundStyle(Color(hex: "#8E8E93"))
                            .frame(maxWidth: .infinity)
                            .padding(.top, 32)
                    } else {
                        ForEach(destinations) { destination in
                            let isCurrent = hasUniformParent && destination.folderID == currentParentID
                            Button {
                                onMove(destination.folderID)
                            } label: {
                                HStack(spacing: 12) {
                                    Image(systemName: "folder.fill")
                                        .font(.system(size: 19))
                                        .foregroundStyle(Color(hex: "#3DA6FF"))
                                        .frame(width: 24, alignment: .center)
                                    Text(destination.title)
                                        .font(.reference(16))
                                        .foregroundStyle(.white)
                                        .lineLimit(1)
                                    Spacer(minLength: 0)
                                    if isCurrent {
                                        Image(systemName: "checkmark")
                                            .font(.system(size: 16, weight: .semibold))
                                            .foregroundStyle(Color(hex: "#3DA6FF"))
                                    }
                                }
                                .padding(.horizontal, 16)
                                .frame(height: 50)
                                .background(Theme.card, in: RoundedRectangle(cornerRadius: 16))
                                .contentShape(RoundedRectangle(cornerRadius: 16))
                            }
                            .buttonStyle(.solidPlain)
                        }
                    }
                }
                .padding(.horizontal, 16)
                .padding(.bottom, 20)
                .animation(LibraryMotion.animation(LibraryMotion.reflow), value: destinations.map(\.id))
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Theme.surface.ignoresSafeArea())
        .presentationBackground(Theme.surface)
        .preferredColorScheme(.dark)
    }

    @ViewBuilder
    private var itemPreview: some View {
        if let item {
            if item.folder {
                FolderArtwork(color: item.color, symbol: item.symbol)
                    .frame(width: 64, height: 54)
            } else if let page = item.pages.first {
                if item.kind == .whiteboard {
                    WhiteboardArtwork(page: page, directory: store.directory(item.id), revision: thumbnailRevision)
                        .frame(width: 64, height: 48)
                } else {
                    NotebookPreview(page: page, directory: store.directory(item.id), cover: true, revision: thumbnailRevision)
                        .frame(width: 48, height: 56)
                }
            } else {
                Image(systemName: "doc.fill")
                    .font(.system(size: 30))
                    .foregroundStyle(Color(hex: "#3DA6FF"))
                    .frame(width: 56, height: 54)
            }
        } else {
            FolderArtwork(color: Theme.folders[0], symbol: nil)
                .frame(width: 64, height: 54)
        }
    }
}

/// Where the grid was scrolled when a folder was opened.
private struct LibraryReturnPosition: Equatable { let itemID: String; let anchor: CGFloat }
/// What the grid shows and how; a change makes items glide or fade into their new places.
private struct LibraryArrangement: Equatable { let ids: [String]; let list: Bool }

private struct CardArtworkBoundsKey: PreferenceKey {
    static let defaultValue: Anchor<CGRect>? = nil
    static func reduce(value: inout Anchor<CGRect>?, nextValue: () -> Anchor<CGRect>?) { value = value ?? nextValue() }
}

/// Library cards show their press as a box behind card and title instead of dimming the artwork.
private struct LibraryCardPressStyle: ButtonStyle {
    let pressed: (Bool) -> Void
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .contentShape(Rectangle())
            .onChange(of: configuration.isPressed) { _, down in pressed(down) }
    }
}

private struct LibraryEmptyState: View {
    enum Kind { case documents, folder, favorites, shared, trash, search }
    let kind: Kind
    let title: String
    let detail: String
    private var symbol: String {
        switch kind {
        case .documents: return "doc.text"
        case .folder: return "shippingbox.fill"
        case .favorites: return "star.fill"
        case .shared: return "puzzlepiece.extension.fill"
        case .trash: return "trash"
        case .search: return "doc.text.magnifyingglass"
        }
    }
    private var color: Color {
        switch kind {
        case .folder: return Color(hex: "#B66A3C")
        case .favorites: return Color(hex: "#E3B847")
        case .shared: return Color(hex: "#9A4D8F")
        default: return Color(hex: "#A3B7DF")
        }
    }
    var body: some View {
        VStack(spacing: 0) {
            Image(systemName: symbol).font(.system(size: 72, weight: .light)).foregroundStyle(color)
                .frame(height: 104).symbolRenderingMode(.hierarchical)
            Text(title).font(.reference(15, .semibold)).padding(.top, 18)
            Text(detail).font(.reference(12)).foregroundStyle(Theme.secondary).multilineTextAlignment(.center).frame(maxWidth: 310).padding(.top, 8)
        }.frame(maxWidth: .infinity)
    }
}
private enum LibraryEdit: String, Identifiable { case color = "Farbe anpassen", symbol = "Symbol festlegen", move = "Bewegen", batchMove = "Auswahl bewegen"; var id: String { rawValue } }
