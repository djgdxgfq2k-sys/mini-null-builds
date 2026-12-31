import XCTest
import PencilKit
@testable import NullMini

@MainActor final class CanvasTouchPolicyTests: XCTestCase {
    func testAlreadyOpenNotebookReconfiguresGestures() throws {
        let suite = UUID().uuidString
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let store = GoodnotesSettingsStore(defaults: defaults)
        let viewport = NotebookViewport(directory: FileManager.default.temporaryDirectory.appendingPathComponent(suite),
                                        commands: CanvasCommands(), inputPreferences: store)
        let double = try XCTUnwrap(viewport.doubleTap)
        let press = try XCTUnwrap(viewport.longPress)
        XCTAssertEqual(viewport.scroll.panGestureRecognizer.minimumNumberOfTouches, 1)
        XCTAssertTrue(double.isEnabled)
        XCTAssertFalse(press.isEnabled)
        store.state.singleFingerPanning = false
        store.state.doubleTapAction = .disabled
        store.state.longPressAction = .undo
        XCTAssertEqual(viewport.scroll.panGestureRecognizer.minimumNumberOfTouches, 2)
        let pointer = try XCTUnwrap(viewport.pointerPan)
        XCTAssertTrue(pointer.isEnabled)
        XCTAssertFalse(pointer.allowedTouchTypes.contains(NSNumber(value: UITouch.TouchType.pencil.rawValue)))
        XCTAssertFalse(double.isEnabled)
        XCTAssertTrue(press.isEnabled)
        var tools = ToolSettings()
        tools.tool = .hand
        viewport.synchronize(pages: [NotebookPage()], settings: tools, selected: 0)
        XCTAssertTrue(pointer.allowedTouchTypes.contains(NSNumber(value: UITouch.TouchType.pencil.rawValue)))
        XCTAssertEqual(viewport.scroll.panGestureRecognizer.minimumNumberOfTouches, 2)
        store.state.singleFingerPanning = true
        XCTAssertFalse(pointer.isEnabled)
        store.state.resetFingerActions()
        XCTAssertTrue(double.isEnabled)
        XCTAssertFalse(press.isEnabled)
    }

    func testPanningDoesNotCompeteWithFingerOrPassiveStylus() {
        var tools = ToolSettings()
        tools.tool = .pen
        tools.pencilConnected = true
        tools.finger = false
        XCTAssertEqual(CanvasTouchPolicy.panMinimum(tools, singleFinger: true), 1)
        XCTAssertEqual(CanvasTouchPolicy.panMinimum(tools, singleFinger: false), 2)
        tools.finger = true
        XCTAssertEqual(CanvasTouchPolicy.panMinimum(tools, singleFinger: true), 2)
        tools.finger = false
        tools.pencilConnected = false
        XCTAssertFalse(CanvasTouchPolicy.canNavigateWithFinger(tools))
        tools.tool = .hand
        XCTAssertEqual(CanvasTouchPolicy.panMinimum(tools, singleFinger: true), 1)
        XCTAssertEqual(CanvasTouchPolicy.panMinimum(tools, singleFinger: false), 2)
        tools.tool = .pen
        tools.readOnly = true
        XCTAssertTrue(CanvasTouchPolicy.canNavigateWithFinger(tools))
        XCTAssertFalse(CanvasFingerAction.undo.allowed(readOnly: true))
        XCTAssertFalse(CanvasFingerAction.redo.allowed(readOnly: true))
        XCTAssertTrue(CanvasFingerAction.zoom.allowed(readOnly: true))
        XCTAssertFalse(CanvasFingerAction.disabled.allowed(readOnly: false))
    }

    func testAllPosturesAndSensitivityPreservePencilAndNarrowContacts() {
        let offsets: [(WritingPosture, CGPoint)] = [
            (.rightTop, CGPoint(x: 80, y: -70)), (.rightSide, CGPoint(x: 80, y: 0)),
            (.rightBottom, CGPoint(x: 80, y: 70)), (.leftTop, CGPoint(x: -80, y: -70)),
            (.leftSide, CGPoint(x: -80, y: 0)), (.leftBottom, CGPoint(x: -80, y: 70))
        ]
        for (posture, offset) in offsets {
            func rejects(_ type: UITouch.TouchType, _ radius: CGFloat, _ sensitivity: PalmRejectionSensitivity) -> Bool {
                CanvasTouchPolicy.rejects(type: type, radius: radius, offset: offset,
                                         posture: posture, sensitivity: sensitivity)
            }
            XCTAssertFalse(rejects(.pencil, 80, .high))
            XCTAssertFalse(rejects(.indirectPointer, 90, .high))
            XCTAssertFalse(rejects(.direct, 0, .high))
            XCTAssertFalse(rejects(.direct, 15, .high))
            XCTAssertFalse(rejects(.direct, 33, .low))
            XCTAssertTrue(rejects(.direct, 33, .medium))
            XCTAssertTrue(rejects(.direct, 25, .high))
            for other in WritingPosture.allCases where other != posture {
                XCTAssertFalse(CanvasTouchPolicy.rejects(type: .direct, radius: 33, offset: offset,
                                                         posture: other, sensitivity: .medium))
            }
        }
    }

    func testFingerActionsMigratePersistAndResetIndependently() {
        let suite = UUID().uuidString
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let first = GoodnotesSettingsStore(defaults: defaults)
        first.state.writingPosture = .leftTop
        let store = GoodnotesSettingsStore(defaults: defaults)
        XCTAssertEqual(store.state.writingPosture, .leftTop)
        XCTAssertEqual(store.state.doubleTapAction, .zoom)
        XCTAssertEqual(store.state.longPressAction, .disabled)
        store.state.doubleTapAction = .undo
        store.state.longPressAction = .redo
        let saved = GoodnotesSettingsStore(defaults: defaults)
        XCTAssertEqual(saved.state.doubleTapAction, .undo)
        XCTAssertEqual(saved.state.longPressAction, .redo)
        saved.state.resetFingerActions()
        XCTAssertEqual(GoodnotesSettingsStore(defaults: defaults).state, first.state)
    }

    func testPencilGestureChoices() {
        var history = PencilToolHistory()
        history.record(from: .marker, to: .pen)
        XCTAssertEqual(history.tool(for: .switchLastUsed, current: .pen), .marker)
        XCTAssertEqual(history.tool(for: .switchToEraser, current: .pen), .eraser)
        XCTAssertNil(history.tool(for: .disabled, current: .pen))
        XCTAssertNil(PencilPalette.preferred(for: .disabled))
        XCTAssertEqual(PencilPalette.preferred(for: .showColorPalette), .colors)
        XCTAssertEqual(PencilPalette.preferred(for: .showToolPalette), .tools)
    }

    func testPenDotNextToEdgeAndShortStrokeFromVertexStayInk() {
        let overlay = PageShapeOverlayView(frame: CGRect(x: 0, y: 0, width: 300, height: 300))
        let vertex = CGPoint(x: 50, y: 50)
        let line = PageShape(kind: .freehand, vertices: [PageShapePoint(vertex), PageShapePoint(CGPoint(x: 250, y: 50))],
                             closed: false, strokeColor: "#184FA6", strokeWidth: 2)
        overlay.itemsProvider = { [line] }
        let near = CGPoint(x: 90, y: 56)
        for points in [[near, CGPoint(x: 91, y: 56)], [vertex, CGPoint(x: 50, y: 53)]] {
            let ink = StrokeFactory.stroke(points: points, color: .black, width: 2)
            XCTAssertFalse(overlay.selectPenTap(ink, lifted: ink.path.creationDate.addingTimeInterval(0.1)))
        }
        XCTAssertTrue(overlay.selectShape(at: near))
    }
}
