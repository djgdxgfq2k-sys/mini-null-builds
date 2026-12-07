import XCTest
@testable import NullMini

final class SubjectPresetTests: XCTestCase {
    private var defaults: UserDefaults!

    override func setUp() {
        super.setUp()
        defaults = UserDefaults(suiteName: "SubjectPresetTests")
        defaults.removePersistentDomain(forName: "SubjectPresetTests")
    }

    func testDefaultsAreGeneralWithMemoryOn() {
        XCTAssertEqual(StudyContextDefaults.subject(defaults), .general)
        XCTAssertTrue(StudyContextDefaults.notebookMemory(defaults))
        let fields = StudyContextDefaults.messageFields(defaults)
        XCTAssertEqual(fields["subject"] as? String, "general")
        XCTAssertEqual(fields["notebook_memory"] as? Bool, true)
        XCTAssertNil(fields["notebook"])
    }

    func testMetadataReflectsStoredContext() {
        defaults.set("english", forKey: StudyContextDefaults.subjectKey)
        defaults.set(false, forKey: StudyContextDefaults.memoryKey)
        defaults.set("Unit 3", forKey: StudyContextDefaults.notebookKey)
        let items = Dictionary(uniqueKeysWithValues: StudyContextDefaults.queryItems(defaults).map { ($0.name, $0.value ?? "") })
        XCTAssertEqual(items, ["subject": "english", "notebook_memory": "0", "notebook": "Unit 3"])
        XCTAssertEqual(StudyContextDefaults.subject(defaults).language, "en")
    }

    func testMatchingLibraryFolderNames() {
        XCTAssertEqual(SubjectPreset.matching("Mathe"), .math)
        XCTAssertEqual(SubjectPreset.matching(" Bio "), .biology)
        XCTAssertEqual(SubjectPreset.matching("Englisch"), .english)
        XCTAssertNil(SubjectPreset.matching("Kunst"))
        XCTAssertEqual(SubjectPreset.allCases.filter { $0.language == "en" }, [.english])
    }

    func testSocketURLCarriesSubjectMetadata() {
        let config = CompanionConfig(host: "dell.tail", port: 8000, token: "t", tls: false)
        let url = config.url(path: "/ws/ink", sessionID: "abcdefgh", resumeFrom: 3, metadata: StudyContextDefaults.queryItems(defaults))
        let names = URLComponents(url: url!, resolvingAgainstBaseURL: false)?.queryItems?.map(\.name) ?? []
        XCTAssertTrue(names.contains("subject"))
        XCTAssertTrue(names.contains("notebook_memory"))
        XCTAssertTrue(names.contains("session_id"))
    }
}
