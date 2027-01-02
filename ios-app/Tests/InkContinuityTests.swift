import PencilKit
import XCTest
@testable import NullMini

@MainActor final class InkContinuityTests: XCTestCase {
    private func stroke(_ samples: [InkSample], _ settings: ToolSettings) throws -> PKStroke {
        try XCTUnwrap(InkBuilder.strokes(samples, settings: settings, creationDate: Date(), seed: 8).first)
    }

    func testFastLoopKeepsItsHistoryAsNewInputArrives() throws {
        var settings = ToolSettings()
        settings.stabilization = 1
        let loop = (0...60).map { i -> InkSample in
            let t = CGFloat(i) * 0.3
            let p = CGPoint(x: 50 + t * 5 + 15 * sin(t), y: 80 + 20 * cos(t))
            return InkSample(point: p, time: Double(i) / 240)
        }
        let before = try stroke(Array(loop.prefix(41)), settings)
        let after = try stroke(loop, settings)
        for i in 0..<40 {
            XCTAssertEqual(before.path[i].location, after.path[i].location)
        }
        let end = try XCTUnwrap(after.path.last).location
        XCTAssertEqual(end.x, loop[60].point.x, accuracy: 0.005)
        XCTAssertEqual(end.y, loop[60].point.y, accuracy: 0.005)
    }

    func testPressureStepsAreFilteredAndMissingReadingsAreHeld() throws {
        var settings = ToolSettings()
        settings.penStyle = .brush
        settings.sharpness = 0
        settings.width = 5
        var samples = (0...12).map { i in
            InkSample(point: CGPoint(x: i * 4, y: 50), time: Double(i) / 120,
                      force: i < 4 ? 0.1 : 0.9, measuredPressure: true)
        }
        samples[5].force = .nan
        let path = try stroke(samples, settings).path
        XCTAssertEqual(path.count, samples.count)
        XCTAssertGreaterThan(path[4].size.width, path[3].size.width)
        XCTAssertLessThan(path[4].size.width, path[8].size.width)
        XCTAssertEqual(path[4].size.width, path[5].size.width, accuracy: 0.001)
        settings.pressureMode = .unavailable
        let passive = try stroke(samples, settings).path
        XCTAssertEqual(passive[3].size.width, passive[8].size.width, accuracy: 0.001)
        XCTAssertNil(StylusInputPolicy.measuredForce(type: .direct, value: 1, maximum: 4, mode: .automatic))
        XCTAssertEqual(StylusInputPolicy.measuredForce(type: .pencil, value: 2, maximum: 4, mode: .automatic), 0.5)
        XCTAssertFalse(InkBuilder.hasFlatPressure([InkSample(point: .zero, time: 0, measuredPressure: true)]))
    }

    func testZeroPressureDotsAndTaperedEndsSurviveReopening() throws {
        var settings = ToolSettings()
        settings.width = PenWidthModel.points(mm: 0.05)
        settings.pressure = 1
        settings.tipRoundness = 0
        settings.sharpness = 1
        let samples = (0...8).map { i in
            InkSample(point: CGPoint(x: 12 + i * 5, y: 10), time: Double(i) / 120, force: 0, measuredPressure: true)
        }
        for style in [PenStyle.fountain, .brush] {
            settings.penStyle = style
            XCTAssertTrue(InkBuilder.showsFinalLookLive(settings))
            let drawing = PKDrawing(strokes: [try stroke([samples[0]], settings), try stroke(samples, settings)])
            let loaded = try PKDrawing(data: drawing.dataRepresentation())
            XCTAssertEqual(loaded.strokes.count, 2)
            for item in loaded.strokes {
                XCTAssertFalse(item.renderBounds.isEmpty)
                XCTAssertTrue(item.path.allSatisfy { $0.size.width >= 0.31 && $0.size.height >= 0.19 })
            }
        }
    }

    func testInterruptedStrokeExcludesPredictedTailAndStationaryLiftKeepsPreview() throws {
        for interrupted in [true, false] {
            let view = UIView()
            let recognizer = HoldShapePreviewRecognizer(coordinateView: view)
            var settings = ToolSettings()
            settings.penStyle = .fountain
            recognizer.liveSettings = settings
            recognizer.onLiveTakeover = { true }
            var kept: [PKStroke] = []
            recognizer.onLiveCommit = { kept = $0 }
            recognizer.begin(InkSample(point: CGPoint(x: 10, y: 20), time: 0))
            let last = InkSample(point: CGPoint(x: 40, y: 20), time: 0.03)
            let ahead = InkSample(point: CGPoint(x: 45, y: 20), time: 0.04)
            recognizer.move([last], predicted: interrupted ? [ahead] : [])
            let shown = try XCTUnwrap(recognizer.liveStrokes.first)
            if interrupted {
                XCTAssertGreaterThan(try XCTUnwrap(shown.path.last).location.x, 40)
                kept = try XCTUnwrap(recognizer.releaseLive())
            } else {
                recognizer.end([InkSample(point: last.point, time: 0.04, force: 0)])
                let saved = try XCTUnwrap(kept.first)
                XCTAssertEqual(shown.path.map(\.location), saved.path.map(\.location))
                XCTAssertEqual(shown.path.map(\.size), saved.path.map(\.size))
            }
            XCTAssertEqual(try XCTUnwrap(kept.first?.path.last).location.x, 40, accuracy: 0.01)
        }
    }

    func testLongPenReusesFrozenLayersAndCommitsOnlyRealSamples() throws {
        let surface = LiveStrokePreviewView()
        let input = HoldShapePreviewRecognizer(coordinateView: surface)
        var settings = ToolSettings()
        settings.penStyle = .brush
        settings.width = 3
        input.liveSettings = settings
        input.onLiveTakeover = { true }
        input.onLiveChanged = { surface.show($0) }
        input.onLiveSection = { surface.showSection($0, freeze: $1) }
        var commits: [[PKStroke]] = []
        input.onLiveCommit = { commits.append($0) }
        let samples = (0...520).map { i -> InkSample in
            let point = CGPoint(x: CGFloat(i), y: 80 + sin(CGFloat(i) / 18) * 10)
            return InkSample(point: point, time: Double(i) / 240, force: 0.4, measuredPressure: true)
        }
        input.begin(samples[0])
        input.move(Array(samples[1...200]))
        XCTAssertEqual(surface.strokeLayers.count, 2)
        let first = try XCTUnwrap(surface.strokeLayers.first)
        let path = try XCTUnwrap(first.path)
        input.move(Array(samples[201...519]), predicted: [samples[520]])
        XCTAssertTrue(surface.strokeLayers.first === first)
        XCTAssertEqual(first.path?.boundingBoxOfPath, path.boundingBoxOfPath)
        XCTAssertEqual(surface.strokeLayers.count, 4)
        input.end()
        XCTAssertEqual(commits.count, 1)
        let saved = try XCTUnwrap(commits.first)
        XCTAssertEqual(saved.count, 1)
        let expected = InkBuilder.liveStrokes(Array(samples.dropLast()), settings: settings, creationDate: Date(), seed: 1)
        XCTAssertEqual(saved[0].path.map(\.location), expected[0].path.map(\.location))
        XCTAssertEqual(saved[0].path.map(\.size), expected[0].path.map(\.size))
        XCTAssertEqual(surface.strokeLayers.count, 1)
    }

    func testLatePencilPressureChangesWidthWithoutMovingStroke() throws {
        let view = UIView()
        let input = HoldShapePreviewRecognizer(coordinateView: view)
        var settings = ToolSettings()
        settings.penStyle = .fountain
        settings.sharpness = 0
        settings.width = 5
        input.liveSettings = settings
        input.onLiveTakeover = { true }
        input.begin(InkSample(point: .zero, time: 0, force: 0.05, estimateID: 7, awaitingUpdate: true, measuredPressure: true))
        input.move([InkSample(point: CGPoint(x: 50, y: 0), time: 0.1, force: 0.2, measuredPressure: true)])
        let before = try XCTUnwrap(input.liveStrokes.first?.path.first)
        input.correctPressure(InkSample(point: CGPoint(x: 100, y: 100), time: 1, force: 0.95, estimateID: 7, measuredPressure: true))
        let after = try XCTUnwrap(input.releaseLive()?.first?.path.first)
        XCTAssertEqual(before.location, after.location)
        XCTAssertEqual(before.timeOffset, after.timeOffset)
        XCTAssertGreaterThan(after.size.width, before.size.width)
    }

    func testLongInterruptedStrokeExcludesPredictionAndRulerUsesWholeStroke() throws {
        let view = UIView()
        let input = HoldShapePreviewRecognizer(coordinateView: view)
        var settings = ToolSettings()
        settings.penStyle = .fountain
        input.liveSettings = settings
        input.onLiveTakeover = { true }
        var sections = 0
        input.onLiveSection = { _, _ in sections += 1 }
        let line = (0...301).map { i in InkSample(point: CGPoint(x: i, y: 20), time: Double(i) / 120) }
        for ruler in [false, true] {
            sections = 0
            input.rulerVisible = { ruler }
            input.begin(line[0])
            input.move(Array(line[1...300]), predicted: [line[301]])
            XCTAssertEqual(sections > 0, !ruler)
            let saved = try XCTUnwrap(input.releaseLive())
            XCTAssertEqual(saved.count, 1)
            XCTAssertEqual(try XCTUnwrap(saved.first?.path.last).location.x, 300, accuracy: 0.01)
            XCTAssertNil(input.releaseLive())
        }
    }

    func testWritingGuidesFitPortraitAndLandscape() {
        for size in [CGSize(width: 595, height: 842), CGSize(width: 842, height: 595)] {
            let bounds = CGRect(origin: .zero, size: size)
            let path = HandwritingTestPage.guides(in: bounds)
            XCTAssertFalse(path.isEmpty)
            XCTAssertTrue(bounds.contains(path.boundingBoxOfPath))
        }
    }

    func testWidthCalibrationRejectsInconclusiveZoomMeasurements() {
        XCTAssertNil(PencilKitZoom.inferredDivision(ratio: 1, renderScale: 1))
        for scale in [CGFloat(1.5), 2, 4, 8] {
            XCTAssertEqual(PencilKitZoom.inferredDivision(ratio: 1 / scale, renderScale: scale), true)
            XCTAssertEqual(PencilKitZoom.inferredDivision(ratio: 1, renderScale: scale), false)
            XCTAssertNil(PencilKitZoom.inferredDivision(ratio: 0.01, renderScale: scale))
            XCTAssertNil(PencilKitZoom.inferredDivision(ratio: .nan, renderScale: scale))
        }
    }
}
