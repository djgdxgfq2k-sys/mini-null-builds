import SwiftUI
import PDFKit
import Combine

@MainActor struct EditorView: View {
    @EnvironmentObject private var store: LibraryStore
    @Environment(\.openWindow) private var openWindow
    let bookID: String
    /// Set when this editor lives in its own window (opened with "In neuem Fenster öffnen").
    var separateWindow = false
    var initialPageID: String? = nil
    /// Test hook: opens and closes the page drawer as the toolbar buttons do.
    var sidebarRequests: AnyPublisher<EditorPanel?, Never> = Empty<EditorPanel?, Never>().eraseToAnyPublisher()
    /// Held without observing: see `EditorModels`.
    @StateObject private var models = EditorModels()
    @State private var settings: ToolSettings
    @State private var useWritingProfile: Bool
    @AppStorage private var paperAppearance: PaperAppearance
    @State private var showingHistory = false
    @State private var showingStudio = false
    @State private var linkArea: CGRect?
    @State private var show_tagEditor = false
    @State private var show_reference = false
    @State private var searchingTools = false
    @State private var show_sharedRooms = false
    @State private var showingLinks = false
    @State private var showingLayers = false
    @AppStorage("nullmini.editor.showLayers") private var showLayers = true
    @State private var showingDesk = false
    @State private var capturedOpening = false
    @Environment(\.scenePhase) private var editorScenePhase
    @State private var toolPopover: EditorTool?
    @State private var pageIndex = 0
    @State private var panel: EditorPanel?
    @StateObject private var zoom = ZoomState()
    @ObservedObject private var goodnotesSettings = GoodnotesSettingsStore.shared
    @AppStorage("nullmini.editor.showPageNumber") private var showPageNumber = true
    @AppStorage("nullmini.editor.toolbarPosition") private var toolbarPositionRaw = EditorToolbarPosition.top.rawValue
    @AppStorage("nullmini.editor.undoRedoPosition") private var undoRedoPositionRaw = EditorUndoRedoPosition.leading.rawValue
    @State private var studying = false
    @State private var sidebar: EditorPanel?
    /// What is on screen of `sidebar`, which may still be sliding.
    @State private var sidebarSlide = SidebarSlide(nil)
    @State private var drawerLayout = PageDrawerLayout()
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var assistantDrawerOpen = false
    @State private var customizingToolbar = false
    @State private var moreTools = false
    @State private var training = false
    @State private var addingPage = false
    @State private var sharing = false
    @State private var moreDocument = false
    @State private var shareURL: URL?
    @State private var query = ""
    @State private var searchResults: [(Int,String)] = []
    @State private var searchTask: Task<Void, Never>?
    @State private var initializedPage = false
    @State private var renaming = false
    @State private var newTitle = ""
    @State private var actionPageID: String?
    @State private var outlineEditing = false
    @State private var outlineName = ""
    @State private var movingPage = false
    @State private var movePosition = 0
    @State private var moveTargetBookID = ""
    @State private var changingTemplate = false
    @State private var exportRequest: ExportRequest?
    @State private var presenting = false
    @State private var destructivePageAction: PageMenuAction?
    @State private var pageMedia: PageMediaRequest?
    @State private var pencilHistory = PencilToolHistory()
    @State private var pencilPalette: PencilPalette?
    @State private var pencilAnchor: CGPoint?
    /// Tells the third row to close the popovers it owns.
    @State private var popoverEpoch = 0
    /// The third row, put away by tapping its tool again. View state only; another tool brings it back.
    @State private var rowHidden = false
    @State private var editingShape = false
    /// A popover waiting for the previous one to leave the screen.
    @StateObject private var presentations = EditorPresentationQueue()
    @State private var accessories = false
    /// Row 3 popovers that can also be opened from outside.
    @State private var inkOptions = false
    @State private var eraserOptions = false
    @State private var startOptionsHandled = false
    /// A capture seeds its own tool state, which must never reach the saved settings.
    private let isCapture: Bool
    private let startOptionsOpen: Bool
    init(bookID: String, separateWindow: Bool = false, initialPageID: String? = nil, startReadOnly: Bool = false, startTool: EditorTool? = nil, startOptionsOpen: Bool = false, startSidebar: EditorPanel? = nil) {
        self.bookID = bookID; self.separateWindow = separateWindow; self.initialPageID = initialPageID
        _pageIndex = State(initialValue: max(0, UserDefaults.standard.integer(forKey: "nullmini.lastPage." + bookID)))
        isCapture = startReadOnly || startTool != nil || startOptionsOpen
        self.startOptionsOpen = startOptionsOpen
        // Capture hook: the sidebar is there from the first frame. It is view state only and never saved.
        _sidebar = State(initialValue: startSidebar)
        _sidebarSlide = State(initialValue: SidebarSlide(startSidebar))
        _paperAppearance = AppStorage(wrappedValue: PaperAppearance.original, PaperAppearance.key(bookID))
        _useWritingProfile = State(initialValue: ToolSettingsStore.usesProfile(bookID))
        _settings = State(initialValue: ToolSettingsStore.load(for: bookID))
        // Only the reference captures seed a state; the store itself always loads writable.
        if startReadOnly || startTool != nil {
            var seeded: ToolSettings = ToolSettingsStore.load()
            if let startTool { seeded.tool = startTool }
            seeded.readOnly = startReadOnly
            _settings = State(initialValue: seeded)
        }
    }
    private func refreshProfileMode() {
        let enabled = ToolSettingsStore.usesProfile(bookID)
        guard useWritingProfile != enabled else { return }
        useWritingProfile = enabled
        settings.applyWriting(from: ToolSettingsStore.load(for: bookID))
    }

    private var profileBinding: Binding<Bool> {
        Binding(get: { useWritingProfile }, set: { enabled in
            useWritingProfile = enabled
            ToolSettingsStore.setProfile(enabled ? settings : nil, for: bookID)
            if !enabled { settings.applyWriting(from: ToolSettingsStore.load()) }
        })
    }

    private var commands: CanvasCommands { models.commands }
    private var companion: CompanionController { models.companion }
    private var studyTimer: StudyTimer { models.studyTimer }
    /// Row 1: tab strip. Row 2: toolbar and the active tab that runs into it, darker while read-only.
    private var barColor: Color { settings.readOnly ? EditorColors.readOnlyRow : EditorColors.row2 }
    private var item: LibraryItem? { store.item(bookID) }
    private var isInfiniteWhiteboard: Bool { item?.isInfiniteWhiteboard == true }
    private var studyAction: (() -> Void)? { item?.kind == .flashcards ? { moreDocument = false; commands.flush(); PopoverSwitch.afterDismissal { studying = true } } : nil }
    private var page: NotebookPage? { guard let pages = item?.pages, pages.indices.contains(pageIndex) else { return nil }; return pages[pageIndex] }
    private var toolbarPosition: EditorToolbarPosition { EditorToolbarPosition(rawValue: toolbarPositionRaw) ?? .top }
    private var undoRedoPosition: EditorUndoRedoPosition { EditorUndoRedoPosition(rawValue: undoRedoPositionRaw) ?? .leading }
    private var toolbarAtBottom: Bool { toolbarPosition == .bottom }
    private var toolbarPopoverEdge: Edge { toolbarAtBottom ? .bottom : .top }
    private var popoverOpen: Bool { toolPopover != nil || moreTools || accessories || inkOptions || eraserOptions || addingPage || sharing || moreDocument || pencilPalette != nil }
    private func dismissAllPopovers() {
        pencilPalette = nil
        dismissToolbarPopovers()
    }
    /// Everything but the Pencil palette, which stays open while it switches tools.
    private func dismissToolbarPopovers() {
        presentations.cancel()
        toolPopover = nil
        moreTools = false
        accessories = false
        inkOptions = false
        eraserOptions = false
        addingPage = false
        sharing = false
        moreDocument = false
        popoverEpoch &+= 1
    }
    /// UIKit drops a presentation made while another popover is still on screen, which would leave a flag set
    /// with nothing shown. So close first and wait until it is gone.
    private func openPopover(_ open: @escaping () -> Void) {
        let wait = popoverOpen || PopoverPassthrough.isPresenting
        dismissAllPopovers()
        guard wait else { open(); return }
        // The old popover goes at once, as in the original; only the new one grows.
        GoodnotesPopoverHost.dismissAllImmediately()
        presentations.replace(busy: { PopoverPassthrough.isPresenting || GoodnotesPopoverHost.isAnyOnScreen }, present: open)
    }
    private func togglePopover(_ isOpen: Bool, open: @escaping () -> Void) {
        if isOpen { dismissAllPopovers() } else { openPopover(open) }
    }
    private func syncIdleTimer(active: Bool = true) {
        #if os(iOS)
        UIApplication.shared.isIdleTimerDisabled = active ? !goodnotesSettings.state.autoLockEnabled : false
        #endif
    }
    private func syncScrollDirectionFromSettings() {
        let horizontal = goodnotesSettings.state.scrollingDirection == .horizontal
        if settings.horizontalPaging != horizontal {
            settings.horizontalPaging = horizontal
        }
    }
    // Split in two so the type checker can handle the long modifier chain.
    var body: some View {
        mainBody
            .statusBarHidden(!goodnotesSettings.state.statusBarVisible)
            .onChange(of: pageIndex) { _, index in UserDefaults.standard.set(index, forKey: "nullmini.lastPage." + bookID); companion.pageChanged(to: index); models.pageIndicator.poke() }
            .onChange(of: item?.pages.count) { _, count in pageIndex = min(pageIndex, max(0, (count ?? 1) - 1)) }
            .onChange(of: item?.pages.map(\.id)) { _, _ in searchTask?.cancel(); searchResults = [] }
            .onChange(of: query) { _, _ in searchTask?.cancel(); searchResults = [] }
            .onChange(of: goodnotesSettings.state.autoLockEnabled) { _, _ in syncIdleTimer() }
            .onChange(of: goodnotesSettings.state.scrollingDirection) { _, _ in syncScrollDirectionFromSettings() }
            .onChange(of: settings.horizontalPaging) { _, horizontal in
                let desired: DocumentScrollDirection = horizontal ? .horizontal : .vertical
                if goodnotesSettings.state.scrollingDirection != desired {
                    goodnotesSettings.state.scrollingDirection = desired
                }
            }
            .onAppear {
                let store = self.store, bookID = self.bookID
                if !isInfiniteWhiteboard {
                    companion.appendAnswerPage = { [weak store] paper in
                        guard let store, var book = store.item(bookID), !book.isInfiniteWhiteboard else { return nil }
                        let page = NotebookPage(paper: paper)
                        book.pages.append(page)
                        book.modified = Date()
                        store.update(book, deferred: true)
                        return store.item(bookID)?.pages.last?.id == page.id ? page.id : nil
                    }
                }
                companion.attach(commands: commands, pageIndex: pageIndex) { [weak store] in
                    guard let store, let pages = store.item(bookID)?.pages else { return nil }
                    return (pages, store.directory(bookID))
                }
                OrphanSweep.editorAppeared()
                if !capturedOpening && !isCapture, let current = store.item(bookID) {
                    capturedOpening = true
                    do { try NotebookHistory.capture(current, root: store.root, reason: .opening) }
                    catch { store.error = "Versionsverlauf: " + error.localizedDescription }
                }
                syncIdleTimer()
                syncScrollDirectionFromSettings()
            }
            .onDisappear {
                syncIdleTimer(active: false)
                searchTask?.cancel()
                presentations.cancel()
                commands.flush()
                companion.detach()
                OrphanSweep.editorDisappeared()
            }
    }
    private var mainBody: some View {
        editorContent
        .onChange(of: editorScenePhase) { _, phase in
            if phase == .background { store.checkpoint() }
        }
        .sheet(isPresented: $show_tagEditor) {
            if let page {
                TagsEditor(subject: item?.subject ?? "", document: item?.tags?.joined(separator: ", ") ?? "", page: page.tags?.joined(separator: ", ") ?? "") { subject, tags, pageTags in
                    guard var book = item, let i = book.pages.firstIndex(where: { $0.id == page.id }) else { return }
                    book.subject = subject
                    book.tags = tags
                    book.pages[i].tags = pageTags
                    book.modified = Date()
                    store.update(book)
                }
            }
        }
        .sheet(isPresented: $show_reference) {
            ReferencePanel(store: store, shelf: store.shelf, bookID: bookID, canPaste: !settings.readOnly && page?.canDraw == true) { bundle in
                settings.tool = .lasso
                PopoverSwitch.afterDismissal {
                    guard let target = commands.target, target.layerWritable else { return }
                    target.viewport?.lasso.insertClip(bundle)
                }
            }
        }
        .sheet(isPresented: $show_sharedRooms) {
            if let item { SharedRooms(book: item, directory: store.directory(bookID)) }
        }
        .sheet(isPresented: $showingLinks) {
            if let page {
                NoteLinkPanel(store: store, origin: NoteAddress(book: bookID, page: page.id), area: linkArea, readOnly: settings.readOnly) { target, back in
                    follow(target, from: page.id, back: back)
                }
            }
        }
        .sheet(isPresented: $showingLayers) {
            if let page {
                LayerEditor(list: page.stackLayers, selected: page.selectedLayer.id) { list, active in
                    guard var book = item, let i = book.pages.firstIndex(where: { $0.id == page.id }) else { return }
                    book.pages[i].layers = list
                    book.pages[i].activeLayer = active
                    book.modified = Date()
                    store.update(book)
                }
            }
        }
        .sheet(isPresented: $showingDesk) {
            if let page {
                StudyDesk(store: store, bookID: bookID, pageID: page.id, transcript: companion.transcript) { id, index in
                    commands.flush()
                    if id == bookID { pageIndex = index }
                    else { store.open(id, pageIndex: index) }
                }
            }
        }
        .sheet(isPresented: $showingStudio) {
            if let page {
                NavigationStack {
                    HandwritingStudio(commands: commands, pageSize: page.nativeSize, directory: store.directory(bookID),
                                      paper: page.pdf == nil ? page.paper : "blank")
                        .toolbar { Button("Fertig") { showingStudio = false } }
                }
            }
        }
        .sheet(isPresented: $showingHistory) {
            NotebookHistoryView(bookID: bookID, readOnly: settings.readOnly)
        }
        .sheet(item: $panel) { p in sheet(p) }
        .sheet(isPresented: $searchingTools) { ToolPalette(settings: $settings) }
        .sheet(isPresented: $customizingToolbar) { ToolbarCustomizationView(settings: $settings) }
        .sheet(isPresented: Binding(get: { shareURL != nil }, set: { if !$0 { if let url = shareURL { try? FileManager.default.removeItem(at: url) }; shareURL = nil } })) {
            if let shareURL {
                ShareView(url: shareURL) {
                    try? FileManager.default.removeItem(at: shareURL)
                    self.shareURL = nil
                }
            }
        }
        .sheet(isPresented: $changingTemplate) {
            if let current = page {
                PageTemplateEditorSheet(currentPage: current) { paper, color, size, customPDF in
                    applyPageTemplate(paper: paper, paperColor: color, size: size, customTemplatePDF: customPDF)
                }
            }
        }
        .exportWindow($exportRequest, store: store)
        .alert("Notizbuch umbenennen", isPresented: $renaming) { TextField("Name", text: $newTitle); Button("Abbrechen", role: .cancel) {}; Button("Sichern") { if var item, !newTitle.trimmingCharacters(in: .whitespaces).isEmpty { item.title = newTitle; store.update(item, deferred: true) } } }
        .alert("Zur Gliederung hinzufügen", isPresented: $outlineEditing) {
            TextField("Name", text: $outlineName)
            Button("Abbrechen", role: .cancel) {}
            Button("Sichern") {
                guard let actionPageID else { return }
                let title = outlineName
                commands.afterInput { do { try PageEditing.setOutline(title, pageID: actionPageID, bookID: bookID, store: store) } catch { store.error = error.localizedDescription } }
            }
        }
        .confirmationDialog(destructiveTitle, isPresented: destructiveShown, titleVisibility: .visible, presenting: destructivePageAction) { (action: PageMenuAction) in
            destructiveButtons(action)
        } message: { (_: PageMenuAction) in Text("Die vorherige Seite lässt sich über das Seitenmenü wiederherstellen.") }
        .sheet(isPresented: $movingPage) { movePageSheet }
        .sheet(isPresented: $training) {
            HandwritingTrainingView(pageStrokes: { currentPageInk() }, notebook: item?.title ?? "") { training = false }
                .presentationBackground(GoodnotesModalTheme.background)
        }
    }
    private var movePageSheet: some View {
        NavigationStack {
            let targetBooks = store.items.filter { !$0.folder && !store.isTrashed($0.id) }
            let selectedTargetBook = store.item(moveTargetBookID.isEmpty ? bookID : moveTargetBookID)
            let maxPos = (selectedTargetBook?.id == bookID) ? max(0, (selectedTargetBook?.pages.count ?? 1) - 1) : (selectedTargetBook?.pages.count ?? 0)
            Form {
                Picker("Ziel-Notizbuch", selection: $moveTargetBookID) {
                    ForEach(targetBooks) { book in
                        Text(book.id == bookID ? "\(book.title) (Aktuell)" : book.title).tag(book.id)
                    }
                }
                .onChange(of: moveTargetBookID) { _, nextID in
                    if let book = store.item(nextID) {
                        movePosition = nextID == bookID ? min(movePosition, max(0, book.pages.count - 1)) : book.pages.count
                    }
                }
                Picker("Position", selection: $movePosition) {
                    ForEach(0...maxPos, id: \.self) { index in
                        Text(index == (selectedTargetBook?.pages.count ?? 0) ? "Am Ende (Seite \(index + 1))" : "Seite \(index + 1)").tag(index)
                    }
                }
            }.goodnotesSheet().navigationTitle("Seite bewegen").navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) { Button("Abbrechen") { movingPage = false } }
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Bewegen") {
                            if let actionPageID { performPageAction(.move, pageID: actionPageID) }
                            movingPage = false
                        }
                    }
                }
        }.presentationDetents([.medium])
    }
    private var editorContent: some View {
        VStack(spacing: 0) {
            // Both rows stay above the canvas so the third row can slide out from behind them.
            tabs.zIndex(2)
            if !toolbarAtBottom {
                toolbar
                    .zIndex(1)
                    .transition(.move(edge: .top).combined(with: .opacity))
            }
            HStack(spacing: 0) {
                // The drawer itself lies on top; this keeps its place, so the canvas changes width only once.
                if sidebarSlide.reserved && !drawerLayout.overlaysCanvas {
                    Color.clear.frame(width: ReferenceLayout.pageSidebar)
                }
                ZStack(alignment: .top) {
                    Theme.canvas
                    if let page {
                        EditorCanvas(
                            key: EditorCanvas.Key(
                                pages: item?.pages ?? [], directory: store.directory(bookID), settings: settings, pageIndex: pageIndex,
                                isInfiniteWhiteboard: isInfiniteWhiteboard,
                                pullToAddPage: !isInfiniteWhiteboard && goodnotesSettings.state.pullToAddPage,
                                zoomVisible: zoom.visible, zoomRect: zoom.sourceRect
                            ),
                            commands: commands, zoom: zoom, pageIndex: $pageIndex,
                            addPage: { addPage(page.paper, position: 2) }
                        )
                        .equatable()
                        .modifier(PaperDisplay(appearance: paperAppearance, color: page.paperColor))
                        // While the drawer slides, the laid-out canvas is shown as it was and moves into place.
                        .scaleEffect(sidebarSlide.scale, anchor: sidebarSlide.anchor)
                        .offset(x: sidebarSlide.shift)
                        if !isCapture && !settings.readOnly { ToolShortcuts(settings: $settings, search: $searchingTools).zIndex(2) }
                        if !isCapture && store.referencePage != nil { ReferenceWindow(store: store, bookID: bookID).zIndex(3) }
                        if !settings.readOnly { floatingControls.padding(.leading, sidebarSlide.lead).transition(.opacity) }
                        if !isInfiniteWhiteboard && showPageNumber {
                            PageIndicatorFade(state: models.pageIndicator, content: pageCounter)
                                .padding(.leading, sidebarSlide.lead)
                                .transition(.opacity)
                        }
                    }
                }
                .editorAnimation(EditorMotion.editMode, value: settings.readOnly)
                .editorAnimation(EditorMotion.subbar, value: showPageNumber)
                .overlay(alignment: AnswerHUD.alignment) {
                    AnswerHUD(hud: companion.hud, quick: companion.quick)
                }
                if assistantDrawerOpen, let page {
                    NoteAgentSection(
                        commands: commands,
                        page: page,
                        directory: store.directory(bookID),
                        pageText: "",
                        notebookPages: item?.pages ?? [],
                        navigate: { id in
                            if let i = item?.pages.firstIndex(where: { $0.id == id }) { commands.flush(); pageIndex = i }
                        },
                        onClose: { withAnimation(EditorMotion.allowed(EditorMotion.subbar)) { assistantDrawerOpen = false } }
                    )
                    .frame(width: PageDrawerLayout.assistantWidth)
                    .background(Theme.surface)
                    .overlay(alignment: .leading) {
                        Rectangle().fill(Theme.divider).frame(width: 0.5)
                    }
                    .transition(.move(edge: .trailing))
                }
            }
            .editorAnimation(EditorMotion.subbar, value: assistantDrawerOpen)
            .background(Theme.canvas)
            .accessibilityHidden(drawerLayout.overlaysCanvas && sidebarSlide.reserved)
            .overlay(alignment: .leading) { sidebarDrawer }
            .onGeometryChange(for: PageDrawerLayout.self) { [assistantDrawerOpen] proxy in
                PageDrawerLayout(width: proxy.size.width, assistant: assistantDrawerOpen)
            } action: { layout in
                guard layout != drawerLayout else { return }
                drawerLayout = layout
                settleSidebar(at: sidebar)
            }
            .onChange(of: sidebar) { _, next in moveSidebar(to: next) }
            .onChange(of: reduceMotion) { _, enabled in
                if enabled { settleSidebar(at: sidebar) }
            }
            .onReceive(sidebarRequests) { next in sidebar = next }
            .onReceive(commands.shapeEditingChanged) { active in
                if active { dismissToolbarPopovers() }
                withAnimation(EditorMotion.allowed(EditorMotion.selection)) { editingShape = active }
            }
            .onChange(of: pageIndex) { _, _ in
                commands.finishShapeEditing()
                editingShape = false
            }
            if toolbarAtBottom {
                toolbar
                    .background(barColor.ignoresSafeArea(edges: .bottom))
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .editorAnimation(EditorMotion.editMode, value: toolbarAtBottom)
        .ignoresSafeArea(edges: toolbarAtBottom ? [] : .bottom)
        .background(EditorColors.row1.ignoresSafeArea(edges: .top))
        .buttonStyle(.solidPlain)
        .overlay { pencilGestures }
        .modifier(EditorPageImport(bookID: bookID, commands: commands, pageIndex: $pageIndex, request: $pageMedia, onScanImported: { images, index in companion.offerSolve(images: images, pageIndex: index) }))
        .background {
            CompanionExtras(companion: companion, pageIndex: $pageIndex, pageSource: { [store, bookID] in store.item(bookID).map { ($0.pages, store.directory(bookID)) } })
        }
        .background { CompanionPresenter(controller: companion) }
        .overlay { RulerHost(state: commands.ruler, commands: commands) }
        .overlay(alignment: .bottom) {
            if zoom.visible, let page {
                ZoomPanel(state: zoom, commands: commands, settings: settings, page: page, directory: store.directory(bookID))
                    .frame(height: 300).transition(.move(edge: .bottom))
            }
        }
        .editorAnimation(EditorMotion.bottomBar, value: zoom.visible)
        .overlay(alignment: .bottom) { StudyTimerOverlay(timer: studyTimer, bottomInset: zoom.visible ? 316 : 28) }
        .overlay { QuickControlsLayer(controller: companion, quick: companion.quick) }
        .fullScreenCover(isPresented: $presenting) { if let item { PresentationView(pages: item.pages, directory: store.directory(bookID), index: pageIndex, close: { presenting = false }) } }
        .fullScreenCover(isPresented: $studying) { if let item { FlashcardStudyView(item: item, directory: store.directory(bookID)) } }
        .onAppear {
            if !initializedPage {
                initializedPage = true
                if let initialPageID, let index = item?.pages.firstIndex(where: { $0.id == initialPageID }) { pageIndex = index }
                else { pageIndex = min(pageIndex, max(0, (item?.pages.count ?? 1) - 1)) }
            }
            if store.openRecorder { store.openRecorder = false; DispatchQueue.main.async { panel = .audio } }
            let indicator = models.pageIndicator
            commands.didScroll = { [weak indicator] in indicator?.poke() }
            indicator.poke()
            // Errors can arrive while SwiftUI tears the editor down; publish them on the next run loop turn.
            commands.reportError = { message in DispatchQueue.main.async { store.error = message } }
            commands.didFinishErasing = { if let next = EraserAutoDeselect.next(autoDeselect: settings.eraserAutoDeselect, current: settings.tool, history: pencilHistory) { settings.tool = next } }
            commands.rememberClip = { [weak store] bundle in store?.shelf.remember(bundle, book: bookID) }
            commands.createLink = { id, rect in
                guard let i = item?.pages.firstIndex(where: { $0.id == id }) else { return }
                commands.flush()
                pageIndex = i
                linkArea = rect
                showingLinks = true
            }
            commands.followLink = { id, to in follow(to, from: id) }
            commands.onNavigateToPDFPage = { pdfPageIdx in
                guard let currentPDF = page?.pdf, let pages = item?.pages,
                      let targetIdx = pages.firstIndex(where: { $0.pdf == currentPDF && $0.pdfPage == pdfPageIdx }) else { return }
                if let page { follow(NoteAddress(book: bookID, page: pages[targetIdx].id), from: page.id) }
            }
        }
        .onChange(of: settings.color) { _, color in InkPaletteStore.remember(color) }
        .onChange(of: settings.tool) { old, new in rowHidden = false; pencilHistory.record(from: old, to: new); dismissToolbarPopovers() }
        .onChange(of: settings.readOnly) { _, _ in rowHidden = false; dismissAllPopovers() }
        .onReceive(NotificationCenter.default.publisher(for: ToolSettingsStore.profileModeChanged)) { note in
            guard !isCapture, note.object as? String == bookID else { return }
            refreshProfileMode()
        }
        .onChange(of: settings) { _, value in
            guard !isCapture else { return }
            guard useWritingProfile == ToolSettingsStore.usesProfile(bookID) else {
                refreshProfileMode()
                return
            }
            ToolSettingsStore.save(value, for: bookID)
        }
        .task { await openStartOptions() }
    }
    @ViewBuilder private var sidebarDrawer: some View {
        if let mode = sidebarSlide.panel, let item {
            if drawerLayout.overlaysCanvas {
                Color.black.opacity(0.24 * Double(sidebarSlide.reveal))
                    .contentShape(Rectangle())
                    .onTapGesture { sidebar = nil }
                    .allowsHitTesting(sidebarSlide.reserved)
                    .accessibilityHidden(true)
            }
            DocumentSidebar(
                item: item,
                directory: store.directory(bookID),
                mode: mode,
                pageIndex: Binding(get: { pageIndex }, set: { selected in
                    pageIndex = selected
                    if drawerLayout.overlaysCanvas { sidebar = nil }
                }),
                close: { sidebar = nil },
                addPage: { addPage(page?.paper ?? "blank") },
                flush: { commands.flush() },
                pageAction: handlePageAction,
                onReorderPage: { sourceID, destIndex in reorderPage(sourceID, to: destIndex) },
                canPastePage: PageEditing.canPastePage(store: store),
                pastePage: { pasteCopiedPage() },
                restorePage: restorePage,
                purgeDeletedPages: {
                    do { _ = try PageEditing.purgeDeletedPages(bookID: bookID, store: store) }
                    catch { store.error = error.localizedDescription }
                },
                showRecordings: { panel = .audio },
                readOnly: settings.readOnly
            )
            .frame(width: drawerLayout.width)
            .offset(x: -drawerLayout.width * (1 - sidebarSlide.reveal))
            .allowsHitTesting(sidebarSlide.reserved)
            .accessibilityHidden(!sidebarSlide.reserved)
            .accessibilityAction(.escape) { sidebar = nil }
        }
    }
    private func settleSidebar(at next: EditorPanel?) {
        canvasViewport?.scroll.clipsToBounds = true
        var still = Transaction()
        still.disablesAnimations = true
        withTransaction(still) { sidebarSlide.settle(at: next) }
    }
    private func moveSidebar(to next: EditorPanel?) {
        // A reversal before the first frame is already at its destination. Applying
        // the inverse transform here would make the page jump by half a drawer.
        if reduceMotion || sidebarSlide.reversesPendingSlide(to: next) {
            settleSidebar(at: next)
            return
        }
        // Pages and search share the drawer: only its content cross-fades.
        if next != nil && sidebarSlide.reserved {
            withAnimation(EditorMotion.subbar) { sidebarSlide.panel = next }
            return
        }
        if next == nil && !sidebarSlide.reserved { return }
        var still = Transaction()
        still.disablesAnimations = true
        let viewport: NotebookViewport? = canvasViewport
        let motion = drawerLayout.overlaysCanvas
            ? CanvasMotion(travel: 0, scale: 1, anchor: .top)
            : canvasMotion(opening: next != nil, viewport: viewport)
        // A canvas shown smaller than it is laid out would lose its lower edge to the scroll view's clipping.
        viewport?.scroll.clipsToBounds = motion.scale >= 1
        // The layout takes its final form at once, transformed so that nothing on screen moves yet.
        withTransaction(still) { sidebarSlide.prepare(next, drawer: drawerLayout.reservedWidth, motion: motion) }
        let generation: Int = sidebarSlide.generation
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.02) { [weak viewport] in
            // A later tap has taken over.
            guard sidebarSlide.generation == generation else { return }
            withAnimation(EditorMotion.sidebar) {
                sidebarSlide.slide()
            } completion: {
                guard sidebarSlide.generation == generation else { return }
                viewport?.scroll.clipsToBounds = true
                if !sidebarSlide.reserved { sidebarSlide.panel = nil }
            }
        }
    }
    private var canvasViewport: NotebookViewport? {
        var view: UIView? = commands.target?.viewport
        while let current = view, !(current is NotebookViewport) { view = current.superview }
        return view as? NotebookViewport
    }
    private func canvasMotion(opening: Bool, viewport: NotebookViewport?) -> CanvasMotion {
        let drawer: CGFloat = ReferenceLayout.pageSidebar
        let pages: [NotebookPage] = item?.pages ?? []
        guard let viewport, viewport.bounds.width > 0, !pages.isEmpty else {
            return CanvasMotion(travel: drawer / 2, scale: 1, anchor: .top)
        }
        let horizontal: Bool = settings.horizontalPaging
        let pageWidth: CGFloat = horizontal ? pages[0].size.width : (pages.map { $0.size.width }.max() ?? pages[0].size.width)
        // Pages that are all visible sit in the middle of the view and have to scale about it.
        let centred: Bool = horizontal || viewport.scroll.contentSize.height + 128 < viewport.bounds.height
        return CanvasMotion.resolve(width: viewport.bounds.width, drawer: drawer, opening: opening, pageWidth: pageWidth,
                                    zoom: viewport.scroll.zoomScale, contentWidth: viewport.scroll.contentSize.width,
                                    whiteboard: isInfiniteWhiteboard, centred: centred)
    }
    /// Capture hook: opens the current tool's options once the editor is on screen.
    private func openStartOptions() async {
        guard startOptionsOpen, !startOptionsHandled else { return }
        startOptionsHandled = true
        try? await Task.sleep(for: .milliseconds(450))
        if Task.isCancelled { return }
        let tool: EditorTool = settings.tool
        let slotless: Bool = tool == .pencil || (tool == .marker && settings.tape)
        switch ContextRow.resolve(tool: tool, readOnly: settings.readOnly) {
        case .ink? where !slotless: inkOptions = true
        case .eraser?: eraserOptions = true
        default: if !settings.readOnly { toolPopover = tool }
        }
    }
    private func handlePencilAction(_ action: PencilGestureAction, point: CGPoint?) {
        guard action != .disabled, !settings.readOnly, settings.pencilConnected else { return }
        commands.afterInput {
            if let tool = pencilHistory.tool(for: action, current: settings.tool) {
                pencilPalette = nil; toolPopover = nil; settings.tool = tool
            } else {
                guard let palette = PencilPalette.preferred(for: action) else { return }
                pencilAnchor = point
                // A palette opened over another popover would be dropped by UIKit, leaving the flag set.
                if pencilPalette == nil { openPopover { pencilPalette = palette } }
                else { pencilPalette = pencilPalette == palette ? nil : palette }
            }
        }
    }
    private var pencilGestures: some View {
        GeometryReader { geometry in
            PencilGestureView(enabled: !settings.readOnly && settings.pencilConnected, perform: handlePencilAction)
                .goodnotesPopover(isPresented: pencilPaletteShown, anchorPoint: PencilPalette.anchor(pencilAnchor, in: geometry.size)) {
                    if let palette = pencilPalette {
                        PencilPalettePages(initial: palette, tools: { show in
                            PencilToolPalette(settings: $settings, commands: commands, showColors: { show(.colors) }, showAttributes: { show(.attributes) })
                        }, detail: { pencilPage($0) })
                        .id(palette)
                    }
                }
        }
    }
    private var pencilPaletteShown: Binding<Bool> {
        Binding(get: { pencilPalette != nil }, set: { if !$0 { pencilPalette = nil } })
    }
    @ViewBuilder private func pencilPage(_ palette: PencilPalette) -> some View {
        switch palette {
        case .colors: InkColorPalette(settings: $settings)
        case .attributes: ToolOptionsView(tool: settings.tool, settings: $settings, openMath: openMath)
        case .tools: EmptyView()
        }
    }
    private var pageCounter: some View {
        VStack {
            Spacer()
            HStack { pageNavigation; Spacer() }.padding(.leading, 20).padding(.bottom, toolbarAtBottom ? 16 : 33)
        }
    }
    private var pageNavigation: some View {
        Menu {
            Button("Vorherige Seite") { go(-1) }.disabled(pageIndex == 0)
            Button("Nächste Seite") { go(1) }.disabled(pageIndex + 1 >= (item?.pages.count ?? 0))
            Button("Alle Seiten") { sidebar = .pages }
        } label: {
            Text("\(pageIndex + 1) von \(item?.pages.count ?? 0)")
                .font(.system(size: 14))
                .monospacedDigit()
                .foregroundStyle(Color(hex: "#9A9A9A"))
                .contentTransition(reduceMotion ? .opacity : .numericText(value: Double(pageIndex)))
                .editorAnimation(EditorMotion.selection, value: pageIndex)
                .padding(.horizontal, 9)
                .frame(height: 21)
                .background(Color(hex: "#29292A"), in: Capsule())
        }
    }
    private var tabs: some View {
        HStack(spacing: 0) {
            Button { commands.flush(); store.active = nil } label: { OriginalIcon(name: "navbar/home", size: 16).offset(x: 4.25).frame(width: ReferenceLayout.home - EditorTabLayout.flare, height: ReferenceLayout.tabs) }.accessibilityLabel(EditorChromeLabels.home)
            GeometryReader { geometry in tabStrip(available: geometry.size.width) }
        }.foregroundStyle(EditorColors.inactiveTitle).frame(height: ReferenceLayout.tabs).padding(.top, ReferenceLayout.tabsTop).background(EditorColors.row1)
            .editorAnimation(EditorMotion.editMode, value: settings.readOnly)
    }
    private func tabStrip(available: CGFloat) -> some View {
        // The model is drawn as it is from the first frame: nothing here waits for a callback.
        let open: [String] = store.opened
        let flare = EditorTabLayout.flare
        let width = EditorTabLayout.width(available: available - 2 * flare, count: open.count)
        let fits = width * CGFloat(open.count) + 2 * flare <= available
        return ScrollViewReader { proxy in
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 0) {
                    ForEach(open, id: \.self) { id in
                        tab(id, in: open, width: width)
                    }
                }
                // One highlight behind all tabs, so it glides to the chosen one.
                .background(alignment: .topLeading) { tabHighlight(at: open.firstIndex(of: bookID), width: width) }
                .padding(.horizontal, flare)
                .editorAnimation(.easeInOut(duration: 0.2), value: open)
            }
            .scrollDisabled(fits)
            .onAppear { DispatchQueue.main.async { proxy.scrollTo(bookID) } }
        }
    }
    private func closeTab(_ id: String) {
        commands.flush()
        // Closing the shown notebook brings another one's canvas.
        if id == bookID && store.opened.count > 1 { TabCrossFade.request() }
        store.close(id)
    }
    @ViewBuilder private func tabHighlight(at index: Int?, width: CGFloat) -> some View {
        if let index {
            ActiveTabShape().fill(barColor)
                .frame(width: width, height: ReferenceLayout.tabs)
                .offset(x: width * CGFloat(index))
        }
    }
    private func tab(_ id: String, in open: [String], width: CGFloat) -> some View {
        let active = id == bookID
        let separator = EditorTabLayout.showsSeparator(at: open.firstIndex(of: id) ?? 0, tabs: open, active: bookID)
        return HStack(spacing: 0) {
            if active {
                Menu {
                    Button("Umbenennen", systemImage: "pencil") { newTitle = item?.title ?? ""; renaming = true }
                    Button("Lesezeichen", systemImage: "bookmark") { sidebar = .bookmarks }
                    Button("Schließen", systemImage: "xmark") { closeTab(id) }
                } label: { tabTitle(id, active: true) }.accessibilityLabel(EditorChromeLabels.documentOptions)
            } else {
                Button { commands.flush(); TabCrossFade.request(); DeviceRun.shared.opening(id); store.active = id } label: { tabTitle(id, active: false) }
            }
            Button { closeTab(id) } label: { Image(systemName: "xmark").font(.system(size: 9, weight: .medium)).foregroundStyle(active ? EditorColors.activeClose : EditorColors.inactiveTitle).frame(width: 40, height: ReferenceLayout.tabs) }.accessibilityLabel("\(store.item(id)?.title ?? "Tab") schließen")
        }
        .font(.reference(14, .medium))
        .foregroundStyle(active ? Color.white : EditorColors.inactiveTitle)
        .frame(width: width, height: ReferenceLayout.tabs)
        // The first divider sits between the home button and the tab, left of the flare.
        .overlay(alignment: .leading) { if separator { Rectangle().fill(EditorColors.tabDivider).frame(width: 0.5, height: 32).offset(x: open.first == id ? -8 : 0, y: 1) } }
        .background { if active { ActiveTabMarker(title: store.item(id)?.title ?? "") } }
        .zIndex(active ? 1 : 0)
        // A closed tab folds away while its neighbours move up.
        .transition(.asymmetric(insertion: .opacity, removal: AnyTransition.scale(scale: 0.01, anchor: .leading).combined(with: .opacity)))
    }
    private func tabTitle(_ id: String, active: Bool) -> some View {
        HStack(spacing: 8) { Text(store.item(id)?.title ?? "Unbenannt").lineLimit(1).contentTransition(.opacity).editorAnimation(EditorMotion.subbar, value: store.item(id)?.title ?? ""); if active { Image(systemName: "chevron.down").font(.system(size: 9)) }; Spacer(minLength: 5) }.padding(.leading, 13).frame(maxWidth: .infinity).frame(height: ReferenceLayout.tabs).contentShape(Rectangle())
    }
    private var toolbar: some View {
        GeometryReader { geometry in
            // A Pencil tap drifts a little; a scroll view that cannot scroll must not swallow it as a pan.
            ScrollView(.horizontal, showsIndicators: false) {
                toolbarRow(ToolbarLayout(available: geometry.size.width))
            }.scrollBounceBehavior(.basedOnSize, axes: .horizontal).scrollDisabled(geometry.size.width >= ToolbarLayout.minimumWidth)
        }.frame(height: ReferenceLayout.toolbar)
            .background(PopoverPassthroughRegion().allowsHitTesting(false))
            .background(barColor)
            .overlay(alignment: .bottom) { Rectangle().fill(EditorColors.barLine).frame(height: 0.5).offset(y: toolbarAtBottom ? 0 : 0.5).allowsHitTesting(false) }
            .foregroundStyle(.white)
            .environment(\.popoverPassthrough, true)
            .editorAnimation(EditorMotion.editMode, value: settings.readOnly)
            .editorAnimation(EditorMotion.subbar, value: settings.hiddenToolbarItems)
            .editorAnimation(EditorMotion.subbar, value: settings.toolbarTools)
            .editorAnimation(EditorMotion.selection, value: settings.tool)
            // The buttons' own highlight of an open drawer or assistant.
            .editorAnimation(EditorMotion.selection, value: sidebar)
            .editorAnimation(EditorMotion.selection, value: assistantDrawerOpen)
    }
    private func toolbarRow(_ layout: ToolbarLayout) -> some View {
        ZStack(alignment: .topLeading) {
            // With the toolbar passing touches through, a tap beside the buttons has to close popovers itself.
            Color.clear.contentShape(Rectangle()).onTapGesture { dismissAllPopovers() }
            leadingButtons
            trailingButtons(width: layout.width)
            if !settings.readOnly {
                centreGroup(layout)
                    .transition(.opacity)
            }
        }.frame(width: layout.width, height: ReferenceLayout.toolbar)
    }
    @ViewBuilder private var leadingButtons: some View {
        iconButton("navbar/sidebar", EditorChromeLabels.pageGrid, selected: sidebar == .pages || sidebar == .bookmarks) { dismissAllPopovers(); sidebar = sidebar == .pages ? nil : .pages }
            .position(x: ToolbarLayout.sidebarX, y: 22)
        iconButton("navbar/search", EditorChromeLabels.searchDocument, selected: sidebar == .search) { dismissAllPopovers(); sidebar = sidebar == .search ? nil : .search }
            .position(x: ToolbarLayout.searchX, y: 22)
        iconButton("nexus/agent", EditorChromeLabels.assistant, selected: assistantDrawerOpen) { toggleAssistant() }
            .position(x: ToolbarLayout.assistantX, y: 22)
        if settings.readOnly {
            readOnlyPill.position(x: 187.2, y: 22).transition(.opacity)
        } else {
            iconButton("newToolbar/document_mode", EditorChromeLabels.readOnlyMode) { toggleEditMode() }
                .position(x: ToolbarLayout.documentModeX, y: 22)
                .transition(.opacity)
        }
    }
    private var readOnlyPill: some View {
        let editMode = EditorEditModeTransition(readOnly: settings.readOnly)
        return Button { toggleEditMode() } label: {
            HStack(spacing: 2.5) {
                OriginalIcon(name: editMode.toolbarAssetName, size: 24)
                Text(EditorChromeLabels.readOnlyMode).font(.reference(14)).fixedSize()
            }
            .padding(.leading, 7)
            .frame(width: 102.4, height: 35, alignment: .leading)
            .background(EditorColors.readOnlyPill, in: RoundedRectangle(cornerRadius: 11, style: .continuous))
            .frame(height: 44)
        }
        .buttonStyle(ToolbarPressStyle())
        .accessibilityLabel(editMode.accessibilityLabel).accessibilityValue(editMode.accessibilityValue)
    }
    private func toggleAssistant() {
        commands.flush()
        dismissAllPopovers()
        withAnimation(EditorMotion.allowed(EditorMotion.subbar)) { assistantDrawerOpen.toggle() }
    }
    @ViewBuilder private func trailingButtons(width: CGFloat) -> some View {
        if !settings.readOnly && !isInfiniteWhiteboard {
            addPageButton
                .position(x: width - ToolbarLayout.newPageInset, y: 22)
                .transition(.opacity)
        }
        shareButton.position(x: width - ToolbarLayout.shareInset, y: 22)
        moreButton.position(x: width - ToolbarLayout.moreInset, y: 22)
    }
    private var addPageButton: some View {
        Button { togglePopover(addingPage) { addingPage = true } } label: { OriginalIcon(name: "navbar/addPage").frame(width: 44, height: 44) }.buttonStyle(ToolbarPressStyle()).accessibilityLabel(EditorChromeLabels.addPage)
            .goodnotesPopover(isPresented: $addingPage, arrowEdge: toolbarPopoverEdge) { PageAddPopover(currentPaper: page?.paper ?? "blank", paperColor: page?.paperColor ?? "#FFFFFF", importMedia: { kind, position in addingPage = false; if let page { PopoverSwitch.afterDismissal { pageMedia = PageMediaRequest(kind: kind, anchorID: page.id, position: position) } } }) { paper, position in addingPage = false; addPage(paper, position: position) } }
    }
    private var shareButton: some View {
        Button { togglePopover(sharing) { sharing = true } } label: { OriginalIcon(name: "navbar/share").frame(width: 44, height: 44) }.buttonStyle(ToolbarPressStyle()).accessibilityLabel(EditorChromeLabels.share)
            .goodnotesPopover(isPresented: $sharing, arrowEdge: toolbarPopoverEdge) { ExportPopover(exportPage: { sharing = false; PopoverSwitch.afterDismissal { openExport(.currentPage) } }, exportAll: { sharing = false; PopoverSwitch.afterDismissal { openExport(.all) } },exportNative: { sharing = false; PopoverSwitch.afterDismissal { openExport(.all, format: .native) } }, exportOriginal: item?.originalName == nil ? nil : { sharing = false; PopoverSwitch.afterDismissal { export(.original) } }, printDocument: { sharing = false; PopoverSwitch.afterDismissal { printDocument() } }, exportRange: { sharing = false; PopoverSwitch.afterDismissal { openExport(.selection) } }, printPage: { sharing = false; PopoverSwitch.afterDismissal { printDocument(currentPage: true) } }) }
    }
    private var moreButton: some View {
        Button { togglePopover(moreDocument) { moreDocument = true } } label: { OriginalIcon(name: "navbar/more-circle", size: 36).frame(width: 44, height: 44) }.buttonStyle(ToolbarPressStyle()).accessibilityLabel(EditorChromeLabels.more)
            .goodnotesPopover(isPresented: $moreDocument, arrowEdge: toolbarPopoverEdge) {
                DocumentMorePopover(pageNumber: pageIndex + 1, bookmarked: page?.bookmarked == true, bookmark: { bookmark() }, rename: { moreDocument = false; newTitle = item?.title ?? ""; PopoverSwitch.afterDismissal { renaming = true } }, readOnly: readModeBinding, finger: $settings.finger, report: { moreDocument = false; PopoverSwitch.afterDismissal { panel = .report } }, pageCount: item?.pages.count ?? 1, page: page, directory: store.directory(bookID), pageAction: { action in moreDocument = false; PopoverSwitch.afterDismissal { handlePageAction(action, index: pageIndex) } }, rotatePage: rotatePage, goToPage: { index in moreDocument = false; commands.afterInput { pageIndex = min(max(0, index), max(0, (item?.pages.count ?? 1) - 1)) } }, clearObjects: { kind in moreDocument = false; commands.clear(kind) }, customizeToolbar: { moreDocument = false; PopoverSwitch.afterDismissal { customizingToolbar = true } }, study: studyAction, present: { moreDocument = false; commands.flush(); PopoverSwitch.afterDismissal { presenting = true } }, openTemplatePicker: { moreDocument = false; PopoverSwitch.afterDismissal { changingTemplate = true } }, horizontalPaging: $settings.horizontalPaging, snapObjects: $settings.roundedShapes, tools: documentTools(for: item), writingProfile: isCapture ? nil : profileBinding, history: {
                    moreDocument = false
                    commands.flush()
                    PopoverSwitch.afterDismissal { showingHistory = true }
                }, paperAppearance: $paperAppearance, studio: settings.readOnly || isCapture ? nil : {
                    moreDocument = false
                    PopoverSwitch.afterDismissal { showingStudio = true }
                }, tagEditor: isCapture || settings.readOnly ? nil : {
                    moreDocument = false
                    commands.flush()
                    PopoverSwitch.afterDismissal { show_tagEditor = true }
                }, reference: isCapture ? nil : {
                    moreDocument = false
                    commands.flush()
                    PopoverSwitch.afterDismissal { show_reference = true }
                }, sharedRooms: isCapture ? nil : {
                    moreDocument = false
                    commands.flush()
                    PopoverSwitch.afterDismissal { show_sharedRooms = true }
                }, links: isCapture ? nil : {
                    moreDocument = false
                    commands.flush()
                    linkArea = nil
                    PopoverSwitch.afterDismissal { showingLinks = true }
                }, layers: isCapture || settings.readOnly || !showLayers ? nil : {
                    moreDocument = false
                    commands.afterInput { commands.flush(); showingLayers = true }
                }, studyDesk: isCapture ? nil : {
                    moreDocument = false
                    commands.flush()
                    PopoverSwitch.afterDismissal { showingDesk = true }
                })
            }
    }

    // MARK: Centre group

    @ViewBuilder private func centreGroup(_ layout: ToolbarLayout) -> some View {
        barDivider.position(x: layout.x(ToolbarLayout.leadingDivider), y: 22)
        EditorToolStrip(settings: $settings, optionsTool: $toolPopover, popoverEdge: toolbarPopoverEdge, layout: layout,
                        dismissPopovers: dismissAllPopovers,
                        openPopover: openPopover,
                        openMath: openMath,
                        removeAllTapes: removeAllTapes,
                        customize: { customizingToolbar = true },
                        toggleRow: { rowHidden.toggle() },
                        editingShape: editingShape, finishShapeEditing: commands.finishShapeEditing)
        moreToolsButton.position(x: layout.x(ToolbarLayout.chevron), y: 22)
        barDivider.position(x: layout.x(ToolbarLayout.trailingDivider), y: 22)
        if !settings.hiddenToolbarItems.contains("audio") {
            LectureAudioButton(companion: companion, openRecordings: { commands.flush(); panel = .audio }, afterPopovers: openPopover)
                .position(x: layout.x(ToolbarLayout.microphone), y: 22)
        }
        if !settings.hiddenToolbarItems.contains("accessories") {
            accessoriesButton.position(x: layout.x(ToolbarLayout.accessories), y: 22)
        }
    }
    private var barDivider: some View {
        Rectangle().fill(EditorColors.barDivider).frame(width: 0.5, height: 24).allowsHitTesting(false)
    }
    private func openMath() {
        // Also closes the sub bar's own popover, which only the epoch reaches.
        dismissAllPopovers()
        commands.flush()
        PopoverSwitch.afterDismissal { panel = .math }
    }
    private func removeAllTapes() {
        toolPopover = nil
        commands.clear(.tape)
    }

    /// The round chevron: the tools without a slot of their own. Holding it offers the app's extra tools.
    private var moreToolsButton: some View {
        Button { togglePopover(moreTools) { moreTools = true } } label: {
            Image(systemName: "chevron.down")
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(.white)
                .frame(width: 24, height: 24)
                .background(EditorColors.discBar, in: Circle())
                .frame(width: 36, height: 44)
        }
        .buttonStyle(ToolbarPressStyle())
        .accessibilityLabel(EditorChromeLabels.moreTools)
        .contextMenu {
            Button("Werkzeug suchen", systemImage: "magnifyingglass") { searchingTools = true }
            Button(EditorTool.hand.label, systemImage: "hand.point.up") { settings.tool = .hand }
            Button("Mathe-Assistenz", systemImage: "function") { openPopover { openMath() } }
        }
        .goodnotesPopover(isPresented: $moreTools, arrowEdge: toolbarPopoverEdge) {
            EditorMenuPopover(title: "Werkzeuge", rows: toolRows, customize: { moreTools = false; PopoverSwitch.afterDismissal { customizingToolbar = true } })
        }
    }
    private var toolRows: [EditorMenuRow] {
        EditorMenuCatalog.tools(hidden: settings.hiddenToolbarItems,
                                text: { pick(.text) }, elements: { pick(.elements) },
                                image: addImage, sticky: addStickyNote)
    }
    private func pick(_ tool: EditorTool) {
        moreTools = false
        toolPopover = nil
        rowHidden = false
        settings.tool = tool
    }
    private func addImage() {
        moreTools = false
        if let page { PopoverSwitch.afterDismissal { pageMedia = PageMediaRequest(kind: .pageImage, anchorID: page.id, position: 1) } }
    }
    private func addStickyNote() {
        moreTools = false
        settings.readOnly = false
        StickyPlacement.armed = true
        settings.tool = .text
    }

    private var accessoriesButton: some View {
        Button { togglePopover(accessories) { accessories = true } } label: {
            HStack(spacing: 2.5) {
                OriginalIcon(name: "newToolbar/accessories3", size: 24)
                Image(systemName: "chevron.down")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.65))
                    .frame(width: 10)
                    .accessibilityHidden(true)
            }
            .padding(.leading, 3)
            .frame(width: 55, height: 44, alignment: .leading)
        }
        .buttonStyle(ToolbarPressStyle())
        .accessibilityLabel("Zubehör")
        .goodnotesPopover(isPresented: $accessories, arrowEdge: toolbarPopoverEdge) {
            EditorMenuPopover(title: "Zubehör", rows: accessoryRows, customize: { accessories = false; PopoverSwitch.afterDismissal { customizingToolbar = true } })
        }
    }
    private var accessoryRows: [EditorMenuRow] {
        EditorMenuCatalog.accessories(
            recordings: { openPopover { panel = .audio } },
            zoom: { accessories = false; commands.flush(); zoom.visible.toggle() },
            ruler: { accessories = false; commands.ruler.visible.toggle() },
            timer: { accessories = false; toggleTimer() })
    }
    private func toggleTimer() {
        if studyTimer.visible { studyTimer.close() } else { studyTimer.start() }
    }
    private var readModeBinding: Binding<Bool> {
        Binding(get: { settings.readOnly }, set: { next in
            if next != settings.readOnly { toggleEditMode() }
        })
    }
    private func toggleEditMode() {
        commands.finishShapeEditing()
        commands.flush()
        dismissAllPopovers()
        withAnimation(EditorMotion.allowed(EditorMotion.editMode)) {
            EditorEditModeTransition.applyToggle(to: &settings)
        }
    }
    /// Rows of the "Mehr" popover that open something of the editor.
    private func documentTools(for item: LibraryItem?) -> DocumentMoreTools {
        func closing(_ action: @escaping @MainActor () -> Void) -> () -> Void { { moreDocument = false; PopoverSwitch.afterDismissal(action) } }
        return DocumentMoreTools(
            training: closing { commands.flush(); training = true },
            assistant: closing { commands.flush(); withAnimation(EditorMotion.allowed(EditorMotion.subbar)) { assistantDrawerOpen.toggle() } },
            zoomWindow: settings.hiddenToolbarItems.contains("accessories") ? nil : closing { commands.flush(); zoom.visible.toggle() },
            ruler: settings.hiddenToolbarItems.contains("accessories") ? nil : closing { commands.ruler.visible.toggle() },
            timer: settings.hiddenToolbarItems.contains("accessories") ? nil : closing { if studyTimer.visible { studyTimer.close() } else { studyTimer.start() } }
        )
    }
    /// The open page's own ink in the upright orientation it is shown in.
    private func currentPageInk() -> [HandwritingStroke] {
        guard let page else { return [] }
        commands.flush()
        let upright = ServerInkDecoder.displayToNative(quarterTurns: page.quarterTurns, nativeSize: page.nativeSize).inverted()
        return HandwritingStroke.collect(from: commands.snapshot(), applying: upright)
    }
    private var floatingControls: some View {
        GeometryReader { geometry in
            let undoTrailing = undoRedoPosition == .trailing
            ZStack(alignment: undoTrailing ? .topTrailing : .topLeading) {
                UndoRedoCapsule(commands: commands)
                    .floatingPill()
                    .padding(undoTrailing ? .trailing : .leading, 7.5)
                contextLayer(available: geometry.size.width, undoTrailing: undoTrailing)
            }
            .frame(maxWidth: .infinity, alignment: undoTrailing ? .topTrailing : .topLeading)
            .padding(.top, ReferenceLayout.floatingGap)
            .editorAnimation(EditorMotion.subbar, value: undoTrailing)
        }.frame(height: 58)
            .environment(\.popoverEpoch, popoverEpoch)
            .environment(\.popoverPassthrough, true)
    }
    /// A tool group leaves ahead of its replacement. Changes within one group
    /// keep the same bar and cross-fade only the controls that changed.
    private func contextLayer(available: CGFloat, undoTrailing: Bool) -> some View {
        let row = ContextRow.resolve(tool: settings.tool, readOnly: settings.readOnly, hidden: rowHidden || editingShape)
        return ZStack(alignment: .top) {
            // Keeps the layer's size while no pill is shown; it takes no touches.
            Color.clear.allowsHitTesting(false)
            if let row {
                contextPill(row, available: available, undoTrailing: undoTrailing)
                    .id(row)
                    .transition(Self.rowTransition(reduceMotion: reduceMotion))
            }
        }
        .editorAnimation(EditorMotion.row, value: row)
    }
    private static func rowTransition(reduceMotion: Bool) -> AnyTransition {
        guard !reduceMotion else { return .identity }
        // In the toolbar recording (1.50–1.85 s), the old bar clears in about
        // 220 ms. The incoming bar follows it without queuing a delayed state change.
        let slide = AnyTransition.offset(y: -(ReferenceLayout.floatingHeight + ReferenceLayout.floatingGap + 12))
        return .asymmetric(
            insertion: slide.animation(.timingCurve(0.48, 0, 0.32, 1, duration: 0.34)),
            removal: slide.animation(.easeInOut(duration: 0.22))
        )
    }
    private func contextPill(_ row: ContextRow, available: CGFloat, undoTrailing: Bool) -> some View {
        let ink: InkRowLayout = InkRowLayout.resolve(canvasWidth: available, sidebarOpen: sidebar != nil)
        let placement = FloatingBarPlacement(available: available, preferred: row == .ink ? ink.width : row.width,
                                             undoTrailing: undoTrailing)
        return rowContent(row, ink: ink)
            .editorAnimation(EditorMotion.subbar, value: settings.tool)
            .editorAnimation(EditorMotion.subbar, value: settings.tape)
            .editorAnimation(EditorMotion.selection, value: settings.color)
            .editorAnimation(EditorMotion.selection, value: settings.width)
            .editorAnimation(EditorMotion.selection, value: settings.tapeColor)
            .editorAnimation(EditorMotion.selection, value: settings.tapeWidth)
            .frame(width: placement.width, height: ReferenceLayout.floatingHeight)
            .foregroundStyle(.white)
            .floatingPill()
            .position(x: placement.center, y: ReferenceLayout.floatingHeight / 2)
            .editorAnimation(EditorMotion.subbar, value: placement.width)
            .editorAnimation(EditorMotion.subbar, value: placement.center)
            // Narrows and moves with the drawer.
            .editorAnimation(EditorMotion.subbar, value: sidebar != nil)
    }
    @ViewBuilder private func rowContent(_ row: ContextRow, ink: InkRowLayout) -> some View {
        switch row {
        case .ink:
            ScrollView(.horizontal, showsIndicators: false) { inkRow(ink) }
                .scrollBounceBehavior(.basedOnSize, axes: .horizontal)
        case .eraser:
            ScrollView(.horizontal, showsIndicators: false) {
                EraserContextToolbar(settings: $settings, selectType: { toolPopover = .eraser }, clearPage: { handlePageAction(.clear, index: pageIndex) }, typeRequest: $eraserOptions)
            }
        case .shapes:
            ScrollView(.horizontal, showsIndicators: false) { ShapeContextToolbar(settings: $settings, showsChrome: false) }
        case .text:
            ViewThatFits(in: .horizontal) { TextFormatBar(); ScrollView(.horizontal, showsIndicators: false) { TextFormatBar() } }
        }
    }
    private func inkRow(_ layout: InkRowLayout) -> some View {
        PenFloatingSubBar(settings: $settings, layout: layout, optionsRequest: $inkOptions,
                          removeAllTapes: removeAllTapes, openMath: openMath,
                          customize: { customizingToolbar = true })
    }
    private func iconButton(_ name: String, _ label: String, selected: Bool = false, action: @escaping () -> Void) -> some View {
        let canvas: CGFloat = name == "navbar/search" ? 44 : 24
        return Button(action: action) { OriginalIcon(name: name, size: canvas).frame(width: 36, height: 36).background(selected ? EditorColors.openButton : Color.clear, in: RoundedRectangle(cornerRadius: 11)).frame(width: 44, height: 44) }.buttonStyle(ToolbarPressStyle()).accessibilityLabel(label).accessibilityAddTraits(selected ? .isSelected : [])
    }
    private var destructiveTitle: String { destructivePageAction == .clear ? "Seite leeren?" : "Seite entfernen?" }
    private var destructiveShown: Binding<Bool> { Binding(get: { destructivePageAction != nil }, set: { if !$0 { destructivePageAction = nil } }) }
    @ViewBuilder private func destructiveButtons(_ action: PageMenuAction) -> some View {
        Button(action == .clear ? "Seite leeren" : "In den Papierkorb", role: .destructive) {
            if let actionPageID { performPageAction(action, pageID: actionPageID) }
            destructivePageAction = nil
        }
        Button("Abbrechen", role: .cancel) { destructivePageAction = nil }
    }
    private func go(_ amount:Int) { commands.flush(); pageIndex = max(0,min((item?.pages.count ?? 1)-1,pageIndex+amount)) }
    private func handlePageAction(_ action: PageMenuAction, index: Int) {
        guard !settings.readOnly || action.availableWhenReading,
              let item, item.pages.indices.contains(index) else { return }
        let page = item.pages[index]; actionPageID = page.id
        switch action {
        case .outline: outlineName = page.outlineTitle ?? "Seite \(index + 1)"; outlineEditing = true
        case .move: movePosition = index; moveTargetBookID = bookID; movingPage = true
        case .clear, .trash: destructivePageAction = action
        case .window: commands.flush(); openWindow(id: "notebook", value: NotebookWindowTarget(bookID: bookID, pageID: page.id))
        default: performPageAction(action, pageID: page.id)
        }
    }
    private func runUndoablePageMutation(_ mutation: @escaping () throws -> Int?) {
        commands.afterInput {
            guard let beforeItem = store.item(bookID) else { return }
            let beforeIndex = pageIndex
            do {
                if let nextIndex = try mutation() { pageIndex = nextIndex }
                guard let afterItem = store.item(bookID), afterItem != beforeItem else { return }
                let afterIndex = pageIndex
                commands.recordNotebookUndo(
                    undo: {
                        store.update(beforeItem)
                        pageIndex = min(beforeIndex, max(0, beforeItem.pages.count - 1))
                    },
                    redo: {
                        store.update(afterItem)
                        pageIndex = min(afterIndex, max(0, afterItem.pages.count - 1))
                    }
                )
            } catch { store.error = error.localizedDescription }
        }
    }
    private func reorderPage(_ sourcePageID: String, to destination: Int) {
        runUndoablePageMutation {
            try PageEditing.move(sourcePageID, to: destination, bookID: bookID, store: store)
        }
    }
    private func pasteCopiedPage() {
        guard let pageID = page?.id else { return }
        runUndoablePageMutation {
            try PageEditing.pastePageFromClipboard(relativeTo: pageID, after: true, bookID: bookID, store: store)
        }
    }
    private func performPageAction(_ action: PageMenuAction, pageID: String) {
        let destination = movePosition
        let targetBook = moveTargetBookID.isEmpty ? bookID : moveTargetBookID
        switch action {
        case .before, .after:
            runUndoablePageMutation { try PageEditing.insert(relativeTo: pageID, after: action == .after, bookID: bookID, store: store) }
        case .duplicate:
            runUndoablePageMutation { try PageEditing.duplicate(pageID, bookID: bookID, store: store) }
        case .rotate:
            runUndoablePageMutation { try PageEditing.rotate(pageID, bookID: bookID, store: store); return nil }
        case .move:
            if targetBook == bookID {
                runUndoablePageMutation { try PageEditing.move(pageID, to: destination, bookID: bookID, store: store) }
            } else {
                commands.afterInput {
                    do { pageIndex = try PageEditing.movePageAcrossNotebooks(pageID, from: bookID, to: targetBook, at: destination, store: store) }
                    catch { store.error = error.localizedDescription }
                }
            }
        case .clear:
            if page?.id == pageID {
                // Clearing the active page keeps it on the page undo stack so one Undo restores all ink/text/images/shapes.
                commands.clearCurrentPage()
            } else {
                runUndoablePageMutation { try PageEditing.remove(pageID, clearOnly: true, bookID: bookID, store: store) }
            }
        case .trash:
            runUndoablePageMutation { try PageEditing.remove(pageID, clearOnly: false, bookID: bookID, store: store) }
        case .export:
            commands.afterInput {
                guard let index = store.item(bookID)?.pages.firstIndex(where: { $0.id == pageID }) else { return }
                exportRequest = ExportRequest(bookIDs: [bookID], scope: .currentPage, currentIndex: index, fromThumbnail: true)
            }
        case .copy:
            commands.afterInput {
                do {
                    guard var selection = store.item(bookID), let page = selection.pages.first(where: { $0.id == pageID }) else { return }
                    selection.pages = [page]
                    let url = try exportTempURL(name: ExportNaming.pageName(title: selection.title, page: (store.item(bookID)?.pages.firstIndex(where: { $0.id == pageID }) ?? 0) + 1), ext: "pdf")
                    try NotebookArchive.exportPDF(item: selection, directory: store.directory(bookID), to: url)
                    if action == .copy {
                        defer { try? FileManager.default.removeItem(at: url) }
                        UIPasteboard.general.setData(try Data(contentsOf: url), forPasteboardType: "com.adobe.pdf")
                        PageEditing.copyPageToClipboard(pageID, bookID: bookID)
                    } else {
                        shareURL = url
                    }
                } catch { store.error = error.localizedDescription }
            }
        default: break
        }
    }
    private func restorePage() {
        runUndoablePageMutation { try PageEditing.restoreLast(at: pageIndex, bookID: bookID, store: store) }
    }
    private func rotatePage(_ turns: Int) {
        moreDocument = false; guard let pageID = page?.id else { return }
        runUndoablePageMutation { try PageEditing.rotate(pageID, turns: turns, bookID: bookID, store: store); return nil }
    }
    private func addPage(_ paper: String, position: Int = 1) {
        guard !isInfiniteWhiteboard, let pageID = page?.id else { return }
        runUndoablePageMutation {
            try PageEditing.insert(relativeTo: pageID, after: position != 0, bookID: bookID, store: store, paper: paper, atEnd: position == 2)
        }
    }
    private func applyPageTemplate(paper: String, paperColor: String, size: CGSize, customTemplatePDF: URL?) {
        guard let pageID = page?.id else { return }
        let targetSize = isInfiniteWhiteboard ? (page?.nativeSize ?? PageSize.infiniteWhiteboard) : size
        runUndoablePageMutation {
            try PageEditing.updateTemplate(pageID, paper: paper, paperColor: paperColor, size: targetSize, customTemplatePDF: customTemplatePDF, bookID: bookID, store: store)
            return nil
        }
    }
    private func exportTempURL(name: String, ext: String) throws -> URL {
        // Clean, human file name inside a unique temp directory (no random suffix on the name itself).
        try ExportFiles.url(name: goodnotesSettings.state.stripMetadataOnExport ? "Dokument" : name, ext: ext)
    }
    private func openExport(_ scope: ExportScope, format: ExportFormat = .pdf) {
        commands.flush()
        exportRequest = ExportRequest(bookIDs: [bookID], scope: scope, currentIndex: pageIndex, format: format)
    }
    private func printDocument(currentPage: Bool = false) {
        commands.flush(); guard var item else { return }
        if currentPage {
            guard let page else { return }
            item.pages = [page]
        }
        do {
            let url = try exportTempURL(name: currentPage ? ExportNaming.pageName(title: item.title, page: pageIndex + 1) : item.title, ext: "pdf")
            try NotebookArchive.exportPDF(item: item, directory: store.directory(bookID), to: url)
            PrintPresenter.present(pdf: url, jobName: goodnotesSettings.state.stripMetadataOnExport ? "Dokument" : ExportNaming.sanitize(item.title)) { ExportFiles.remove(url) }
        } catch { store.error = error.localizedDescription }
    }
    private func follow(_ address: NoteAddress, from source: String, back: Bool = false) {
        guard let (book, index) = address.resolve(in: store.accessibleBooks(from: bookID)) else {
            store.error = "Ziel fehlt oder ist gesperrt."
            return
        }
        commands.flush()
        if back { _ = store.linkTrail.popLast() }
        else {
            store.linkTrail.append(NoteAddress(book: bookID, page: source))
            if store.linkTrail.count > 64 { store.linkTrail.removeFirst() }
        }
        if book.id == bookID { pageIndex = index }
        else { store.open(book.id, pageIndex: index) }
    }
    private func bookmark() { guard var item, item.pages.indices.contains(pageIndex) else { return }; item.pages[pageIndex].bookmarked.toggle(); store.update(item, deferred: true) }
    private func export(_ kind: ExportKind, currentPage: Bool = false, pageIndices: [Int]? = nil) {
        commands.flush(); guard var item else { return }
        if let pageIndices {
            let picked = pageIndices.filter { item.pages.indices.contains($0) }.map { item.pages[$0] }
            guard !picked.isEmpty else { return }
            item.pages = picked
        } else if currentPage, let page {
            item.pages = [page]
        }
        do {
            if kind != .pdf {
                try ExportRenderer.checkArchiveSharing(stripMetadata: goodnotesSettings.state.stripMetadataOnExport)
            }
            let ext = kind == .pdf ? "pdf" : (kind == .original ? "goodnotes" : "nullmini")
            let url = try exportTempURL(name: item.title, ext: ext)
            switch kind {
            case .pdf: try NotebookArchive.exportPDF(item: item, directory: store.directory(bookID), to: url)
            case .native: try NotebookArchive.exportNative(item: item, directory: store.directory(bookID), to: url)
            case .original: try NotebookArchive.exportOriginal(directory: store.directory(bookID), to: url)
            }
            shareURL = url
        } catch { store.error = error.localizedDescription }
    }
    @ViewBuilder private func sheet(_ p:EditorPanel) -> some View {
        NavigationStack {
            Group {
                switch p {
                case .pages,.bookmarks:
                    ScrollView { LazyVGrid(columns:[GridItem(.adaptive(minimum:140))],spacing:20) {
                        ForEach(Array((item?.pages ?? []).enumerated()),id:\.element.id) { index,p in
                            if panel != .bookmarks || p.bookmarked {
                                Button { commands.flush(); pageIndex = index; panel = nil } label: {
                                    VStack { RoundedRectangle(cornerRadius:6).fill(.white).frame(width:110,height:145).overlay { Image(systemName:p.bookmarked ? "bookmark.fill" : "doc.text").font(.largeTitle).foregroundStyle(Theme.toolbar) }.shadow(color:.black.opacity(0.08),radius:5); Text("Seite \(index+1)").font(.caption) }.padding(10).background(index == pageIndex ? Theme.accent.opacity(0.18) : .clear,in:RoundedRectangle(cornerRadius:10))
                                }
                            }
                        }
                    }.padding() }.background(Theme.library)
                case .search:
                    List { TextField("Text und Handschrift suchen",text:$query).onSubmit { searchPDF() }; ForEach(Array(searchResults.enumerated()),id:\.offset) { _,result in Button { pageIndex = result.0; panel = nil } label: { VStack(alignment:.leading) { Text("Seite \(result.0+1)").font(.caption).foregroundStyle(.secondary); Text(result.1).lineLimit(3) } } } }
                case .report:
                    List {
                        ForEach(item?.warnings ?? [], id: \.self) { Text($0) }
                        ForEach(Array((item?.pages ?? []).enumerated()), id: \.element.id) { index, entry in
                            if let issues = entry.importIssues {
                                Section("Seite \(index + 1)") {
                                    ForEach(issues, id: \.self) { Text($0) }
                                    if let preview = UIImage(contentsOfFile: store.directory(bookID).appendingPathComponent(entry.id + ".import-preview").path) {
                                        Image(uiImage: preview).resizable().scaledToFit().accessibilityLabel("Originalvorschau")
                                    }
                                }
                            }
                        }
                    }
                case .audio: ListenerView()
                case .assistant, .math: AssistantPanel(page: page, directory: store.directory(bookID), math: p == .math, commands: commands)
                }
            }.goodnotesSheet().navigationTitle(p.title).navigationBarTitleDisplayMode(.inline).toolbar { ToolbarItem(placement:.confirmationAction) { Button("Fertig") { panel = nil } } }
        }.presentationDetents([.large])
    }
    private func searchPDF() {
        searchTask?.cancel()
        searchResults = []; guard let item, !query.isEmpty else { return }
        let pages = item.pages, directory = store.directory(bookID), query = query
        searchTask = Task {
            let found = await NotebookTextSearch.search(pages: pages, directory: directory, query: query)
            if !Task.isCancelled { searchResults = found }
        }
    }
}
/// In Split View, pushing a second drawer into an already narrow document can
/// reduce the page width to zero. Present the page picker over the document there.
struct PageDrawerLayout: Equatable {
    static let assistantWidth: CGFloat = 340
    let width: CGFloat
    let overlaysCanvas: Bool
    var reservedWidth: CGFloat { overlaysCanvas ? 0 : width }

    init(width available: CGFloat = .infinity, assistant: Bool = false) {
        width = min(max(0, available), ReferenceLayout.pageSidebar)
        let remaining = available - width - (assistant ? Self.assistantWidth : 0)
        overlaysCanvas = remaining < 320
    }
}

/// Centre the bar when possible, then spend the free margin opposite undo/redo
/// before scrolling the controls. Both sides use exactly the same geometry.
struct FloatingBarPlacement: Equatable {
    let width: CGFloat
    let center: CGFloat

    init(available: CGFloat, preferred: CGFloat, undoTrailing: Bool) {
        let clear = InkRowLayout.sideRoom
        let fitted = min(preferred, max(0, available - clear - ReferenceLayout.floatingGap))
        let leadingCenter = min(available, max(available / 2, clear + fitted / 2))
        width = fitted
        center = undoTrailing ? available - leadingCenter : leadingCenter
    }
}

/// How the canvas has to be transformed, right after its width changed, to look as it did before.
struct CanvasMotion: Equatable {
    /// Horizontal distance its centre moves.
    var travel: CGFloat
    /// Old zoom over new zoom; 1 when the zoom stays.
    var scale: CGFloat
    var anchor: UnitPoint

    static func resolve(width: CGFloat, drawer: CGFloat, opening: Bool, pageWidth: CGFloat, zoom: CGFloat,
                        contentWidth: CGFloat, whiteboard: Bool, centred: Bool) -> CanvasMotion {
        let next: CGFloat = opening ? width - drawer : width + drawer
        let fit: CGFloat = DefaultZoom.fitWidth(boundsWidth: width, contentWidth: pageWidth)
        if !whiteboard && DefaultZoom.isAtFit(zoom, fit: fit) {
            // The canvas refits and keeps the document point at its top centre.
            let scale: CGFloat = fit / DefaultZoom.fitWidth(boundsWidth: next, contentWidth: pageWidth)
            return CanvasMotion(travel: drawer / 2, scale: scale, anchor: centred ? .center : .top)
        }
        // A zoom the user chose stays. Content wider than the view keeps its left edge, narrower content its centre.
        let wide: Bool = contentWidth + 2 * DefaultZoom.sideMargin >= min(width, next)
        return CanvasMotion(travel: wide ? drawer : drawer / 2, scale: 1, anchor: .top)
    }
}

/// Geometry of the sliding page drawer. The canvas is laid out once per change and then only transformed.
struct SidebarSlide: Equatable {
    /// The drawer's content, kept until it has left the screen.
    var panel: EditorPanel?
    /// Whether the layout leaves room for the drawer.
    var reserved: Bool
    /// 0 is off screen, 1 fully shown.
    var reveal: CGFloat
    /// Offset and scale of the canvas from its laid-out place.
    var shift: CGFloat = 0
    var scale: CGFloat = 1
    var anchor: UnitPoint = .top
    /// Extra leading room of the floating controls, from the laid-out edge to the visible one.
    var lead: CGFloat = 0
    /// Counts the changes, so a delayed step of an earlier one does nothing.
    var generation: Int

    init(_ panel: EditorPanel?, generation: Int = 0) {
        self.panel = panel
        self.generation = generation
        reserved = panel != nil
        reveal = panel == nil ? 0 : 1
    }
    func reversesPendingSlide(to next: EditorPanel?) -> Bool {
        reserved != (next != nil) && reveal == (next == nil ? 0 : 1)
    }
    mutating func settle(at next: EditorPanel?) {
        self = SidebarSlide(next, generation: generation + 1)
    }
    mutating func prepare(_ next: EditorPanel?, drawer: CGFloat, motion: CanvasMotion) {
        generation += 1
        let opening: Bool = next != nil
        if let next { panel = next }
        reserved = opening
        shift = opening ? -motion.travel : motion.travel
        lead = opening ? -drawer : drawer
        scale = motion.scale
        anchor = motion.anchor
    }
    mutating func slide() {
        reveal = reserved ? 1 : 0
        shift = 0
        lead = 0
        scale = 1
    }
}
enum ExportKind { case pdf, native, original }
enum EditorPanel: String, Identifiable {
    case pages, bookmarks, search, audio, report, assistant, math
    var id: String { rawValue }
    var title: String { switch self { case .pages:return "Seiten"; case .bookmarks:return "Lesezeichen"; case .search:return "Suchen"; case .audio:return "Audio"; case .report:return "Importbericht"; case .assistant:return "Assistent"; case .math:return "Mathe-Assistenz" } }
}
@MainActor struct ShareView: UIViewControllerRepresentable {
    let url: URL
    var onComplete: (() -> Void)? = nil
    func makeUIViewController(context: Context) -> UIActivityViewController {
        let vc = UIActivityViewController(activityItems: [url], applicationActivities: nil)
        vc.completionWithItemsHandler = { _, _, _, _ in onComplete?() }
        return vc
    }
    func updateUIViewController(_ uiViewController: UIActivityViewController, context: Context) {}
}

/// Multi-page / page-range picker sheet for selective PDF export.
@MainActor struct PDFExportRangeSheet: View {
    @Environment(\.dismiss) private var dismiss
    let pages: [NotebookPage]
    let currentIndex: Int
    let onExport: ([Int]) -> Void
    let confirmTitle: String

    @State private var selected: Set<Int>
    @State private var rangeText = ""

    init(pages: [NotebookPage], currentIndex: Int, confirmTitle: String = "Exportieren", onExport: @escaping ([Int]) -> Void) {
        self.pages = pages
        self.currentIndex = currentIndex
        self.confirmTitle = confirmTitle
        self.onExport = onExport
        _selected = State(initialValue: Set(pages.indices))
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 16) {
                VStack(alignment: .leading, spacing: 8) {
                    Text("Seitenbereich (z. B. 1-3, 5, 8)").font(.system(size: 12, weight: .medium)).foregroundStyle(Theme.secondary)
                    HStack {
                        TextField("1-\(max(1, pages.count))", text: $rangeText)
                            .textFieldStyle(.plain)
                            .padding(.horizontal, 12).frame(height: 36)
                            .background(Theme.pill, in: RoundedRectangle(cornerRadius: 10))
                        Button("Übernehmen") {
                            let parsed = Self.parseRange(rangeText, pageCount: pages.count)
                            if !parsed.isEmpty { selected = parsed }
                        }
                        .padding(.horizontal, 12).frame(height: 36)
                        .background(Theme.libraryAccent, in: RoundedRectangle(cornerRadius: 10))
                    }
                    HStack(spacing: 10) {
                        Button("Alle") { selected = Set(pages.indices) }
                        Button("Keine") { selected.removeAll() }
                        Button("Aktuelle") { selected = [currentIndex] }
                        Button("Lesezeichen") {
                            let bm = Set(pages.enumerated().filter { $0.element.bookmarked }.map(\.offset))
                            if !bm.isEmpty { selected = bm }
                        }
                    }.font(.system(size: 13)).foregroundStyle(Theme.accent)
                }.padding(.horizontal, 16).padding(.top, 12)

                ScrollView {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 68), spacing: 10)], spacing: 10) {
                        ForEach(pages.indices, id: \.self) { idx in
                            let isSelected = selected.contains(idx)
                            Button {
                                if isSelected { selected.remove(idx) } else { selected.insert(idx) }
                            } label: {
                                VStack(spacing: 4) {
                                    Text("\(idx + 1)").font(.system(size: 15, weight: .semibold))
                                    if pages[idx].bookmarked {
                                        Image(systemName: "bookmark.fill").font(.system(size: 10)).foregroundStyle(Theme.accent)
                                    }
                                }
                                .frame(maxWidth: .infinity).frame(height: 48)
                                .background(isSelected ? Theme.libraryAccent : Theme.pill, in: RoundedRectangle(cornerRadius: 10))
                                .overlay { RoundedRectangle(cornerRadius: 10).stroke(isSelected ? Theme.accent : Theme.border, lineWidth: 1) }
                            }
                        }
                    }.padding(.horizontal, 16)
                }
            }
            .goodnotesSheet()
            .navigationTitle("Seiten exportieren (\(selected.count))")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Abbrechen") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button(confirmTitle) { onExport(selected.sorted()) }
                        .disabled(selected.isEmpty)
                }
            }
        }.presentationDetents([.medium, .large])
    }

    static func parseRange(_ input: String, pageCount: Int) -> Set<Int> {
        ExportRange.parse(input, pageCount: pageCount)
    }
}
struct BucketIcon: Shape {
    func path(in r:CGRect) -> Path {
        var p = Path(); p.move(to:CGPoint(x:r.width*0.15,y:r.height*0.3)); p.addLine(to:CGPoint(x:r.width*0.27,y:r.height*0.94)); p.addQuadCurve(to:CGPoint(x:r.width*0.73,y:r.height*0.94),control:CGPoint(x:r.width*0.5,y:r.height)); p.addLine(to:CGPoint(x:r.width*0.85,y:r.height*0.3)); p.addEllipse(in:CGRect(x:r.width*0.15,y:r.height*0.2,width:r.width*0.7,height:r.height*0.2)); p.move(to:CGPoint(x:r.width*0.2,y:r.height*0.3)); p.addQuadCurve(to:CGPoint(x:r.width*0.8,y:r.height*0.3),control:CGPoint(x:r.width*0.5,y:-r.height*0.2)); return p
    }
}
private extension View {
    func floatingPill() -> some View {
        let shape = RoundedRectangle(cornerRadius: SurfaceStyle.radius, style: .continuous)
        return background(EditorColors.capsule, in: shape)
            .clipShape(shape)
            .contentShape(shape)
            .overlay { shape.strokeBorder(EditorColors.capsuleBorder, lineWidth: 1) }
            .shadow(color: .black.opacity(0.28), radius: SurfaceStyle.shadowRadius, y: SurfaceStyle.shadowOffset)
    }
}
