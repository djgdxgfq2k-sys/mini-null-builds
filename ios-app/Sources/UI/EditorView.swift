import SwiftUI
import PDFKit

@MainActor struct EditorView: View {
    @EnvironmentObject private var store: LibraryStore
    @Environment(\.openWindow) private var openWindow
    let bookID: String
    /// Set when this editor lives in its own window (opened with "In neuem Fenster öffnen").
    var separateWindow = false
    var initialPageID: String? = nil
    @StateObject private var commands = CanvasCommands()
    @State private var settings = ToolSettingsStore.load()
    @State private var toolPopover: EditorTool?
    @State private var pageIndex = 0
    @State private var panel: EditorPanel?
    @StateObject private var studyTimer = StudyTimer()
    @StateObject private var zoom = ZoomState()
    @ObservedObject private var ruler = RulerState.shared
    @ObservedObject private var goodnotesSettings = GoodnotesSettingsStore.shared
    @AppStorage("nullmini.editor.showPageNumber") private var showPageNumber = true
    @AppStorage("nullmini.editor.toolbarPosition") private var toolbarPositionRaw = EditorToolbarPosition.top.rawValue
    @AppStorage("nullmini.editor.undoRedoPosition") private var undoRedoPositionRaw = EditorUndoRedoPosition.leading.rawValue
    @State private var studying = false
    @State private var sidebar: EditorPanel?
    @State private var colorPopover = false
    @State private var writingMenu = false
    @State private var customizingToolbar = false
    @State private var moreTools = false
    @State private var accessories = false
    @State private var widthPopover: Int?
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
    init(bookID: String, separateWindow: Bool = false, initialPageID: String? = nil) {
        self.bookID = bookID; self.separateWindow = separateWindow; self.initialPageID = initialPageID
        _pageIndex = State(initialValue: max(0, UserDefaults.standard.integer(forKey: "nullmini.lastPage." + bookID)))
    }
    private static let row1 = Color(hex: "#12213F"), row2 = Color(hex: "#1D3561")
    private var item: LibraryItem? { store.item(bookID) }
    private var isInfiniteWhiteboard: Bool { item?.isInfiniteWhiteboard == true }
    private var studyAction: (() -> Void)? { item?.kind == .flashcards ? { moreDocument = false; commands.flush(); studying = true } : nil }
    private var page: NotebookPage? { guard let pages = item?.pages, pages.indices.contains(pageIndex) else { return nil }; return pages[pageIndex] }
    private var toolbarPosition: EditorToolbarPosition { EditorToolbarPosition(rawValue: toolbarPositionRaw) ?? .top }
    private var undoRedoPosition: EditorUndoRedoPosition { EditorUndoRedoPosition(rawValue: undoRedoPositionRaw) ?? .leading }
    private var toolbarAtBottom: Bool { toolbarPosition == .bottom }
    private var toolbarPopoverEdge: Edge { toolbarAtBottom ? .bottom : .top }
    private var activeSecondaryTool: EditorTool? {
        switch settings.tool {
        case .hand, .text, .elements: return settings.tool
        default: return nil
        }
    }
    private func secondaryToolAsset(_ tool: EditorTool) -> String {
        switch tool {
        case .hand: return "newToolbar/selection"
        case .text: return "newToolbar/text"
        case .elements: return "newToolbar/element"
        default: return "newToolbar/selection"
        }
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
            .onChange(of: pageIndex) { _, index in UserDefaults.standard.set(index, forKey: "nullmini.lastPage." + bookID) }
            .onChange(of: item?.pages.count) { _, count in pageIndex = min(pageIndex, max(0, (count ?? 1) - 1)) }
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
                OrphanSweep.editorAppeared()
                syncIdleTimer()
                syncScrollDirectionFromSettings()
            }
            .onDisappear {
                syncIdleTimer(active: false)
                searchTask?.cancel()
                commands.flush()
                OrphanSweep.editorDisappeared()
            }
    }
    private var mainBody: some View {
        editorContent
        .sheet(item: $panel) { p in sheet(p) }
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
        .sheet(item: $exportRequest) { request in ExportFlowView(store: store, request: request) }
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
            tabs
            if !toolbarAtBottom {
                toolbar
                    .transition(.move(edge: .top).combined(with: .opacity))
            }
            HStack(spacing: 0) {
                if let sidebar, let item {
                    DocumentSidebar(
                        item: item,
                        directory: store.directory(bookID),
                        mode: sidebar,
                        pageIndex: $pageIndex,
                        close: { self.sidebar = nil },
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
                        showRecordings: { panel = .audio }
                    )
                    .frame(width: ReferenceLayout.pageSidebar)
                }
                ZStack(alignment: .top) {
                    Theme.canvas
                    if let page {
                        NotebookCanvas(
                            pages: item?.pages ?? [],
                            directory: store.directory(bookID),
                            settings: settings,
                            commands: commands,
                            pageIndex: $pageIndex,
                            zoomState: zoom,
                            isInfiniteWhiteboard: isInfiniteWhiteboard,
                            onPullToAddPage: (!isInfiniteWhiteboard && goodnotesSettings.state.pullToAddPage) ? { addPage(page.paper, position: 2) } : nil
                        )
                        if !settings.readOnly { floatingControls.transition(.opacity) }
                        if !isInfiniteWhiteboard && showPageNumber {
                            VStack { Spacer(); HStack { pageNavigation; Spacer() }.padding(.leading, 20).padding(.bottom, toolbarAtBottom ? 16 : 33) }
                                .transition(.opacity)
                        }
                        KnightOverlay(commands: commands, pageSize: page.size, directory: store.directory(bookID)).id("extensions-" + page.id)
                    }
                }
                .animation(EditorMotion.editMode, value: settings.readOnly)
                .animation(EditorMotion.subbar, value: showPageNumber)
            }
            if toolbarAtBottom {
                toolbar
                    .background(Self.row2.ignoresSafeArea(edges: .bottom))
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .animation(EditorMotion.editMode, value: toolbarAtBottom)
        .ignoresSafeArea(edges: toolbarAtBottom ? [] : .bottom)
        .background(Self.row1.ignoresSafeArea(edges: .top))
        .buttonStyle(.solidPlain)
        .overlay { pencilGestures }
        .modifier(EditorPageImport(bookID: bookID, commands: commands, pageIndex: $pageIndex, request: $pageMedia))
        .overlay { if ruler.visible { RulerOverlay(state: ruler) } }
        .animation(.easeInOut(duration: 0.2), value: ruler.visible)
        .overlay(alignment: .bottom) {
            if zoom.visible, let page {
                ZoomPanel(state: zoom, commands: commands, settings: settings, page: page, directory: store.directory(bookID))
                    .frame(height: 300).transition(.move(edge: .bottom))
            }
        }
        .animation(.spring(response: 0.38, dampingFraction: 0.9), value: zoom.visible)
        .overlay(alignment: .bottom) { if studyTimer.visible { StudyTimerPill(timer: studyTimer).padding(.bottom, zoom.visible ? 316 : 28) } }
        .animation(.spring(response: 0.35, dampingFraction: 0.85), value: studyTimer.visible)
        .fullScreenCover(isPresented: $presenting) { if let item { PresentationView(pages: item.pages, directory: store.directory(bookID), index: pageIndex, close: { presenting = false }) } }
        .fullScreenCover(isPresented: $studying) { if let item { FlashcardStudyView(item: item, directory: store.directory(bookID)) } }
        .onAppear {
            if !initializedPage {
                initializedPage = true
                if let initialPageID, let index = item?.pages.firstIndex(where: { $0.id == initialPageID }) { pageIndex = index }
                else { pageIndex = min(pageIndex, max(0, (item?.pages.count ?? 1) - 1)) }
            }
            if store.openRecorder { store.openRecorder = false; DispatchQueue.main.async { panel = .audio } }
            // Errors can arrive while SwiftUI tears the editor down; publish them on the next run loop turn.
            commands.reportError = { message in DispatchQueue.main.async { store.error = message } }
            commands.didFinishErasing = { if let next = EraserAutoDeselect.next(autoDeselect: settings.eraserAutoDeselect, current: settings.tool, history: pencilHistory) { settings.tool = next } }
            commands.onNavigateToPDFPage = { pdfPageIdx in
                guard let currentPDF = page?.pdf, let pages = item?.pages,
                      let targetIdx = pages.firstIndex(where: { $0.pdf == currentPDF && $0.pdfPage == pdfPageIdx }) else { return }
                commands.flush()
                pageIndex = targetIdx
            }
        }
        .onChange(of: settings.color) { _, color in InkPaletteStore().remember(color) }
        .onChange(of: settings.tool) { old, new in pencilHistory.record(from: old, to: new) }
        .onChange(of: settings.readOnly) { _, value in if value { pencilPalette = nil; addingPage = false } }
        .onChange(of: settings) { _, value in ToolSettingsStore.save(value) }
    }
    private func handlePencilAction(_ action: UIPencilPreferredAction, point: CGPoint?) {
        guard !settings.readOnly, settings.pencilConnected else { return }
        commands.afterInput {
            if let tool = pencilHistory.tool(for: action, current: settings.tool) {
                pencilPalette = nil; toolPopover = nil; settings.tool = tool
            } else {
                guard var palette = PencilPalette.preferred(for: action) else { return }
                if palette == .attributes && ![.pen, .pencil, .marker, .eraser, .lasso, .shapes, .laser].contains(settings.tool) { palette = .tools }
                pencilAnchor = point
                pencilPalette = pencilPalette == palette ? nil : palette
            }
        }
    }
    private var pencilGestures: some View {
        GeometryReader { geometry in
            PencilGestureView(enabled: !settings.readOnly && settings.pencilConnected, perform: handlePencilAction)
                .popover(item: $pencilPalette, attachmentAnchor: .point(PencilPalette.anchor(pencilAnchor, in: geometry.size))) { palette in
                    switch palette {
                    case .tools: PencilToolPalette(settings: $settings, commands: commands, showColors: { pencilPalette = .colors }, showAttributes: { pencilPalette = .attributes })
                    case .colors: InkColorPalette(settings: $settings)
                    case .attributes: ToolOptionsView(tool: settings.tool, settings: $settings, openMath: { commands.flush(); panel = .math })
                    }
                }
        }
    }
    private var pageNavigation: some View {
        Menu {
            Button("Vorherige Seite") { go(-1) }.disabled(pageIndex == 0)
            Button("Nächste Seite") { go(1) }.disabled(pageIndex + 1 >= (item?.pages.count ?? 0))
            Button("Alle Seiten") { sidebar = .pages }
        } label: {
            Text("\(pageIndex + 1) von \(item?.pages.count ?? 0)").font(.system(size: 14)).foregroundStyle(Color(hex: "#9A9A9A")).padding(.horizontal, 9).frame(height: 21).background(Color(hex: "#29292A"), in: Capsule())
        }
    }
    private var tabs: some View {
        HStack(spacing: 0) {
            Button { commands.flush(); store.active = nil } label: { OriginalIcon(name: "navbar/home", size: 16).frame(width: ReferenceLayout.home, height: ReferenceLayout.tabs) }.accessibilityLabel(EditorChromeLabels.home)
            GeometryReader { geometry in
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 0) {
                        ForEach(store.opened, id: \.self) { id in
                            HStack(spacing: 0) {
                                if id == bookID {
                                    Menu {
                                        Button("Umbenennen", systemImage: "pencil") { newTitle = item?.title ?? ""; renaming = true }
                                        Button("Lesezeichen", systemImage: "bookmark") { sidebar = .bookmarks }
                                        Button("Schließen", systemImage: "xmark") { commands.flush(); store.close(id) }
                                    } label: { tabTitle(id, active: true) }.accessibilityLabel(EditorChromeLabels.documentOptions)
                                } else {
                                    Button { commands.flush(); store.active = id } label: { tabTitle(id, active: false) }
                                }
                                Button { commands.flush(); store.close(id) } label: { Image(systemName: "xmark").font(.system(size: 8)).foregroundStyle(Color(hex: "#A7ADBD")).frame(width: 40, height: ReferenceLayout.tabs) }.accessibilityLabel("\(store.item(id)?.title ?? "Tab") schließen")
                            }.font(.system(size: 14, weight: .medium)).foregroundStyle(id == bookID ? .white : Color(hex: "#A7ADBD"))
                                .frame(width: min(ReferenceLayout.tabMax, max(180, geometry.size.width / CGFloat(max(store.opened.count, 1)))), height: ReferenceLayout.tabs)
                                .background(id == bookID ? Self.row2 : .clear, in: UnevenRoundedRectangle(topLeadingRadius: 8.5, topTrailingRadius: 8.5))
                        }
                    }
                }.scrollDisabled(CGFloat(store.opened.count) * 180 <= geometry.size.width)
            }
        }.foregroundStyle(Color(hex: "#A7ADBD")).frame(height: ReferenceLayout.tabs).background(Self.row1)
    }
    private func tabTitle(_ id: String, active: Bool) -> some View {
        HStack(spacing: 8) { Text(store.item(id)?.title ?? "Unbenannt").lineLimit(1); if active { Image(systemName: "chevron.down").font(.system(size: 9)) }; Spacer(minLength: 5) }.padding(.leading, 13).frame(maxWidth: .infinity).frame(height: ReferenceLayout.tabs).contentShape(Rectangle())
    }
    private var toolbar: some View {
        let editMode = EditorEditModeTransition(readOnly: settings.readOnly)
        return GeometryReader { geometry in
            // A Pencil tap drifts a little; a scroll view that cannot scroll must not swallow it as a pan.
            ScrollView(.horizontal, showsIndicators: false) {
                ZStack {
                    HStack(spacing: 0) {
                        iconButton("navbar/sidebar", EditorChromeLabels.pageGrid, selected: sidebar == .pages) { sidebar = sidebar == .pages ? nil : .pages }
                        iconButton("navbar/search", EditorChromeLabels.searchDocument, selected: sidebar == .search) { sidebar = sidebar == .search ? nil : .search }
                        Button { sidebar = sidebar == .bookmarks ? nil : .bookmarks } label: { Image(systemName: sidebar == .bookmarks ? "bookmark.fill" : "bookmark").font(.system(size: 18)).frame(width: 36, height: 36).background(sidebar == .bookmarks ? Color(referenceHex: "#263A60") : .clear, in: RoundedRectangle(cornerRadius: 11)).frame(width: 44, height: 44) }.buttonStyle(ToolbarPressStyle()).accessibilityLabel(EditorChromeLabels.bookmarks)
                        iconButton("nexus/agent", EditorChromeLabels.assistant, selected: panel == .assistant) { commands.flush(); panel = .assistant }
                        Button { toggleEditMode() } label: {
                            let asset = OriginalAssets.image(editMode.toolbarAssetName, in: OriginalAssets.toolbar) != nil ? editMode.toolbarAssetName : "navbar/pen"
                            if editMode.readOnly {
                                HStack(spacing: 6) {
                                    OriginalIcon(name: asset, size: 20)
                                    Text(EditorChromeLabels.readOnlyMode)
                                        .font(.system(size: 14, weight: .medium))
                                        .foregroundStyle(.white)
                                        .fixedSize()
                                }
                                .padding(.horizontal, 10)
                                .frame(height: 34)
                                .background(Color.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 10))
                                .overlay {
                                    RoundedRectangle(cornerRadius: 10)
                                        .strokeBorder(Color.white.opacity(0.12), lineWidth: 1)
                                }
                                .padding(.leading, 4)
                                .frame(height: 44)
                            } else {
                                OriginalIcon(name: asset, size: 24, original: asset == "navbar/pen_selected")
                                    .frame(width: 36, height: 36)
                                    .frame(width: 44, height: 44)
                            }
                        }
                            .accessibilityLabel(editMode.accessibilityLabel)
                            .accessibilityValue(editMode.accessibilityValue)
                            .accessibilityAddTraits(editMode.showsDrawingTools ? .isSelected : [])
                        Spacer(minLength: 0)
                        if !settings.readOnly && !isInfiniteWhiteboard {
                            Button { addingPage.toggle() } label: { OriginalIcon(name: "navbar/addPage").frame(width: 44, height: 44) }.accessibilityLabel(EditorChromeLabels.addPage)
                                .goodnotesPopover(isPresented: $addingPage, arrowEdge: toolbarPopoverEdge) { PageAddPopover(currentPaper: page?.paper ?? "blank", paperColor: page?.paperColor ?? "#FFFFFF", importMedia: { kind, position in addingPage = false; if let page { pageMedia = PageMediaRequest(kind: kind, anchorID: page.id, position: position) } }) { paper, position in addingPage = false; addPage(paper, position: position) } }
                                .transition(.opacity.combined(with: .scale(scale: 0.9)))
                        }
                        Button { sharing.toggle() } label: { OriginalIcon(name: "navbar/share").frame(width: 44, height: 44) }.accessibilityLabel(EditorChromeLabels.share)
                            .goodnotesPopover(isPresented: $sharing, arrowEdge: toolbarPopoverEdge) { ExportPopover(exportPage: { sharing = false; openExport(.currentPage) }, exportAll: { sharing = false; openExport(.all) },exportNative: { sharing = false; export(.native) }, exportOriginal: item?.originalName == nil ? nil : { sharing = false; export(.original) }, printDocument: { sharing = false; printDocument() }, exportRange: { sharing = false; openExport(.selection) }, printPage: { sharing = false; printDocument(currentPage: true) }) }
                        Button { moreDocument.toggle() } label: { OriginalIcon(name: "navbar/more-circle", size: 36).frame(width: 44, height: 44) }.accessibilityLabel(EditorChromeLabels.more)
                            .goodnotesPopover(isPresented: $moreDocument, arrowEdge: toolbarPopoverEdge) {
                                DocumentMorePopover(pageNumber: pageIndex + 1, bookmarked: page?.bookmarked == true, bookmark: { bookmark() }, rename: { moreDocument = false; newTitle = item?.title ?? ""; renaming = true }, readOnly: $settings.readOnly, finger: $settings.finger, report: { moreDocument = false; panel = .report }, pageCount: item?.pages.count ?? 1, page: page, directory: store.directory(bookID), pageAction: { action in moreDocument = false; handlePageAction(action, index: pageIndex) }, rotatePage: rotatePage, goToPage: { index in moreDocument = false; commands.afterInput { pageIndex = min(max(0, index), max(0, (item?.pages.count ?? 1) - 1)) } }, clearObjects: { kind in moreDocument = false; commands.clear(kind) }, customizeToolbar: { moreDocument = false; customizingToolbar = true }, study: studyAction, present: { moreDocument = false; commands.flush(); presenting = true }, openTemplatePicker: { moreDocument = false; changingTemplate = true }, horizontalPaging: $settings.horizontalPaging)
                            }
                    }
                    if !settings.readOnly {
                    HStack(spacing: 0) {
                        // Compact Goodnotes center toolbar (gn-0003): primary tools, active secondary tool, circular ⌄ overflow pill, microphone, and accessories.
                        if settings.toolbarTools.contains(.lasso) { mainTool(.lasso, name: settings.rectangularLasso ? "newToolbar/lasso/lasso_rectangular" : "newToolbar/lasso/lasso") }
                        if settings.toolbarTools.contains(.pen) { mainTool(.pen, name: "newToolbar/writing_tools/writing_tools") }
                        if settings.toolbarTools.contains(.eraser) { mainTool(.eraser, name: "newToolbar/eraser/eraser_stroke") }
                        if settings.toolbarTools.contains(.geometry) { mainTool(.geometry, name: "newToolbar/shapes") }
                        if settings.toolbarTools.contains(.laser) { mainTool(.laser, name: "newToolbar/laser_pointer") }
                        if let secondary = activeSecondaryTool {
                            mainTool(secondary, name: secondaryToolAsset(secondary))
                                .transition(.opacity.combined(with: .scale(scale: 0.9)))
                        }
                        Button { moreTools.toggle() } label: {
                            Image(systemName: "chevron.down")
                                .font(.system(size: 12, weight: .semibold))
                                .foregroundStyle(.white)
                                .frame(width: 28, height: 28)
                                .background(Color.white.opacity(moreTools ? 0.24 : 0.14), in: Circle())
                                .frame(width: 40, height: 44)
                        }
                        .buttonStyle(ToolbarPressStyle())
                        .accessibilityLabel(EditorChromeLabels.moreTools)
                        .goodnotesPopover(isPresented: $moreTools, arrowEdge: toolbarPopoverEdge) {
                            secondaryToolsPopover
                        }
                        if !settings.hiddenToolbarItems.contains("audio") {
                            iconButton("navbar/microphone", EditorChromeLabels.audioRecording, selected: panel == .audio) {
                                commands.flush()
                                panel = .audio
                            }
                        }
                        if !settings.hiddenToolbarItems.contains("accessories") {
                        Button { accessories.toggle() } label: {
                            ZStack(alignment: .topLeading) {
                                OriginalIcon(name: "newToolbar/accessories3").position(x: 27.75, y: 22)
                                Image(systemName: "chevron.down").font(.system(size: 9)).position(x: 47.5, y: 22)
                            }.frame(width: 66, height: 44)
                        }
                            .accessibilityLabel("Zubehör").goodnotesPopover(isPresented: $accessories, arrowEdge: toolbarPopoverEdge) {
                                ReferenceToolMenu(title: "Zubehör", entries: [("Zoom-Ansicht", "newToolbar/accessories/zoom"), ("Lineal", "newToolbar/accessories/ruler"), ("Zeitmesser", "newToolbar/accessories/timer")], enabled: [0, 1, 2]) { index in accessories = false; if index == 0 { commands.flush(); zoom.visible.toggle() } else if index == 1 { ruler.visible.toggle() } else if index == 2 { studyTimer.visible ? studyTimer.close() : studyTimer.start() } }
                            }
                        }
                        Color.clear.frame(width: 3, height: 44).allowsHitTesting(false)
                    }.frame(height: 44)
                    // Holding the toolbar opens its customisation, as in the original.
                    .simultaneousGesture(LongPressGesture(minimumDuration: 0.7).onEnded { _ in customizingToolbar = true })
                    .transition(.opacity)
                    }
                }.frame(width: max(800, geometry.size.width), height: 44)
            }.scrollBounceBehavior(.basedOnSize, axes: .horizontal).scrollDisabled(geometry.size.width >= 800)
        }.frame(height: ReferenceLayout.toolbar).background(Self.row2).foregroundStyle(.white)
            .animation(EditorMotion.editMode, value: settings.readOnly)
            .animation(EditorMotion.subbar, value: settings.hiddenToolbarItems)
            .animation(EditorMotion.subbar, value: settings.toolbarTools)
            .animation(EditorMotion.selection, value: settings.tool)
    }
    private var secondaryToolsPopover: some View {
        let surface = Color(hex: "#1C1C1E")
        let card = Color(hex: "#2A2A2D")
        let divider = Color(hex: "#3A3A3D")
        return VStack(spacing: 12) {
            VStack(spacing: 0) {
                secondaryToolRow(title: EditorTool.hand.label, asset: "newToolbar/selection", selected: settings.tool == .hand) {
                    moreTools = false
                    toolPopover = nil
                    settings.tool = .hand
                }
                if !settings.hiddenToolbarItems.contains("text") {
                    Rectangle().fill(divider).frame(height: 0.5).padding(.leading, 46).padding(.trailing, 14)
                    secondaryToolRow(title: EditorTool.text.label, asset: "newToolbar/text", selected: settings.tool == .text) {
                        moreTools = false
                        toolPopover = nil
                        settings.tool = .text
                    }
                }
                if !settings.hiddenToolbarItems.contains("elements") {
                    Rectangle().fill(divider).frame(height: 0.5).padding(.leading, 46).padding(.trailing, 14)
                    secondaryToolRow(title: EditorTool.elements.label, asset: "newToolbar/element", selected: settings.tool == .elements) {
                        moreTools = false
                        toolPopover = nil
                        settings.tool = .elements
                    }
                }
                if !settings.hiddenToolbarItems.contains("image") {
                    Rectangle().fill(divider).frame(height: 0.5).padding(.leading, 46).padding(.trailing, 14)
                    secondaryToolRow(title: "Bilder", asset: "newToolbar/image", selected: false) {
                        moreTools = false
                        if let page { pageMedia = PageMediaRequest(kind: .pageImage, anchorID: page.id, position: 1) }
                    }
                }
                if !settings.hiddenToolbarItems.contains("sticky") {
                    Rectangle().fill(divider).frame(height: 0.5).padding(.leading, 46).padding(.trailing, 14)
                    secondaryToolRow(title: "Notizzettel", asset: "newToolbar/sticky_note", selected: false) {
                        moreTools = false
                        settings.readOnly = false
                        StickyPlacement.armed = true
                        settings.tool = .text
                    }
                }
                Rectangle().fill(divider).frame(height: 0.5).padding(.leading, 46).padding(.trailing, 14)
                secondaryToolRow(title: EditorChromeLabels.tape, asset: "newToolbar/writing_tools/tools/tape", selected: tapeSelected) {
                    moreTools = false
                    toolPopover = nil
                    settings.tool = .marker
                    settings.tape = true
                }
            }
            .background(card, in: RoundedRectangle(cornerRadius: 16, style: .continuous))

            Button {
                moreTools = false
                customizingToolbar = true
            } label: {
                HStack(spacing: 12) {
                    Image(systemName: "slider.horizontal.3")
                        .font(.system(size: 16, weight: .light))
                        .foregroundStyle(.white)
                        .frame(width: 22)
                    Text("Werkzeugleiste anpassen")
                        .font(.system(size: 15))
                        .foregroundStyle(.white)
                    Spacer(minLength: 8)
                    Image(systemName: "chevron.right")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(Theme.secondary)
                }
                .padding(.horizontal, 14)
                .frame(height: 46)
                .contentShape(Rectangle())
            }
            .background(card, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        }
        .padding(14)
        .frame(width: 256)
        .foregroundStyle(.white)
        .background(surface)
        .presentationBackground(surface)
        .presentationCompactAdaptation(.popover)
        .buttonStyle(.solidPlain)
    }
    private func secondaryToolRow(title: String, asset: String, selected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 12) {
                OriginalIcon(name: asset, size: 22)
                    .foregroundStyle(selected ? Color(hex: "#6BB8F7") : .white)
                    .frame(width: 22)
                Text(title)
                    .font(.system(size: 15, weight: selected ? .semibold : .regular))
                    .foregroundStyle(selected ? Color(hex: "#6BB8F7") : .white)
                Spacer(minLength: 8)
                if selected {
                    Image(systemName: "checkmark")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(Color(hex: "#6BB8F7"))
                }
            }
            .padding(.horizontal, 14)
            .frame(height: 46)
            .contentShape(Rectangle())
        }
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
    private func toggleEditMode() {
        commands.flush()
        if !settings.readOnly {
            toolPopover = nil
            colorPopover = false
            widthPopover = nil
            moreTools = false
            accessories = false
            addingPage = false
            pencilPalette = nil
        }
        withAnimation(EditorMotion.editMode) {
            EditorEditModeTransition.applyToggle(to: &settings)
        }
    }
    private func toolbarAction(_ name: String, _ label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) { OriginalIcon(name: name, size: 24).frame(width: 36, height: 36).frame(width: 50, height: 44) }
            .buttonStyle(ToolbarPressStyle()).accessibilityLabel(label)
    }
    private var toolbarDivider: some View { Rectangle().fill(Color(referenceHex: "#5D7297")).frame(width: 0.5, height: 24).padding(.horizontal, 2) }
    private func mainTool(_ tool: EditorTool, name: String) -> some View {
        let selected = settings.tool == tool || (tool == .pen && [.marker, .shapes, .pencil].contains(settings.tool))
        let selectedName = name + "_selected"
        let artwork = selected && OriginalAssets.image(selectedName, in: OriginalAssets.toolbar) != nil ? selectedName : name
        return Button {
            if selected && [.geometry, .hand, .text, .elements].contains(tool) { return }
            if selected { toolPopover = toolPopover == settings.tool ? nil : settings.tool }
            else { toolPopover = nil; settings.tool = tool }
        } label: {
            OriginalIcon(name: artwork, size: 24, original: selected && artwork != name).foregroundStyle(selected ? Color(referenceHex: "#1D1B1B") : .white).frame(width: 44, height: 34).background(selected ? Color(hex: "#D8E6F8") : .clear, in: Capsule()).frame(width: 50, height: 44)
        }.buttonStyle(ToolbarPressStyle()).accessibilityLabel(tool.label).accessibilityAddTraits(settings.tool == tool ? .isSelected : [])
            // The writing tools (pen, pencil, highlighter, tape, Draw Shape) show their options on the selected slot of the writing row.
            .goodnotesPopover(isPresented: Binding(get: { toolPopover == tool && tool != .pen }, set: { if !$0 && toolPopover == tool { toolPopover = nil } }), arrowEdge: toolbarPopoverEdge) { ToolOptionsView(tool: tool, settings: $settings, openMath: { toolPopover = nil; commands.flush(); panel = .math }) }
    }
    private var floatingControls: some View {
        GeometryReader { geometry in
            let undoTrailing = undoRedoPosition == .trailing
            let pillWidth = min(
                settings.tool == .geometry ? 459 : (settings.tool == .eraser ? 362 : min(720, 380 + CGFloat(contextColors.count) * 44)),
                max(260, geometry.size.width - 210)
            )
            let textPillWidth = min(500, max(260, geometry.size.width - 210))
            ZStack(alignment: undoTrailing ? .topTrailing : .topLeading) {
                HStack(spacing: 0) {
                    Button { commands.undo() } label: { OriginalIcon(name: "toolbar/tool_undo", size: 24).frame(width: 44, height: 45).opacity(commands.canUndo ? 1 : 0.5) }.accessibilityLabel("Widerrufen")
                    Button { commands.redo() } label: { OriginalIcon(name: "toolbar/tool_redo", size: 24).frame(width: 44, height: 45).opacity(commands.canRedo ? 1 : 0.5) }.accessibilityLabel("Wiederholen")
                }
                .foregroundStyle(.white)
                .frame(width: 89, height: 45)
                .floatingPill()
                .padding(undoTrailing ? .trailing : .leading, 7.5)

                if settings.tool == .text && !settings.readOnly {
                    let centerX = undoTrailing
                        ? min(geometry.size.width / 2, geometry.size.width - 104 - textPillWidth / 2)
                        : max(geometry.size.width / 2, 104 + textPillWidth / 2)
                    ViewThatFits(in: .horizontal) { TextFormatBar(); ScrollView(.horizontal, showsIndicators: false) { TextFormatBar() } }
                        .frame(width: textPillWidth, height: 45)
                        .floatingPill()
                        .position(x: centerX, y: 22.5)
                        .transition(.opacity)
                }
                if ![.lasso, .laser, .hand, .text, .elements].contains(settings.tool) && !settings.readOnly {
                    let centerX = undoTrailing
                        ? min(geometry.size.width / 2, geometry.size.width - 104 - pillWidth / 2)
                        : max(geometry.size.width / 2, 104 + pillWidth / 2)
                    contextPill
                        .frame(width: pillWidth, height: 45)
                        .position(x: centerX, y: 22.5)
                        .transition(.opacity)
                }
            }
            .frame(maxWidth: .infinity, alignment: undoTrailing ? .topTrailing : .topLeading)
            .padding(.top, ReferenceLayout.floatingGap)
            .animation(EditorMotion.subbar, value: settings.tool)
            .animation(EditorMotion.subbar, value: undoTrailing)
            .animation(EditorMotion.selection, value: settings.color)
            .animation(EditorMotion.selection, value: settings.width)
        }.frame(height: 58)
    }
    private var contextPill: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            if settings.tool == .geometry { ShapeContextToolbar(settings: $settings) }
            else if settings.tool == .eraser { EraserContextToolbar(settings: $settings, selectType: { toolPopover = .eraser }, clearPage: { handlePageAction(.clear, index: pageIndex) }) }
            else {
            HStack(spacing: 0) {
                // Original writing-tool row: pen, pencil, highlighter, tape, shapes. The selected tool shows its
                // body artwork with the nib layer tinted in the current ink color, plus a chevron for its options.
                writingSlot(.pen, label: "Stift").padding(.leading, 2)
                writingSlot(.pencil, label: "Bleistift")
                writingSlot(.marker, label: "Textmarker")
                Button { if tapeSelected { toolPopover = .marker } else { toolPopover = nil; settings.tool = .marker; settings.tape = true } } label: {
                    WritingToolIcon(base: "newToolbar/writing_tools/tools/tape", selected: tapeSelected, color: settings.tapeColor, colorLayer: "")
                        .frame(width: 44, height: 36).background(tapeSelected ? Color(referenceHex: "#4D8292") : .clear, in: RoundedRectangle(cornerRadius: 11)).frame(height: 45)
                }.accessibilityLabel(EditorChromeLabels.tape).accessibilityAddTraits(tapeSelected ? .isSelected : [])
                    .goodnotesPopover(isPresented: Binding(get: { toolPopover == .marker && tapeSelected }, set: { if !$0 && toolPopover == .marker { toolPopover = nil } }), arrowEdge: .top) { ToolOptionsView(tool: .marker, settings: $settings, openMath: nil, removeAllTapes: { toolPopover = nil; commands.clear(.tape) }) }
                    .simultaneousGesture(LongPressGesture(minimumDuration: 0.45).onEnded { _ in
                        if !tapeSelected { settings.tool = .marker; settings.tape = true }
                        toolPopover = .marker
                    })
                writingSlot(.shapes, label: EditorChromeLabels.drawShape)
                Rectangle().fill(Theme.border).frame(width: 0.5, height: 28).padding(.horizontal, 4)
                if tapeSelected { TapePillSection(settings: $settings) } else {
                ForEach(settings.widthPresets.indices, id: \.self) { index in
                    let width = settings.widthPresets[index]
                    Button { if settings.width == width && settings.tool != .eraser { widthPopover = index }; settings.width = width } label: {
                        Group {
                            if settings.tool == .eraser { OriginalIcon(name: "newToolbar/eraser_size/eraser_" + (width == 1 ? "small" : (width == 2 ? "medium" : "large")), size: width == 1 ? 24 : (width == 2 ? 32 : 42), original: true) }
                            else { Capsule().fill(.white).frame(width: 17, height: min(14, max(1.5, width))) }
                        }.frame(width: 37, height: 37).background(settings.width == width ? Color(hex: "#484A4D") : .clear, in: RoundedRectangle(cornerRadius: 11)).frame(width: 44, height: 45)
                    }.accessibilityLabel("Stärke \(PenWidthModel.label(points: width))")
                        .goodnotesPopover(isPresented: Binding(get: { widthPopover == index }, set: { if !$0 { widthPopover = nil } })) { StrokeOptionsPopover(settings: $settings, presetIndex: index) }
                }
                if settings.tool != .eraser {
                    ForEach(contextColors, id: \.self) { color in
                        Button { if settings.color == color { colorPopover = true } else { settings.color = color } } label: {
                            Circle().fill(Color(hex: color)).frame(width: 20, height: 20).overlay { if settings.color == color { Image(systemName: "chevron.down").font(.system(size: 8, weight: .bold)).foregroundStyle(color == Theme.inks[3] ? .black : .white) } }
                                .background { if settings.color == color { Circle().fill(Color(hex: "#484A4D")).frame(width: 30, height: 30) } }.frame(width: 44, height: 45)
                        }.accessibilityLabel("Farbe \(color)")
                    }
                }
                }
            }.frame(height: 45)
            }
        }.foregroundStyle(.white).floatingPill()
            .goodnotesPopover(isPresented: $colorPopover) { InkColorPalette(settings: $settings) }
    }
    private var contextColors: [String] { ToolPalettes.row(for: settings.tool, current: settings.color) }
    private var tapeSelected: Bool { settings.tool == .marker && settings.tape }
    private func writingSlot(_ tool: EditorTool, label: String) -> some View {
        let selected = settings.tool == tool && !(tool == .marker && settings.tape)
        return Button { if selected { toolPopover = tool } else { toolPopover = nil; settings.tape = false; settings.tool = tool } } label: {
            HStack(spacing: 0) {
                WritingToolIcon(base: writingArtwork(tool), selected: selected, color: settings.color(for: tool), colorLayer: writingColorLayer(tool))
                if selected { Image(systemName: "chevron.down").font(.system(size: 10, weight: .semibold)).frame(width: 10) }
            }.frame(width: selected ? 54 : 44, height: 36)
                .background(selected ? Color(referenceHex: "#4D8292") : .clear, in: RoundedRectangle(cornerRadius: 11))
                .frame(height: 45)
        }.accessibilityLabel(label).accessibilityAddTraits(selected ? .isSelected : [])
            // Tapping the selected tool or holding any slot opens that tool's options, like Goodnotes.
            .goodnotesPopover(isPresented: Binding(get: { toolPopover == tool && !tapeSelected }, set: { if !$0 && toolPopover == tool { toolPopover = nil } }), arrowEdge: .top) { ToolOptionsView(tool: tool, settings: $settings, openMath: { toolPopover = nil; commands.flush(); panel = .math }) }
            .simultaneousGesture(LongPressGesture(minimumDuration: 0.45).onEnded { _ in
                if !selected { settings.tape = false; settings.tool = tool }
                toolPopover = tool
            })
    }
    private func writingArtwork(_ tool: EditorTool) -> String {
        switch tool {
        case .pencil: return "newToolbar/writing_tools/tools/pencil"
        case .marker: return "newToolbar/writing_tools/tools/highlighter"
        case .shapes: return "newToolbar/pen_shapes"
        default: return "newToolbar/writing_tools/tools/" + (settings.penStyle == .fountain ? "fountain_pen" : (settings.penStyle == .brush ? "brush_pen" : "ball_pen"))
        }
    }
    private func writingColorLayer(_ tool: EditorTool) -> String {
        switch tool {
        case .pencil: return "_selected_color"
        case .marker: return "_selected_color_" + (settings.straightHighlighter ? "straight" : "freehand")
        case .shapes: return ""
        default: return "_selected_color_" + (settings.strokePattern == .dashed ? "dashed" : (settings.strokePattern == .dotted ? "dotted" : "solid"))
        }
    }
    private var penAsset: String {
        if settings.tool == .pencil { return "toolbar/tool_hb_pencil" }
        if settings.tool == .marker { return "toolbar/tool_highlighter" }
        if settings.tool == .shapes { return "toolbar/tool_shapes" }
        return "toolbar/tool_" + (settings.penStyle == .fountain ? "fountainpen" : (settings.penStyle == .brush ? "brushpen" : "ballpen"))
    }
    private func iconButton(_ name: String, _ label: String, selected: Bool = false, action: @escaping () -> Void) -> some View {
        let canvas: CGFloat = name == "navbar/search" ? 44 : (name == "navbar/microphone" ? 36 : 24)
        return Button(action: action) { OriginalIcon(name: name, size: canvas).frame(width: 36, height: 36).background(selected ? Color(referenceHex: "#263A60") : .clear, in: RoundedRectangle(cornerRadius: 11)).frame(width: 44, height: 44) }.buttonStyle(ToolbarPressStyle()).accessibilityLabel(label)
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
        guard let item, item.pages.indices.contains(index) else { return }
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
                exportRequest = ExportRequest(bookIDs: [bookID], scope: .currentPage, currentIndex: index)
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
        try ExportFiles.url(name: name, ext: ext)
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
            PrintPresenter.present(pdf: url, jobName: ExportNaming.sanitize(item.title)) { ExportFiles.remove(url) }
        } catch { store.error = error.localizedDescription }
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
                    List { TextField("Text in PDF-Hintergründen suchen",text:$query).onSubmit { searchPDF() }; ForEach(Array(searchResults.enumerated()),id:\.offset) { _,result in Button { pageIndex = result.0; panel = nil } label: { VStack(alignment:.leading) { Text("Seite \(result.0+1)").font(.caption).foregroundStyle(.secondary); Text(result.1).lineLimit(3) } } } }
                case .report: List(item?.warnings ?? [],id:\.self) { Text($0) }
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
        background(Color(hex: "#242528"), in: RoundedRectangle(cornerRadius: 18))
            .overlay { RoundedRectangle(cornerRadius: 18).strokeBorder(Theme.border, lineWidth: 0.5) }
            .shadow(color: .black.opacity(0.28), radius: 12, y: 4)
    }
}
