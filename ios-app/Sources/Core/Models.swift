import Foundation
import SwiftUI
import PencilKit
import UIKit

struct NotebookPage: Identifiable, Codable, Hashable {
    var id = UUID().uuidString
    var width: Double = 595
    var height: Double = 842
    var pdf: String?
    var pdfPage = 0
    var sourceNotes: String?
    var picturesConverted: Bool?
    var importIssues: [String]?
    /// Imported Goodnotes strokes were turned into editable PencilKit strokes; the original layer only draws what could not be.
    var inkConverted: Bool?
    /// Whiteboard ink was moved by this much onto the finite page; the original layer gets the same move.
    var inkShift: CGPoint?
    var bookmarked = false
    var paper = "lined"
    var paperColor: String?
    var rotation: Int?
    var outlineTitle: String?
    var tags: [String]?
    var links: [NoteLink]?
    var layers: [DrawingLayer]?
    var activeLayer: UUID?
    var nativeSize: CGSize { CGSize(width: width, height: height) }
    var quarterTurns: Int { ((rotation ?? 0) % 4 + 4) % 4 }
    var size: CGSize { quarterTurns % 2 == 0 ? nativeSize : CGSize(width: height, height: width) }
    func applyRotation(to context: CGContext) {
        switch quarterTurns {
        case 1: context.translateBy(x: height, y: 0); context.rotate(by: .pi / 2)
        case 2: context.translateBy(x: width, y: height); context.rotate(by: .pi)
        case 3: context.translateBy(x: 0, y: width); context.rotate(by: -.pi / 2)
        default: break
        }
    }
}

enum PageSize {
    /// Standard A4 portrait dimensions in PDF points (210 × 297 mm at 72 dpi).
    static let a4Width: Double = 595
    static let a4Height: Double = 842
    static let a4 = CGSize(width: a4Width, height: a4Height)

    /// Large logical canvas for single-surface infinite whiteboards (fast and memory-safe on iPadOS GPU/PencilKit).
    static let infiniteWhiteboard = CGSize(width: 8000, height: 8000)

    /// Scales any imported PDF page's raw CropBox size to A4 width (595 pt) while preserving its exact
    /// aspect ratio, so PDF pages and standard A4 notebook pages render at identical width and zoom
    /// without distortion. Portrait A4-like pages (within 2%) snap cleanly to exact 595 × 842 pt.
    static func normalizedToA4Width(_ raw: CGSize) -> CGSize {
        guard raw.width.isFinite, raw.height.isFinite, raw.width > 0, raw.height > 0 else {
            return a4
        }
        let aspect = Double(raw.height / raw.width)
        let a4Aspect = a4Height / a4Width
        if abs(aspect - a4Aspect) / a4Aspect < 0.02 {
            return a4
        }
        let normalizedHeight = max(120, (a4Width * aspect).rounded())
        return CGSize(width: a4Width, height: normalizedHeight)
    }
}

enum NotebookKind: String, Codable { case notebook, whiteboard, flashcards }

struct LibraryItem: Identifiable, Codable, Equatable {
    var id = UUID().uuidString
    var parent: String?
    var title: String
    var kind: NotebookKind?
    var folder = false
    var color = "#34C759"
    var symbol: String?
    var trashed: Bool?
    var favorite = false
    var created: Date?
    var modified = Date()
    var pages: [NotebookPage] = []
    var deletedPages: [NotebookPage]?
    var subject: String?
    var tags: [String]?
    var originalName: String?
    var warnings: [String] = []
    var isInfiniteWhiteboard: Bool { kind == .whiteboard }

    fileprivate func normalizedInfiniteWhiteboard() -> LibraryItem {
        guard isInfiniteWhiteboard else { return self }
        var copy = self
        if copy.pages.isEmpty {
            copy.pages = [
                NotebookPage(
                    width: Double(PageSize.infiniteWhiteboard.width),
                    height: Double(PageSize.infiniteWhiteboard.height),
                    paper: "dotted",
                    paperColor: color
                )
            ]
        } else if copy.pages.count == 1,
                  copy.pages[0].pdf == nil,
                  copy.pages[0].width == 1122,
                  copy.pages[0].height == 842 {
            copy.pages[0].width = Double(PageSize.infiniteWhiteboard.width)
            copy.pages[0].height = Double(PageSize.infiniteWhiteboard.height)
        }
        return copy
    }
}

struct ArchiveManifest: Codable {
    var version = 1
    var item: LibraryItem
}

extension Notification.Name {
    static let nullMiniItemDidSave = Notification.Name("studio.nullmini.itemDidSave")
}

@MainActor final class LibraryStore: ObservableObject {
    @Published private(set) var items: [LibraryItem] = [] {
        didSet { itemIndices = Dictionary(items.enumerated().map { ($0.element.id, $0.offset) }, uniquingKeysWith: { first, _ in first }); trashCache.removeAll(keepingCapacity: true) }
    }
    private var itemIndices: [String: Int] = [:]
    private var trashCache: [String: Bool] = [:]
    private let indexRevision = SaveRecovery.IndexRevision()
    private let saveQueue = DispatchQueue(label: "studio.nullmini.library-save", qos: .utility)
    private var pendingSave: DispatchWorkItem?
    private var saveGeneration = 0
    lazy var shelf = SelectionShelf(root: root)
    @Published var referencePage: NoteAddress?
    @Published var linkTrail: [NoteAddress] = []
    @Published var opened: [String] = []
    @Published var active: String?
    /// Requested 0-based page index when opening a notebook from a search result.
    @Published var pendingOpenPageIndex: Int?
    /// A quick recording opens its new notebook with the recorder showing.
    var openRecorder = false
    @Published var error: String?
    let root: URL
    private var writable = true
    @Published private(set) var restoredEditors: [String: UUID] = [:]
    func reloadAfterRestore(_ id: String) {
        PageImageDisk.invalidateRestoredFiles()
        PaperView.invalidateRestoredFiles()
        NotebookCover.invalidateRestoredFiles()
        restoredEditors[id] = UUID()
        if let latest = item(id) { notifyItemDidSave(latest) }
    }
    func flushForHistory(_ id: String) throws {
        try CanvasSurface.Coordinator.flushAll(in: directory(id))
        try save()
    }
    func checkpoint() {
        do { try CanvasSurface.Coordinator.flushAll(in: nil, root: root) }
        catch { self.error = error.localizedDescription }
        do { try save() }
        catch { self.error = error.localizedDescription }
    }
    init(root: URL? = nil) {
        self.root = root ?? FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0].appendingPathComponent("Notebooks", isDirectory: true)
        do {
            try FileManager.default.createDirectory(at: self.root, withIntermediateDirectories: true)
            let warnings = try SaveRecovery.recover(root: self.root)
            if !warnings.isEmpty { self.error = warnings.joined(separator: "\n") }
            let index = self.root.appendingPathComponent("library.json")
            if FileManager.default.fileExists(atPath: index.path) {
                let data = try Data(contentsOf: index)
                items = try JSONDecoder().decode([LibraryItem].self, from: data)
                indexRevision.baseline = SaveRecovery.digest(data)
            } else { try seed() }
        } catch { writable = false; self.error = "Bibliothek konnte nicht geladen werden: \(error.localizedDescription)" }
        itemIndices = Dictionary(items.enumerated().map { ($0.element.id, $0.offset) }, uniquingKeysWith: { first, _ in first })
    }
    func directory(_ id: String) -> URL { root.appendingPathComponent(id, isDirectory: true) }
    func item(_ id: String?) -> LibraryItem? {
        guard let id, let index = itemIndices[id] else { return nil }; return items[index]
    }
    func save() throws {
        guard writable else { throw NotebookError.invalid("Der gespeicherte Bibliotheksindex ist nicht lesbar und wird nicht überschrieben.") }
        pendingSave?.cancel(); pendingSave = nil; saveGeneration += 1
        let snapshot = items, location = root, revision = indexRevision
        // A synchronous checkpoint for imports and transactional page edits. Serialize with
        // deferred UI saves so an older snapshot can never overwrite a newer checkpoint.
        try saveQueue.sync { try SaveRecovery.saveIndex(snapshot, root: location, revision: revision) }
    }
    private func notifyItemDidSave(_ item: LibraryItem) {
        NotificationCenter.default.post(
            name: .nullMiniItemDidSave,
            object: item.id,
            userInfo: ["item": item, "directory": directory(item.id)]
        )
    }
    private func scheduleSave(savedItem: LibraryItem? = nil) {
        pendingSave?.cancel(); saveGeneration += 1
        let generation = saveGeneration, snapshot = items, location = root, revision = indexRevision
        let task = DispatchWorkItem { [weak self] in
            do {
                try SaveRecovery.saveIndex(snapshot, root: location, revision: revision)
                if let savedItem {
                    DispatchQueue.main.async { [weak self] in
                        guard let self, self.item(savedItem.id) == savedItem else { return }
                        self.notifyItemDidSave(savedItem)
                    }
                }
            }
            catch {
                let message = error.localizedDescription
                DispatchQueue.main.async { [weak self] in
                    guard let self, self.saveGeneration == generation else { return }
                    // Keep the current in-memory edits available for retry; never roll back
                    // an old snapshot over edits made while this write was in flight.
                    self.error = message
                }
            }
        }
        pendingSave = task; saveQueue.async(execute: task)
    }
    @discardableResult func add(title: String, parent: String? = nil, folder: Bool = false, color: String = "#34C759") -> LibraryItem? {
        guard writable else { error = "Der gespeicherte Bibliotheksindex muss zuerst wiederhergestellt werden."; return nil }
        var item = LibraryItem(parent: parent, title: title, folder: folder, color: color, pages: folder ? [] : [NotebookPage()])
        item.created = item.modified
        do {
            try FileManager.default.createDirectory(at: directory(item.id), withIntermediateDirectories: true)
            items.append(item); try save(); return item
        } catch { items.removeAll { $0.id == item.id }; self.error = error.localizedDescription; return nil }
    }
    @discardableResult func addWhiteboard(title: String, parent: String? = nil, paper: String = "dotted", color: String = "#FFFFFF") -> LibraryItem? {
        guard writable else { error = "Der gespeicherte Bibliotheksindex muss zuerst wiederhergestellt werden."; return nil }
        let page = NotebookPage(
            width: Double(PageSize.infiniteWhiteboard.width),
            height: Double(PageSize.infiniteWhiteboard.height),
            paper: paper,
            paperColor: color
        )
        var item = LibraryItem(parent: parent, title: title, kind: .whiteboard, folder: false, color: color, pages: [page])
        item.created = item.modified
        do {
            try FileManager.default.createDirectory(at: directory(item.id), withIntermediateDirectories: true)
            items.append(item); try save(); return item
        } catch { items.removeAll { $0.id == item.id }; self.error = error.localizedDescription; return nil }
    }
    func update(_ item: LibraryItem, deferred: Bool = false) {
        let normalized = item.normalizedInfiniteWhiteboard()
        guard writable, let i = itemIndices[normalized.id], items[i] != normalized else { return }
        let old = items[i]; items[i] = normalized
        if deferred { scheduleSave(savedItem: normalized); return }
        do {
            try save()
            notifyItemDidSave(normalized)
        } catch { items[i] = old; self.error = error.localizedDescription }
    }
    func move(_ id: String, into parent: String?) {
        guard var it = item(id), id != parent else { return }
        var cursor = parent; var visited = Set<String>()
        while let p = cursor { guard p != id, visited.insert(p).inserted else { return }; cursor = item(p)?.parent }
        it.parent = parent; update(it)
    }
    /// Moves multiple items into `parent` in a single atomic index save, skipping cycles and self-moves.
    func move(_ ids: [String], into parent: String?) {
        guard writable, !ids.isEmpty else { return }
        let previous = items
        var changed = false
        let now = Date()
        for id in ids {
            guard var it = item(id), id != parent else { continue }
            guard LibraryOperations.canMove(id, into: parent, lookup: { self.item($0) }) else { continue }
            guard it.parent != parent else { continue }
            it.parent = parent
            it.modified = now
            if let idx = itemIndices[id] {
                items[idx] = it
                changed = true
            }
        }
        guard changed else { return }
        do { try save() } catch { items = previous; self.error = error.localizedDescription }
    }
    /// Duplicates a single non-trashed notebook (including drawings, texts, images, shapes, PDFs, and cover).
    @discardableResult func duplicate(_ id: String) -> LibraryItem? {
        duplicateNotebooks([id]).first
    }
    /// Duplicates one or more non-trashed notebooks in a single atomic index save, rolling back disk copies on error.
    @discardableResult func duplicateNotebooks(_ ids: [String]) -> [LibraryItem] {
        guard writable, !ids.isEmpty else { return [] }
        let fm = FileManager.default
        var createdItems: [LibraryItem] = []
        var createdDirs: [URL] = []
        var titlesByParent: [String?: Set<String>] = [:]
        for existing in items where !existing.folder && !isTrashed(existing.id) {
            titlesByParent[existing.parent, default: []].insert(existing.title)
        }
        do {
            for id in ids {
                guard let source = item(id), !source.folder, !isTrashed(id) else { continue }
                var copy = source
                copy.id = UUID().uuidString
                let siblingTitles = titlesByParent[source.parent] ?? []
                copy.title = LibraryOperations.copyTitle(for: source.title, existingTitles: siblingTitles)
                titlesByParent[source.parent, default: []].insert(copy.title)
                copy.favorite = false
                copy.trashed = nil
                copy.deletedPages = nil
                let now = Date()
                copy.created = now
                copy.modified = now
                let srcDir = directory(source.id)
                let dstDir = directory(copy.id)
                if fm.fileExists(atPath: srcDir.path) {
                    try fm.copyItem(at: srcDir, to: dstDir)
                } else {
                    try fm.createDirectory(at: dstDir, withIntermediateDirectories: true)
                }
                createdDirs.append(dstDir)
                _ = PageEditing.pruneOrphanedFiles(for: copy, in: dstDir)
                createdItems.append(copy)
            }
            guard !createdItems.isEmpty else { return [] }
            let previous = items
            items.append(contentsOf: createdItems)
            do {
                try save()
                return createdItems
            } catch {
                items = previous
                for dir in createdDirs { try? fm.removeItem(at: dir) }
                self.error = error.localizedDescription
                return []
            }
        } catch {
            for dir in createdDirs { try? fm.removeItem(at: dir) }
            self.error = error.localizedDescription
            return []
        }
    }
    func open(_ id: String, pageIndex: Int? = nil) {
        guard let it = item(id), !it.folder, !isTrashed(id) else { return }
        if let pageIndex, !it.pages.isEmpty {
            let clamped = min(max(0, pageIndex), it.pages.count - 1)
            pendingOpenPageIndex = clamped
            UserDefaults.standard.set(clamped, forKey: "nullmini.lastPage." + id)
        } else {
            pendingOpenPageIndex = nil
        }
        if !opened.contains(id) { opened.append(id) }
        if active != id { DeviceRun.shared.opening(id); active = id }
    }
    func close(_ id: String) {
        opened.removeAll { $0 == id }
        if active == id {
            active = opened.last
            if active == nil { pendingOpenPageIndex = nil }
        }
    }
    func addPage(_ id: String, paper: String = "lined") {
        guard var it = item(id), !it.isInfiniteWhiteboard else { return }; var page = NotebookPage(); page.paper = paper
        it.pages.append(page); it.modified = Date(); update(it)
    }
    func toggleFavorite(_ id: String) { guard var it = item(id) else { return }; it.favorite.toggle(); update(it, deferred: true) }
    func isTrashed(_ id: String) -> Bool {
        if let cached = trashCache[id] { return cached }
        var cursor: String? = id; var seen = Set<String>()
        var result = false
        while let current = cursor, seen.insert(current).inserted, let it = item(current) {
            if let cached = trashCache[current] { result = cached; break }
            if it.trashed == true { result = true; break }; cursor = it.parent
        }
        for visited in seen { trashCache[visited] = result }; return result
    }
    func trash(_ id: String) {
        guard var it = item(id) else { return }; it.trashed = true; update(it)
        for openedID in opened where isTrashed(openedID) { close(openedID) }
    }
    func restore(_ id: String) {
        guard var it = item(id) else { return }; it.trashed = nil
        if let parent = it.parent, isTrashed(parent) { it.parent = nil }; update(it)
    }
    /// Permanently deletes an item (and all nested descendants if it is a folder) from the index and from disk.
    func deletePermanently(_ id: String) {
        guard writable, item(id) != nil else { return }
        var toDelete = Set<String>([id])
        var changed = true
        while changed {
            changed = false
            for entry in items where !toDelete.contains(entry.id) {
                if let parent = entry.parent, toDelete.contains(parent) {
                    toDelete.insert(entry.id); changed = true
                }
            }
        }
        let previous = items
        for removeID in toDelete { close(removeID) }
        items.removeAll { toDelete.contains($0.id) }
        do {
            try save()
            let fm = FileManager.default
            for removeID in toDelete {
                guard SaveRecovery.validLeaf(removeID) else { continue }
                try? fm.removeItem(at: NotebookHistory.folder(removeID, root: root))
                try? fm.removeItem(at: StudyRecords.path(root, book: removeID))
                try? fm.removeItem(at: root.appendingPathComponent(".subject-memory").appendingPathComponent(removeID))
                ToolSettingsStore.setProfile(nil, for: removeID)
                UserDefaults.standard.removeObject(forKey: PaperAppearance.key(removeID))
                let dir = directory(removeID)
                if fm.fileExists(atPath: dir.path) { try? fm.removeItem(at: dir) }
            }
        } catch {
            items = previous
            self.error = error.localizedDescription
        }
    }
    /// Permanently deletes every trashed notebook and folder and frees all associated storage on disk.
    func emptyTrash() {
        guard writable else { return }
        let trashedIDs = Set(items.filter { isTrashed($0.id) }.map(\.id))
        guard !trashedIDs.isEmpty else { return }
        let previous = items
        for removeID in trashedIDs { close(removeID) }
        items.removeAll { trashedIDs.contains($0.id) }
        do {
            try save()
            let fm = FileManager.default
            for removeID in trashedIDs {
                guard SaveRecovery.validLeaf(removeID) else { continue }
                try? fm.removeItem(at: NotebookHistory.folder(removeID, root: root))
                try? fm.removeItem(at: StudyRecords.path(root, book: removeID))
                try? fm.removeItem(at: root.appendingPathComponent(".subject-memory").appendingPathComponent(removeID))
                ToolSettingsStore.setProfile(nil, for: removeID)
                UserDefaults.standard.removeObject(forKey: PaperAppearance.key(removeID))
                let dir = directory(removeID)
                if fm.fileExists(atPath: dir.path) { try? fm.removeItem(at: dir) }
            }
        } catch {
            items = previous
            self.error = error.localizedDescription
        }
    }
    func seed() throws {
        for (title, color) in zip(Theme.subjects, Theme.folders) {
            var it = LibraryItem(title: title, folder: true, color: color); it.created = it.modified; items.append(it)
        }
        var book = LibraryItem(title: "Mein Notizbuch", color: "#255799", favorite: true, pages: [NotebookPage()]); book.created = book.modified; items.append(book)
        for it in items { try FileManager.default.createDirectory(at: directory(it.id), withIntermediateDirectories: true) }
        try save()
    }
    func acceptImported(_ item: LibraryItem) throws { items.append(item); do { try save() } catch { items.removeAll { $0.id == item.id }; throw error } }
    func acceptSynced(_ item: LibraryItem) throws {
        if let i = itemIndices[item.id] {
            let old = items[i]; items[i] = item
            do { try save() } catch { items[i] = old; throw error }
        } else {
            items.append(item)
            do { try save() } catch { items.removeAll { $0.id == item.id }; throw error }
        }
    }
}

enum DrawingDisk {
    static func url(_ directory: URL, _ page: String) -> URL { directory.appendingPathComponent("\(page).drawing") }
    static func load(_ directory: URL, _ page: String) throws -> PKDrawing {
        let url = url(directory, page)
        guard FileManager.default.fileExists(atPath: url.path) else { return PKDrawing() }
        return try PKDrawing(data: Data(contentsOf: url))
    }
    static func save(_ drawing: PKDrawing, directory: URL, page: String) throws {
        try drawing.dataRepresentation().write(to: url(directory, page), options: [.atomic, .completeFileProtectionUnlessOpen])
    }
}

enum Theme {
    static let library = Color.black
    static let sidebar = Color(hex: "#0F0F0F")
    static let canvas = Color(hex: "#1B1C1C")
    static let border = Color(hex: "#515356")
    static let secondary = Color(hex: "#98989D")
    static let accent = Color(referenceHex: "#3F8EF7")
    static let activeTool = Color(referenceHex: "#CAD2DE")
    static let top = OriginalAssets.color("Background/DocumentView/colorNavSecondary", fallback: "#23315C")
    static let toolbar = OriginalAssets.color("Background/DocumentView/colorNavPrimary", fallback: "#314B7B")
    static let pill = Color(hex: "#2A2C2C")
    static let popover = Color(hex: "#1B1C1C")
    /// Popover and sheet palette, sampled from the reference photos.
    static let surface = Color(referenceHex: "#1B1C1C")
    static let card = Color(referenceHex: "#2A2C2C")
    static let divider = Color(referenceHex: "#3F4042")
    static let activeBlue = Color(hex: "#3DA6FF")
    static let toggleGreen = Color(referenceHex: "#51B27C")
    static let destructive = Color(referenceHex: "#D95C46")
    static let libraryAccent = Color(referenceHex: "#3879BF")
    static let selectedRow = Color(referenceHex: "#343636")
    static let folders = [12, 10, 9, 5, 16, 11, 13, 4].map { ReferenceLayout.folderPalette[$0] }
    static let subjects = ["Bio", "Chemie", "Deutsch", "Englisch", "Geschichte", "Kunst", "Mathe", "Physik"]
    static let inks = ["display-p3:#E04E47", "display-p3:#69A7F8", "display-p3:#6FC35D", "#FEFDFE", "#000001", "display-p3:#EFCB4A", "#305CB0"]
    static let libraryDate: DateFormatter = {
        let formatter = DateFormatter(); formatter.locale = Locale(identifier: "de_DE"); formatter.dateFormat = "dd.MM.yyyy, HH:mm"; return formatter
    }()
}
extension Color {
    init(hex: String) { self.init(uiColor: UIColor(hex: hex)) }
    /// Screenshot samples are Display P3; ordinary persisted hex strings remain sRGB.
    init(referenceHex: String) { self.init(hex: "display-p3:" + referenceHex) }
}
extension UIColor {
    convenience init(hex: String) {
        let prefix = "display-p3:"
        let isDisplayP3 = hex.hasPrefix(prefix)
        let slice = isDisplayP3 ? hex.dropFirst(prefix.count) : hex[...]
        var n: UInt64 = 0
        for byte in slice.utf8 {
            let digit: UInt64
            switch byte {
            case 48...57: digit = UInt64(byte - 48)
            case 65...70: digit = UInt64(byte - 55)
            case 97...102: digit = UInt64(byte - 87)
            default: continue
            }
            n = (n << 4) | digit
        }
        let r = CGFloat((n >> 16) & 255) / 255, g = CGFloat((n >> 8) & 255) / 255, b = CGFloat(n & 255) / 255
        if isDisplayP3 { self.init(displayP3Red: r, green: g, blue: b, alpha: 1) }
        else { self.init(red: r, green: g, blue: b, alpha: 1) }
    }
}
