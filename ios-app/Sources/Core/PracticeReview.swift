import Foundation

struct PracticeReview: Identifiable, Codable, Equatable {
    var id = UUID()
    let pageID: String
    var topic: String
    var question: String
    var correction: String
    var resolved = false

    static func suggestedTopic(_ text: String) -> String {
        let lower = text.lowercased()
        if lower.contains("bruch") || lower.contains("frac") { return "Brüche" }
        if lower.contains("vorzeichen") || lower.contains("negativ") { return "Vorzeichen" }
        if lower.contains("klammer") || lower.contains("ausmultipliz") { return "Klammern" }
        return text.split(whereSeparator: { !$0.isLetter }).map(String.init)
            .first(where: { LessonDigest.terms($0).contains($0.lowercased()) }) ?? "Unsortiert"
    }

    struct Exercise: Identifiable {
        let topic: String
        let frequency: Int
        let prompt: String
        let solution: String
        var id: String { topic }
    }

    static func exercises(_ entries: [Self], round: Int) -> [Exercise] {
        let groups = Dictionary(grouping: entries.filter { !$0.resolved && !$0.topic.isEmpty && $0.topic != "Unsortiert" },
                                by: { HandwritingRecognition.searchKey($0.topic) })
        return groups.values.compactMap { group -> Exercise? in
            guard group.count > 1 else { return nil }
            let example = group[round % group.count]
            let a = 2 + round % 7, b = 3 + (round * 3) % 8
            let prompt: String, solution: String
            switch HandwritingRecognition.searchKey(example.topic) {
            case "brueche":
                prompt = "1/\(a) + 1/\(a * 2)"
                solution = "Erweitere den ersten Bruch mit 2. Dann 2/\(a * 2) + 1/\(a * 2) = 3/\(a * 2)."
            case "vorzeichen":
                prompt = "−\(a) − (−\(b))"
                solution = "Das Subtrahieren einer negativen Zahl entspricht der Addition. −\(a) + \(b) = \(b - a)."
            case "klammern":
                prompt = "\(a)(x + \(b))"
                solution = "Multipliziere beide Summanden mit \(a). \(a)·x + \(a)·\(b) = \(a)x + \(a * b)."
            default:
                prompt = "Erkläre die Lösung in eigenen Worten. " + example.question
                solution = "Vergleiche deine Begründung mit der gespeicherten Korrektur. " + example.correction
            }
            return Exercise(topic: example.topic, frequency: group.count, prompt: prompt, solution: solution)
        }.sorted { $0.frequency == $1.frequency ? $0.topic < $1.topic : $0.frequency > $1.frequency }
    }
}

extension StudyRecords {
    mutating func review(question: String, solution: String, pageID: String, known: Bool) {
        var entries = reviews ?? []
        if let index = entries.firstIndex(where: { $0.pageID == pageID && $0.question == question }) {
            entries[index].resolved = known
        } else if !known {
            entries.append(PracticeReview(pageID: pageID, topic: PracticeReview.suggestedTopic(question),
                                          question: question, correction: solution))
        }
        reviews = entries
    }
}
