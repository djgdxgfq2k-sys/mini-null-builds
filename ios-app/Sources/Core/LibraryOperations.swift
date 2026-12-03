import Foundation
import PDFKit

/// Pure, unit-testable helpers for library duplication naming, cycle-safe batch move destinations,
/// and multi-source library search (titles, folder paths, outlines, typed text boxes, and PDF text).
enum LibraryOperations {
    /// Generates a non-colliding copy title in German ("<Titel> Kopie", "<Titel> Kopie 2", …).
    /// Strips an existing trailing " Kopie" / " Kopie N" suffix so repeated duplication increments cleanly.
    static func copyTitle(for baseTitle: String, existingTitles: Set<String>) -> String {
        let trimmed = baseTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        let root = stripCopySuffix(from: trimmed.isEmpty ? "Unbenannt" : trimmed)
        let first = "\(root) Kopie"
        if !existingTitles.contains(first) { return first }
        var index = 2
        while existingTitles.contains("\(root) Kopie \(index)") {
            index += 1
        }
        return "\(root) Kopie \(index)"
    }

    static func stripCopySuffix(from title: String) -> String {
        if title.hasSuffix(" Kopie") {
            let base = String(title.dropLast(" Kopie".count)).trimmingCharacters(in: .whitespacesAndNewlines)
            return base.isEmpty ? title : base
        }
        if let range = title.range(of: " Kopie ", options: .backwards) {
            let suffix = title[range.upperBound...]
            if !suffix.isEmpty, suffix.allSatisfy(\.isNumber) {
                let base = String(title[..<range.lowerBound]).trimmingCharacters(in: .whitespacesAndNewlines)
                return base.isEmpty ? title : base
            }
        }
        return title
    }

    /// Returns true if `candidateID` is `ancestorID` or sits anywhere underneath `ancestorID` in the folder tree.
    static func isSameOrDescendant(_ candidateID: String, of ancestorID: String, lookup: (String) -> LibraryItem?) -> Bool {
        var cursor: String? = candidateID
        var visited = Set<String>()
        while let current = cursor, visited.insert(current).inserted {
            if current == ancestorID { return true }
            cursor = lookup(current)?.parent
        }
        return false
    }

    /// Returns true when moving `movingID` into `destinationFolderID` (or root when nil) is cycle-free.
    static func canMove(_ movingID: String, into destinationFolderID: String?, lookup: (String) -> LibraryItem?) -> Bool {
        guard let destinationFolderID else { return true }
        return !isSameOrDescendant(destinationFolderID, of: movingID, lookup: lookup)
    }

    /// Valid non-trashed destination folders for moving all items in `movingIDs`, sorted by full folder path.
    static func validMoveDestinations(
        for movingIDs: Set<String>,
        in items: [LibraryItem],
        isTrashed: (String) -> Bool
    ) -> [LibraryItem] {
        let byID = Dictionary(items.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let lookup: (String) -> LibraryItem? = { byID[$0] }
        let eligible = items.filter { candidate in
            guard candidate.folder, !isTrashed(candidate.id) else { return false }
            return movingIDs.allSatisfy { canMove($0, into: candidate.id, lookup: lookup) }
        }
        return eligible.sorted { lhs, rhs in
            let leftPath = folderPathLabel(for: lhs.id, lookup: lookup)
            let rightPath = folderPathLabel(for: rhs.id, lookup: lookup)
            let cmp = leftPath.localizedStandardCompare(rightPath)
            return cmp == .orderedSame ? lhs.id < rhs.id : cmp == .orderedAscending
        }
    }

    /// Builds a human-readable folder breadcrumb like `"Schule / Mathe"`.
    static func folderPathLabel(for folderID: String?, lookup: (String) -> LibraryItem?) -> String {
        var parts: [String] = []
        var cursor = folderID
        var seen = Set<String>()
        while let id = cursor, seen.insert(id).inserted, let item = lookup(id) {
            parts.insert(item.title, at: 0)
            cursor = item.parent
        }
        return parts.joined(separator: " / ")
    }

    /// Fast in-memory library search match against title, ancestor folder path, and page outline titles.
    static func matchesMetadata(item: LibraryItem, query: String, folderPath: String) -> Bool {
        let needle = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !needle.isEmpty else { return true }
        if item.title.localizedCaseInsensitiveContains(needle) { return true }
        if !folderPath.isEmpty, folderPath.localizedCaseInsensitiveContains(needle) { return true }
        if item.pages.contains(where: { $0.outlineTitle?.localizedCaseInsensitiveContains(needle) == true }) {
            return true
        }
        return false
    }

    /// Extracts a compact text excerpt around the first case-insensitive occurrence of `query`.
    static func excerpt(in text: String, matching query: String, radius: Int = 45) -> String {
        let cleaned = text
            .replacingOccurrences(of: "\r\n", with: " ")
            .replacingOccurrences(of: "\n", with: " ")
            .replacingOccurrences(of: "\t", with: " ")
            .split(whereSeparator: { $0.isWhitespace })
            .joined(separator: " ")
        guard !cleaned.isEmpty else { return "" }
        guard let range = cleaned.range(of: query, options: [.caseInsensitive, .diacriticInsensitive]) else {
            return String(cleaned.prefix(radius * 2))
        }
        let start = cleaned.index(range.lowerBound, offsetBy: -radius, limitedBy: cleaned.startIndex) ?? cleaned.startIndex
        let end = cleaned.index(range.upperBound, offsetBy: radius, limitedBy: cleaned.endIndex) ?? cleaned.endIndex
        let prefix = start > cleaned.startIndex ? "…" : ""
        let suffix = end < cleaned.endIndex ? "…" : ""
        return prefix + String(cleaned[start..<end]).trimmingCharacters(in: .whitespaces) + suffix
    }

    /// Scans non-folder notebooks on a detached task for typed text boxes/sticky notes (`.texts.json`)
    /// and PDF text layers matching `query`. Returns `[bookID: matchedSnippet]`.
    static func searchNotebookContent(items: [LibraryItem], root: URL, query: String) async -> [String: String] {
        let needle = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard needle.count >= 2 else { return [:] }
        let candidates = items.filter { !$0.folder }
        let work = Task.detached(priority: .utility) { () -> [String: String] in
            var matches: [String: String] = [:]
            let fm = FileManager.default
            let decoder = JSONDecoder()
            for item in candidates {
                if Task.isCancelled { break }
                let directory = root.appendingPathComponent(item.id, isDirectory: true)
                var pdfCache: [String: PDFDocument] = [:]
                pageLoop: for page in item.pages {
                    if Task.isCancelled { break }
                    let textURL = directory.appendingPathComponent(page.id + ".texts.json")
                    if fm.fileExists(atPath: textURL.path),
                       let data = try? Data(contentsOf: textURL),
                       let boxes = try? decoder.decode([TextBox].self, from: data) {
                        for box in boxes where box.text.localizedCaseInsensitiveContains(needle) {
                            matches[item.id] = excerpt(in: box.text, matching: needle)
                            break pageLoop
                        }
                    }
                    if let pdfName = page.pdf {
                        if pdfCache[pdfName] == nil {
                            pdfCache[pdfName] = PDFDocument(url: directory.appendingPathComponent(pdfName))
                        }
                        if let pdfText = pdfCache[pdfName]?.page(at: page.pdfPage)?.string,
                           pdfText.localizedCaseInsensitiveContains(needle) {
                            matches[item.id] = excerpt(in: pdfText, matching: needle)
                            break pageLoop
                        }
                    }
                }
            }
            return matches
        }
        return await withTaskCancellationHandler(operation: { await work.value }, onCancel: { work.cancel() })
    }
}
