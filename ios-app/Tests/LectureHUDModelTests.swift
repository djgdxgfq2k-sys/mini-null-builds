import Combine
import XCTest
@testable import NullMini

@MainActor final class LectureHUDModelTests: XCTestCase {
    private let flash: [String: Any] = ["type": "hud_flash", "question_id": "q1", "headline": "Wasser bewegt sich zur Membran", "anchor": "Osmose"]
    private let verified: [String: Any] = [
        "type": "hud_verified", "question_id": "q1", "headline": "Wasser passiert die Membran", "anchor": "Osmose",
        "bullets": ["Wasser kann hindurch.", "Gelöste Stoffe bleiben zurück."], "grounding_source": "worksheet", "confidence": 0.93, "correction_override": true
    ]

    func testCardAppearsOnlyWithAnAnswer() {
        let hud = LectureHUDModel()
        XCTAssertNil(hud.card)
        hud.apply(["type": "question", "question_id": "q1"])
        XCTAssertNil(hud.card, "a question alone shows nothing")
        hud.apply(flash)
        XCTAssertEqual(hud.card?.checking, true)
        XCTAssertEqual(hud.card?.bullets, [])
        hud.apply(verified)
        XCTAssertEqual(hud.card?.checking, false)
        XCTAssertEqual(hud.card?.headline, "Wasser passiert die Membran")
        XCTAssertEqual(hud.card?.bullets.count, 2)
    }

    func testQuestionReplayCannotReplaceCheckedAnswer() {
        let hud = LectureHUDModel()
        let question = ["type": "question", "question_id": "q1"]
        hud.apply(question)
        hud.apply(flash)
        XCTAssertEqual(hud.card?.status, "Wird geprüft")
        hud.apply(verified)
        XCTAssertFalse(hud.apply(question))
        XCTAssertFalse(hud.apply(flash))
        XCTAssertEqual(hud.card?.status, "Korrigiert · Blatt")
        XCTAssertEqual(hud.card?.anchor, "Osmose")
    }

    func testSupersededFlashIsStillReadableButNoLongerChecking() {
        let hud = LectureHUDModel()
        hud.apply(["type": "question", "question_id": "q1"])
        hud.apply(flash)
        hud.apply(["type": "question", "question_id": "q2"])
        XCTAssertEqual(hud.card?.status, "Vorläufig")
        XCTAssertFalse(hud.apply(verified))
    }

    func testDismissedAnswerStaysAwayAndTheNextOneShows() {
        let hud = LectureHUDModel()
        hud.apply(["type": "question", "question_id": "q1"]); hud.apply(flash)
        hud.dismiss()
        hud.apply(verified)
        XCTAssertNil(hud.card)
        var next = flash; next["question_id"] = "q2"
        hud.apply(["type": "question", "question_id": "q2"]); hud.apply(next)
        XCTAssertEqual(hud.card?.questionID, "q2")
    }

    func testReconnectKeepsTheReadableCard() {
        let hud = LectureHUDModel()
        hud.apply(["type": "question", "question_id": "q1"]); hud.apply(flash)
        hud.connectionReset()
        XCTAssertEqual(hud.card?.headline, "Wasser bewegt sich zur Membran")
        XCTAssertEqual(hud.card?.checking, false)
        hud.clear()
        XCTAssertNil(hud.card)
    }

    func testIndicatorStates() {
        typealias Model = LectureIndicatorModel
        XCTAssertEqual(Model.snapshot(audio: .idle, ink: .connected, microphone: .stopped), Model.Snapshot())
        XCTAssertEqual(Model.snapshot(audio: .connected, ink: .connected, microphone: .streaming).tone, .ok)
        XCTAssertEqual(Model.snapshot(audio: .waiting(retryIn: 2), ink: .connected, microphone: .streaming).tone, .warn)
        XCTAssertEqual(Model.snapshot(audio: .failed("Token"), ink: .connected, microphone: .streaming).tone, .bad)
    }

    /// Audio, link and answer updates must not reach views that only hold the editor's models.
    func testLiveStateDoesNotPublishToTheEditor() {
        let models = EditorModels()
        var editorUpdates = 0, companionUpdates = 0
        let a = models.objectWillChange.sink { editorUpdates += 1 }
        let b = models.companion.objectWillChange.sink { _ in companionUpdates += 1 }
        for index in 0..<50 {
            let id = "q\(index)"
            var frame = flash; frame["question_id"] = id
            models.companion.hud.apply(["type": "question", "question_id": id]); models.companion.hud.apply(frame)
            models.companion.indicator.update(audio: index % 2 == 0 ? .connected : .connecting, ink: .connected, microphone: .streaming)
        }
        XCTAssertEqual(editorUpdates, 0)
        XCTAssertEqual(companionUpdates, 0)
        withExtendedLifetime((a, b)) {}
    }

    func testCanvasSkipsUpdatesWithoutARelevantChange() {
        let page = NotebookPage()
        var settings = ToolSettings()
        func canvas(_ settings: ToolSettings, index: Int = 0) -> EditorCanvas {
            EditorCanvas(key: .init(pages: [page], directory: URL(fileURLWithPath: "/tmp"), settings: settings, pageIndex: index, isInfiniteWhiteboard: false,
                                    pullToAddPage: true, zoomVisible: false, zoomRect: .zero),
                         commands: CanvasCommands(), zoom: ZoomState(), pageIndex: .constant(index), addPage: {})
        }
        XCTAssertTrue(canvas(settings) == canvas(settings))
        XCTAssertFalse(canvas(settings) == canvas(settings, index: 1))
        let before = settings
        settings.color = "#123456"
        XCTAssertFalse(canvas(before) == canvas(settings))
    }

    func testColorSlotsReplaceOnlyTheActiveOne() {
        let slots = ["#000001", "#305CB0", "#E04E47"]
        XCTAssertEqual(InkColorSlots.updated(slots, from: "#305CB0", to: "#6FC35D"), ["#000001", "#6FC35D", "#E04E47"])
        XCTAssertEqual(InkColorSlots.updated(slots, from: "#000001", to: "#E04E47"), slots)
        XCTAssertEqual(InkColorSlots.updated(slots, from: nil, to: "#6FC35D"), ["#000001", "#305CB0", "#6FC35D"])
        for tool in EditorTool.allCases { XCTAssertEqual(InkColorSlots.defaults(tool, tape: false).count, InkColorSlots.count) }
    }
}
