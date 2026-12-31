import XCTest
@testable import NullMini

final class SubjectMemoryTests: XCTestCase {
    func testNotebookSubjectAndRemovedPageIsolation() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let first = root.appendingPathComponent("first"), other = root.appendingPathComponent("other")
        let page = NotebookPage()
        var memory = SubjectMemory(entries: [.init(pageID: page.id, text: "Fläche")])
        try memory.save(first, subject: .math)
        XCTAssertTrue(try SubjectMemory.read(first, subject: .biology).entries.isEmpty)
        XCTAssertTrue(try SubjectMemory.read(other, subject: .math).entries.isEmpty)
        XCTAssertEqual(memory.context(pages: [NotebookPage(), page]), "Seite 2 · Fläche")
        XCTAssertTrue(memory.context(pages: []).isEmpty)
        memory.entries.removeAll()
        try memory.save(first, subject: .math)
        XCTAssertTrue(try SubjectMemory.read(first, subject: .math).entries.isEmpty)
    }
}
