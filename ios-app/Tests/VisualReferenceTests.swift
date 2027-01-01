import XCTest
import SwiftUI
import UIKit
import PencilKit
import PDFKit
@testable import NullMini

@MainActor final class VisualReferenceTests: XCTestCase {
    func testOriginalAppCatalogsLoadOnIPad() throws {
        try XCTSkipIf(OriginalAssets.toolbar == nil, "Original Goodnotes assets are kept on the local PC only")
        for name in ["navbar/home", "navbar/sidebar", "navbar/search", "navbar/addPage", "navbar/share", "navbar/more-circle", "newToolbar/lasso/lasso", "newToolbar/writing_tools/writing_tools", "newToolbar/writing_tools/writing_tools_selected", "newToolbar/writing_tools/tools/ball_pen", "newToolbar/eraser/eraser_stroke", "newToolbar/element", "newToolbar/laser_pointer", "newToolbar/accessories", "toolbar/tool_undo", "toolbar/tool_redo"] {
            let image = try XCTUnwrap(OriginalAssets.image(name, in: OriginalAssets.toolbar), "Original asset missing: \(name)")
            XCTAssertGreaterThan(image.size.width, 0)
        }
        for name in ["custom-folder/back_cover", "custom-folder/front_cover", "custom-folder/front_highlight", "custom-folder/front_shadow", "folder-symbols/folder_icon_atom"] {
            XCTAssertNotNil(OriginalAssets.image(name, in: OriginalAssets.library), "Original folder asset missing: \(name)")
        }
        for shape in GeometricShape.allCases { XCTAssertNotNil(OriginalAssets.image(shape.asset, in: OriginalAssets.toolbar), "Original shape asset missing: \(shape.asset)") }
        for action in PageMenuAction.allCases { XCTAssertNotNil(OriginalAssets.image(action.asset, in: action.catalog), "Original page action asset missing: \(action.asset)") }
        for name in ["segmentedControl/file-04", "segmentedControl/document-outline", "segmentedControl/Transcripts", "general/bookmark", "editor/palette", "alertsAndFeedback/bell-01", "layout/grid-01", "general/filter-lines", "general/cloud-blank-01"] { XCTAssertNotNil(OriginalAssets.image(name, in: OriginalAssets.icons), "Original sidebar asset missing: \(name)") }
        for name in ["files/file-06", "images/image-01", "images/camera-01", "general/download-01", "arrows/arrow-square-right"] { XCTAssertNotNil(OriginalAssets.image(name, in: OriginalAssets.icons), "Original document action asset missing: \(name)") }
        XCTAssertNotNil(OriginalAssets.image("newDocumentPopover/scan-document", in: OriginalAssets.toolbar))
        for name in ["toolbar/tool_ballpen_selected_alternate", "toolbar/tool_fountainpen_selected_alternate", "toolbar/tool_brushpen_selected_alternate", "toolbar/tool_eraser_selected_alternate", "toolbar/tool_segment_eraser_selected_alternate", "toolbar/tool_object_eraser_selected_alternate", "toolbar/tool_hb_pencil"] { XCTAssertNotNil(OriginalAssets.image(name, in: OriginalAssets.icons), name) }
        for name in ["newToolbar/lasso/lasso_mode_rectangular_selected", "newToolbar/lasso/lasso_mode_freehand_selected", "newToolbar/writing_tools/tools/pencil", "newToolbar/writing_tools/tools/tape"] { XCTAssertNotNil(OriginalAssets.image(name, in: OriginalAssets.toolbar), name) }
        for name in ["newToolbar/toggles-all", "newToolbar/toggles-some", "newToolbar/eraser_size/eraser_small_selected", "newToolbar/eraser_size/eraser_medium", "newToolbar/eraser_size/eraser_large"] { XCTAssertNotNil(OriginalAssets.image(name, in: OriginalAssets.toolbar), name) }
    }

    func testReferenceScreenCaptures() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = LibraryStore(root: root)
        let book = try XCTUnwrap(store.items.first(where: { !$0.folder }))
        await capture("library-1180x820", view: LibraryView().environmentObject(store), size: CGSize(width: 1180, height: 820), topInset: 32)
        store.open(book.id)
        await capture("editor-1180x820", view: EditorView(bookID: book.id).environmentObject(store), size: CGSize(width: 1180, height: 820), topInset: 32, tab: book.title)
        await capture("editor-portrait", view: EditorView(bookID: book.id).environmentObject(store), size: CGSize(width: 820, height: 1180), topInset: 32, tab: book.title)
        let savedSettings = ToolSettingsStore.load()
        defer { ToolSettingsStore.save(savedSettings) }
        let editorStates: [(String, EditorTool, Bool)] = [("eraser", .eraser, false), ("laser", .laser, false), ("lasso", .lasso, false), ("read-only", .pen, true)]
        for (name, tool, readOnly) in editorStates {
            var state = savedSettings; state.tool = tool; state.readOnly = readOnly
            ToolSettingsStore.save(state)
            await capture("editor-\(name)", view: EditorView(bookID: book.id, startReadOnly: readOnly).environmentObject(store), size: CGSize(width: 1180, height: 820), topInset: 32, tab: book.title)
        }
        ToolSettingsStore.save(savedSettings)
        // A fresh library holds the subject folders; one is a favourite to show the red star.
        let subject = try XCTUnwrap(store.items.first(where: { $0.folder }))
        store.toggleFavorite(subject.id)
        await capture("library-subject-folders", view: LibraryView().environmentObject(store), size: CGSize(width: 1180, height: 820), topInset: 32)
        store.toggleFavorite(subject.id)
        await capture("folder-creation", view: FolderCreationView { _, _, _ in }, size: CGSize(width: 1180, height: 820), topInset: 32)
        await capture("folder-over-library", view: LibraryView(showFolderCreation: true).environmentObject(store), size: CGSize(width: 1180, height: 820), topInset: 32)
        let school = try XCTUnwrap(store.add(title: "Schule", folder: true))
        for item in store.items where item.id != school.id { store.move(item.id, into: school.id) }
        await capture("library-filter", view: LibraryView(sidebarShown: false, menu: .filter, folderID: school.id).environmentObject(store), size: CGSize(width: 1180, height: 820), topInset: 32)
        await capture("library-layout", view: LibraryView(sidebarShown: false, menu: .layout, folderID: school.id).environmentObject(store), size: CGSize(width: 1180, height: 820), topInset: 32)
        await capture("new-notebook", view: NotebookCreationView { _, _, _, _, _ in }, size: CGSize(width: 712, height: 726))
        await capture("new-whiteboard", view: WhiteboardCreationView { _, _, _, _ in }, size: CGSize(width: 712, height: 726))
        await capture("ink-swatches", view: HStack(spacing: 24) { ForEach(Theme.inks, id: \.self) { color in Circle().fill(Color(hex: color)).frame(width: 20, height: 20) } }.frame(maxWidth: .infinity, maxHeight: .infinity).background(Theme.pill), size: CGSize(width: 264, height: 45))
        await capture("ink-palette", view: InkColorPalette(settings: .constant(ToolSettings())), size: CGSize(width: 410, height: 336))
        var shapes = ToolSettings(); shapes.tool = .geometry; shapes.color = "#FFFFFF"; shapes.fillShapes = true
        await capture("shape-toolbar", view: ShapeContextToolbar(settings: .constant(shapes), showsChrome: false).goodnotesPill(), size: CGSize(width: 459, height: 45))
        await capture("shape-color", view: InkColorPalette(settings: .constant(shapes)), size: CGSize(width: 410, height: 479))
        await capture("stroke-settings", view: StrokeOptionsPopover(settings: .constant(shapes)), size: CGSize(width: 320, height: 289))
        await capture("new-document-menu", view: NewDocumentPopover(notebook: {}, whiteboard: {}, importFile: {}, quickNote: {}, scan: {}, image: {}, camera: {}, folder: {}), size: CGSize(width: 393, height: 588))
        for tool in [EditorTool.pen, .eraser, .marker, .lasso, .shapes, .laser] {
            var state = ToolSettings(); state.tool = tool
            if tool == .marker { state.straightHighlighter = true }
            if tool == .lasso { state.rectangularLasso = true }
            if tool == .shapes { state.roundedShapes = true; state.fillShapes = true }
            await capture("tool-\(tool.rawValue)", view: ToolOptionsView(tool: tool, settings: .constant(state)), size: ToolOptionsView.panelSize(for: tool))
        }
        await capture("tool-pen-scrolled", view: ToolOptionsView(tool: .pen, settings: .constant(ToolSettings()), initiallyScrolled: true), size: ToolOptionsView.panelSize(for: .pen))
        await capture("eraser-toolbar", view: EraserContextToolbar(settings: .constant(ToolSettings()), selectType: {}, clearPage: {}).goodnotesPill(), size: CGSize(width: 362, height: 45))
        await capture("eraser-advanced", view: EraserAdvancedOptions(settings: .constant(ToolSettings()), clearPage: {}), size: EraserAdvancedOptions.size)
        await capture("writing-tools", view: WritingToolMenu(pencil: {}, customize: {}), size: CGSize(width: 320, height: 232))
        await capture("page-sidebar", view: DocumentSidebar(item: book, directory: store.directory(book.id), mode: .pages, pageIndex: .constant(0), close: {}, addPage: {}, flush: {}), size: CGSize(width: 375, height: 706))
        await capture("page-context-menu", view: PageContextPopover { _ in }, size: CGSize(width: 280, height: 618))
        await capture("add-page", view: PageAddPopover { _, _ in }, size: CGSize(width: 390, height: 650))
        await capture("export", view: ExportPopover(exportPage: {}, exportAll: {}, exportNative: {}, exportOriginal: nil, printDocument: {}), size: CGSize(width: 338.5, height: 666))
        await capture("document-more", view: DocumentMorePopover(pageNumber: 3, bookmarked: false, bookmark: {}, rename: {}, changeTemplate: { _ in }, readOnly: .constant(false), finger: .constant(true), report: {}, pageCount: 3), size: CGSize(width: 325, height: 667))
    }

    func testThumbnailIncludesSavedDrawingWithoutChangingIt() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = LibraryStore(root: root)
        var book = try XCTUnwrap(store.add(title: "Thumbnail")); book.pages[0].paper = "blank"
        let drawing = PKDrawing(strokes: [StrokeFactory.stroke(points: [CGPoint(x: 10, y: 10), CGPoint(x: 500, y: 700)], color: .red, width: 12)])
        let directory = store.directory(book.id), page = book.pages[0]
        try DrawingDisk.save(drawing, directory: directory, page: page.id)
        let before = try Data(contentsOf: DrawingDisk.url(directory, page.id))
        let image = try NotebookThumbnail.render(page: page, directory: directory)
        XCTAssertEqual(image.size.width, 160)
        XCTAssertEqual(try Data(contentsOf: DrawingDisk.url(directory, page.id)), before)
        let attachment = XCTAttachment(image: image); attachment.name = "saved-drawing-thumbnail"; attachment.lifetime = .keepAlways; add(attachment)
    }

    func testMediaImportKeepsPageCountAndImageOrientation() throws {
        let format = UIGraphicsImageRendererFormat(); format.scale = 1
        let landscape = UIGraphicsImageRenderer(size: CGSize(width: 200, height: 100), format: format).image { context in UIColor.red.setFill(); context.fill(CGRect(x: 0, y: 0, width: 200, height: 100)) }
        let portrait = UIGraphicsImageRenderer(size: CGSize(width: 100, height: 200), format: format).image { context in UIColor.blue.setFill(); context.fill(CGRect(x: 0, y: 0, width: 100, height: 200)) }
        let pdf = try DocumentMediaPDF.write([landscape, portrait])
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: pdf); try? FileManager.default.removeItem(at: root) }
        let store = LibraryStore(root: root)
        let item = try NotebookArchive.importFile(pdf, into: store, parent: nil)
        XCTAssertEqual(item.pages.count, 2)
        XCTAssertEqual(item.pages[0].width / item.pages[0].height, 2, accuracy: 0.01)
        XCTAssertEqual(item.pages[1].width / item.pages[1].height, 0.5, accuracy: 0.01)
    }

    func testOriginalWhiteboardBackgroundCanBeCreatedAndReopened() async throws {
        try XCTSkipIf(OriginalAssets.toolbar == nil, "Original Goodnotes assets are kept on the local PC only")
        for (_, templates) in WhiteboardTemplate.sections {
            for template in templates {
                for dark in [false, true] { XCTAssertNotNil(template.image(dark: dark), "Missing original preview: \(template.name)") }
            }
        }
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = LibraryStore(root: root)
        try await WhiteboardTemplate.create(WhiteboardTemplate(name: "Daily Standup"), dark: false, title: "Team", store: store, parent: nil)
        let reloaded = LibraryStore(root: root)
        let item = try XCTUnwrap(reloaded.items.first { $0.title == "Team" })
        XCTAssertEqual(item.kind, .whiteboard)
        let page = try XCTUnwrap(item.pages.first), name = try XCTUnwrap(page.pdf)
        let pdf = try XCTUnwrap(PDFDocument(url: reloaded.directory(item.id).appendingPathComponent(name)))
        XCTAssertEqual(pdf.pageCount, 1)
        XCTAssertEqual(page.width / page.height, 4 / 3, accuracy: 0.01)
        let drawing = PKDrawing(strokes: [StrokeFactory.stroke(points: [.zero, CGPoint(x: 80, y: 90)], color: .blue, width: 2)])
        try DrawingDisk.save(drawing, directory: reloaded.directory(item.id), page: page.id)
        XCTAssertEqual(try DrawingDisk.load(reloaded.directory(item.id), page.id).strokes.count, 1)
    }

    func testCustomPaletteAndRecentColorsSurviveReopening() throws {
        let suite = "nullmini-palette-test-" + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let palette = InkPaletteStore(defaults: defaults), color = "display-p3:#84DA69"
        palette.save(color); palette.remember("#123456"); palette.remember(color)
        let reopened = InkPaletteStore(defaults: defaults)
        XCTAssertEqual(reopened.saved, [color]); XCTAssertEqual(reopened.recent, [color, "#123456"])
        XCTAssertEqual(UIColor(hex: color).displayP3Hex, color)
        XCTAssertEqual(UIColor(hex: "#123456").rgbHex, "#123456")
        reopened.remove(color)
        XCTAssertTrue(InkPaletteStore(defaults: defaults).saved.isEmpty)
        XCTAssertEqual(InkPaletteStore(defaults: defaults).recent, [color, "#123456"])
    }

    /// Screens named "ref-..." are compared one to one with the reference photos.
    func testReferenceParityLibraryAndEditor() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = LibraryStore(root: root)
        let screen = CGSize(width: 1180, height: 820)
        let savedSettings: ToolSettings = ToolSettingsStore.load()
        defer { ToolSettingsStore.save(savedSettings) }
        ToolSettingsStore.save(ToolSettings())
        for item in store.items { store.trash(item.id) }

        var notebook: NullMini.LibraryItem = try XCTUnwrap(store.add(title: "Q3 5", color: "#FFFFFF"))
        for _ in 0..<5 { notebook.pages.append(NotebookPage()) }
        store.update(notebook)
        _ = try XCTUnwrap(store.add(title: "Schule", folder: true))
        var board: NullMini.LibraryItem = try XCTUnwrap(store.add(title: "Unbenanntes Whiteboard", color: "#FFFFFF"))
        board.kind = .whiteboard
        board.pages[0].width = 1122
        board.pages[0].height = 842
        board.pages[0].paper = "blank"
        board.pages[0].paperColor = "#FFFFFF"
        store.update(board)
        XCTAssertEqual(store.item(notebook.id)?.pages.count, 6)
        XCTAssertEqual(store.item(board.id)?.kind, .whiteboard)
        await capture("ref-library-stacked", view: LibraryView().environmentObject(store), size: screen, topInset: 32)
        let split = CGSize(width: 520, height: 820)
        await capture("split-library", view: LibraryView().environmentObject(store), size: split, topInset: 32)

        let first: NullMini.LibraryItem = try XCTUnwrap(store.add(title: "Unbenannt", color: "#FFFFFF"))
        let second: NullMini.LibraryItem = try XCTUnwrap(store.add(title: "Q3 Allg.", color: "#FFFFFF"))
        store.open(first.id)

        ToolSettingsStore.save(ToolSettings())
        await capture("split-editor-ink", view: EditorView(bookID: first.id, startTool: .pen).environmentObject(store),
                      size: split, topInset: 32, tab: first.title)
        await capture("split-editor-pages", view: EditorView(bookID: first.id, startSidebar: .pages).environmentObject(store),
                      size: split, topInset: 32)
        await capture("ref-editor-read-only", view: EditorView(bookID: first.id, startReadOnly: true).environmentObject(store), size: screen, topInset: 32, tab: first.title)
        XCTAssertFalse(ToolSettingsStore.load().readOnly, "The read-only capture must not be saved")

        let tools: [(String, EditorTool)] = [("ink", .pen), ("highlighter", .marker), ("eraser", .eraser), ("shapes", .geometry), ("lasso", .lasso), ("laser", .laser)]
        for (name, tool) in tools {
            var state = ToolSettings()
            state.tool = tool
            ToolSettingsStore.save(state)
            await capture("ref-editor-\(name)", view: EditorView(bookID: first.id, startTool: tool).environmentObject(store), size: screen, topInset: 32, tab: first.title)
        }

        var laser = ToolSettings()
        laser.tool = .laser
        ToolSettingsStore.save(laser)
        await capture("ref-editor-laser-popover", view: EditorView(bookID: first.id, startTool: .laser, startOptionsOpen: true).environmentObject(store), size: screen, topInset: 32, wholeWindow: true, wait: 1_200_000_000, tab: first.title)

        ToolSettingsStore.save(ToolSettings())
        store.open(second.id)
        store.open(first.id)
        XCTAssertEqual(store.opened.count, 2)
        await capture("ref-editor-two-tabs", view: EditorView(bookID: first.id).environmentObject(store), size: screen, topInset: 32, tab: first.title)
        // Search opens beside the page and narrows the third row. Six tabs, so the strip scrolls to the last one.
        var latest: String = first.id
        for title in ["Beispiel Whiteboard", "Schwerpunkte Muster", "Einstieg Beispiel", "Verlauf Beispielreihe"] {
            let extra: NullMini.LibraryItem = try XCTUnwrap(store.add(title: title, color: "#FFFFFF"))
            store.open(extra.id)
            latest = extra.id
        }
        await capture("ref-editor-search", view: EditorView(bookID: latest, startSidebar: .search).environmentObject(store), size: screen, topInset: 32, tab: "Verlauf Beispielreihe")
    }

    func testReferenceParityPopovers() async throws {
        let tools: [(String, EditorTool)] = [("pen", .pen), ("highlighter", .marker), ("draw-shape", .shapes), ("eraser-type", .eraser), ("lasso", .lasso), ("laser", .laser)]
        for (name, tool) in tools {
            var state = ToolSettings()
            state.tool = tool
            let panel: CGSize = ToolOptionsView.panelSize(for: tool)
            let size = CGSize(width: panel.width, height: min(panel.height, 580))
            await capture("ref-popover-\(name)", view: ToolOptionsView(tool: tool, settings: .constant(state)), size: size)
        }
        let werkzeuge: [EditorMenuRow] = EditorMenuCatalog.tools(hidden: [], text: {}, elements: {}, image: {}, sticky: {})
        await capture("ref-popover-werkzeuge", view: EditorMenuPopover(title: "Werkzeuge", rows: werkzeuge, customize: {}), size: CGSize(width: 320, height: 316))
        await capture("ref-popover-schreibwerkzeug", view: WritingToolMenu(pencil: {}, customize: {}), size: CGSize(width: 320, height: 227))
        let zubehoer: [EditorMenuRow] = EditorMenuCatalog.accessories(recordings: {}, zoom: {}, ruler: {}, timer: {})
        await capture("ref-popover-zubehoer", view: EditorMenuPopover(title: "Zubehör", rows: zubehoer, customize: {}), size: CGSize(width: 320, height: 316))
        await capture("ref-popover-stroke", view: StrokeOptionsPopover(settings: .constant(ToolSettings())), size: CGSize(width: 320, height: 286))
        await capture("ref-popover-colour", view: InkColorPalette(settings: .constant(ToolSettings())), size: CGSize(width: 410, height: 336))
        let portraitRoot: URL = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: portraitRoot) }
        let portraitStore = LibraryStore(root: portraitRoot)
        let portraitBook: NullMini.LibraryItem = try XCTUnwrap(portraitStore.items.first(where: { !$0.folder }))
        portraitStore.open(portraitBook.id)
        let saved: ToolSettings = ToolSettingsStore.load()
        defer { ToolSettingsStore.save(saved) }
        ToolSettingsStore.save(ToolSettings())
        await capture("ref-editor-portrait-ink", view: EditorView(bookID: portraitBook.id, startTool: .pen).environmentObject(portraitStore), size: CGSize(width: 820, height: 1180), topInset: 32, tab: portraitBook.title)
        await capture("ref-popover-eraser-advanced", view: EraserAdvancedOptions(settings: .constant(ToolSettings()), clearPage: {}), size: EraserAdvancedOptions.size)
        var shapes = ToolSettings()
        shapes.tool = .geometry
        await capture("ref-popover-shapes-stroke", view: StrokeOptionsPopover(settings: .constant(shapes)), size: CGSize(width: 320, height: 289))
        await capture("ref-popover-shapes-colour", view: InkColorPalette(settings: .constant(shapes)), size: CGSize(width: 410, height: 479))
    }

    /// Library sheets, sidebar and document popovers at the sizes of their reference photos.
    func testReferenceParitySecondaryScreens() async throws {
        let root: URL = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = LibraryStore(root: root)
        let screen = CGSize(width: 1180, height: 820)

        for item in store.items { store.trash(item.id) }

        // Synthetic stand-ins for the reference content: a cyan notebook with seven bookmarked pages and a red folder.
        var notebook: NullMini.LibraryItem = try XCTUnwrap(store.add(title: "Q2", color: "#FFFFFF"))
        try writeTextPage(to: store.directory(notebook.id).appendingPathComponent("text.pdf"), size: CGSize(width: 595, height: 842))
        for _ in 0..<20 { notebook.pages.append(NotebookPage()) }
        for index in 14..<21 {
            notebook.pages[index].bookmarked = true
            notebook.pages[index].pdf = "text.pdf"
        }
        let cover: Data = try XCTUnwrap(NotebookCover.make(color: "#52D8F5"))
        try cover.write(to: NotebookCover.url(store.directory(notebook.id)), options: .atomic)
        notebook.modified = try localDate(month: 3, day: 17, hour: 8, minute: 51)
        store.update(notebook)
        var subject: NullMini.LibraryItem = try XCTUnwrap(store.add(title: "Q3", folder: true, color: "#FF5F68"))
        subject.favorite = true
        subject.modified = try localDate(month: 2, day: 14, hour: 19, minute: 40)
        store.update(subject)
        XCTAssertEqual(FavoritePage.list(in: store.items).map(\.title), ["Q2 - P.21", "Q2 - P.20", "Q2 - P.19", "Q2 - P.18", "Q2 - P.17", "Q2 - P.16", "Q2 - P.15"])
        // Longer settle: the page previews fade in after they are rendered.
        await capture("ref-library-favourites", view: LibraryView(showFavorites: true).environmentObject(store), size: screen, topInset: 32, wait: 1_200_000_000)

        let suite: String = "nullmini-notification-capture-" + UUID().uuidString
        let defaults: UserDefaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        // Built in the local time zone, so the row reads 04:12 on any runner.
        let noteParts = DateComponents(year: 2026, month: 7, day: 6, hour: 4, minute: 12)
        let noteDate: Date = try XCTUnwrap(Calendar(identifier: .gregorian).date(from: noteParts))
        let note = AppNotification(title: "Wir haben unsere Datenschutzrichtlinie aktualisiert", message: "Mehr erfahren", timestamp: noteDate, isRead: true, category: .document)
        let notifications = NotificationStore(defaults: defaults, initialItems: [note])
        await capture("ref-library-notifications", view: NotificationsSheetView(store: notifications), size: CGSize(width: 375, height: 667))

        // Behind the folder sheet: light and dim items in the places of the reference's blurred library.
        let blurRoot: URL = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: blurRoot) }
        let blurStore = LibraryStore(root: blurRoot)
        for item in blurStore.items { blurStore.trash(item.id) }
        let covered: NullMini.LibraryItem = try XCTUnwrap(blurStore.add(title: "A", color: "#FFFFFF"))
        let greyCover: Data = try XCTUnwrap(NotebookCover.make(color: "#B7B9A8"))
        try greyCover.write(to: NotebookCover.url(blurStore.directory(covered.id)), options: .atomic)
        _ = try XCTUnwrap(blurStore.add(title: "B", folder: true, color: "#535353"))
        _ = try XCTUnwrap(blurStore.add(title: "C", color: "#FFFFFF"))
        _ = try XCTUnwrap(blurStore.addWhiteboard(title: "D", paper: "blank"))
        _ = try XCTUnwrap(blurStore.addWhiteboard(title: "E", paper: "blank"))
        await capture("ref-library-new-folder", view: LibraryView(showFolderCreation: true, sidebarShown: false).environmentObject(blurStore), size: screen, topInset: 32)

        // Green cover with a darker spine, a wider scanned-looking sheet and a selected squared page.
        var sheets: NullMini.LibraryItem = try XCTUnwrap(blurStore.add(title: "F", color: "#FFFFFF"))
        let sheetsDirectory: URL = blurStore.directory(sheets.id)
        try writeCoverPage(to: sheetsDirectory.appendingPathComponent("cover.pdf"))
        try writeTextPage(to: sheetsDirectory.appendingPathComponent("scan.pdf"), size: CGSize(width: 595, height: 769))
        sheets.pages[0].pdf = "cover.pdf"
        var scan = NotebookPage()
        scan.height = 769
        scan.pdf = "scan.pdf"
        var squared = NotebookPage()
        squared.paper = "grid"
        sheets.pages.append(scan)
        sheets.pages.append(squared)
        blurStore.update(sheets)
        await capture("ref-page-sidebar", view: DocumentSidebar(item: sheets, directory: sheetsDirectory, mode: .pages, pageIndex: .constant(2), close: {}, addPage: {}, flush: {}), size: CGSize(width: 375, height: 706), wait: 1_200_000_000)
        await capture("ref-popover-export", view: ExportPopover(exportPage: {}, exportAll: {}, exportNative: {}, exportOriginal: nil, printDocument: {}), size: CGSize(width: 338.5, height: 666))
        await capture("ref-popover-export-bottom", view: ExportPopover(exportPage: {}, exportAll: {}, exportNative: {}, exportOriginal: nil, printDocument: {}, startsAtBottom: true), size: CGSize(width: 338.5, height: 666))
        await capture("ref-popover-add-page", view: PageAddPopover(canScan: true, canUseCamera: true) { _, _ in }, size: CGSize(width: 390, height: 650))
        await capture("ref-popover-page-menu", view: PageContextPopover { _ in }, size: CGSize(width: 280, height: 618))
        await capture("ref-popover-more", view: DocumentMorePopover(pageNumber: 3, bookmarked: false, bookmark: {}, rename: {}, changeTemplate: { _ in }, readOnly: .constant(false), finger: .constant(true), report: {}, pageCount: 3), size: CGSize(width: 325, height: 667))
        await capture("ref-sheet-notebook", view: NotebookCreationView { _, _, _, _, _ in }, size: CGSize(width: 712, height: 726))
        let savedLanguage: String? = UserDefaults.standard.string(forKey: "nullmini.language")
        defer { UserDefaults.standard.set(savedLanguage, forKey: "nullmini.language") }
        UserDefaults.standard.set("Deutsch", forKey: "nullmini.language")
        await capture("ref-sheet-whiteboard", view: WhiteboardCreationView { _, _, _, _ in }, size: CGSize(width: 712, height: 726))
    }

    private func localDate(month: Int, day: Int, hour: Int, minute: Int) throws -> Date {
        let parts = DateComponents(year: 2026, month: month, day: day, hour: hour, minute: minute)
        return try XCTUnwrap(Calendar(identifier: .gregorian).date(from: parts))
    }

    /// A white sheet with grey bars where a scanned worksheet has its lines of text.
    private func writeTextPage(to url: URL, size: CGSize) throws {
        let bounds = CGRect(origin: .zero, size: size)
        try UIGraphicsPDFRenderer(bounds: bounds).writePDF(to: url) { context in
            context.beginPage()
            UIColor.white.setFill()
            context.fill(bounds)
            UIColor(white: 0.3, alpha: 1).setFill()
            context.fill(CGRect(x: 120, y: 40, width: 270, height: 9))
            for line in 0..<22 {
                let width: CGFloat = 240 + CGFloat((line * 67) % 190)
                context.fill(CGRect(x: 70, y: 80 + CGFloat(line) * 16, width: width, height: 5))
            }
        }
    }

    private func writeCoverPage(to url: URL) throws {
        let bounds = CGRect(x: 0, y: 0, width: 595, height: 842)
        try UIGraphicsPDFRenderer(bounds: bounds).writePDF(to: url) { context in
            context.beginPage()
            UIColor(displayP3Red: 113.0 / 255.0, green: 224.0 / 255.0, blue: 166.0 / 255.0, alpha: 1).setFill()
            context.fill(bounds)
            UIColor(displayP3Red: 75.0 / 255.0, green: 166.0 / 255.0, blue: 115.0 / 255.0, alpha: 1).setFill()
            context.fill(CGRect(x: 505, y: 0, width: 32, height: 842))
        }
    }

    private static func views<T: UIView>(in view: UIView) -> [T] {
        ((view as? T).map { [$0] } ?? []) + view.subviews.flatMap { views(in: $0) as [T] }
    }

    private func capture<V: View>(_ name: String, view: V, size: CGSize, topInset: CGFloat = 0, wholeWindow: Bool = false, wait: UInt64 = 400_000_000, tab: String? = nil) async {
        let root = AnyView(view.preferredColorScheme(.dark))
        let host = UIHostingController(rootView: topInset == 0 ? AnyView(root.ignoresSafeArea()) : root)
        host.overrideUserInterfaceStyle = .dark
        // Attach the presentation window to the scene before making it visible.
        let window: UIWindow
        if wholeWindow, let scene = UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene }).first {
            window = UIWindow(windowScene: scene)
            window.frame = CGRect(origin: .zero, size: size)
        } else {
            window = UIWindow(frame: CGRect(origin: .zero, size: size))
        }
        window.rootViewController = host; window.makeKeyAndVisible()
        host.view.frame = window.bounds; host.view.setNeedsLayout(); host.view.layoutIfNeeded()
        host.additionalSafeAreaInsets = UIEdgeInsets(top: max(0, topInset - host.view.safeAreaInsets.top), left: 0, bottom: 0, right: 0)
        host.view.setNeedsLayout(); host.view.layoutIfNeeded()
        try? await Task.sleep(nanoseconds: wait)
        host.view.layoutIfNeeded()
        if let tab {
            // An editor capture shows the tab of the opened document, inside the visible part of the strip.
            let markers: [ActiveTabMarker.Marker] = Self.views(in: host.view)
            XCTAssertEqual(markers.map { $0.title }, [tab], "Active tab: \(name)")
            if let marker = markers.first {
                XCTAssertTrue(marker.convert(marker.bounds, to: host.view).intersects(host.view.bounds), "Active tab off screen: \(name)")
            }
        }
        let format = UIGraphicsImageRendererFormat(); format.scale = 2
        // A window snapshot is blank in the test host, so a popover is drawn over the editor by hand.
        if wholeWindow {
            // Wait for the real presentation rather than assuming a fixed deadline.
            for _ in 0..<200 {
                if let popover = host.presentedViewController as? GoodnotesPopoverHost,
                   !popover.isBeingPresented, popover.phase == .open { break }
                try? await Task.sleep(for: .milliseconds(50))
                host.view.layoutIfNeeded()
            }
        }
        let presented: UIViewController? = host.presentedViewController
        if wholeWindow {
            XCTAssertTrue(presented?.presentationController is UIPopoverPresentationController, "No popover presented: \(name)")
            XCTAssertEqual((presented as? GoodnotesPopoverHost)?.phase, .open, "Popover animation incomplete: \(name)")
        }
        let surface: UIView = wholeWindow ? host.view! : (presented?.view ?? host.view!)
        let image = UIGraphicsImageRenderer(size: size, format: format).image { context in
            surface.drawHierarchy(in: CGRect(origin: .zero, size: size), afterScreenUpdates: true)
            if wholeWindow, let popover: UIView = presented?.view {
                let frame: CGRect = popover.convert(popover.bounds, to: window)
                context.cgContext.saveGState()
                UIBezierPath(roundedRect: frame, cornerRadius: PopoverMetrics.radius).addClip()
                popover.drawHierarchy(in: frame, afterScreenUpdates: true)
                context.cgContext.restoreGState()
            }
        }
        if let cgImage = image.cgImage {
            var pixels = [UInt8](repeating: 0, count: 64 * 64 * 4)
            pixels.withUnsafeMutableBytes { bytes in
                let context = CGContext(data: bytes.baseAddress, width: 64, height: 64, bitsPerComponent: 8, bytesPerRow: 256, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
                context?.draw(cgImage, in: CGRect(x: 0, y: 0, width: 64, height: 64))
            }
            var visiblePixels = 0
            var colours: Set<Int> = []
            for index in stride(from: 0, to: pixels.count, by: 4) {
                let brightness = Int(pixels[index]) + Int(pixels[index + 1]) + Int(pixels[index + 2])
                if brightness > 90 { visiblePixels += 1 }
                colours.insert(Int(pixels[index]) << 16 | Int(pixels[index + 1]) << 8 | Int(pixels[index + 2]))
            }
            XCTAssertGreaterThan(colours.count, 4, "Flat reference capture: \(name)")
            XCTAssertGreaterThan(visiblePixels, 8, "Blank reference capture: \(name)")
            if tab != nil {
                // The white page really is there: right of a sidebar and below the bars.
                var white = 0
                var total = 0
                for row in 20..<60 {
                    for column in 26..<60 {
                        let index = (row * 64 + column) * 4
                        total += 1
                        if pixels[index] > 225 && pixels[index + 1] > 225 && pixels[index + 2] > 225 { white += 1 }
                    }
                }
                XCTAssertGreaterThan(Double(white) / Double(total), 0.3, "No page in editor capture: \(name)")
            }
        }
        XCTAssertEqual(image.size, size, name)
        let attachment = XCTAttachment(image: image); attachment.name = name; attachment.lifetime = .keepAlways; add(attachment)
        if wholeWindow { host.dismiss(animated: false, completion: nil) }
        window.isHidden = true
    }

    /// Really presented popovers: the editor bar, the system presentation and our background in one picture.
    func testPresentedPopoverCaptures() async throws {
        try await captureLivePopover("live-popover-pen", view: ToolOptionsView(tool: .pen, settings: .constant(ToolSettings())))
        try await captureLivePopover("live-popover-pen-settings", view: ToolOptionsView(tool: .pen, settings: .constant(ToolSettings()), initialPage: .penSettings))
        try await captureLivePopover("live-popover-more", view: DocumentMorePopover(pageNumber: 3, bookmarked: false, bookmark: {}, rename: {}, changeTemplate: { _ in }, readOnly: .constant(false), finger: .constant(true), report: {}, pageCount: 3))
    }

    private func captureLivePopover<V: View>(_ name: String, view: V) async throws {
        let size = CGSize(width: 1180, height: 820)
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let harness = ZStack(alignment: .top) {
            Color.white
            EditorColors.row2.frame(height: 90)
            Color.clear.frame(width: 44, height: 44)
                .goodnotesPopover(isPresented: .constant(true)) { view }
                .padding(.top, 46)
        }.ignoresSafeArea()
        let host = UIHostingController(rootView: harness)
        let window = UIWindow(windowScene: scene)
        window.frame = CGRect(origin: .zero, size: size)
        window.rootViewController = host
        window.makeKeyAndVisible()
        defer {
            host.dismiss(animated: false, completion: nil)
            window.isHidden = true
        }
        // A slow simulator takes seconds to present, so wait for the state and not for a fixed time.
        var presented: (GoodnotesPopoverHost, UIView, GoodnotesPopoverBackground)?
        var lastBounds = CGRect.zero
        for _ in 0..<200 {
            try await Task.sleep(for: .milliseconds(50))
            // Settled: our own growth out of the arrow has finished too.
            guard let popover = host.presentedViewController as? GoodnotesPopoverHost, !popover.isBeingPresented, popover.phase == .open,
                  let container = popover.popoverPresentationController?.containerView,
                  let background = GoodnotesPopoverPresenter.background(in: container), !background.bounds.isEmpty else { continue }
            if background.bounds == lastBounds { presented = (popover, container, background); break }
            lastBounds = background.bounds
        }
        let (popover, container, background) = try XCTUnwrap(presented, "Popover not presented and settled within 10 s: \(name)")
        try await Task.sleep(for: .milliseconds(300))
        let format = UIGraphicsImageRendererFormat(); format.scale = 2
        let image = UIGraphicsImageRenderer(size: size, format: format).image { _ in
            host.view.drawHierarchy(in: window.bounds, afterScreenUpdates: true)
            container.drawHierarchy(in: container.convert(container.bounds, to: window), afterScreenUpdates: true)
        }
        let attachment = XCTAttachment(image: image); attachment.name = name; attachment.lifetime = .keepAlways; add(attachment)

        let outline: CGPath = try XCTUnwrap(background.outline, name)
        XCTAssertEqual(background.arrowDirection, .up, name)
        var card: CGRect = background.bounds
        card.origin.y += PopoverMetrics.arrowHeight
        card.size.height -= PopoverMetrics.arrowHeight
        // At 9 pt from both edges a 34 pt corner is still outside (a 26 pt one is not), at 14 pt inside.
        for (x, dx) in [(card.minX, CGFloat(1)), (card.maxX, CGFloat(-1))] {
            for (y, dy) in [(card.minY, CGFloat(1)), (card.maxY, CGFloat(-1))] {
                XCTAssertFalse(outline.contains(CGPoint(x: x + 9 * dx, y: y + 9 * dy)), name)
                XCTAssertTrue(outline.contains(CGPoint(x: x + 14 * dx, y: y + 14 * dy)), name)
            }
        }
        let arrow: [CGFloat] = stride(from: CGFloat(0), to: background.bounds.width, by: 1).filter { outline.contains(CGPoint(x: $0, y: 6)) }
        XCTAssertFalse(arrow.isEmpty, "No arrow: \(name)")
        let arrowX: CGFloat = arrow.isEmpty ? card.midX : arrow[arrow.count / 2]

        let contentFrame: CGRect = popover.view.convert(popover.view.bounds, to: background)
        XCTAssertGreaterThanOrEqual(contentFrame.minY + popover.view.safeAreaInsets.top, card.minY - 0.5, "Content under the arrow: \(name)")

        let inArrow = try pixel(of: image, at: background.convert(CGPoint(x: arrowX, y: 8), to: window))
        let inCard = try pixel(of: image, at: background.convert(CGPoint(x: arrowX, y: card.minY + 3), to: window))
        for channel in 0..<3 {
            XCTAssertEqual(Double(inArrow[channel]), Double(inCard[channel]), accuracy: 4, "Arrow and card differ: \(name)")
        }
        XCTAssertLessThan(Int(inArrow[0]), 120, "The dark surface is missing: \(name)")

        // Shadow on the white page beside the card; the reference photo has 232 and 247.
        for (distance, range) in [(CGFloat(2), 225...240), (CGFloat(80), 243...253)] {
            let point: CGPoint = background.convert(CGPoint(x: card.maxX + distance, y: card.midY), to: window)
            let luminance = Int(try pixel(of: image, at: point)[0])
            XCTAssertTrue(range.contains(luminance), "Shadow \(distance) pt beside the card is \(luminance), expected \(range): \(name)")
        }

        host.dismiss(animated: false, completion: nil)
        for _ in 0..<200 where background.window != nil { try await Task.sleep(for: .milliseconds(50)) }
        XCTAssertNil(background.window, "Popover still shown after 10 s: \(name)")
    }

    private func pixel(of image: UIImage, at point: CGPoint) throws -> [UInt8] {
        let source = try XCTUnwrap(image.cgImage)
        let crop = try XCTUnwrap(source.cropping(to: CGRect(x: floor(point.x * image.scale), y: floor(point.y * image.scale), width: 1, height: 1)))
        var bytes = [UInt8](repeating: 0, count: 4)
        bytes.withUnsafeMutableBytes { buffer in
            let context = CGContext(data: buffer.baseAddress, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
            context?.draw(crop, in: CGRect(x: 0, y: 0, width: 1, height: 1))
        }
        return bytes
    }

    func testOriginalIconAndColorInventory() throws {
        try XCTSkipIf(OriginalAssets.toolbar == nil, "Original Goodnotes assets are kept on the local PC only")
        let groups: [(String, Bundle?, [String])] = [
            ("Toolbar", OriginalAssets.toolbar, ["navbar/home", "navbar/sidebar", "navbar/search", "navbar/pen", "navbar/pen_selected", "navbar/asterisk-01-selected", "navbar/study", "navbar/study_navigator", "navbar/microphone", "navbar/more-circle", "newToolbar/lasso/lasso", "newToolbar/lasso/lasso_rectangular", "newToolbar/selection", "newToolbar/element", "newToolbar/shapes", "newToolbar/writing_tools/writing_tools", "newToolbar/writing_tools/tools/ball_pen", "newToolbar/writing_tools/tools/brush_pen", "newToolbar/writing_tools/tools/fountain_pen", "newToolbar/accessories", "newToolbar/accessories2", "newToolbar/accessories3", "newToolbar/accessories/start_audio_recording"]),
            ("Legacy", OriginalAssets.icons, ["toolbar/tool_ballpen", "toolbar/tool_ballpen_selected", "toolbar/tool_fountainpen", "toolbar/tool_fountainpen_selected", "toolbar/tool_brushpen", "toolbar/tool_highlighter", "toolbar/tool_lasso", "toolbar/tool_shapes", "toolbar/tool_elements", "toolbar/tool_laser", "toolbar/tool_texttool", "toolbar/tool_scan", "general/search-lg"]),
            ("Library", OriginalAssets.library, ["folders/folder_blue", "folders/folder_green", "folders/folder_orange", "custom-folder/front_cover", "folder-palette/rainbow"])
        ]
        let entries = groups.flatMap { label, bundle, names in names.map { (label, bundle, $0) } }
        for (catalog, bundle, name) in entries {
            if let image = OriginalAssets.image(name, in: bundle), let data = image.pngData() {
                let attachment = XCTAttachment(data: data, uniformTypeIdentifier: "public.png")
                attachment.name = "original-" + catalog + "--" + name.replacingOccurrences(of: "/", with: "_")
                attachment.lifetime = .keepAlways; add(attachment)
            }
        }
        var sizes: [String: String] = [:]
        let format = UIGraphicsImageRendererFormat(); format.scale = 2
        let gallery = UIGraphicsImageRenderer(size: CGSize(width: 1000, height: CGFloat((entries.count + 4) / 5) * 130), format: format).image { context in
            UIColor(hex: "#2A2C2C").setFill(); context.fill(CGRect(x: 0, y: 0, width: 1000, height: CGFloat((entries.count + 4) / 5) * 130))
            for (index, entry) in entries.enumerated() {
                let x = CGFloat(index % 5) * 200, y = CGFloat(index / 5) * 130
                if let image = OriginalAssets.image(entry.2, in: entry.1) {
                    sizes[entry.0 + "/" + entry.2] = "\(image.size.width) x \(image.size.height)"
                    let fit = min(60 / image.size.width, 60 / image.size.height)
                    image.withTintColor(.white, renderingMode: .alwaysOriginal).draw(in: CGRect(x: x + 70, y: y + 8, width: image.size.width * fit, height: image.size.height * fit))
                }
                ((entry.0 + "/" + entry.2) as NSString).draw(in: CGRect(x: x + 5, y: y + 75, width: 190, height: 50), withAttributes: [.font: UIFont.systemFont(ofSize: 10), .foregroundColor: UIColor.white])
            }
        }
        let imageAttachment = XCTAttachment(image: gallery); imageAttachment.name = "original-icon-inventory"; imageAttachment.lifetime = .keepAlways; add(imageAttachment)
        var colors: [String: String] = [:]
        for name in ["Background/DocumentView/colorNavPrimary", "Background/DocumentView/colorNavSecondary", "Fill/documentView/toolbarButton", "Fill/documentView/colorNavButton", "Fill/documentView/primaryColorNavContent", "Fill/documentView/secondaryColorNavContent", "Label/DocumentView/toolbarButtonActive"] {
            if let bundle = OriginalAssets.colors, let color = UIColor(named: name, in: bundle, compatibleWith: UITraitCollection(userInterfaceStyle: .dark)) { colors[name] = color.rgbHex }
        }
        let data = try JSONSerialization.data(withJSONObject: ["imageSizes": sizes, "colors": colors], options: [.prettyPrinted, .sortedKeys])
        let attachment = XCTAttachment(data: data, uniformTypeIdentifier: "public.json"); attachment.name = "original-resource-values"; attachment.lifetime = .keepAlways; add(attachment)
    }

    func testExportOriginalDesignArtwork() throws {
        guard ProcessInfo.processInfo.environment["EXPORT_ORIGINAL_ARTWORK"] == "1" else { throw XCTSkip("Manual catalog export; set EXPORT_ORIGINAL_ARTWORK=1 in the test scheme to regenerate the original PNGs.") }
        let url = try XCTUnwrap(Bundle(for: Self.self).url(forResource: "original-artwork-names", withExtension: "json"))
        let requests = try JSONDecoder().decode([String: [String]].self, from: Data(contentsOf: url))
        var exported: [String: [String]] = [:]
        for (catalog, names) in requests {
            let bundle = catalog == "Toolbar" ? OriginalAssets.toolbar : (catalog == "Library" ? OriginalAssets.library : OriginalAssets.icons)
            for name in names {
                autoreleasepool {
                    guard let image = OriginalAssets.image(name, in: bundle), let data = image.pngData() else { return }
                    let attachment = XCTAttachment(data: data, uniformTypeIdentifier: "public.png")
                    attachment.name = "catalog-" + catalog + "--" + name.replacingOccurrences(of: "/", with: "_")
                    attachment.lifetime = .keepAlways; add(attachment)
                    exported[catalog, default: []].append(name)
                }
            }
        }
        let data = try JSONSerialization.data(withJSONObject: exported, options: [.prettyPrinted, .sortedKeys])
        let attachment = XCTAttachment(data: data, uniformTypeIdentifier: "public.json")
        attachment.name = "decoded-original-artwork"; attachment.lifetime = .keepAlways; add(attachment)
        XCTAssertGreaterThan(exported["Toolbar", default: []].count, 100)
        XCTAssertGreaterThan(exported["Icons", default: []].count, 100)
    }
}
