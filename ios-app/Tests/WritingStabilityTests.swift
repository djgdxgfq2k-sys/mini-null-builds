import XCTest
import PencilKit
@testable import NullMini

/// What is shown while writing is what stays: nothing changes at pen-down or lift.
@MainActor final class WritingStabilityTests: XCTestCase {
    private struct Page {
        let coordinator: CanvasSurface.Coordinator
        let view: PageViewport
        let commands: CanvasCommands
        let root: URL
    }
    private func page(_ settings: ToolSettings, existing: [PKStroke] = []) throws -> Page {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let notebookPage = NotebookPage(), commands = CanvasCommands()
        if !existing.isEmpty { try DrawingDisk.save(PKDrawing(strokes: existing), directory: root, page: notebookPage.id) }
        let coordinator = CanvasSurface.Coordinator(page: notebookPage, directory: root, commands: commands)
        let view = PageViewport(page: notebookPage, directory: root)
        coordinator.attach(view); coordinator.configure(settings)
        return Page(coordinator: coordinator, view: view, commands: commands, root: root)
    }
    /// A quick, pressure tapered stroke, partly thinner than the old minimum widths.
    private func native(_ type: PKInk.InkType, color: UIColor = .black, y: CGFloat = 100) -> PKStroke {
        let controls = (0 ... 40).map { i -> PKStrokePoint in
            let width: CGFloat = 0.3 + CGFloat(min(i, 40 - i)) * 0.1
            return PKStrokePoint(location: CGPoint(x: 50 + CGFloat(i) * 2, y: y + CGFloat(i % 5)), timeOffset: Double(i) / 100, size: CGSize(width: width, height: width), opacity: 1, force: 0.2 + CGFloat(i % 10) * 0.1, azimuth: 0.4, altitude: 1)
        }
        return PKStroke(ink: PKInk(type, color: color), path: PKStrokePath(controlPoints: controls, creationDate: Date()))
    }
    /// PencilKit's callbacks for one stroke, including the undo step it registers itself.
    private func write(_ stroke: PKStroke, on page: Page) throws {
        let canvas = page.view.canvas
        let manager = try XCTUnwrap(canvas.undoManager)
        page.coordinator.canvasViewDidBeginUsingTool(canvas)
        let before = canvas.drawing
        manager.beginUndoGrouping()
        manager.registerUndo(withTarget: canvas) { $0.drawing = before }
        manager.endUndoGrouping()
        canvas.drawing = PKDrawing(strokes: before.strokes + [stroke])
        page.coordinator.canvasViewDrawingDidChange(canvas)
    }
    private func assertUntouched(_ page: Page, _ message: String, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertEqual(page.view.canvas.alpha, 1, message, file: file, line: line)
        XCTAssertTrue(page.view.inkDetail.isHidden, message, file: file, line: line)
        XCTAssertNil(page.view.inkCover, message, file: file, line: line)
    }

    func testSolidStrokesOfEveryPenStayExactlyAsPencilKitWroteThem() async throws {
        var cases: [(String, ToolSettings, PKInk.InkType)] = []
        for (style, type) in [(PenStyle.ballpoint, PKInk.InkType.monoline), (.fountain, .fountainPen), (.brush, .pen)] {
            var settings = ToolSettings(); settings.penStyle = style
            cases.append((style.rawValue, settings, type))
        }
        var pencil = ToolSettings(); pencil.tool = .pencil
        cases.append(("pencil", pencil, .pencil))
        var marker = ToolSettings(); marker.tool = .marker; marker.straightHighlighter = false
        cases.append(("marker", marker, .marker))

        var written: [(String, Page, PKStroke)] = []
        for (name, settings, type) in cases {
            let highlight = native(.marker, color: UIColor.yellow.withAlphaComponent(0.35), y: 300)
            let sheet = try page(settings, existing: [highlight])
            assertUntouched(sheet, name)
            try write(native(type, color: type == .marker ? UIColor.red.withAlphaComponent(0.35) : .black), on: sheet)
            assertUntouched(sheet, "\(name) pen-down")
            let shown = try XCTUnwrap(sheet.view.canvas.drawing.strokes.last)
            sheet.coordinator.canvasViewDidEndUsingTool(sheet.view.canvas)
            assertUntouched(sheet, "\(name) lift")
            written.append((name, sheet, shown))
        }
        try await Task.sleep(nanoseconds: 1_000_000_000)
        for (name, sheet, shown) in written {
            defer { try? FileManager.default.removeItem(at: sheet.root) }
            assertUntouched(sheet, "\(name) later")
            XCTAssertEqual(sheet.coordinator.drawing.strokes.count, 2, name)
            let kept = try XCTUnwrap(sheet.coordinator.drawing.strokes.last)
            XCTAssertEqual(kept.ink.inkType, shown.ink.inkType, name)
            XCTAssertEqual(kept.ink.color, shown.ink.color, name)
            XCTAssertEqual(kept.path.count, shown.path.count, name)
            for (a, b) in zip(kept.path, shown.path) {
                XCTAssertEqual(a.size.width, b.size.width, accuracy: 0.001, name)
                XCTAssertEqual(a.location.x, b.location.x, accuracy: 0.001, name)
            }
            sheet.view.canvas.undoManager?.undo()
            XCTAssertFalse(sheet.view.canvas.undoManager?.canUndo ?? true, "\(name): no extra undo step")
        }
    }

    func testMovedTipSlidersOnlyChangeWidths() async throws {
        var settings = ToolSettings(); settings.penStyle = .fountain; settings.sharpness = 1; settings.pressure = 1
        let sheet = try page(settings); defer { try? FileManager.default.removeItem(at: sheet.root) }
        try write(native(.fountainPen), on: sheet)
        let shown = try XCTUnwrap(sheet.view.canvas.drawing.strokes.last)
        sheet.coordinator.canvasViewDidEndUsingTool(sheet.view.canvas)
        try await Task.sleep(nanoseconds: 300_000_000)
        let kept = try XCTUnwrap(sheet.coordinator.drawing.strokes.last)
        XCTAssertEqual(kept.path.count, shown.path.count)
        XCTAssertEqual(kept.ink.inkType, shown.ink.inkType)
        for (a, b) in zip(kept.path, shown.path) {
            XCTAssertEqual(a.location.x, b.location.x, accuracy: 0.001)
            XCTAssertEqual(a.location.y, b.location.y, accuracy: 0.001)
            XCTAssertEqual(a.timeOffset, b.timeOffset, accuracy: 0.001)
        }
        XCTAssertTrue(zip(kept.path, shown.path).contains { abs($0.size.width - $1.size.width) > 0.01 })
    }

    func testStraightHighlighterAndDashedPenCommitWhatThePreviewShowed() throws {
        var marker = ToolSettings(); marker.tool = .marker
        var dashed = ToolSettings(); dashed.strokePattern = .dashed; dashed.width = 2
        for (settings, several) in [(marker, false), (dashed, true)] {
            let sheet = try page(settings); defer { try? FileManager.default.removeItem(at: sheet.root) }
            let recognizer = sheet.view.holdPreview
            var shown: [PKStroke] = []
            recognizer.onLiveChanged = { [weak view = sheet.view] strokes in shown = strokes; view?.liveInk.show(strokes) }
            let samples = (0 ... 30).map { i in InkSample(point: CGPoint(x: 60 + CGFloat(i) * 6, y: 200 + CGFloat(i % 3)), time: 10 + Double(i) / 120) }
            sheet.coordinator.canvasViewDidBeginUsingTool(sheet.view.canvas)
            recognizer.begin(samples[0])
            recognizer.move(Array(samples[1 ..< 30]))
            XCTAssertFalse(shown.isEmpty, "the finished look is there while writing")
            XCTAssertTrue(sheet.coordinator.isHoldingShape)
            sheet.coordinator.canvasViewDidEndUsingTool(sheet.view.canvas)
            recognizer.end([samples[30]])

            let committed = sheet.coordinator.drawing.strokes
            XCTAssertEqual(committed.count, shown.count)
            XCTAssertEqual(committed.count > 3, several)
            let layers = try XCTUnwrap(sheet.view.liveInk.retired.last?.sublayers as? [CAShapeLayer], "the preview waits for the canvas")
            XCTAssertEqual(layers.count, committed.count)
            for (layer, stroke) in zip(layers, committed) {
                let drawn = LiveStrokePreviewView.outline(stroke).reduce(CGRect.null) { $0.union(CGRect(origin: $1.point, size: .zero)) }
                let previewed = try XCTUnwrap(layer.path).boundingBoxOfPath
                XCTAssertEqual(previewed.minX, drawn.minX, accuracy: 0.5)
                XCTAssertEqual(previewed.maxX, drawn.maxX, accuracy: 0.5)
                XCTAssertEqual(previewed.midY, drawn.midY, accuracy: 0.5)
            }
            sheet.view.liveInk.canvasDidRender()
            XCTAssertEqual(sheet.commands.canvasUndoDepth, 1)
            sheet.view.canvas.undoManager?.undo()
            XCTAssertTrue(sheet.coordinator.drawing.strokes.isEmpty, "one undo removes the whole stroke")
            XCTAssertFalse(sheet.view.canvas.undoManager?.canUndo ?? true)
        }
    }
}
