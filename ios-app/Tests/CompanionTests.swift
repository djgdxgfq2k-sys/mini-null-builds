import XCTest
import PencilKit
import UIKit
@testable import NullMini

final class CompanionTests: XCTestCase {
    // MARK: Server ink decoder

    private func frameJSON(strokes: String, extra: String = "") -> [String: Any] {
        let text = ##"{"type":"ink_strokes","seq":7,"job_id":"j","group_id":"g","page_index":2,"coordinate_space":"page_pt","page_size":[595,842],"fields":["x","y","t","f","w"],"unit":"Hallo","delay_ms":120,"starts_undo_group":true,"color":"#1A1A1A","strokes":[\##(strokes)]\##(extra)}"##
        return (try? JSONSerialization.jsonObject(with: Data(text.utf8))) as? [String: Any] ?? [:]
    }
    private let penStroke = #"{"id":0,"ink":"pen","pts":[[56.0,100.0,0.0,0.2,1.0],[58.5,98.2,0.01,0.6,1.2],[61.0,97.0,0.02,0.7,1.3],[64.0,99.0,0.03,0.4,1.0]]}"#

    func testParsesInkFrameFields() throws {
        let frame = try XCTUnwrap(ServerInkDecoder.parse(frameJSON(strokes: penStroke)))
        XCTAssertEqual(frame.seq, 7)
        XCTAssertEqual(frame.pageIndex, 2)
        XCTAssertEqual(frame.pageSize, CGSize(width: 595, height: 842))
        XCTAssertTrue(frame.startsUndoGroup)
        XCTAssertEqual(frame.unit, "Hallo")
        XCTAssertEqual(frame.delayMs, 120)
        XCTAssertFalse(frame.replay)
        XCTAssertEqual(frame.strokes.count, 1)
        XCTAssertEqual(frame.strokes[0].points.count, 4)
        XCTAssertEqual(frame.strokes[0].points[1], ServerInkPoint(x: 58.5, y: 98.2, t: 0.01, force: 0.6, width: 1.2))
    }

    func testRejectsOtherFrameTypesAndEmptyOrBrokenStrokes() {
        XCTAssertNil(ServerInkDecoder.parse(["type": "status", "message": "x"]))
        XCTAssertNil(ServerInkDecoder.parse(frameJSON(strokes: "")))
        XCTAssertNil(ServerInkDecoder.parse(frameJSON(strokes: #"{"id":0,"pts":[[1,2,0,0.5,1]]}"#)), "one point is not a stroke")
        XCTAssertNil(ServerInkDecoder.parse(frameJSON(strokes: #"{"id":0,"pts":[[1,2,0],[3,4,0.1]]}"#)), "points need five fields")
        let mixed = ServerInkDecoder.parse(frameJSON(strokes: penStroke + #",{"id":1,"pts":"bad"}"#))
        XCTAssertEqual(mixed?.strokes.count, 1)
    }

    func testBuildsNativePencilKitStrokesInPageCoordinates() throws {
        let frame = try XCTUnwrap(ServerInkDecoder.parse(frameJSON(strokes: penStroke)))
        let strokes = ServerInkDecoder.strokes(from: frame)
        XCTAssertEqual(strokes.count, 1)
        let stroke = strokes[0]
        XCTAssertEqual(stroke.ink.inkType, .pen)
        let drawing = PKDrawing(strokes: strokes)
        let page = CGRect(x: 0, y: 0, width: 595, height: 842)
        XCTAssertTrue(page.contains(stroke.renderBounds), "ink must land inside the page: \(stroke.renderBounds)")
        XCTAssertTrue(page.contains(drawing.bounds))
        XCTAssertEqual(stroke.path.first?.location.x ?? 0, 56, accuracy: 0.01)
        XCTAssertEqual(stroke.path.first?.location.y ?? 0, 100, accuracy: 0.01)
        XCTAssertGreaterThan(stroke.path.count, 1)
        // An undo round trip leaves the drawing as it was.
        let before = PKDrawing()
        let after = PKDrawing(strokes: before.strokes + strokes)
        XCTAssertEqual(after.strokes.count, 1)
        XCTAssertEqual(PKDrawing(strokes: Array(after.strokes.dropLast())).strokes.count, 0)
    }

    func testTimeOffsetsNeverDecrease() throws {
        let weird = #"{"id":3,"ink":"pen","pts":[[0,0,0.0,0.5,1],[1,1,0.05,0.5,1],[2,2,0.03,0.5,1],[3,3,0.09,0.5,1]]}"#
        let strokes = ServerInkDecoder.strokes(from: try XCTUnwrap(ServerInkDecoder.parse(frameJSON(strokes: weird))))
        let offsets = strokes[0].path.map(\.timeOffset)
        XCTAssertEqual(offsets, offsets.sorted())
    }

    func testMarkerBecomesTranslucentMarkerInk() throws {
        let marker = ##"{"id":0,"ink":"marker","color":"#FFE066","opacity":0.38,"pts":[[10,10,0,0.6,14],[80,10.5,0.2,0.6,14]]}"##
        let stroke = try XCTUnwrap(ServerInkDecoder.strokes(from: try XCTUnwrap(ServerInkDecoder.parse(frameJSON(strokes: marker)))).first)
        XCTAssertEqual(stroke.ink.inkType, .marker)
        var alpha: CGFloat = 0
        stroke.ink.color.getRed(nil, green: nil, blue: nil, alpha: &alpha)
        XCTAssertEqual(alpha, 0.38, accuracy: 0.02)
    }

    func testRescalesWhenTargetPageDiffersFromServerPageSize() throws {
        let frame = try XCTUnwrap(ServerInkDecoder.parse(frameJSON(strokes: penStroke)))
        let doubled = ServerInkDecoder.strokes(from: frame, targetPageSize: CGSize(width: 1190, height: 1684))
        XCTAssertEqual(doubled[0].path.first?.location.x ?? 0, 112, accuracy: 0.01)
        let same = ServerInkDecoder.strokes(from: frame, targetPageSize: CGSize(width: 595.5, height: 842))
        XCTAssertEqual(same[0].path.first?.location.x ?? 0, 56, accuracy: 0.01, "tiny differences are ignored")
    }

    func testReplayFlagIsParsed() throws {
        let frame = try XCTUnwrap(ServerInkDecoder.parse(frameJSON(strokes: penStroke, extra: #","replay":true"#)))
        XCTAssertTrue(frame.replay)
    }

    // MARK: Audio ring buffer and framing

    private func frame(_ n: UInt8) -> Data { Data(repeating: n, count: 4) }

    func testRingIsFIFO() {
        let ring = AudioFrameRing(capacity: 5)
        (1 ... 3).forEach { ring.push(frame(UInt8($0))) }
        XCTAssertEqual(ring.count, 3)
        XCTAssertEqual(ring.pop(), frame(1)); XCTAssertEqual(ring.pop(), frame(2)); XCTAssertEqual(ring.pop(), frame(3))
        XCTAssertNil(ring.pop())
        XCTAssertEqual(ring.count, 0)
    }

    func testRingDropsOldestWhenFull() {
        let ring = AudioFrameRing(capacity: 3)
        (1 ... 5).forEach { ring.push(frame(UInt8($0))) }
        XCTAssertEqual(ring.count, 3)
        XCTAssertEqual(ring.dropped, 2)
        XCTAssertEqual([ring.pop(), ring.pop(), ring.pop()], [frame(3), frame(4), frame(5)])
    }

    func testRingPushFrontRestoresOrderAfterFailedSend() {
        let ring = AudioFrameRing(capacity: 4)
        (1 ... 3).forEach { ring.push(frame(UInt8($0))) }
        let failed = ring.pop()!                       // pretend the send failed
        ring.pushFront(failed)
        XCTAssertEqual(ring.pop(), frame(1))
        XCTAssertEqual(ring.pop(), frame(2))
        // Full ring: the re-queued frame is the oldest and is dropped instead of evicting newer audio.
        let full = AudioFrameRing(capacity: 2)
        full.push(frame(8)); full.push(frame(9))
        full.pushFront(frame(7))
        XCTAssertEqual(full.count, 2)
        XCTAssertEqual(full.pop(), frame(8))
        XCTAssertEqual(full.dropped, 1)
    }

    func testRingSurvivesManyCyclesWithCompaction() {
        let ring = AudioFrameRing(capacity: 100)
        for i in 0 ..< 1000 { ring.push(frame(UInt8(i % 250))); if i % 3 == 0 { _ = ring.pop() } }
        XCTAssertLessThanOrEqual(ring.count, 100)
        var last = ring.count
        while ring.pop() != nil { last -= 1 }
        XCTAssertEqual(last, 0)
    }

    func testChunkerEmitsExactHundredMillisecondFrames() {
        var chunker = PCMFrameChunker()       // 3200 bytes = 1600 samples = 100 ms at 16 kHz Int16
        XCTAssertEqual(chunker.append(Data(count: 1000)).count, 0)
        let out = chunker.append(Data(count: 6000))
        XCTAssertEqual(out.count, 2)
        XCTAssertTrue(out.allSatisfy { $0.count == 3200 })
        XCTAssertEqual(chunker.pendingBytes, 600)
    }

    func testFloatToInt16ClipsAndIsLittleEndian() {
        let data = PCMConversion.int16LE(from: [0, 1, -1, 2, -2, 0.5])
        XCTAssertEqual(data.count, 12)
        func sample(_ i: Int) -> Int16 { Int16(bitPattern: UInt16(data[i * 2]) | (UInt16(data[i * 2 + 1]) << 8)) }
        XCTAssertEqual(sample(0), 0)
        XCTAssertEqual(sample(1), 32767)
        XCTAssertEqual(sample(2), -32767)
        XCTAssertEqual(sample(3), 32767, "values above 1 clip")
        XCTAssertEqual(sample(4), -32767, "values below -1 clip")
        XCTAssertEqual(Double(sample(5)), 16384, accuracy: 1)
    }

    func testLevelDB() {
        XCTAssertEqual(PCMConversion.levelDB([]), -90)
        XCTAssertEqual(PCMConversion.levelDB([Float](repeating: 1, count: 100)), 0, accuracy: 0.01)
        XCTAssertEqual(PCMConversion.levelDB([Float](repeating: 0.1, count: 100)), -20, accuracy: 0.1)
    }

    // MARK: Socket protocol helpers

    func testSeqTrackerDropsDuplicatesAndAcksPeriodically() {
        var tracker = SeqTracker(); tracker.ackEvery = 3
        XCTAssertTrue(tracker.accept(1)); XCTAssertTrue(tracker.accept(2))
        XCTAssertFalse(tracker.accept(2), "a replayed frame is ignored")
        XCTAssertFalse(tracker.accept(1))
        XCTAssertTrue(tracker.accept(nil), "frames without seq (pong, hello) always pass")
        XCTAssertFalse(tracker.shouldAck())
        XCTAssertTrue(tracker.accept(5))        // gaps are fine: resume handles them server side
        XCTAssertTrue(tracker.shouldAck())
        XCTAssertFalse(tracker.shouldAck())
        XCTAssertEqual(tracker.last, 5)
    }

    func testConfigBuildsResumeURL() {
        let plain = CompanionConfig(host: "100.95.154.45", port: 8000, token: "t", tls: false)
        XCTAssertEqual(plain.url(path: "/ws/ink", sessionID: "ipad-abc12345", resumeFrom: 5)?.absoluteString,
                       "ws://100.95.154.45:8000/ws/ink?session_id=ipad-abc12345&resume_from=5&token=t")
        let secure = CompanionConfig(host: "nullmini-server.tail1234.ts.net", port: 443, token: "t", tls: true)
        XCTAssertEqual(secure.url(path: "/ws/audio", sessionID: "ipad-abc12345", resumeFrom: -3)?.absoluteString,
                       "wss://nullmini-server.tail1234.ts.net:443/ws/audio?session_id=ipad-abc12345&resume_from=0&hud=2&token=t")
        XCTAssertNil(CompanionConfig(host: "  ", port: 8000, token: "", tls: false).url(path: "/ws/ink", sessionID: "x", resumeFrom: 0))
    }

    func testSessionIDsMatchServerFormat() {
        let id = CompanionSocket.makeSessionID()
        XCTAssertTrue((8 ... 64).contains(id.count))
        XCTAssertNotNil(id.range(of: "^[A-Za-z0-9_-]+$", options: .regularExpression))
        XCTAssertNotEqual(id, CompanionSocket.makeSessionID())
    }

    func testSolveOnImportDefaultsToPrompt() {
        UserDefaults.standard.removeObject(forKey: SolveOnImportMode.key)
        XCTAssertEqual(SolveOnImportMode.current, .prompt)
    }
    func testDisplayToNativeInvertsPageRotation() {
        // Red-team: rotated pages keep their PKDrawing in native space; server ink arrives in displayed space.
        for turns in 0 ..< 4 {
            var page = NotebookPage()
            page.width = 595; page.height = 842; page.rotation = turns
            guard let ctx = CGContext(data: nil, width: 8, height: 8, bitsPerComponent: 8, bytesPerRow: 0,
                                      space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue) else { return XCTFail() }
            let base = ctx.ctm
            page.applyRotation(to: ctx)
            let forward = ctx.ctm.concatenating(base.inverted())          // native -> displayed (rotation only)
            let back = ServerInkDecoder.displayToNative(quarterTurns: page.quarterTurns, nativeSize: page.nativeSize)
            for p in [CGPoint(x: 10, y: 20), CGPoint(x: 500, y: 800), CGPoint(x: 297, y: 3)] {
                let shown = p.applying(forward)
                XCTAssertTrue(CGRect(origin: .zero, size: page.size).insetBy(dx: -0.5, dy: -0.5).contains(shown), "turns \(turns)")
                let round = shown.applying(back)
                XCTAssertEqual(round.x, p.x, accuracy: 0.01, "turns \(turns)")
                XCTAssertEqual(round.y, p.y, accuracy: 0.01, "turns \(turns)")
            }
        }
    }

    func testSeqTrackerResetAfterServerRestart() {
        // Red-team: after a server restart seq starts at 1 again; CompanionSocket resets the tracker on hello_ack
        // (reset == true or server_seq < last). Without the reset these frames would all be dropped.
        var tracker = SeqTracker()
        XCTAssertTrue(tracker.accept(500))
        XCTAssertFalse(tracker.accept(1))
        tracker.reset()
        XCTAssertTrue(tracker.accept(1))
    }

    // MARK: Phase 4 – audio seq window (M17)

    func testAudioSeqWindowNumbersFramesWithHeader() throws {
        var window = AudioSeqWindow(capacity: 3)
        let a = window.wrap(Data([1, 2])), b = window.wrap(Data([3, 4]))
        XCTAssertEqual(a.prefix(4), AudioSeqWindow.magic)
        XCTAssertEqual(AudioSeqWindow.seq(of: a), 1)
        XCTAssertEqual(AudioSeqWindow.seq(of: b), 2)
        XCTAssertEqual(a.suffix(2), Data([1, 2]))
        XCTAssertNil(AudioSeqWindow.seq(of: Data([1, 2, 3])))
    }

    func testAudioSeqWindowResendsOnlyWhatServerMissed() {
        var window = AudioSeqWindow(capacity: 10)
        for i in 0..<5 { _ = window.wrap(Data([UInt8(i)])) }
        let resend = window.framesToResend(serverAudioSeq: 3, reset: false)
        XCTAssertEqual(resend.compactMap(AudioSeqWindow.seq(of:)), [4, 5])
        XCTAssertEqual(window.framesToResend(serverAudioSeq: 5, reset: false).count, 0)
        _ = window.wrap(Data([9]))
        XCTAssertTrue(window.framesToResend(serverAudioSeq: 0, reset: true).isEmpty)   // new server session: drop
        XCTAssertTrue(window.inflight.isEmpty)
    }

    func testAudioSeqWindowIsBounded() {
        var window = AudioSeqWindow(capacity: 3)
        for i in 0..<10 { _ = window.wrap(Data([UInt8(i)])) }
        XCTAssertEqual(window.inflight.map { $0.seq }, [8, 9, 10])
    }

    // MARK: Phase 4 – handwriting calibration sheet

    private func stroke(at origin: CGPoint, force: CGFloat = 2.0) -> PKStroke {
        let pts = (0..<6).map { i in
            PKStrokePoint(location: CGPoint(x: origin.x + CGFloat(i) * 2, y: origin.y + CGFloat(i) * 3), timeOffset: Double(i) * 0.01,
                          size: CGSize(width: 2, height: 2), opacity: 1, force: force, azimuth: 0, altitude: .pi / 2)
        }
        return PKStroke(ink: PKInk(.pen, color: .black), path: PKStrokePath(controlPoints: pts, creationDate: Date()))
    }

    func testCalibrationSheetAssignsStrokesToLinesAndCells() throws {
        let sheet = CalibrationSheet(width: 800)
        XCTAssertEqual(sheet.lines.count, CalibrationSheet.sentences.count)
        XCTAssertEqual(sheet.cells.count, CalibrationSheet.glyphs.count)
        for (a, b) in zip(sheet.cells, sheet.cells.dropFirst()) where a.rect.minY == b.rect.minY { XCTAssertFalse(a.rect.intersects(b.rect.insetBy(dx: 1, dy: 1))) }
        let line = sheet.lines[0], cell = sheet.cells[1]
        let drawing = PKDrawing(strokes: [stroke(at: CGPoint(x: line.rect.minX + 40, y: line.baseline - 12)),
                                          stroke(at: CGPoint(x: cell.rect.midX - 5, y: cell.baseline - 15)),
                                          stroke(at: CGPoint(x: -500, y: -500))])
        let body = sheet.payload(for: drawing)
        let lines = try XCTUnwrap(body["lines"] as? [[String: Any]])
        let glyphs = try XCTUnwrap(body["glyphs"] as? [[String: Any]])
        XCTAssertEqual((lines[0]["strokes"] as? [[[Double]]])?.count, 1)
        XCTAssertEqual(glyphs.count, 1)
        XCTAssertEqual(glyphs[0]["char"] as? String, cell.char)
        let pts = try XCTUnwrap((glyphs[0]["strokes"] as? [[[Double]]])?.first)
        XCTAssertGreaterThanOrEqual(pts.count, 2)
        XCTAssertTrue(pts.allSatisfy { $0.count == 5 && (0...1).contains($0[3]) })   // force normalised
        XCTAssertTrue(JSONSerialization.isValidJSONObject(body))
        XCTAssertEqual(sheet.filledCells(in: drawing), 1)
    }

    // MARK: Phase 4 – diagnostics

    func testHTTPURLUsesSchemeFromTLSSwitch() {
        var config = CompanionConfig(host: "nullmini.tail1234.ts.net", port: 8000, token: "t", tls: false)
        XCTAssertEqual(config.httpURL(path: "/health")?.absoluteString, "http://nullmini.tail1234.ts.net:8000/health")
        config.tls = true
        XCTAssertEqual(config.httpURL(path: "/ai/status")?.scheme, "https")
        config.host = " "
        XCTAssertNil(config.httpURL(path: "/health"))
    }

    func testDescribesAIStatusWithKeyPool() {
        let status: [String: Any] = ["active": "gemini", "last_route": ["provider": "browser"],
                                     "providers": [["name": "gemini", "keys": [["cooldown_s": 0, "disabled": false], ["cooldown_s": 12.5, "disabled": false], ["cooldown_s": 0, "disabled": true]]],
                                                   ["name": "browser", "available": false]]]
        let line = CompanionController.describeAIStatus(status)
        XCTAssertEqual(line.ok, true)
        XCTAssertTrue(line.text.contains("Gemini-Schlüssel 1/3"), line.text)
        XCTAssertTrue(line.text.contains("Browser-Worker nicht bereit"))
        XCTAssertTrue(line.text.contains("zuletzt: browser"))
        XCTAssertEqual(CompanionController.describeAIStatus(["providers": []]).ok, false)
    }
}
