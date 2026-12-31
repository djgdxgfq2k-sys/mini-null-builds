import Foundation
import ZIPFoundation
import PDFKit
import PencilKit
import UIKit

enum NotebookArchive {
    private final class InkCacheEntry {
        let ink: OriginalInk
        init(_ ink: OriginalInk) { self.ink = ink }
    }
    private static let inkCache: NSCache<NSString, InkCacheEntry> = {
        let cache = NSCache<NSString, InkCacheEntry>(); cache.countLimit = 24; cache.totalCostLimit = 32 * 1024 * 1024; return cache
    }()
    private static let inkLock = NSLock()
    static let maxEntry = 128 * 1024 * 1024
    static let maxArchive = 512 * 1024 * 1024
    static func entries(_ url: URL) throws -> [String: Data] {
        let archive = try Archive(url: url, accessMode: .read)
        var result: [String: Data] = [:]; var total = 0
        for entry in archive {
            guard entry.type == .file else { continue }
            let path = entry.path
            guard !path.hasPrefix("/"), !path.contains("\\"), !path.split(separator: "/").contains(".."), !path.contains(":"), result[path] == nil else { throw NotebookError.invalid("Unsicherer oder doppelter ZIP-Pfad.") }
            guard UInt64(entry.uncompressedSize) <= UInt64(maxEntry), total <= maxArchive - Int(entry.uncompressedSize) else { throw NotebookError.invalid("Das Archiv ist zu groß.") }
            var data = Data()
            let checksum = try archive.extract(entry) { part in
                guard data.count <= maxEntry - part.count else { throw NotebookError.invalid("ZIP-Eintrag ist zu groß.") }
                data.append(part)
            }
            guard checksum == entry.checksum, UInt64(data.count) == entry.uncompressedSize else { throw NotebookError.invalid("ZIP-Prüfsumme stimmt nicht überein.") }
            total += data.count; result[path] = data
            guard result.count <= 20000 else { throw NotebookError.invalid("Zu viele ZIP-Einträge.") }
        }
        return result
    }
    static func write(_ entries: [String: Data], to url: URL) throws {
        let temp = url.deletingLastPathComponent().appendingPathComponent(UUID().uuidString + ".zip")
        defer { try? FileManager.default.removeItem(at: temp) }
        let archive = try Archive(url: temp, accessMode: .create)
        for name in entries.keys.sorted() {
            guard let data = entries[name] else { continue }
            try archive.addEntry(with: name, type: .file, uncompressedSize: Int64(data.count), compressionMethod: .deflate) { position, size in
                data.subdata(in: Int(position) ..< Int(position) + size)
            }
        }
        try Data(contentsOf: temp).write(to: url, options: .atomic)
    }
    @MainActor static func importFile(_ url:URL,into store:LibraryStore,parent:String?) throws -> LibraryItem {
        let item = try parseFile(url,root:store.root,parent:parent)
        do { try store.acceptImported(item); return item }
        catch { try? FileManager.default.removeItem(at:store.directory(item.id)); throw error }
    }
    @MainActor static func importAsync(_ url:URL,into store:LibraryStore,parent:String?) async throws -> LibraryItem {
        let root = store.root
        let item = try await Task.detached(priority:.userInitiated) { try parseFile(url,root:root,parent:parent) }.value
        do { try store.acceptImported(item); return item }
        catch { try? FileManager.default.removeItem(at:store.directory(item.id)); throw error }
    }
    /// Imports a `.nullmini` archive from library sync, preserving its canonical `id` and converting
    /// any portable `.strokes.json` vectors into native PencilKit drawings.
    @MainActor static func importSynced(_ url: URL, id: String, parent: String?, into store: LibraryStore) async throws -> LibraryItem {
        let root = store.root
        let (item, staging) = try await Task.detached(priority: .userInitiated) {
            try unpackSyncedNullMini(url, id: id, root: root, parent: parent)
        }.value
        let target = store.directory(id)
        let fm = FileManager.default
        let backup = root.appendingPathComponent(".sync-backup-\(UUID().uuidString)", isDirectory: true)
        var movedExisting = false
        do {
            if fm.fileExists(atPath: target.path) {
                try fm.moveItem(at: target, to: backup)
                movedExisting = true
            }
            try fm.moveItem(at: staging, to: target)
            try store.acceptSynced(item)
            if movedExisting { try? fm.removeItem(at: backup) }
            return item
        } catch {
            try? fm.removeItem(at: staging)
            if movedExisting {
                try? fm.removeItem(at: target)
                try? fm.moveItem(at: backup, to: target)
            }
            throw error
        }
    }
    private static func unpackSyncedNullMini(_ url: URL, id: String, root: URL, parent: String?) throws -> (LibraryItem, URL) {
        let files = try entries(url)
        guard let manifest = files["nullmini/manifest.json"] else { throw NotebookError.invalid("Kein gültiges NullMini-Sync-Archiv.") }
        let decoded = try JSONDecoder().decode(ArchiveManifest.self, from: manifest)
        guard decoded.version == 1 else { throw NotebookError.invalid("Neuere NullMini-Version benötigt.") }
        var item = decoded.item
        item.id = id
        item.parent = parent
        guard !item.pages.isEmpty, Set(item.pages.map(\.id)).count == item.pages.count else { throw NotebookError.invalid("Leere oder doppelte Seitenmetadaten.") }
        let allPages = item.pages + (item.deletedPages ?? [])
        guard Set(allPages.map(\.id)).count == allPages.count else { throw NotebookError.invalid("Doppelte Seitenmetadaten.") }
        for p in allPages {
            guard UUID(uuidString: p.id) != nil, p.width.isFinite, p.height.isFinite, p.width > 0, p.height > 0, p.width <= 100000, p.height <= 100000 else { throw NotebookError.invalid("Ungültige Seitenmetadaten.") }
            if let name = p.pdf { guard name == URL(fileURLWithPath: name).lastPathComponent else { throw NotebookError.invalid("Ungültiger PDF-Pfad.") } }
            guard (0...3).contains(p.rotation ?? 0) else { throw NotebookError.invalid("Ungültige Seitendrehung.") }
        }
        let staging = root.appendingPathComponent(".sync-stage-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: staging, withIntermediateDirectories: true)
        var committed = false
        defer { if !committed { try? FileManager.default.removeItem(at: staging) } }
        for (name, data) in files where name.hasPrefix("nullmini/files/") {
            let leaf = String(name.dropFirst("nullmini/files/".count))
            guard !leaf.contains("/"), !leaf.isEmpty else { throw NotebookError.invalid("Ungültiger Dateipfad.") }
            try data.write(to: staging.appendingPathComponent(leaf), options: .atomic)
        }
        // Convert portable v1 vector strokes (from legacy server notebooks) into editable PencilKit drawings.
        for page in item.pages {
            let drawingURL = DrawingDisk.url(staging, page.id)
            let strokesURL = staging.appendingPathComponent(page.id + ".strokes.json")
            if !FileManager.default.fileExists(atPath: drawingURL.path),
               FileManager.default.fileExists(atPath: strokesURL.path),
               let data = try? Data(contentsOf: strokesURL),
               let drawing = try? PortableStrokes.decode(data),
               !drawing.strokes.isEmpty {
                try DrawingDisk.save(drawing, directory: staging, page: page.id)
            }
        }
        committed = true
        return (item, staging)
    }
    private static func parseFile(_ url:URL,root:URL,parent:String?) throws -> LibraryItem {
        let access = url.startAccessingSecurityScopedResource(); defer { if access { url.stopAccessingSecurityScopedResource() } }
        var item = LibraryItem(parent: parent, title: url.deletingPathExtension().lastPathComponent)
        item.created = item.modified
        let directory = root.appendingPathComponent(item.id,isDirectory:true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        var committed = false
        defer { if !committed { try? FileManager.default.removeItem(at: directory) } }
        if url.pathExtension.lowercased() == "pdf" {
            guard let pdf = PDFDocument(url: url), pdf.pageCount > 0 else { throw NotebookError.invalid("PDF kann nicht gelesen werden.") }
            try Data(contentsOf: url).write(to: directory.appendingPathComponent("background.pdf"), options: .atomic)
            let outlineTitles = extractOutlineTitles(from: pdf)
            for i in 0 ..< pdf.pageCount {
                guard let p = pdf.page(at: i) else { continue }; let rawSize = p.bounds(for: .cropBox).size
                guard rawSize.width.isFinite, rawSize.height.isFinite, rawSize.width > 0, rawSize.height > 0, rawSize.width <= 100000, rawSize.height <= 100000 else { throw NotebookError.invalid("PDF enthält ungültige Seitengrößen.") }
                let size = PageSize.normalizedToA4Width(rawSize)
                var page = NotebookPage(width: Double(size.width), height: Double(size.height), pdf: "background.pdf", pdfPage: i, paper: "blank")
                page.outlineTitle = outlineTitles[i]
                item.pages.append(page)
            }
        } else {
            let files = try entries(url)
            if let manifest = files["nullmini/manifest.json"] {
                let decoded = try JSONDecoder().decode(ArchiveManifest.self, from: manifest)
                guard decoded.version == 1 else { throw NotebookError.invalid("Neuere NullMini-Version benötigt.") }
                let newID = item.id; item = decoded.item; item.id = newID; item.parent = parent
                guard !item.pages.isEmpty, Set(item.pages.map(\.id)).count == item.pages.count else { throw NotebookError.invalid("Leere oder doppelte Seitenmetadaten.") }
                // Paths in our manifest are validated separately from ZIP member paths.
                let allPages = item.pages + (item.deletedPages ?? [])
                guard Set(allPages.map(\.id)).count == allPages.count else { throw NotebookError.invalid("Doppelte Seitenmetadaten.") }
                for p in allPages {
                    guard UUID(uuidString: p.id) != nil, p.width.isFinite, p.height.isFinite, p.width > 0, p.height > 0, p.width <= 100000, p.height <= 100000 else { throw NotebookError.invalid("Ungültige Seitenmetadaten.") }
                    if let name = p.pdf { guard name == URL(fileURLWithPath: name).lastPathComponent else { throw NotebookError.invalid("Ungültiger PDF-Pfad.") } }
                    guard (0...3).contains(p.rotation ?? 0) else { throw NotebookError.invalid("Ungültige Seitendrehung.") }
                }
                for (name,data) in files where name.hasPrefix("nullmini/files/") {
                    let leaf = String(name.dropFirst("nullmini/files/".count))
                    guard !leaf.contains("/"), !leaf.isEmpty else { throw NotebookError.invalid("Ungültiger Dateipfad.") }
                    try data.write(to: directory.appendingPathComponent(leaf), options: .atomic)
                }
            } else {
                guard let schemaData = files["schema.pb"], let notesIndex = files["index.notes.pb"] else { throw NotebookError.invalid("Kein unterstütztes Notizarchiv.") }
                let schema = try WireMessage(schemaData)[1]?.integer ?? 0
                guard schema > 0 else { throw NotebookError.invalid("Archiv-Schema fehlt.") }
                _ = notesIndex
                // Each background PDF is stored once and shared by every page that shows one of its pages.
                var written: [String: (name: String, document: PDFDocument?)] = [:]
                var unsupported = 0
                for layout in try GoodnotesLayout.pages(files) {
                    var page = NotebookPage(sourceNotes: layout.notesPath, paper: "blank")
                    if let size = layout.size { page.width = size.width; page.height = size.height }
                    if let background = layout.background, let pdfData = files[background] {
                        if written[background] == nil {
                            let name = UUID().uuidString + ".pdf"
                            try pdfData.write(to: directory.appendingPathComponent(name), options: .atomic)
                            written[background] = (name, PDFDocument(data: pdfData))
                        }
                        if let pdf = written[background], let document = pdf.document, document.pageCount > 0 {
                            page.pdf = pdf.name; page.pdfPage = max(0, min(layout.backgroundPage, document.pageCount - 1))
                            if layout.size == nil, let box = document.page(at: page.pdfPage)?.bounds(for: .cropBox).size, box.width > 0, box.height > 0 {
                                let normalized = PageSize.normalizedToA4Width(box)
                                page.width = Double(normalized.width); page.height = Double(normalized.height)
                            }
                        }
                    }
                    // Strokes become editable PencilKit strokes. A page whose strokes cannot all be read still
                    // imports; unreadable elements stay in the original archive and its overlay draws what it can.
                    if let data = files[layout.notesPath], var ink = try? OriginalInk.read(data, convert: true) {
                        unsupported += ink.unsupported
                        // Whiteboards have no page: bring their ink onto one instead of leaving it off-page.
                        if layout.size == nil, page.pdf == nil, let box = ink.contentBounds,
                           let fit = GoodnotesLayout.whiteboardFit(box, page: page.nativeSize) {
                            page.width = Double(fit.size.width); page.height = Double(fit.size.height)
                            page.inkShift = CGPoint(x: fit.shift.tx, y: fit.shift.ty)
                            ink = ink.shifted(by: fit.shift)
                        }
                        if !ink.editable.isEmpty { try DrawingDisk.save(PKDrawing(strokes: ink.editable), directory: directory, page: page.id) }
                        if !ink.texts.isEmpty { try JSONEncoder().encode(ink.texts).write(to: directory.appendingPathComponent(page.id + ".texts.json"), options: .atomic) }
                        // Pictures stay on the original layer; their files are copied once next to the notebook.
                        for picture in ink.images {
                            let target = directory.appendingPathComponent("attachment-" + picture.attachment)
                            guard !FileManager.default.fileExists(atPath: target.path), let bytes = files["attachments/" + picture.attachment] else { continue }
                            try bytes.write(to: target, options: .atomic)
                        }
                        page.inkConverted = true
                        if ink.strokes.isEmpty && ink.images.isEmpty && ink.unsupported == 0 { page.sourceNotes = nil }
                    } else { unsupported += 1 }
                    item.pages.append(page)
                }
                if unsupported > 0 { item.warnings.append("\(unsupported) besondere Elemente (z. B. Bilder oder Spezialstifte) werden noch nicht angezeigt, bleiben aber im Original erhalten.") }
                guard !item.pages.isEmpty else { throw NotebookError.invalid("Keine lesbaren Seiten gefunden.") }
                item.originalName = url.lastPathComponent
                // The notebook's Goodnotes cover becomes its library artwork.
                if let cover = files["thumbnail.jpg"], UIImage(data: cover) != nil { try cover.write(to: directory.appendingPathComponent(NotebookCover.fileName), options: .atomic) }
                try Data(contentsOf: url).write(to: directory.appendingPathComponent("original.goodnotes"), options: .atomic)
            }
        }
        committed = true; return item
    }
    static func originalInk(page: NotebookPage, directory: URL) throws -> OriginalInk {
        guard let path = page.sourceNotes else { return OriginalInk() }
        let archive = directory.appendingPathComponent("original.goodnotes")
        let stamp = try archive.resourceValues(forKeys: [.contentModificationDateKey, .fileSizeKey])
        let key = "\(archive.standardizedFileURL.path)|\(stamp.contentModificationDate?.timeIntervalSince1970 ?? 0)|\(stamp.fileSize ?? 0)|\(path)|\(page.inkConverted == true)" as NSString
        // An immutable source layer is shared by canvas, thumbnails and export. Serializing
        // cache misses also prevents prefetch and a preview from decoding the same archive twice.
        inkLock.lock(); defer { inkLock.unlock() }
        if let cached = inkCache.object(forKey: key) { return cached.ink }
        // Converted pages keep only what could not become PencilKit strokes on the original layer.
        var ink = try OriginalInk.read(entry(path, in: archive), convert: page.inkConverted == true, overlayOnly: true)
        ink.editable = []; ink.texts = []
        if let shift = page.inkShift { ink = ink.shifted(by: CGAffineTransform(translationX: shift.x, y: shift.y)) }
        ink.loadImages(from: directory)
        let imageCost = ink.images.reduce(0) { $0 + (($1.image?.cgImage).map { $0.bytesPerRow * $0.height } ?? 0) }
        inkCache.setObject(InkCacheEntry(ink), forKey: key, cost: max(1024, imageCost + ink.strokes.count * 1024))
        return ink
    }
    /// One member of an archive, with the same safety checks as `entries`, without unpacking the rest.
    static func entry(_ path: String, in url: URL) throws -> Data {
        let archive = try Archive(url: url, accessMode: .read)
        guard let entry = archive[path], entry.type == .file else { throw NotebookError.invalid("Originale Striche fehlen.") }
        guard UInt64(entry.uncompressedSize) <= UInt64(maxEntry) else { throw NotebookError.invalid("ZIP-Eintrag ist zu groß.") }
        var data = Data()
        let checksum = try archive.extract(entry) { part in
            guard data.count <= maxEntry - part.count else { throw NotebookError.invalid("ZIP-Eintrag ist zu groß.") }
            data.append(part)
        }
        guard checksum == entry.checksum, UInt64(data.count) == entry.uncompressedSize else { throw NotebookError.invalid("ZIP-Prüfsumme stimmt nicht überein.") }
        return data
    }
    static func exportNative(item: LibraryItem, directory: URL, to url: URL) throws {
        var files = ["nullmini/manifest.json": try JSONEncoder().encode(ArchiveManifest(item: item))]
        for file in try FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil) where file.lastPathComponent != "library.json" {
            files["nullmini/files/" + file.lastPathComponent] = try Data(contentsOf: file)
        }
        try write(files, to: url)
    }
    static func exportOriginal(directory: URL, to url: URL) throws {
        // Exact byte-for-byte round trip, including ZIP metadata and unrecognized fields.
        try Data(contentsOf: directory.appendingPathComponent("original.goodnotes")).write(to: url, options: .atomic)
    }
    /// Walks a PDF's embedded table of contents (`outlineRoot`) and maps each 0-based PDF page index to its first outline label.
    static func extractOutlineTitles(from pdf: PDFDocument) -> [Int: String] {
        guard let root = pdf.outlineRoot else { return [:] }
        var titles: [Int: String] = [:]
        func walk(_ node: PDFOutline, depth: Int) {
            if depth > 0, let raw = node.label?.trimmingCharacters(in: .whitespacesAndNewlines), !raw.isEmpty {
                let target = node.destination?.page ?? (node.action as? PDFActionGoTo)?.destination.page
                if let target {
                    let index = pdf.index(for: target)
                    if index != NSNotFound, titles[index] == nil {
                        let indent = depth > 1 ? String(repeating: "  ", count: min(3, depth - 1)) : ""
                        titles[index] = indent + raw
                    }
                }
            }
            for i in 0..<node.numberOfChildren {
                if let child = node.child(at: i) { walk(child, depth: depth + 1) }
            }
        }
        walk(root, depth: 0)
        return titles
    }

    /// `includeBackground: false` leaves out the paper colour and template; `includeAnnotations: false` leaves out ink, images, shapes and text (imported PDF pages stay).
    @discardableResult @MainActor static func exportPDF(item: LibraryItem, directory: URL, to url: URL, includeBackground: Bool = true, includeAnnotations: Bool = true, mode: PDFExportMode = .flattened, searchableInk: [String: [PDFInkText]] = [:]) throws -> Int {
        guard let first = item.pages.first else { throw NotebookError.invalid("Keine Seiten vorhanden.") }
        let renderer = UIGraphicsPDFRenderer(bounds: CGRect(origin: .zero, size: first.size))
        var inks: [String: OriginalInk] = [:]
        var drawings: [String: PKDrawing] = [:]
        var texts: [String: [TextBox]] = [:]
        var pageImages: [String: [PageImage]] = [:]
        var pageShapes: [String: [PageShape]] = [:]
        var pdfCache: [String: PDFDocument] = [:]
        var skippedUnsupported = 0
        for page in item.pages {
            if !includeAnnotations { break }
            let rawInk = (try? originalInk(page: page, directory: directory)) ?? OriginalInk()
            let mask = ErasedOriginalDisk.load(directory, page.id)
            skippedUnsupported += rawInk.unsupported
            inks[page.id] = rawInk.applying(mask: mask)
            drawings[page.id] = try DrawingDisk.load(directory, page.id)
            if let loadedImages = try? PageImageDisk.load(directory, page.id), !loadedImages.isEmpty { pageImages[page.id] = loadedImages }
            if let loadedShapes = try? PageShapeDisk.load(directory, page.id), !loadedShapes.isEmpty { pageShapes[page.id] = loadedShapes }
            let textURL = directory.appendingPathComponent(page.id + ".texts.json")
            if FileManager.default.fileExists(atPath: textURL.path) { texts[page.id] = try JSONDecoder().decode([TextBox].self, from: Data(contentsOf: textURL)) }
        }
        var inkAnnotations: [Int: [InkAnnotationSpec]] = [:]
        try renderer.writePDF(to: url) { context in
            for (pageNumber, page) in item.pages.enumerated() {
                let bounds = CGRect(origin: .zero, size: page.nativeSize)
                context.beginPage(withBounds: CGRect(origin: .zero, size: page.size), pageInfo: [:])
                let c = context.cgContext; c.saveGState(); page.applyRotation(to: c)
                if includeBackground { UIColor(hex: page.paperColor ?? "#FFFFFF").setFill(); c.fill(bounds) }
                if let name = page.pdf {
                    let doc = pdfCache[name] ?? PDFDocument(url: directory.appendingPathComponent(name))
                    if let doc { pdfCache[name] = doc }
                    if let p = doc?.page(at: page.pdfPage) {
                        c.saveGState(); c.translateBy(x: 0, y: bounds.height); c.scaleBy(x: 1, y: -1)
                        let originalBounds = p.bounds(for: .cropBox)
                        if originalBounds.width > 0, originalBounds.height > 0 {
                            c.scaleBy(x: bounds.width / originalBounds.width, y: bounds.height / originalBounds.height)
                            c.translateBy(x: -originalBounds.minX, y: -originalBounds.minY); p.draw(with: .cropBox, to: c)
                        }
                        c.restoreGState()
                    }
                } else if includeBackground { PaperView.paint(c, bounds: bounds, paper: page.paper) }
                inks[page.id]?.draw(in: c)
                if let imgs = pageImages[page.id] { PageImageDisk.draw(imgs, directory: directory, in: c) }
                if let drawing = drawings[page.id], !drawing.strokes.isEmpty {
                    // Vector ink export: markers blend with multiply so PDF text stays crisp, followed by non-marker strokes.
                    if PDFExportSupport.usesAnnotations(mode: mode, quarterTurns: page.quarterTurns) {
                        // "Bearbeitbar": strokes become PDF ink annotations (added after rendering); shapes stay in the page.
                        if let shapes = pageShapes[page.id] { PageShapeDisk.draw(shapes, in: c) }
                        inkAnnotations[pageNumber] = PDFExportSupport.inkSpecs(for: drawing, pageHeight: bounds.height)
                    } else {
                        VectorInkRenderer.draw(drawing, markersOnly: true, in: c)
                        if let shapes = pageShapes[page.id] { PageShapeDisk.draw(shapes, in: c) }
                        VectorInkRenderer.draw(drawing, markersOnly: false, in: c)
                    }
                } else if let shapes = pageShapes[page.id] {
                    PageShapeDisk.draw(shapes, in: c)
                }
                if includeAnnotations {
                    for line in searchableInk[page.id] ?? [] { line.embed(in: c) }
                }
                for box in texts[page.id] ?? [] {
                    box.draw(in: c, paperColor: page.paperColor)
                }
                c.restoreGState()
            }
        }
        // Embed PDF outline / bookmarks for pages that have an outline title or bookmark.
        if item.pages.contains(where: { $0.bookmarked || ($0.outlineTitle?.isEmpty == false) }),
           let exportedDoc = PDFDocument(url: url) {
            let root = PDFOutline()
            for (index, page) in item.pages.enumerated() {
                guard let pdfPage = exportedDoc.page(at: index) else { continue }
                let label: String?
                if let title = page.outlineTitle?.trimmingCharacters(in: .whitespacesAndNewlines), !title.isEmpty {
                    label = title
                } else if page.bookmarked {
                    label = "Seite \(index + 1)"
                } else {
                    label = nil
                }
                guard let label else { continue }
                let child = PDFOutline()
                child.label = label
                let top = pdfPage.bounds(for: .mediaBox).height
                child.destination = PDFDestination(page: pdfPage, at: CGPoint(x: 0, y: top))
                root.insertChild(child, at: root.numberOfChildren)
            }
            if root.numberOfChildren > 0 {
                exportedDoc.outlineRoot = root
                exportedDoc.write(to: url)
            }
        }
        // Editable mode: attach strokes as PDF ink annotations (separate, removable layer).
        if inkAnnotations.values.contains(where: { !$0.isEmpty }), let annotated = PDFDocument(url: url) {
            for (index, specs) in inkAnnotations {
                guard let pdfPage = annotated.page(at: index) else { continue }
                for spec in specs { pdfPage.addAnnotation(PDFExportSupport.annotation(from: spec)) }
            }
            guard annotated.write(to: url) else { throw NotebookError.invalid("PDF-Anmerkungen konnten nicht gespeichert werden.") }
        }
        return skippedUnsupported
    }
}

/// Renders `PKDrawing` strokes as crisp vector paths/ribbons into any `CGContext` (PDF export, multiply highlighter pass).
enum VectorInkRenderer {
    static func draw(_ drawing: PKDrawing, markersOnly: Bool? = nil, in context: CGContext) {
        let filtered: [PKStroke]
        if let markersOnly {
            filtered = drawing.strokes.filter { ($0.ink.inkType == .marker) == markersOnly }
        } else {
            filtered = drawing.strokes
        }
        guard !filtered.isEmpty else { return }
        for stroke in filtered {
            draw(stroke, in: context)
        }
    }

    static func draw(_ stroke: PKStroke, in context: CGContext) {
        let samples = Array(stroke.path.interpolatedPoints(by: .distance(2.0)))
        let points: [PKStrokePoint]
        if samples.isEmpty {
            points = Array(stroke.path)
        } else {
            points = samples
        }
        guard !points.isEmpty else { return }

        context.saveGState()
        context.concatenate(stroke.transform)
        if let mask = stroke.mask {
            context.addPath(mask.cgPath)
            context.clip()
        }

        let isMarker = stroke.ink.inkType == .marker
        if isMarker {
            context.setBlendMode(.multiply)
        }

        let baseColor = stroke.ink.color.resolvedColor(with: UITraitCollection(userInterfaceStyle: .light))
        let widths = points.map { max(0.15, ($0.size.width + $0.size.height) * 0.5) }
        let minW = widths.min() ?? 1
        let maxW = widths.max() ?? 1
        let opacities = points.map { min(1, max(0, $0.opacity)) }
        let minO = opacities.min() ?? 1
        let maxO = opacities.max() ?? 1
        let isUniform = (maxW - minW) <= max(0.25, maxW * 0.08) && (maxO - minO) <= 0.08

        if points.count == 1 {
            let p = points[0]
            let r = max(0.2, minW * 0.5)
            let alpha = baseColor.cgColor.alpha * max(0.05, p.opacity)
            context.setFillColor(baseColor.withAlphaComponent(alpha).cgColor)
            context.fillEllipse(in: CGRect(x: p.location.x - r, y: p.location.y - r, width: r * 2, height: r * 2))
            context.restoreGState()
            return
        }

        if isUniform {
            let avgWidth = (minW + maxW) * 0.5
            let avgAlpha = baseColor.cgColor.alpha * ((minO + maxO) * 0.5)
            context.setStrokeColor(baseColor.withAlphaComponent(avgAlpha).cgColor)
            context.setLineWidth(avgWidth)
            context.setLineCap(isMarker ? .square : .round)
            context.setLineJoin(.round)
            context.beginPath()
            context.move(to: points[0].location)
            for p in points.dropFirst() { context.addLine(to: p.location) }
            context.strokePath()
        } else {
            // Tapered variable-width vector ribbon (fountain pen, brush, pressure-sensitive pencil).
            var leftEdge: [CGPoint] = []
            var rightEdge: [CGPoint] = []
            leftEdge.reserveCapacity(points.count)
            rightEdge.reserveCapacity(points.count)
            for i in 0..<points.count {
                let p = points[i].location
                let prev = points[max(0, i - 1)].location
                let next = points[min(points.count - 1, i + 1)].location
                var dx = next.x - prev.x
                var dy = next.y - prev.y
                let len = hypot(dx, dy)
                if len > 0.0001 { dx /= len; dy /= len } else { dx = 1; dy = 0 }
                let nx = -dy, ny = dx
                let r = widths[i] * 0.5
                leftEdge.append(CGPoint(x: p.x + nx * r, y: p.y + ny * r))
                rightEdge.append(CGPoint(x: p.x - nx * r, y: p.y - ny * r))
            }
            let avgAlpha = baseColor.cgColor.alpha * (opacities.reduce(0, +) / CGFloat(opacities.count))
            context.setFillColor(baseColor.withAlphaComponent(avgAlpha).cgColor)
            let ribbon = CGMutablePath()
            ribbon.move(to: leftEdge[0])
            for pt in leftEdge.dropFirst() { ribbon.addLine(to: pt) }
            for pt in rightEdge.reversed() { ribbon.addLine(to: pt) }
            ribbon.closeSubpath()
            context.addPath(ribbon)
            context.fillPath()
            // Round start and end caps.
            let r0 = widths[0] * 0.5
            context.fillEllipse(in: CGRect(x: points[0].location.x - r0, y: points[0].location.y - r0, width: r0 * 2, height: r0 * 2))
            let rLast = widths[widths.count - 1] * 0.5
            let pLast = points[points.count - 1].location
            context.fillEllipse(in: CGRect(x: pLast.x - rLast, y: pLast.y - rLast, width: rLast * 2, height: rLast * 2))
        }
        context.restoreGState()
    }
}
