import Foundation
import PDFKit

struct StudyAssignment: Identifiable, Codable, Equatable {
    enum Status: String, Codable { case proposed, accepted, finished, dismissed }
    var id = UUID()
    let pageID: String
    let original: String
    var title: String
    var due: Date?
    var status: Status = .proposed

    var key: String {
        pageID + "|" + HandwritingRecognition.searchKey(original).filter { $0.isLetter || $0.isNumber }
    }

    static func deadline(_ line: String) -> Date? {
        let pattern = #"(?i)\b(?:bis(?:\s+zum)?|abgabe|fällig|frist|due)\s*[:\-]?\s*(\d{1,2})\.(\d{1,2})\.(\d{4})\b"#
        guard let regex = try? NSRegularExpression(pattern: pattern),
              let match = regex.firstMatch(in: line, range: NSRange(line.startIndex..., in: line)) else { return nil }
        let numbers = (1...3).compactMap { i in Range(match.range(at: i), in: line).flatMap { Int(line[$0]) } }
        guard numbers.count == 3 else { return nil }
        let calendar = Calendar(identifier: .gregorian)
        let components = DateComponents(year: numbers[2], month: numbers[1], day: numbers[0], hour: 12)
        guard components.isValidDate(in: calendar) else { return nil }
        return calendar.date(from: components)
    }

    static func extract(_ source: String, pageID: String) -> [Self] {
        let pattern = #"(?i)(?:\b(?:hausaufgaben?|hausübung|abgabe|erledigen|bearbeite|berechne|begründe|aufgabe[n]?\s*\d|homework|übung\s*\d|noch offen|ha\b)|☐|\[ \])"#
        return source.components(separatedBy: .newlines).compactMap { raw in
            let line = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !line.isEmpty, line.range(of: pattern, options: .regularExpression) != nil,
                  !line.contains("☑"), !line.lowercased().contains("[x]") else { return nil }
            let title = String(line.prefix(400))
            return Self(pageID: pageID, original: title, title: title, due: deadline(line))
        }
    }
}

struct StudyRecords: Codable {
    var tasks: [StudyAssignment] = []
    var reviews: [PracticeReview]?
    var exam: ExamPlan?
    mutating func merge(_ incoming: [StudyAssignment]) {
        var seen = Set(tasks.map(\.key))
        for task in incoming where seen.insert(task.key).inserted { tasks.append(task) }
    }

    static func path(_ root: URL, book: String) -> URL {
        root.appendingPathComponent(".study").appendingPathComponent(book + ".json")
    }
    static func read(_ root: URL, book: String) throws -> Self {
        guard SaveRecovery.validLeaf(book) else { throw NotebookError.invalid("Ungültiges Notizbuch.") }
        let url = path(root, book: book)
        guard FileManager.default.fileExists(atPath: url.path) else { return Self() }
        return try JSONDecoder().decode(Self.self, from: Data(contentsOf: url))
    }
    func save(_ root: URL, book: String) throws {
        guard SaveRecovery.validLeaf(book) else { throw NotebookError.invalid("Ungültiges Notizbuch.") }
        let url = Self.path(root, book: book)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try JSONEncoder().encode(self).write(to: url, options: [.atomic, .completeFileProtection])
    }
}

struct StudyPage: Identifiable {
    let book: String
    let page: NotebookPage
    let number: Int
    let title: String
    let text: String
    var id: String { book + "/" + page.id }
    var label: String { "\(title) · Seite \(number)" }

    static func read(book: LibraryItem, index: Int, directory: URL) -> Self {
        let page = book.pages[index]
        var text = SubjectMemory.pageText(page, directory: directory)
        let hasInk = FileManager.default.fileExists(atPath: DrawingDisk.url(directory, page.id).path)
        if hasInk, let ink = try? DrawingDisk.load(directory, page.id), !ink.strokes.isEmpty {
            let frame = ink.bounds.insetBy(dx: -8, dy: -8)
            let scale = min(3, 1800 / max(frame.width, frame.height))
            if !frame.isEmpty, let cg = ink.paperImage(from: frame, scale: scale).cgImage {
                text += "\n" + PageAssistant.recognizeText(cg).joined(separator: "\n")
            }
        }
        if text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
           let image = try? NotebookThumbnail.render(page: page, directory: directory, width: 1600), let cg = image.cgImage {
            text = PageAssistant.recognizeText(cg).joined(separator: "\n")
        }
        return Self(book: book.id, page: page, number: index + 1, title: book.title, text: text)
    }
}
