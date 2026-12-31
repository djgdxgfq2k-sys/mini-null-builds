import Foundation

struct ExamPlan: Codable {
    var syllabus = ""
    var priorities: [String: Int] = [:]
    var covered: Set<String> = []
    struct Topic: Identifiable {
        let term: String
        let evidence: [StudyPage]
        let outstanding: Int
        let listed: Bool
        let priority: Int
        var id: String { HandwritingRecognition.searchKey(term) }
        var support: String {
            if listed { return "Im eingegebenen Stoffplan" }
            if evidence.count >= 3 { return "Mehrfach belegt · mögliche Relevanz" }
            return "Wenig Belege · unsicher"
        }
    }

    func topics(_ sources: [StudyPage], reviews: [PracticeReview]) -> [Topic] {
        let listed = syllabus.components(separatedBy: CharacterSet(charactersIn: "\n,;"))
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
        let open = reviews.filter { !$0.resolved && $0.topic != "Unsortiert" }
        var terms: [String: String] = [:]
        let required = Set(listed.map(HandwritingRecognition.searchKey))
        for term in open.map(\.topic) + listed { terms[HandwritingRecognition.searchKey(term)] = term }
        var postings: [String: [StudyPage]] = [:]
        for source in sources {
            for word in LessonDigest.terms(source.text) {
                let key = HandwritingRecognition.searchKey(word)
                postings[key, default: []].append(source)
            }
        }
        for (key, pages) in postings where pages.count > 1 && terms[key] == nil {
            terms[key] = LessonDigest.terms(pages[0].text).first { HandwritingRecognition.searchKey($0) == key } ?? key
        }
        return terms.map { key, term in
            let evidence = postings[key] ?? sources.filter { HandwritingRecognition.searchKey($0.text).contains(key) }
            let count = open.filter { HandwritingRecognition.searchKey($0.topic) == key }.count
            let inferred = required.contains(key) || count > 0 ? 3 : (evidence.count >= 3 ? 2 : 1)
            return Topic(term: term, evidence: evidence, outstanding: count, listed: required.contains(key), priority: priorities[key] ?? inferred)
        }.sorted { first, second in
            if first.priority != second.priority { return first.priority > second.priority }
            if first.listed != second.listed { return first.listed }
            if first.outstanding != second.outstanding { return first.outstanding > second.outstanding }
            if first.evidence.count != second.evidence.count { return first.evidence.count > second.evidence.count }
            return first.term < second.term
        }
    }
}
