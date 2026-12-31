import Foundation
import PencilKit

/// Snapshots are outside the document, so native exports never contain history.
enum NotebookHistory {
    enum Reason: String, Codable {
        case opening = "Beim Öffnen"
        case manual = "Manuell gesichert"
        case beforeRestore = "Vor Wiederherstellung"
        case syncConflict = "Sync-Konflikt · Lokale Kopie"
        case recovery = "Wiederherstellungskopie"
    }
    struct Version: Identifiable, Codable {
        let id: String
        let date: Date
        let reason: Reason
        let item: LibraryItem
        let fingerprint: [String: Date]
    }

    private static let fm = FileManager.default
    static func folder(_ id: String, root: URL) -> URL {
        root.appendingPathComponent(".versions", isDirectory: true).appendingPathComponent(id, isDirectory: true)
    }
    static func files(_ version: Version, root: URL) -> URL {
        folder(version.item.id, root: root).appendingPathComponent(version.id).appendingPathComponent("files", isDirectory: true)
    }

    static func versions(_ id: String, root: URL) throws -> [Version] {
        let parent = folder(id, root: root)
        guard SaveRecovery.validLeaf(id), fm.fileExists(atPath: parent.path) else { return [] }
        return try fm.contentsOfDirectory(at: parent, includingPropertiesForKeys: nil, options: .skipsHiddenFiles)
            .compactMap { url -> Version? in
                guard UUID(uuidString: url.lastPathComponent) != nil,
                      let data = try? Data(contentsOf: url.appendingPathComponent("version.json")),
                      let version = try? JSONDecoder().decode(Version.self, from: data),
                      version.item.id == id, version.id == url.lastPathComponent else { return nil }
                return version
            }.sorted { $0.date > $1.date }
    }

    @discardableResult static func capture(_ item: LibraryItem, root: URL, reason: Reason,
                                           overlay: (String, Data)? = nil) throws -> Version {
        try SaveRecovery.serialized {
            guard !item.folder, SaveRecovery.validLeaf(item.id) else { throw NotebookError.invalid("Kein Notizbuch.") }
            let source = root.appendingPathComponent(item.id)
            let parent = folder(item.id, root: root)
            let entries = try fm.contentsOfDirectory(at: source, includingPropertiesForKeys: [.contentModificationDateKey, .isSymbolicLinkKey])
            var dates: [String: Date] = [:]
            for entry in entries {
                let info = try entry.resourceValues(forKeys: [.contentModificationDateKey, .isSymbolicLinkKey])
                guard info.isSymbolicLink != true else { throw NotebookError.invalid("Verknüpfungen werden nicht versioniert.") }
                dates[entry.lastPathComponent] = info.contentModificationDate
            }
            let prior = reason == .opening ? try versions(item.id, root: root) : []
            if let last = prior.first, last.reason != .recovery, last.item == item, last.fingerprint == dates { return last }
            let version = Version(id: UUID().uuidString, date: Date(), reason: reason, item: item, fingerprint: dates)
            try fm.createDirectory(at: parent, withIntermediateDirectories: true)
            let temp = parent.appendingPathComponent(".creating-" + version.id)
            try fm.createDirectory(at: temp, withIntermediateDirectories: false)
            defer { try? fm.removeItem(at: temp) }
            let target = temp.appendingPathComponent("files")
            try fm.copyItem(at: source, to: target)
            if let (name, contents) = overlay {
                guard SaveRecovery.Pending.validTarget(book: item.id, name: name) else { throw NotebookError.invalid("Ungültige Seitendatei.") }
                try contents.write(to: target.appendingPathComponent(name), options: .atomic)
            }
            try JSONEncoder().encode(version).write(to: temp.appendingPathComponent("version.json"), options: .atomic)
            try fm.moveItem(at: temp, to: parent.appendingPathComponent(version.id))
            // Retain eight distinct opening states. Never expire explicit or safety copies.
            for old in prior.filter({ $0.reason == .opening }).dropFirst(7) {
                try? fm.removeItem(at: parent.appendingPathComponent(old.id))
            }
            return version
        }
    }

    struct RestoreRecord: Codable {
        let book: String
        let modified: Date
    }

    /// The index is the commit point. If it still names the previous state,
    /// put the previous files back before any editor can open.
    static func recoverRestore(root: URL) throws {
        let transaction = root.appendingPathComponent(".restore")
        guard fm.fileExists(atPath: transaction.path) else { return }
        let old = transaction.appendingPathComponent("old")
        if fm.fileExists(atPath: old.path) {
            let record = try JSONDecoder().decode(RestoreRecord.self, from: Data(contentsOf: transaction.appendingPathComponent("record.json")))
            guard SaveRecovery.validLeaf(record.book) else { throw NotebookError.invalid("Ungültige Wiederherstellung.") }
            let live = root.appendingPathComponent(record.book)
            let committed = try SaveRecovery.item(record.book, root: root)?.modified == record.modified
            if !committed || !fm.fileExists(atPath: live.path) {
                if fm.fileExists(atPath: live.path) {
                    try fm.moveItem(at: live, to: transaction.appendingPathComponent("uncommitted"))
                }
                try fm.moveItem(at: old, to: live)
            }
        }
        try retire(transaction)
    }

    private static func retire(_ transaction: URL) throws {
        // Detach the journal atomically. An interrupted recursive cleanup must
        // never cause an already committed restore to roll back on a later launch.
        let retired = transaction.deletingLastPathComponent().appendingPathComponent(".retired-" + UUID().uuidString)
        try fm.moveItem(at: transaction, to: retired)
        try? fm.removeItem(at: retired)
    }

    private static func check(_ page: NotebookPage, in directory: URL) throws {
        guard SaveRecovery.validLeaf(page.id) else { throw NotebookError.invalid("Ungültige Seiten-ID.") }
        for extra in page.extraPages { try check(extra, in: directory) }
        _ = try DrawingDisk.load(directory, page.id)
        _ = try PageShapeDisk.load(directory, page.id)
        if let mask = try SaveRecovery.read(ErasedOriginalDisk.url(directory, page.id)) {
            _ = try JSONDecoder().decode(ErasedOriginalMask.self, from: mask)
        }
        let text = directory.appendingPathComponent(page.id + ".texts.json")
        if let data = try SaveRecovery.read(text) { _ = try JSONDecoder().decode([TextBox].self, from: data) }
        let images = try PageImageDisk.load(directory, page.id)
        for file in images.map(\.file) + [page.pdf, page.sourceNotes == nil ? nil : "original.goodnotes"].compactMap({ $0 }) {
            guard SaveRecovery.validLeaf(file), fm.fileExists(atPath: directory.appendingPathComponent(file).path) else {
                throw NotebookError.invalid("Ein Anhang der Version fehlt.")
            }
        }
    }

    private static func installPage(_ page: NotebookPage, from source: URL, into stage: URL) throws -> NotebookPage {
        try check(page, in: source)
        for extra in page.extraPages { _ = try installPage(extra, from: source, into: stage) }
        var result = page
        for suffix in [".drawing", ".import-preview", ".texts.json", ".shapes.json", ".erased-original.json", ".strokes.json", ".images.json"] {
            let leaf = page.id + suffix
            let destination = stage.appendingPathComponent(leaf)
            if fm.fileExists(atPath: destination.path) { try fm.removeItem(at: destination) }
            let original = source.appendingPathComponent(leaf)
            if fm.fileExists(atPath: original.path) { try fm.copyItem(at: original, to: destination) }
        }
        // Never replace a background or image that another page still uses.
        func asset(_ name: String) throws -> String {
            let src = source.appendingPathComponent(name)
            let dst = stage.appendingPathComponent(name)
            if fm.contentsEqual(atPath: src.path, andPath: dst.path) { return name }
            let leaf = (name == page.pdf ? "" : "img-") + UUID().uuidString + "." + src.pathExtension
            try fm.copyItem(at: src, to: stage.appendingPathComponent(leaf))
            return leaf
        }
        if let pdf = page.pdf { result.pdf = try asset(pdf) }
        var images = try PageImageDisk.load(source, page.id)
        if !images.isEmpty {
            for i in images.indices { images[i].file = try asset(images[i].file) }
            try PageImageDisk.save(images, directory: stage, pageID: page.id)
        }
        if page.sourceNotes != nil {
            let a = source.appendingPathComponent("original.goodnotes")
            let b = stage.appendingPathComponent("original.goodnotes")
            if !fm.fileExists(atPath: b.path) { try fm.copyItem(at: a, to: b) }
            guard fm.contentsEqual(atPath: a.path, andPath: b.path) else {
                throw NotebookError.invalid("Abweichendes Original. Bitte das gesamte Notizbuch wiederherstellen.")
            }
        }
        return result
    }

    @MainActor static func restoreDeleted(_ pageID: String, bookID: String, store: LibraryStore) throws {
        try store.flushForHistory(bookID)
        guard var current = store.item(bookID), !current.isInfiniteWhiteboard, !store.isTrashed(bookID),
              let page = current.deletedPages?.first(where: { $0.id == pageID }),
              !current.pages.contains(where: { $0.id == pageID }) else {
            throw NotebookError.invalid("Die gelöschte Seite ist nicht verfügbar.")
        }
        try check(page, in: store.directory(bookID))
        try capture(current, root: store.root, reason: .beforeRestore)
        current.deletedPages?.removeAll { $0.id == pageID }
        current.pages.append(page)
        current.modified = Date()
        try store.acceptSynced(current)
        store.reloadAfterRestore(bookID)
    }

    @MainActor static func restore(_ version: Version, pageID: String? = nil, store: LibraryStore) throws {
        let id = version.item.id
        guard SaveRecovery.validLeaf(id), UUID(uuidString: version.id) != nil,
              var current = store.item(id), !current.folder, !store.isTrashed(id) else {
            throw NotebookError.invalid("Notizbuch nicht verfügbar.")
        }
        let root = store.root
        let live = store.directory(id)
        try store.flushForHistory(id)
        guard let latest = store.item(id) else { throw NotebookError.invalid("Notizbuch fehlt.") }
        current = latest
        let source = files(version, root: root)
        let names = Set(try fm.contentsOfDirectory(atPath: source.path))
        guard names.isSuperset(of: version.fingerprint.keys) else { throw NotebookError.invalid("Die Version ist unvollständig.") }
        try recoverRestore(root: root)
        try capture(current, root: root, reason: .beforeRestore)
        let transaction = root.appendingPathComponent(".restore")
        try fm.createDirectory(at: transaction, withIntermediateDirectories: false)
        let stage = transaction.appendingPathComponent("new")
        do {
            if let pageID {
                guard let position = version.item.pages.firstIndex(where: { $0.id == pageID }) else {
                    throw NotebookError.invalid("Seite fehlt.")
                }
                try fm.copyItem(at: live, to: stage)
                let page = try installPage(version.item.pages[position], from: source, into: stage)
                if let index = current.pages.firstIndex(where: { $0.id == pageID }) {
                    current.pages[index] = page
                } else {
                    guard !current.isInfiniteWhiteboard else { throw NotebookError.invalid("Whiteboard bitte vollständig wiederherstellen.") }
                    current.pages.insert(page, at: min(position, current.pages.count))
                }
                current.deletedPages?.removeAll { $0.id == pageID }
            } else {
                for page in version.item.pages + (version.item.deletedPages ?? []) { try check(page, in: source) }
                try fm.copyItem(at: source, to: stage)
                let parent = current.parent
                current = version.item
                current.parent = parent
                current.trashed = false
            }
            current.modified = Date()
            let record = RestoreRecord(book: id, modified: current.modified)
            try JSONEncoder().encode(record).write(to: transaction.appendingPathComponent("record.json"), options: .atomic)
            try fm.moveItem(at: live, to: transaction.appendingPathComponent("old"))
            try fm.moveItem(at: stage, to: live)
            try store.acceptSynced(current)
        } catch {
            try recoverRestore(root: root)
            throw error
        }
        store.reloadAfterRestore(id)
        try retire(transaction)
    }
}
