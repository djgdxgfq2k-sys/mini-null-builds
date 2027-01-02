import Foundation
import CryptoKit
import PencilKit

/// Serialize compare-and-replace across windows, including writes from different page queues.
enum SaveRecovery {
    private static let lock = NSRecursiveLock()
    static func serialized<T>(_ work: () throws -> T) rethrows -> T {
        lock.lock()
        defer { lock.unlock() }
        return try work()
    }

    static func validLeaf(_ name: String) -> Bool {
        !name.isEmpty && !name.hasPrefix(".") && !name.contains("/") && !name.contains("\\") && !name.contains("\0")
    }

    static func digest(_ data: Data?) -> Data? { data.map { Data(SHA256.hash(data: $0)) } }

    static func read(_ url: URL) throws -> Data? {
        guard FileManager.default.fileExists(atPath: url.path) else { return nil }
        return try Data(contentsOf: url)
    }

    struct Pending: Codable {
        let book: String?
        let name: String
        let base: Data?
        let contents: Data
        let checksum: Data
        init(book: String?, name: String, base: Data?, contents: Data) {
            self.book = book
            self.name = name
            self.base = base
            self.contents = contents
            checksum = Data(SHA256.hash(data: contents))
        }

        func stage(in root: URL) throws -> URL {
            let folder = root.appendingPathComponent(".pending-writes", isDirectory: true)
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            let file = folder.appendingPathComponent(UUID().uuidString + ".pending")
            let encoder = PropertyListEncoder()
            encoder.outputFormat = .binary
            try encoder.encode(self).write(to: file, options: [.atomic, .completeFileProtectionUnlessOpen])
            return file
        }

        func validate() throws {
            guard Self.validTarget(book: book, name: name), SaveRecovery.digest(contents) == checksum else {
                throw NotebookError.invalid("Ungültige Sicherungsdatei.")
            }
            if book == nil { _ = try JSONDecoder().decode([LibraryItem].self, from: contents) }
            else if name.hasSuffix(".drawing") { _ = try PKDrawing(data: contents) }
            else if name.hasSuffix(".texts.json") { _ = try JSONDecoder().decode([TextBox].self, from: contents) }
            else if name.hasSuffix(".images.json") { _ = try JSONDecoder().decode([PageImage].self, from: contents) }
            else if name.hasSuffix(".shapes.json") { _ = try JSONDecoder().decode([PageShape].self, from: contents) }
            else { _ = try JSONDecoder().decode(ErasedOriginalMask.self, from: contents) }
        }

        static let suffixes = [".drawing", ".texts.json", ".images.json", ".shapes.json", ".erased-original.json"]

        // A layer uses its own drawing key, also when hidden or on a deleted page.
        // Match the exact key so a removed layer never recreates orphaned files.
        static func belongs(_ name: String, to item: LibraryItem) -> Bool {
            guard let suffix = suffixes.first(where: { name.hasSuffix($0) }) else { return false }
            let key = String(name.dropLast(suffix.count))
            return (item.pages + (item.deletedPages ?? [])).contains { page in
                if key == page.id { return true }
                guard suffix != ".erased-original.json", key.hasPrefix(page.id + "-layer-") else { return false }
                return page.stackLayers.contains { $0.id != nil && page.layerKey($0) == key }
            }
        }

        static func validTarget(book: String?, name: String) -> Bool {
            guard let book else { return name == "library.json" }
            return SaveRecovery.validLeaf(book) && SaveRecovery.validLeaf(name) &&
                suffixes.contains { name.hasSuffix($0) }
        }
    }

    static func commit(_ data: Data, to url: URL, root: URL, book: String?, previous: Data?) throws {
        let pending = Pending(book: book, name: url.lastPathComponent, base: digest(previous), contents: data)
        let file = try pending.stage(in: root)
        // A reported failure rolls back the caller's edit. Only an interrupted
        // process leaves a journal for the next launch.
        defer { try? FileManager.default.removeItem(at: file) }
        try data.write(to: url, options: [.atomic, .completeFileProtectionUnlessOpen])
    }

    final class IndexRevision: @unchecked Sendable {
        var baseline: Data?
    }

    static func saveIndex(_ items: [LibraryItem], root: URL, revision: IndexRevision) throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        let data = try encoder.encode(items)
        try serialized {
            let url = root.appendingPathComponent("library.json")
            let old = try read(url)
            let next = digest(data)
            if old == data { revision.baseline = next; return }
            guard digest(old) == revision.baseline else {
                throw NotebookError.invalid("Der Bibliotheksindex wurde zwischenzeitlich geändert. Bitte öffne die Bibliothek erneut.")
            }
            try commit(data, to: url, root: root, book: nil, previous: old)
            revision.baseline = next
        }
    }

    /// Replay only when the file is unchanged since staging. A competing write
    /// stays authoritative and the alternative is exposed in notebook history.
    static func recover(root: URL) throws -> [String] {
        try serialized {
            let fm = FileManager.default
            let folder = root.appendingPathComponent(".pending-writes")
            let index = root.appendingPathComponent("library.json")
            var warnings: [String] = []
            var records: [(URL, Pending)] = []
            if fm.fileExists(atPath: folder.path) {
                for file in try fm.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil) where file.pathExtension == "pending" {
                    do {
                        let entry = try PropertyListDecoder().decode(Pending.self, from: Data(contentsOf: file))
                        try entry.validate()
                        records.append((file, entry))
                    } catch { warnings.append("Eine unlesbare Sicherung wurde zur Prüfung aufbewahrt.") }
                }
            }
            for (file, entry) in records where entry.book == nil {
                let current = try read(index)
                if current != entry.contents {
                    if current == nil || digest(current) == entry.base {
                        try entry.contents.write(to: index, options: [.atomic, .completeFileProtectionUnlessOpen])
                    } else if let damaged = current, (try? JSONDecoder().decode([LibraryItem].self, from: damaged)) == nil {
                        // Only a validated pending index can supersede an unreadable one.
                        try damaged.write(to: file.appendingPathExtension("damaged"), options: [.atomic, .completeFileProtectionUnlessOpen])
                        try entry.contents.write(to: index, options: [.atomic, .completeFileProtectionUnlessOpen])
                        warnings.append("Letzten vollständigen Index wiederhergestellt. Der beschädigte Index wurde aufbewahrt.")
                    } else {
                        var live = try JSONDecoder().decode([LibraryItem].self, from: current ?? Data())
                        let count = live.count
                        let pending = try JSONDecoder().decode([LibraryItem].self, from: entry.contents)
                        for item in pending where !item.folder && !live.contains(item) && validLeaf(item.id) {
                            guard fm.fileExists(atPath: root.appendingPathComponent(item.id).path) else { continue }
                            if live.contains(where: { $0.id == item.id }) {
                                try NotebookHistory.capture(item, root: root, reason: .recovery)
                            } else {
                                // This book has no live index entry from which to open history.
                                // Its existing files stay in place, accessible at library root.
                                var recovered = item
                                recovered.title += " (Wiederherstellungskopie)"
                                recovered.parent = nil
                                recovered.trashed = false
                                live.append(recovered)
                            }
                        }
                        if live.count != count {
                            try JSONEncoder().encode(live).write(to: index, options: [.atomic, .completeFileProtectionUnlessOpen])
                        }
                        // Preserve the full alternative index, including its folder tree.
                        try fm.moveItem(at: file, to: file.appendingPathExtension("conflict"))
                        warnings.append("Abweichender Index gesichert. Prüfe den Versionsverlauf der betroffenen Notizbücher.")
                        continue
                    }
                }
                try fm.removeItem(at: file)
            }
            try NotebookHistory.recoverRestore(root: root)
            // Parse the recovered index once for the whole journal.
            var books: [String: LibraryItem] = [:]
            if records.contains(where: { $0.1.book != nil }), let data = try read(index) {
                for book in try JSONDecoder().decode([LibraryItem].self, from: data) where !book.folder {
                    if books[book.id] == nil { books[book.id] = book }
                }
            }
            for (file, entry) in records {
                guard let id = entry.book else { continue }
                let destination = root.appendingPathComponent(id).appendingPathComponent(entry.name)
                guard let item = books[id], Pending.belongs(entry.name, to: item),
                      fm.fileExists(atPath: destination.deletingLastPathComponent().path) else {
                    warnings.append("Eine Sicherung ohne zugehörige Seite wurde aufbewahrt.")
                    continue
                }
                let current = try read(destination)
                if current != entry.contents {
                    if digest(current) == entry.base {
                        try entry.contents.write(to: destination, options: [.atomic, .completeFileProtectionUnlessOpen])
                    } else {
                        try NotebookHistory.capture(item, root: root, reason: .recovery, overlay: (entry.name, entry.contents))
                        warnings.append("Abweichende Seite in „\(item.title)“ als Wiederherstellungskopie im Versionsverlauf gesichert.")
                    }
                }
                try fm.removeItem(at: file)
            }
            return warnings
        }
    }

    static func item(_ id: String, root: URL) throws -> LibraryItem? {
        guard let data = try read(root.appendingPathComponent("library.json")) else { return nil }
        return try JSONDecoder().decode([LibraryItem].self, from: data).first { $0.id == id && !$0.folder }
    }
}

struct PreservedEdit: LocalizedError {
    var errorDescription: String? {
        "Seite in einem anderen Fenster geändert. Prüfe die Wiederherstellungskopie im Versionsverlauf."
    }
}

/// Each open page keeps the revision it actually read, even across queued saves.
final class PageFileWriter: @unchecked Sendable {
    private let url: URL
    private var expected: Data?
    private var unreadable = false
    private var lastConflict: Data?

    convenience init(_ url: URL) {
        self.init(url, opening: Result { try SaveRecovery.read(url) })
    }

    init(_ url: URL, opening: Result<Data?, Error>) {
        self.url = url
        do { expected = SaveRecovery.digest(try opening.get()) }
        catch { unreadable = true }
    }

    func write(_ data: Data) throws {
        try SaveRecovery.serialized {
            guard !unreadable else { throw NotebookError.invalid("Seitendatei konnte nicht gelesen werden.") }
            let directory = url.deletingLastPathComponent()
            let root = directory.deletingLastPathComponent()
            let book = directory.lastPathComponent
            let current = try SaveRecovery.read(url)
            let revision = SaveRecovery.digest(data)
            if current == data { expected = revision; return }
            guard SaveRecovery.digest(current) == expected else {
                if revision == lastConflict { throw PreservedEdit() }
                guard let item = try SaveRecovery.item(book, root: root),
                      SaveRecovery.Pending.belongs(url.lastPathComponent, to: item) else {
                    throw NotebookError.invalid("Datei wurde außerhalb dieser Seite geändert.")
                }
                try NotebookHistory.capture(item, root: root, reason: .recovery, overlay: (url.lastPathComponent, data))
                lastConflict = revision
                throw PreservedEdit()
            }
            if FileManager.default.fileExists(atPath: root.appendingPathComponent("library.json").path) {
                try SaveRecovery.commit(data, to: url, root: root, book: book, previous: current)
            } else {
                try data.write(to: url, options: [.atomic, .completeFileProtectionUnlessOpen])
            }
            expected = revision
        }
    }
}
