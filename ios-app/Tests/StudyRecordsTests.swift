import XCTest
@testable import NullMini

final class StudyRecordsTests: XCTestCase {
    func testResolvedMistakeChangesPractice() {
        var records = StudyRecords()
        for question in ["Bruch A", "Bruch B", "Bruch A"] {
            records.review(question: question, solution: "Korrektur", pageID: "one", known: false)
        }
        XCTAssertEqual(PracticeReview.exercises(records.reviews ?? [], round: 0).first?.frequency, 2)
        records.review(question: "Bruch A", solution: "", pageID: "one", known: true)
        XCTAssertTrue(PracticeReview.exercises(records.reviews ?? [], round: 0).isEmpty)
    }

    func testSyllabusAndSparseEvidence() {
        let pages = (1...3).map { StudyPage(book: "a", page: NotebookPage(), number: $0, title: "Bio", text: "Fotosynthese") }
        var plan = ExamPlan(syllabus: "Genetik")
        let topics = plan.topics(pages, reviews: [])
        XCTAssertTrue(topics.first?.listed == true)
        XCTAssertEqual(topics.last?.evidence.count, 3)
        plan.priorities["genetik"] = 1
        XCTAssertEqual(plan.topics(pages, reviews: []).first?.term, "fotosynthese")
        XCTAssertEqual(plan.topics([], reviews: []).first?.evidence.count, 0)
    }

    func testLessonCitesSharedTermsAndIgnoresUnrelatedTranscripts() {
        let page = NotebookPage()
        let main = StudyPage(book: "a", page: page, number: 1, title: "Bio", text: "Pflanzen erzeugen durch Fotosynthese Sauerstoff.")
        let other = StudyPage(book: "b", page: NotebookPage(), number: 2, title: "Chemie", text: "Sauerstoff entsteht bei der Fotosynthese der Pflanzen.")
        let wrong = StudyPage(book: "c", page: NotebookPage(), number: 3, title: "Mathe", text: "Berechne die Steigung der Tangente.")
        let digest = LessonDigest(sources: [main, other, wrong], book: main.book, page: page.id, transcript: wrong.text)
        XCTAssertEqual(digest.related.map { $0.source.book }, ["b"])
        XCTAssertNil(digest.transcript)
        XCTAssertEqual(digest.lesson.first?.source.id, main.id)
    }

    func testScanRetainsCompletionAndDoesNotGuessDeadlines() {
        var records = StudyRecords()
        let input = "Aufgabe 1 bis 14.02.2027\nHA bis Montag\nAufgabe 3 bis 31.02.2027"
        let found = StudyAssignment.extract(input, pageID: "one")
        records.merge(found)
        XCTAssertEqual(records.tasks.count, 3)
        XCTAssertNotNil(records.tasks[0].due)
        XCTAssertNil(records.tasks[1].due)
        XCTAssertNil(records.tasks[2].due)
        records.tasks[0].status = .finished
        records.merge(StudyAssignment.extract(input, pageID: "one"))
        XCTAssertEqual(records.tasks.count, 3)
        XCTAssertEqual(records.tasks[0].status, .finished)
        records.merge(StudyAssignment.extract(input, pageID: "two"))
        XCTAssertEqual(records.tasks.count, 6)
    }
}
