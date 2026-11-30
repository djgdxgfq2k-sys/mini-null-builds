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
            for i in 0 ..< pdf.pageCount {
                guard let p = pdf.page(at: i) else { continue }; let size = p.bounds(for: .cropBox).size
                guard size.width.isFinite, size.height.isFinite, size.width > 0, size.height > 0, size.width <= 100000, size.height <= 100000 else { throw NotebookError.invalid("PDF enthält ungültige Seitengrößen.") }
                item.pages.append(NotebookPage(width: size.width, height: size.height, pdf: "background.pdf", pdfPage: i, paper: "blank"))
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
                                page.width = box.width; page.height = box.height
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
    @MainActor static func exportPDF(item: LibraryItem, directory: URL, to url: URL) throws {
        guard let first = item.pages.first else { throw NotebookError.invalid("Keine Seiten vorhanden.") }
        let renderer = UIGraphicsPDFRenderer(bounds: CGRect(origin: .zero, size: first.size))
        var inks: [String: OriginalInk] = [:]; var drawings: [String: PKDrawing] = [:]; var texts:[String:[TextBox]] = [:]
        for page in item.pages {
            let ink = try originalInk(page: page, directory: directory)
            guard ink.unsupported == 0 else { throw NotebookError.invalid("Diese Seite enthält noch nicht unterstützte Spezialstriche. Teile das unveränderte Original oder das vollständige NullMini-Notizbuch, damit keine Inhalte verloren gehen.") }
            inks[page.id] = ink; drawings[page.id] = try DrawingDisk.load(directory, page.id)
            let textURL = directory.appendingPathComponent(page.id + ".texts.json")
            if FileManager.default.fileExists(atPath:textURL.path) { texts[page.id] = try JSONDecoder().decode([TextBox].self,from:Data(contentsOf:textURL)) }
        }
        try renderer.writePDF(to: url) { context in
            for page in item.pages {
                let bounds = CGRect(origin: .zero, size: page.nativeSize)
                context.beginPage(withBounds: CGRect(origin: .zero, size: page.size), pageInfo: [:])
                let c = context.cgContext; c.saveGState(); page.applyRotation(to: c)
                UIColor(hex: page.paperColor ?? "#FFFFFF").setFill(); c.fill(bounds)
                if let name = page.pdf, let pdf = PDFDocument(url: directory.appendingPathComponent(name)), let p = pdf.page(at: page.pdfPage) {
                    c.saveGState(); c.translateBy(x: 0, y: bounds.height); c.scaleBy(x: 1, y: -1)
                    let originalBounds = p.bounds(for: .cropBox)
                    if originalBounds.width > 0, originalBounds.height > 0 {
                        c.scaleBy(x: bounds.width / originalBounds.width, y: bounds.height / originalBounds.height)
                        c.translateBy(x: -originalBounds.minX, y: -originalBounds.minY); p.draw(with: .cropBox, to: c)
                    }
                    c.restoreGState()
                } else { PaperView.paint(c, bounds: bounds, paper: page.paper) }
                inks[page.id]?.draw(in: c)
                // PencilKit public image API; source drawing stays vector data in .nullmini.
                let imageScale = min(3,4096/max(bounds.width,bounds.height))
                drawings[page.id]?.paperImage(from: bounds, scale: imageScale).draw(in: bounds)
                for box in texts[page.id] ?? [] {
                if let color = box.color { UIColor(hex: color).setFill(); UIRectFill(CGRect(x: box.x, y: box.y, width: box.width, height: box.height)) }
                let inset = box.color == nil ? UIEdgeInsets(top: 8, left: 5, bottom: 0, right: 5) : TextBox.stickyInset
                (box.text as NSString).draw(in: CGRect(x: box.x + inset.left, y: box.y + inset.top, width: max(1, box.width - inset.left - inset.right), height: box.height - inset.top), withAttributes: [.font: UIFont.systemFont(ofSize: box.fontSize.map { CGFloat($0) } ?? (box.color == nil ? 20 : TextBox.stickyFont)), .foregroundColor: UIColor(hex: "#1E1B1B")])
            }
                c.restoreGState()
            }
        }
    }
}
