import Foundation
import PDFKit
import UIKit

/// Output formats of the export options sheet (Goodnotes: PDF / Bild / Goodnotes).
enum ExportFormat: String, CaseIterable, Identifiable {
    case pdf, image, native
    var id: String { rawValue }
    var title: String {
        switch self { case .pdf: return "PDF"; case .image: return "Bild"; case .native: return "NullMini" }
    }
    var subtitle: String {
        switch self { case .pdf: return "Dokument"; case .image: return "PNG"; case .native: return "Notizbuch" }
    }
    var symbol: String {
        switch self { case .pdf: return "doc.richtext"; case .image: return "photo"; case .native: return "book.closed" }
    }
    var fileExtension: String {
        switch self { case .pdf: return "pdf"; case .image: return "png"; case .native: return "nullmini" }
    }
}

/// Which pages of a single notebook are exported.
enum ExportScope: Hashable {
    case all, currentPage, selection

    /// 0-based page indices for the scope, always inside `0..<pageCount` and ascending.
    static func pageIndices(scope: ExportScope, pageCount: Int, currentIndex: Int, selection: Set<Int>) -> [Int] {
        guard pageCount > 0 else { return [] }
        switch scope {
        case .all: return Array(0..<pageCount)
        case .currentPage: return [min(max(0, currentIndex), pageCount - 1)]
        case .selection: return selection.filter { $0 >= 0 && $0 < pageCount }.sorted()
        }
    }
}

/// Everything the renderer needs to produce the files for one notebook.
struct ExportOptions {
    var format: ExportFormat = .pdf
    /// Custom file name without extension; `nil` or empty uses the automatic name.
    var fileName: String?
    /// 0-based page indices; `nil` exports every page.
    var pageIndices: [Int]?
    var includeBackground = true
    var includeAnnotations = true
    var zipImages = false
    /// PDF only: ink as annotations (editable) or burned into the page (flattened).
    var pdfMode: PDFExportMode = .flattened
    var searchableInk: [String: [PDFInkText]] = [:]
}

/// Asks the UI to open the export options sheet.
struct ExportRequest: Identifiable {
    let id = UUID()
    var bookIDs: [String]
    var scope: ExportScope = .all
    var currentIndex = 0
    var selectedPages: Set<Int> = []
    var format: ExportFormat = .pdf
    var fromThumbnail = false
}

/// Human file names for exported files. Never contains random suffixes or page UUIDs.
enum ExportNaming {
    private static let forbidden: Set<Character> = ["/", "\\", ":", "*", "?", "\"", "<", ">", "|"]

    static func sanitize(_ name: String, fallback: String = "Export") -> String {
        let mapped = String(name.map { character -> Character in
            if forbidden.contains(character) { return "-" }
            if character.unicodeScalars.contains(where: { CharacterSet.controlCharacters.contains($0) }) { return " " }
            return character
        })
        let collapsed = mapped.split(whereSeparator: { $0.isWhitespace }).joined(separator: " ")
        let trimSet = CharacterSet(charactersIn: ". ")
        var cleaned = collapsed.trimmingCharacters(in: trimSet)
        if cleaned.count > 100 { cleaned = String(cleaned.prefix(100)).trimmingCharacters(in: trimSet) }
        return cleaned.isEmpty ? fallback : cleaned
    }

    /// `<Notebook> - Seite N` for a single page (1-based).
    static func pageName(title: String, page: Int) -> String {
        sanitize(title) + " - Seite \(page)"
    }

    /// The automatic file name: the notebook title, plus the page number when exactly one page of several is exported.
    static func defaultName(title: String, pageIndices: [Int]?, totalPages: Int) -> String {
        if let pageIndices, pageIndices.count == 1, totalPages > 1 { return pageName(title: title, page: pageIndices[0] + 1) }
        return sanitize(title)
    }

    /// Drops a trailing ".ext" the user typed themselves so the file is not named "x.pdf.pdf".
    static func stripExtension(_ name: String, ext: String) -> String {
        let suffix = "." + ext.lowercased()
        return name.lowercased().hasSuffix(suffix) ? String(name.dropLast(suffix.count)) : name
    }
}

/// Page range syntax of the export picker: "1-3, 5, 8", "3-" (to the end) and "-5" (from the start).
enum ExportRange {
    /// 0-based indices; invalid parts are ignored and numbers are clamped to the page count.
    static func parse(_ input: String, pageCount: Int) -> Set<Int> {
        guard pageCount > 0 else { return [] }
        let normalized = input
            .replacingOccurrences(of: "–", with: "-")
            .replacingOccurrences(of: "—", with: "-")
            .replacingOccurrences(of: ";", with: ",")
        var result = Set<Int>()
        for part in normalized.split(separator: ",") {
            let trimmed = part.trimmingCharacters(in: .whitespaces)
            if trimmed.contains("-") {
                let bounds = trimmed.split(separator: "-", maxSplits: 1, omittingEmptySubsequences: false).map { $0.trimmingCharacters(in: .whitespaces) }
                guard bounds.count == 2, !(bounds[0].isEmpty && bounds[1].isEmpty) else { continue }
                let first: Int? = bounds[0].isEmpty ? 1 : Int(bounds[0])
                let last: Int? = bounds[1].isEmpty ? pageCount : Int(bounds[1])
                guard let a = first, let b = last else { continue }
                let lo = max(1, min(a, b)), hi = min(pageCount, max(a, b))
                if lo <= hi { for page in lo...hi { result.insert(page - 1) } }
            } else if let single = Int(trimmed), single >= 1, single <= pageCount {
                result.insert(single - 1)
            }
        }
        return result
    }
}

/// Resolves the library selection (notebooks and folders) to the notebooks that can be exported.
enum ExportTargets {
    static func notebooks(ids: [String], items: [LibraryItem]) -> [LibraryItem] {
        var result: [LibraryItem] = []
        var seen = Set<String>()
        func visit(_ id: String) {
            guard seen.insert(id).inserted, let item = items.first(where: { $0.id == id }), item.trashed != true else { return }
            if item.folder {
                for child in items where child.parent == id { visit(child.id) }
            } else if !item.pages.isEmpty {
                result.append(item)
            }
        }
        for id in ids { visit(id) }
        return result
    }
}

/// Temp locations for exported files. Every file lives in its own unique directory so the file
/// name itself stays clean (no random suffix) while two exports can never collide.
enum ExportFiles {
    static func url(name: String, ext: String) throws -> URL {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent("NullMiniExports", isDirectory: true)
        try fm.createDirectory(at: root, withIntermediateDirectories: true)
        prune(root)
        let directory = root.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try fm.createDirectory(at: directory, withIntermediateDirectories: true)
        let base = ExportNaming.sanitize(ExportNaming.stripExtension(name, ext: ext))
        return directory.appendingPathComponent(base + "." + ext)
    }
    /// Removes the unique directory of an export file created by `url(name:ext:)`.
    static func remove(_ url: URL) {
        let directory = url.deletingLastPathComponent()
        if directory.deletingLastPathComponent().lastPathComponent == "NullMiniExports" {
            try? FileManager.default.removeItem(at: directory)
        } else {
            try? FileManager.default.removeItem(at: url)
        }
    }
    /// Prunes stale exports older than one hour so temp storage stays clean.
    private static func prune(_ root: URL) {
        guard let existing = try? FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: [.contentModificationDateKey]) else { return }
        let cutoff = Date().addingTimeInterval(-3600)
        for entry in existing {
            let modified = (try? entry.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
            if modified < cutoff { try? FileManager.default.removeItem(at: entry) }
        }
    }
}

/// Renders one notebook into shareable files according to `ExportOptions`.
@MainActor enum ExportRenderer {
    /// 3× Retina / high-DPI scale for crisp vector, ink, and PDF rasterization.
    private static let imageRenderScale: CGFloat = 3.0

    static func checkArchiveSharing(stripMetadata: Bool) throws {
        if stripMetadata {
            throw NotebookError.invalid("Archive enthalten Metadaten. Bitte PDF oder Bild wählen.")
        }
    }

    static func renderInSteps(item: LibraryItem, directory: URL, options: ExportOptions, stripMetadata: Bool, progress: (Double) -> Void) async throws -> [URL] {
        let privateExport = stripMetadata
        let (subset, indices) = try prepareSubset(item: item, options: options)
        let custom = options.fileName?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let base = custom.isEmpty
            ? ExportNaming.defaultName(title: privateExport ? "Dokument" : item.title, pageIndices: indices, totalPages: item.pages.count)
            : ExportNaming.sanitize(ExportNaming.stripExtension(custom, ext: options.format.fileExtension))
        var outputs: [URL] = []
        var scratch: [URL] = []
        var complete = false
        defer {
            scratch.forEach(ExportFiles.remove)
            if !complete { outputs.forEach(ExportFiles.remove) }
        }
        try Task.checkCancellation()
        progress(0)
        switch options.format {
        case .native:
            try checkArchiveSharing(stripMetadata: privateExport)
            let url = try ExportFiles.url(name: base, ext: "nullmini")
            outputs.append(url)
            try await background {
                try NotebookArchive.exportNative(item: item, directory: directory, to: url)
            }
        case .pdf:
            let url = try ExportFiles.url(name: base, ext: "pdf")
            outputs.append(url)
            try await NotebookArchive.exportInSteps(item: subset, directory: directory, to: url,
                options: options, stripMetadata: privateExport) { progress($0 * 0.95) }
        case .image:
            let temp = try ExportFiles.url(name: "render", ext: "pdf")
            scratch.append(temp)
            try await NotebookArchive.exportInSteps(item: subset, directory: directory, to: temp,
                options: options, stripMetadata: privateExport) { progress($0 * 0.4) }
            guard let doc = PDFDocument(url: temp), doc.pageCount == subset.pages.count else {
                throw NotebookError.invalid("PDF unvollständig.")
            }
            var entries: [String: URL] = [:]
            for i in 0..<doc.pageCount {
                try Task.checkCancellation()
                let number = (indices?[i] ?? i) + 1
                let name = doc.pageCount == 1 ? base : "\(base) - Seite \(number)"
                let file = try ExportFiles.url(name: name, ext: "png")
                if options.zipImages { scratch.append(file) } else { outputs.append(file) }
                try autoreleasepool {
                    guard let page = doc.page(at: i), let bytes = pngData(page, opaque: options.includeBackground) else {
                        throw NotebookError.invalid("Seite \(number) konnte nicht gerendert werden.")
                    }
                    try bytes.write(to: file, options: .atomic)
                }
                entries[name + ".png"] = file
                progress(0.4 + (options.zipImages ? 0.5 : 0.6) * Double(i + 1) / Double(doc.pageCount))
                await Task.yield()
            }
            if options.zipImages {
                let url = try ExportFiles.url(name: base, ext: "zip")
                outputs.append(url)
                let sources = entries
                try await background {
                    try NotebookArchive.write(sources.mapValues { try Data(contentsOf: $0, options: .mappedIfSafe) }, to: url)
                }
            }
        }
        try Task.checkCancellation()
        progress(1)
        try Task.checkCancellation()
        complete = true
        return outputs
    }

    private static func background(_ work: @escaping @Sendable () throws -> Void) async throws {
        let task = Task.detached(priority: .userInitiated, operation: work)
        try await withTaskCancellationHandler(operation: { try await task.value }, onCancel: { task.cancel() })
    }

    static func render(item: LibraryItem, directory: URL, options: ExportOptions, stripMetadata: Bool? = nil) throws -> [URL] {
        let privateExport = stripMetadata ?? GoodnotesSettingsStore.shared.state.stripMetadataOnExport
        let (subset, indices) = try prepareSubset(item: item, options: options)
        let custom = options.fileName?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let base = custom.isEmpty
            ? ExportNaming.defaultName(title: privateExport ? "Dokument" : item.title, pageIndices: indices, totalPages: item.pages.count)
            : ExportNaming.sanitize(ExportNaming.stripExtension(custom, ext: options.format.fileExtension))
        switch options.format {
        case .native:
            try checkArchiveSharing(stripMetadata: privateExport)
            let url = try ExportFiles.url(name: base, ext: "nullmini")
            try NotebookArchive.exportNative(item: item, directory: directory, to: url)
            return [url]
        case .pdf:
            let url = try ExportFiles.url(name: base, ext: "pdf")
            do {
                try NotebookArchive.exportPDF(item: subset, directory: directory, to: url, includeBackground: options.includeBackground, includeAnnotations: options.includeAnnotations, mode: options.pdfMode, searchableInk: options.searchableInk, stripMetadata: privateExport)
            } catch {
                ExportFiles.remove(url)
                throw error
            }
            return [url]
        case .image:
            return try renderImages(subset: subset, indices: indices, directory: directory, base: base, options: options, stripMetadata: privateExport)
        }
    }

    /// Renders every selected page as a high-DPI `UIImage` in page order (for direct Photos saving and image Share Sheet).
    static func renderUIImages(item: LibraryItem, directory: URL, options: ExportOptions) throws -> [UIImage] {
        let (subset, _) = try prepareSubset(item: item, options: options)
        let temp = try ExportFiles.url(name: "render", ext: "pdf")
        defer { ExportFiles.remove(temp) }
        try NotebookArchive.exportPDF(item: subset, directory: directory, to: temp, includeBackground: options.includeBackground, includeAnnotations: options.includeAnnotations)
        guard let document = PDFDocument(url: temp), document.pageCount > 0 else {
            throw NotebookError.invalid("Bilder konnten nicht erstellt werden.")
        }
        var images: [UIImage] = []
        images.reserveCapacity(document.pageCount)
        for position in 0..<document.pageCount {
            guard let page = document.page(at: position),
                  let image = renderImage(page, opaque: options.includeBackground) else { continue }
            images.append(image)
        }
        guard !images.isEmpty else { throw NotebookError.invalid("Bilder konnten nicht erstellt werden.") }
        return images
    }

    private static func prepareSubset(item: LibraryItem, options: ExportOptions) throws -> (subset: LibraryItem, indices: [Int]?) {
        var subset = item
        var indices: [Int]?
        if options.format != .native, let wanted = options.pageIndices {
            let valid = wanted.filter { item.pages.indices.contains($0) }
            guard !valid.isEmpty else { throw NotebookError.invalid("Keine Seiten ausgewählt.") }
            subset.pages = valid.map { item.pages[$0] }
            indices = valid
        }
        guard !subset.pages.isEmpty else { throw NotebookError.invalid("Keine Seiten vorhanden.") }
        return (subset, indices)
    }

    private static func renderImages(subset: LibraryItem, indices: [Int]?, directory: URL, base: String, options: ExportOptions, stripMetadata: Bool) throws -> [URL] {
        let temp = try ExportFiles.url(name: "render", ext: "pdf")
        defer { ExportFiles.remove(temp) }
        try NotebookArchive.exportPDF(item: subset, directory: directory, to: temp, includeBackground: options.includeBackground, includeAnnotations: options.includeAnnotations, stripMetadata: stripMetadata)
        guard let document = PDFDocument(url: temp), document.pageCount > 0 else { throw NotebookError.invalid("Bilder konnten nicht erstellt werden.") }
        var pictures: [(number: Int, data: Data)] = []
        for position in 0..<document.pageCount {
            guard let page = document.page(at: position), let data = pngData(page, opaque: options.includeBackground) else { continue }
            let number = (indices != nil && position < indices!.count) ? indices![position] + 1 : position + 1
            pictures.append((number, data))
        }
        guard !pictures.isEmpty else { throw NotebookError.invalid("Bilder konnten nicht erstellt werden.") }
        if pictures.count == 1 && !options.zipImages {
            let url = try ExportFiles.url(name: base, ext: "png")
            try pictures[0].data.write(to: url, options: .atomic)
            return [url]
        }
        if options.zipImages {
            var entries: [String: Data] = [:]
            for picture in pictures {
                let name = pictures.count == 1 ? base : "\(base) - Seite \(picture.number)"
                entries[name + ".png"] = picture.data
            }
            let url = try ExportFiles.url(name: base, ext: "zip")
            try NotebookArchive.write(entries, to: url)
            return [url]
        }
        return try pictures.map { picture in
            let url = try ExportFiles.url(name: "\(base) - Seite \(picture.number)", ext: "png")
            try picture.data.write(to: url, options: .atomic)
            return url
        }
    }

    private static func renderImage(_ page: PDFPage, opaque: Bool, scale: CGFloat = imageRenderScale) -> UIImage? {
        let bounds = page.bounds(for: .mediaBox)
        guard bounds.width > 0, bounds.height > 0 else { return nil }
        let size = CGSize(width: ceil(bounds.width * scale), height: ceil(bounds.height * scale))
        guard size.width.isFinite, size.height.isFinite, size.width * size.height <= 64_000_000 else { return nil }
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = opaque
        return UIGraphicsImageRenderer(size: size, format: format).image { context in
            let cg = context.cgContext
            cg.interpolationQuality = .high
            cg.setShouldAntialias(true)
            cg.setAllowsAntialiasing(true)
            cg.setShouldSmoothFonts(true)
            if opaque {
                UIColor.white.setFill()
                cg.fill(CGRect(origin: .zero, size: size))
            }
            cg.translateBy(x: 0, y: size.height)
            cg.scaleBy(x: scale, y: -scale)
            cg.translateBy(x: -bounds.minX, y: -bounds.minY)
            page.draw(with: .mediaBox, to: cg)
        }
    }

    private static func pngData(_ page: PDFPage, opaque: Bool) -> Data? {
        renderImage(page, opaque: opaque)?.pngData()
    }
}
