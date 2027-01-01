import Foundation

struct LessonDigest {
    struct Finding: Identifiable {
        let source: StudyPage
        let excerpt: String
        let common: [String]
        var id: String { source.id }
    }
    let lesson: [Finding]
    let related: [Finding]
    let transcript: String?

    private static let stop: Set<String> = ["durch","diese","dieser","dieses","unter","einer","eines","wurde","werden","haben","gleich","sowie","aufgabe","aufgaben","bestimme","berechne","beschreibe","erkläre","folgende","welche","welcher","dabei","einen","nicht","weiter","seite","beispiel","lösung","beispiele","hausaufgabe","arbeitsblatt","schreibe","einfach","beiden","diesem","liegt","finde","thema","wieder","dafür","sollen","daraus","mithilfe","andere","ergebnis","nenne"]

    static func terms(_ text: String) -> Set<String> {
        let characters: [Character] = Array(text.lowercased())
        let words = characters.split(whereSeparator: { (character: Character) -> Bool in !character.isLetter })
        let retained: [String] = words.filter { (5...45).contains($0.count) }.map { String($0) }
        return Set(retained.filter { !stop.contains($0) })
    }

    init(sources: [StudyPage], book: String, page: String, transcript raw: String) {
        guard let active = sources.first(where: { $0.book == book && $0.page.id == page }) else {
            lesson = []; related = []; transcript = nil; return
        }
        let topic = Self.terms(active.text)
        let spoken = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        let matches = topic.intersection(Self.terms(spoken))
        transcript = matches.count >= 2 ? spoken : nil
        let focus = topic.union(matches)
        var same: [Finding] = [], other: [Finding] = []
        for source in sources {
            let common = Self.terms(source.text).intersection(focus)
            guard source.id == active.id || common.count >= (source.book == book ? 2 : 3) else { continue }
            let sentences = source.text.components(separatedBy: CharacterSet(charactersIn: "\n.!?"))
                .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { $0.count >= 12 }
            let ranked = sentences.enumerated().map { index, text in
                (text, Self.terms(text).intersection(focus).count * 100 - index)
            }.sorted { $0.1 > $1.1 }
            let excerpt = ranked.prefix(2).map { $0.0 }.joined(separator: ". ")
            guard !excerpt.isEmpty else { continue }
            let finding = Finding(source: source, excerpt: String(excerpt.prefix(420)), common: common.sorted())
            if source.book == book { same.append(finding) } else { other.append(finding) }
        }
        lesson = Array(same.sorted { a, b in
            if (a.id == active.id) != (b.id == active.id) { return a.id == active.id }
            return a.common.count > b.common.count
        }.prefix(5))
        related = Array(other.sorted { $0.common.count > $1.common.count }.prefix(4))
    }
}
