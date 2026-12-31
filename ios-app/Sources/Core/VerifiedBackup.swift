import Foundation
import PDFKit
import PencilKit

enum VerifiedBackup {
    static func create(item: LibraryItem, directory: URL, folder: URL) throws -> URL {
        let fm = FileManager.default
        try fm.createDirectory(at: folder, withIntermediateDirectories: true)
        let token = UUID().uuidString
        let date = ISO8601DateFormatter().string(from: Date()).replacingOccurrences(of: ":", with: "-")
        let name = String(ExportNaming.sanitize(item.title, fallback: "Notizbuch").prefix(40))
        let destination = folder.appendingPathComponent("\(name)-\(date)-\(token.prefix(8)).nullmini")
        let staging = folder.appendingPathComponent(".\(token).checking")
        defer { try? fm.removeItem(at: staging) }
        try NotebookArchive.exportNative(item: item, directory: directory, to: staging)
        try verify(staging, comparing: directory, expected: item)
        try Task.checkCancellation()
        try fm.moveItem(at: staging, to: destination)
        return destination
    }

    static func verify(_ archive: URL, comparing source: URL? = nil, expected: LibraryItem? = nil) throws {
        let fm = FileManager.default
        let scratch = fm.temporaryDirectory.appendingPathComponent("restore-" + UUID().uuidString)
        try fm.createDirectory(at: scratch, withIntermediateDirectories: false)
        defer { try? fm.removeItem(at: scratch) }
        let restored = try NotebookArchive.restoreForVerification(archive, root: scratch)
        let directory = scratch.appendingPathComponent(restored.id)
        if var expected {
            expected.id = restored.id
            expected.parent = restored.parent
            guard restored == expected else { throw NotebookError.invalid("Abweichende Dokumentdaten im Backup.") }
        }
        if let source {
            let names = Set(try fm.contentsOfDirectory(atPath: source.path)).subtracting(["library.json"])
            guard names == Set(try fm.contentsOfDirectory(atPath: directory.path)) else {
                throw NotebookError.invalid("Unvollständige Sicherung.")
            }
            for name in names {
                try Task.checkCancellation()
                guard fm.contentsEqual(atPath: source.appendingPathComponent(name).path, andPath: directory.appendingPathComponent(name).path) else {
                    throw NotebookError.invalid("Datei während der Sicherung geändert.")
                }
            }
        }
        for page in restored.pages + (restored.deletedPages ?? []) {
            try autoreleasepool {
                _ = try DrawingDisk.load(directory, page.id)
                _ = try PageShapeDisk.load(directory, page.id)
                let texts = directory.appendingPathComponent(page.id + ".texts.json")
                if fm.fileExists(atPath: texts.path) {
                    _ = try JSONDecoder().decode([TextBox].self, from: Data(contentsOf: texts))
                }
                for image in try PageImageDisk.load(directory, page.id) {
                    guard SaveRecovery.validLeaf(image.file), PageImageDisk.loadAsset(image.file, directory: directory) != nil else {
                        throw NotebookError.invalid("Bild im Backup fehlt.")
                    }
                }
                if let name = page.pdf {
                    guard SaveRecovery.validLeaf(name), page.pdfPage >= 0,
                          PDFDocument(url: directory.appendingPathComponent(name))?.page(at: page.pdfPage) != nil else {
                        throw NotebookError.invalid("PDF-Seite im Backup fehlt.")
                    }
                }
                if let path = page.sourceNotes {
                    _ = try NotebookArchive.entry(path, in: directory.appendingPathComponent("original.goodnotes"))
                }
            }
        }
    }

    static func list(in root: URL) -> [URL] {
        let files = FileManager.default.enumerator(at: root, includingPropertiesForKeys: [.contentModificationDateKey], options: [.skipsHiddenFiles])
        let entries = (files?.allObjects as? [URL] ?? []).filter { $0.pathExtension.lowercased() == "nullmini" }
        return entries.map { ($0, (try? $0.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast) }
            .sorted { $0.1 > $1.1 }.map { $0.0 }
    }
}
