import Foundation
import PDFKit
import UIKit

@MainActor enum PageEditing {
    private static let pageClipboardType = "studio.nullmini.page-transfer"
    private struct PageTransferPayload: Codable {
        var sourceBookID: String
        var pageID: String
    }
    private static let sidecarSuffixes = [".drawing", ".import-preview", ".texts.json", ".images.json", ".shapes.json", ".erased-original.json"]
    nonisolated private static let managedSidecarSuffixes = [".drawing", ".import-preview", ".texts.json", ".images.json", ".shapes.json", ".erased-original.json", ".strokes.json"]
    private static func locate(_ pageID: String, bookID: String, store: LibraryStore) throws -> (LibraryItem, Int) {
        guard let item = store.item(bookID), let index = item.pages.firstIndex(where: { $0.id == pageID }) else { throw NotebookError.invalid("Die Seite ist nicht mehr vorhanden.") }
        return (item, index)
    }
    private static func commit(_ item: LibraryItem, store: LibraryStore) throws {
        store.update(item)
        guard store.item(item.id) == item else { throw NotebookError.invalid(store.error ?? "Die Seitenänderung konnte nicht gesichert werden.") }
    }
    @discardableResult static func insert(relativeTo pageID: String, after: Bool, bookID: String, store: LibraryStore, paper: String? = nil, paperColor: String? = nil, atEnd: Bool = false) throws -> Int {
        var (item, index) = try locate(pageID, bookID: bookID, store: store)
        let source = item.pages[index]
        let isCompactPDF = source.pdf != nil && source.height < PageSize.a4Height * 0.75
        let pageWidth = isCompactPDF ? PageSize.a4Width : source.width
        let pageHeight = isCompactPDF ? PageSize.a4Height : source.height
        var page = NotebookPage(width: pageWidth, height: pageHeight, paper: paper ?? source.paper, paperColor: paperColor ?? source.paperColor)
        page.rotation = source.rotation
        let position = atEnd ? item.pages.count : index + (after ? 1 : 0)
        item.pages.insert(page, at: position); item.modified = Date(); try commit(item, store: store)
        return position
    }
    @discardableResult static func insertPDF(_ url: URL, relativeTo pageID: String, position: Int, bookID: String, store: LibraryStore) throws -> Int {
        var (item, index) = try locate(pageID, bookID: bookID, store: store)
        let access = url.startAccessingSecurityScopedResource(); defer { if access { url.stopAccessingSecurityScopedResource() } }
        let data = try Data(contentsOf: url, options: .mappedIfSafe)
        guard data.count <= NotebookArchive.maxEntry, let pdf = PDFDocument(data: data), pdf.pageCount > 0 else { throw NotebookError.invalid("Die PDF-Datei ist ungültig oder zu groß.") }
        let filename = UUID().uuidString + ".pdf", destination = store.directory(bookID).appendingPathComponent(filename)
        let outlineTitles = NotebookArchive.extractOutlineTitles(from: pdf)
        var pages: [NotebookPage] = []
        for number in 0..<pdf.pageCount {
            guard let page = pdf.page(at: number) else { throw NotebookError.invalid("Eine PDF-Seite konnte nicht geladen werden.") }
            let rawSize = page.bounds(for: .cropBox).size
            guard rawSize.width.isFinite, rawSize.height.isFinite, rawSize.width > 0, rawSize.height > 0, rawSize.width <= 100000, rawSize.height <= 100000 else { throw NotebookError.invalid("Ungültige PDF-Seitengröße.") }
            let size = PageSize.normalizedToA4Width(rawSize)
            var created = NotebookPage(width: Double(size.width), height: Double(size.height), pdf: filename, pdfPage: number, paper: "blank")
            created.outlineTitle = outlineTitles[number]
            pages.append(created)
        }
        let insertion = position == 2 ? item.pages.count : index + (position == 0 ? 0 : 1)
        do {
            try data.write(to: destination, options: .atomic)
            item.pages.insert(contentsOf: pages, at: insertion); item.modified = Date(); try commit(item, store: store)
        } catch { try? FileManager.default.removeItem(at: destination); throw error }
        return insertion
    }
    @discardableResult static func duplicate(_ pageID: String, bookID: String, store: LibraryStore) throws -> Int {
        var (item, index) = try locate(pageID, bookID: bookID, store: store)
        let source = item.pages[index]
        let directory = store.directory(bookID)
        let (page, created) = try clonePageFiles(source, from: directory, to: directory)
        do {
            item.pages.insert(page, at: index + 1); item.modified = Date(); try commit(item, store: store)
            return index + 1
        } catch { for file in created { try? FileManager.default.removeItem(at: file) }; throw error }
    }

    /// Clones a page and all of its sidecars/PDF/image assets into `targetDirectory`, returning the cloned metadata and created file URLs.
    private static func clonePageFiles(_ source: NotebookPage, from sourceDirectory: URL, to targetDirectory: URL) throws -> (NotebookPage, [URL]) {
        var page = source
        page.id = UUID().uuidString
        let fm = FileManager.default
        try fm.createDirectory(at: targetDirectory, withIntermediateDirectories: true)
        var created: [URL] = []
        do {
            for layer in source.stackLayers {
                for suffix in sidecarSuffixes {
                    let from = sourceDirectory.appendingPathComponent(source.layerKey(layer) + suffix)
                    let to = targetDirectory.appendingPathComponent(page.layerKey(layer) + suffix)
                    if fm.fileExists(atPath: from.path) {
                        try fm.copyItem(at: from, to: to)
                        created.append(to)
                    }
                }
            }

            if sourceDirectory.standardizedFileURL != targetDirectory.standardizedFileURL {
                if let pdfName = source.pdf {
                    let srcPDF = sourceDirectory.appendingPathComponent(pdfName)
                    if fm.fileExists(atPath: srcPDF.path) {
                        let copiedName = page.id + "-bg.pdf"
                        let dstPDF = targetDirectory.appendingPathComponent(copiedName)
                        try fm.copyItem(at: srcPDF, to: dstPDF)
                        created.append(dstPDF)
                        page.pdf = copiedName
                    }
                }
                for layer in source.stackLayers {
                    let imgs = try PageImageDisk.load(sourceDirectory, source.layerKey(layer))
                    for img in imgs {
                        let srcAsset = sourceDirectory.appendingPathComponent(img.file)
                        let dstAsset = targetDirectory.appendingPathComponent(img.file)
                        if fm.fileExists(atPath: srcAsset.path), !fm.fileExists(atPath: dstAsset.path) {
                            try fm.copyItem(at: srcAsset, to: dstAsset)
                            created.append(dstAsset)
                        }
                    }
                }
                // Original Goodnotes archive stays in the source notebook; clear sourceNotes reference when moving across books.
                page.sourceNotes = nil
            }
            return (page, created)
        } catch {
            for file in created { try? fm.removeItem(at: file) }
            throw error
        }
    }

    /// Moves a page from `sourceBookID` into `targetBookID` (preserving drawings, texts, sticky notes, images, shapes, and PDF backgrounds).
    @discardableResult static func movePageAcrossNotebooks(_ pageID: String, from sourceBookID: String, to targetBookID: String, at destinationIndex: Int? = nil, store: LibraryStore) throws -> Int {
        if sourceBookID == targetBookID {
            return try move(pageID, to: destinationIndex ?? 0, bookID: sourceBookID, store: store)
        }
        var (sourceItem, sourceIndex) = try locate(pageID, bookID: sourceBookID, store: store)
        guard var targetItem = store.item(targetBookID), !targetItem.folder, !store.isTrashed(targetBookID) else {
            throw NotebookError.invalid("Ziel-Notizbuch nicht gefunden.")
        }
        let sourcePage = sourceItem.pages[sourceIndex]
        let (copiedPage, created) = try clonePageFiles(sourcePage, from: store.directory(sourceBookID), to: store.directory(targetBookID))
        let insertAt = min(max(0, destinationIndex ?? targetItem.pages.count), targetItem.pages.count)
        do {
            targetItem.pages.insert(copiedPage, at: insertAt)
            targetItem.modified = Date()
            try commit(targetItem, store: store)
        } catch {
            for file in created { try? FileManager.default.removeItem(at: file) }
            throw error
        }
        sourceItem.pages.remove(at: sourceIndex)
        if sourceItem.pages.isEmpty {
            var replacement = NotebookPage(width: sourcePage.width, height: sourcePage.height, paper: sourcePage.paper, paperColor: sourcePage.paperColor)
            replacement.rotation = sourcePage.rotation
            sourceItem.pages.append(replacement)
        }
        sourceItem.modified = Date()
        try commit(sourceItem, store: store)
        // No pruning here: the move can be undone. Cleanup runs at the next app launch.
        return min(sourceIndex, sourceItem.pages.count - 1)
    }

    static func copyPageToClipboard(_ pageID: String, bookID: String) {
        if let encoded = try? JSONEncoder().encode(PageTransferPayload(sourceBookID: bookID, pageID: pageID)) {
            UIPasteboard.general.setData(encoded, forPasteboardType: pageClipboardType)
        }
    }

    static func canPastePage(store: LibraryStore) -> Bool {
        guard let data = UIPasteboard.general.data(forPasteboardType: pageClipboardType),
              let payload = try? JSONDecoder().decode(PageTransferPayload.self, from: data),
              let source = store.item(payload.sourceBookID) else { return false }
        return source.pages.contains { $0.id == payload.pageID }
    }

    @discardableResult static func pastePageFromClipboard(relativeTo pageID: String, after: Bool, bookID: String, store: LibraryStore) throws -> Int {
        guard let data = UIPasteboard.general.data(forPasteboardType: pageClipboardType),
              let payload = try? JSONDecoder().decode(PageTransferPayload.self, from: data),
              let sourceItem = store.item(payload.sourceBookID),
              let sourcePage = sourceItem.pages.first(where: { $0.id == payload.pageID }) else {
            throw NotebookError.invalid("Keine kopierte Seite in der Zwischenablage.")
        }
        var (targetItem, anchorIndex) = try locate(pageID, bookID: bookID, store: store)
        let (copiedPage, created) = try clonePageFiles(sourcePage, from: store.directory(payload.sourceBookID), to: store.directory(bookID))
        let insertAt = min(max(0, anchorIndex + (after ? 1 : 0)), targetItem.pages.count)
        do {
            targetItem.pages.insert(copiedPage, at: insertAt)
            targetItem.modified = Date()
            try commit(targetItem, store: store)
            return insertAt
        } catch {
            for file in created { try? FileManager.default.removeItem(at: file) }
            throw error
        }
    }

    static func updateTemplate(_ pageID: String, paper: String, paperColor: String?, size: CGSize?, customTemplatePDF: URL?, bookID: String, store: LibraryStore) throws {
        var (item, index) = try locate(pageID, bookID: bookID, store: store)
        var page = item.pages[index]
        page.paper = paper
        page.paperColor = paperColor
        if let size, size.width > 10, size.height > 10 {
            page.width = Double(size.width)
            page.height = Double(size.height)
            page.rotation = 0
        }
        if let customTemplatePDF {
            let data = try Data(contentsOf: customTemplatePDF)
            let fileName = UUID().uuidString + ".pdf"
            try data.write(to: store.directory(bookID).appendingPathComponent(fileName), options: .atomic)
            page.pdf = fileName
            page.pdfPage = 0
        } else if page.pdf != nil && paper != "pdf" {
            // Keep existing PDF if user only changed paperColor/size? Only replace PDF when switching away from PDF explicitly or applying a non-PDF pattern.
            page.pdf = nil
            page.pdfPage = 0
        }
        item.pages[index] = page
        item.modified = Date()
        try commit(item, store: store)
        // No pruning here: the editor can still undo this change and needs the old PDF on disk.
    }
    static func rotate(_ pageID: String, turns: Int = 1, bookID: String, store: LibraryStore) throws {
        var (item, index) = try locate(pageID, bookID: bookID, store: store)
        item.pages[index].rotation = (item.pages[index].quarterTurns + turns % 4 + 4) % 4
        item.modified = Date(); try commit(item, store: store)
    }
    static func setOutline(_ title: String, pageID: String, bookID: String, store: LibraryStore) throws {
        var (item, index) = try locate(pageID, bookID: bookID, store: store)
        let value = title.trimmingCharacters(in: .whitespacesAndNewlines)
        item.pages[index].outlineTitle = value.isEmpty ? nil : value
        try commit(item, store: store)
    }
    @discardableResult static func move(_ pageID: String, to destination: Int, bookID: String, store: LibraryStore) throws -> Int {
        var (item, index) = try locate(pageID, bookID: bookID, store: store)
        let page = item.pages.remove(at: index), position = min(max(0, destination), item.pages.count)
        item.pages.insert(page, at: position); item.modified = Date(); try commit(item, store: store)
        return position
    }
    @discardableResult static func remove(_ pageID: String, clearOnly: Bool, bookID: String, store: LibraryStore) throws -> Int {
        var (item, index) = try locate(pageID, bookID: bookID, store: store)
        let old = item.pages[index]
        item.deletedPages = (item.deletedPages ?? []) + [old]
        if clearOnly {
            var replacement = old; replacement.id = UUID().uuidString; replacement.sourceNotes = nil
            item.pages[index] = replacement
        } else {
            item.pages.remove(at: index)
            if item.pages.isEmpty { var replacement = NotebookPage(width: old.width, height: old.height, paper: old.paper, paperColor: old.paperColor); replacement.rotation = old.rotation; item.pages.append(replacement) }
        }
        item.modified = Date(); try commit(item, store: store)
        return min(index, item.pages.count - 1)
    }
    @discardableResult static func restoreLast(at position: Int, bookID: String, store: LibraryStore) throws -> Int {
        guard var item = store.item(bookID), var history = item.deletedPages, let page = history.popLast() else { throw NotebookError.invalid("Es gibt keine entfernte Seite.") }
        let index = min(max(0, position), item.pages.count)
        item.pages.insert(page, at: index); item.deletedPages = history; item.modified = Date(); try commit(item, store: store)
        return index
    }

    /// Permanently empties a notebook's deleted-pages history and removes the files only those pages used.
    /// Everything else (live pages' images and PDFs that an undo may still need) is left to the guarded launch sweep.
    @discardableResult static func purgeDeletedPages(bookID: String, store: LibraryStore) throws -> Int {
        guard var item = store.item(bookID) else { throw NotebookError.invalid("Notizbuch nicht gefunden.") }
        let purged = item.deletedPages ?? []
        item.deletedPages = nil
        item.modified = Date()
        try commit(item, store: store)
        return removeFilesExclusive(to: purged, keeping: item, in: store.directory(bookID))
    }

    /// Deletes sidecars, images and PDFs of `purged` pages unless a page still in `item` references them.
    nonisolated static func removeFilesExclusive(to purged: [NotebookPage], keeping item: LibraryItem, in directory: URL) -> Int {
        let fm = FileManager.default
        var keep = Set<String>()
        var liveImagesReadable = true
        for page in item.pages {
            for suffix in managedSidecarSuffixes { keep.insert(page.id + suffix) }
            if let pdf = page.pdf { keep.insert(pdf) }
            do { for image in try PageImageDisk.load(directory, page.id) { keep.insert(image.file) } } catch { liveImagesReadable = false }
        }
        var candidates = Set<String>()
        for page in purged {
            for suffix in managedSidecarSuffixes { candidates.insert(page.id + suffix) }
            if let pdf = page.pdf { candidates.insert(pdf) }
            if liveImagesReadable, let images = try? PageImageDisk.load(directory, page.id) { for image in images { candidates.insert(image.file) } }
        }
        var removed = 0
        for name in candidates.subtracting(keep) {
            // Only plain file names inside the notebook directory, never a path.
            guard !name.contains("/"), name != NotebookCover.fileName, name != "library.json" else { continue }
            let url = directory.appendingPathComponent(name)
            if fm.fileExists(atPath: url.path), (try? fm.removeItem(at: url)) != nil { removed += 1 }
        }
        return removed
    }

    /// Lists managed asset files inside `directory` that are not referenced by any active or restorable deleted page of `item`.
    nonisolated static func orphanedFiles(for item: LibraryItem, in directory: URL) -> [URL] {
        let fm = FileManager.default
        guard let entries = try? fm.contentsOfDirectory(at: directory, includingPropertiesForKeys: [.isRegularFileKey], options: [.skipsHiddenFiles]) else {
            return []
        }
        let livePages = item.pages + (item.deletedPages ?? [])
        var referenced = Set<String>([NotebookCover.fileName, "library.json"])
        // A converted Goodnotes import keeps its original for "Original exportieren" even when no page needs it any more.
        var needsOriginalArchive = item.originalName != nil
        var imageSidecarUnreadable = false
        for page in livePages {
            for suffix in managedSidecarSuffixes {
                referenced.insert(page.id + suffix)
            }
            if let pdf = page.pdf { referenced.insert(pdf) }
            if page.sourceNotes != nil { needsOriginalArchive = true }
            do {
                for image in try PageImageDisk.load(directory, page.id) { referenced.insert(image.file) }
            } catch {
                // Fail closed: an unreadable sidecar must never turn its images into orphans.
                imageSidecarUnreadable = true
            }
        }
        if needsOriginalArchive {
            referenced.insert("original.goodnotes")
        }
        var orphans: [URL] = []
        for url in entries {
            guard (try? url.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true else { continue }
            let name = url.lastPathComponent
            if referenced.contains(name) { continue }
            if needsOriginalArchive && name.hasPrefix("attachment-") { continue }
            if imageSidecarUnreadable && name.hasPrefix("img-") { continue }
            let isManagedSidecar = managedSidecarSuffixes.contains { name.hasSuffix($0) }
            let isManagedAsset = isManagedSidecar
                || name.hasSuffix(".pdf")
                || name.hasPrefix("img-")
                || name == "original.goodnotes"
                || name.hasPrefix("attachment-")
            if isManagedAsset {
                orphans.append(url)
            }
        }
        return orphans
    }

    /// Removes all unreferenced managed asset files for `item` in `directory` and returns the count deleted.
    @discardableResult nonisolated static func pruneOrphanedFiles(for item: LibraryItem, in directory: URL) -> Int {
        let fm = FileManager.default
        var removed = 0
        for file in orphanedFiles(for: item, in: directory) {
            do {
                try fm.removeItem(at: file)
                removed += 1
            } catch {
                continue
            }
        }
        return removed
    }
}

/// Conservative, once-per-launch cleanup of unreferenced asset files.
/// Guards: runs once per process on one coordinator, never while any editor exists, only files that the
/// persisted library index does not reference and that are older than the grace period, moved to a recoverable trash.
@MainActor enum OrphanSweep {
    nonisolated static let gracePeriod: TimeInterval = 24 * 3600
    nonisolated static let trashRetention: TimeInterval = 30 * 24 * 3600
    nonisolated static let trashFolderName = ".orphan-trash"

    final class Gate: @unchecked Sendable {
        private let lock = NSLock()
        private var stopped = false
        var isOpen: Bool { lock.lock(); defer { lock.unlock() }; return !stopped }
        func stop() { lock.lock(); stopped = true; lock.unlock() }
    }

    private(set) static var didRun = false
    private(set) static var liveEditors = 0
    private static var gate: Gate?

    static func editorAppeared() { liveEditors += 1; gate?.stop() }
    static func editorDisappeared() { liveEditors = max(0, liveEditors - 1) }

    /// Whether a sweep may start now. Pure, so tests can pin it.
    static func mayRun(didRun: Bool, openDocuments: Int, liveEditors: Int, activeDocument: Bool) -> Bool {
        !didRun && openDocuments == 0 && liveEditors == 0 && !activeDocument
    }

    /// Called from every scene's onAppear; only the first call per process can do anything.
    static func runOnce(store: LibraryStore) {
        let allowed = mayRun(didRun: didRun, openDocuments: store.opened.count, liveEditors: liveEditors, activeDocument: store.active != nil)
        guard !didRun else { return }
        didRun = true
        guard allowed else { return }
        let g = Gate(); gate = g
        let root = store.root
        Task.detached(priority: .utility) {
            _ = sweep(root: root, now: Date(), grace: gracePeriod, shouldContinue: { g.isOpen })
        }
    }

    /// Sweeps every notebook of the persisted index in `root`. Fails closed (returns 0) if the index is unreadable.
    @discardableResult nonisolated static func sweep(root: URL, now: Date, grace: TimeInterval, shouldContinue: () -> Bool) -> Int {
        guard let data = try? Data(contentsOf: root.appendingPathComponent("library.json")),
              let items = try? JSONDecoder().decode([LibraryItem].self, from: data) else { return 0 }
        let trashRoot = root.appendingPathComponent(trashFolderName, isDirectory: true)
        var moved = 0
        for item in items where !item.folder {
            guard shouldContinue() else { return moved }
            moved += sweep(item: item, directory: root.appendingPathComponent(item.id, isDirectory: true), trashRoot: trashRoot, now: now, grace: grace, shouldContinue: shouldContinue)
        }
        purgeExpiredTrash(trashRoot: trashRoot, now: now)
        return moved
    }

    /// Moves orphans of one notebook older than `grace` into `trashRoot/<book id>/`.
    nonisolated static func sweep(item: LibraryItem, directory: URL, trashRoot: URL, now: Date, grace: TimeInterval, shouldContinue: () -> Bool) -> Int {
        let fm = FileManager.default
        let target = trashRoot.appendingPathComponent(item.id, isDirectory: true)
        var moved = 0
        for file in PageEditing.orphanedFiles(for: item, in: directory) {
            guard shouldContinue() else { break }
            guard let modified = (try? file.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate,
                  now.timeIntervalSince(modified) >= grace else { continue }
            do {
                try fm.createDirectory(at: target, withIntermediateDirectories: true)
                var destination = target.appendingPathComponent(file.lastPathComponent)
                if fm.fileExists(atPath: destination.path) { destination = target.appendingPathComponent(UUID().uuidString + "-" + file.lastPathComponent) }
                try fm.moveItem(at: file, to: destination)
                // The trash age counts from the move, not from the original edit.
                try? fm.setAttributes([.modificationDate: now], ofItemAtPath: destination.path)
                moved += 1
            } catch { continue }
        }
        return moved
    }

    nonisolated static func purgeExpiredTrash(trashRoot: URL, now: Date) {
        let fm = FileManager.default
        guard let books = try? fm.contentsOfDirectory(at: trashRoot, includingPropertiesForKeys: nil) else { return }
        for book in books {
            for file in (try? fm.contentsOfDirectory(at: book, includingPropertiesForKeys: [.contentModificationDateKey])) ?? [] {
                if let date = (try? file.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate, now.timeIntervalSince(date) > trashRetention {
                    try? fm.removeItem(at: file)
                }
            }
            if ((try? fm.contentsOfDirectory(atPath: book.path)) ?? []).isEmpty { try? fm.removeItem(at: book) }
        }
    }
}
