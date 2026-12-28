import XCTest
import PencilKit
import UIKit
@testable import NullMini

final class SmartScanAudioSyncTests: XCTestCase {
    private let t0 = Date(timeIntervalSince1970: 1_800_000_000)

    // MARK: Lecture clock

    private func clock(blocks: ClosedRange<UInt32>, start: Date) -> LectureClock {
        var c = LectureClock()
        for seq in blocks { c.append(seq: seq, capturedAt: start.addingTimeInterval(Double(seq - blocks.lowerBound) * 0.1)) }
        return c
    }

    func testContiguousBlocksFormOneSegment() {
        let c = clock(blocks: 1...50, start: t0)
        XCTAssertEqual(c.segments.count, 1)
        XCTAssertEqual(c.durationMs, 5_000)
        XCTAssertEqual(c.endMs(ofSeq: 1), 100)
        XCTAssertEqual(c.endMs(ofSeq: 50), 5_000)
        XCTAssertNil(c.endMs(ofSeq: 51))
        XCTAssertEqual(c.lastSeq, 50)
    }

    func testPipelineTimeMapsThroughAnchor() {
        let c = clock(blocks: 1...50, start: t0)
        // after block 50 the server pipeline clock stood at 3000 ms (it started 2 s later than the iPad)
        let anchor = LectureAnchor(audioSeq: 50, pipelineMs: 3_000)
        XCTAssertEqual(c.recordingMs(pipelineMs: 2_500, anchor: anchor), 4_500)
        XCTAssertEqual(c.recordingMs(pipelineMs: 3_000, anchor: anchor), 5_000)
        XCTAssertEqual(c.recordingMs(pipelineMs: -10_000, anchor: anchor), 0)
        XCTAssertNil(c.recordingMs(pipelineMs: 0, anchor: LectureAnchor(audioSeq: 99, pipelineMs: 0)))
    }

    func testWallClockGapStartsNewSegmentAndSnaps() {
        var c = clock(blocks: 1...20, start: t0)                  // 0 … 2 s
        // offline for a minute: blocks dropped in the ring, seq continues but time jumps
        for seq in UInt32(21)...40 { c.append(seq: seq, capturedAt: t0.addingTimeInterval(62 + Double(seq - 21) * 0.1)) }
        XCTAssertEqual(c.segments.count, 2)
        XCTAssertEqual(c.durationMs, 4_000)
        XCTAssertEqual(c.recordingMs(at: t0.addingTimeInterval(1)), 1_000)
        XCTAssertEqual(c.recordingMs(at: t0.addingTimeInterval(30)), 2_000)     // inside the gap -> next block
        XCTAssertEqual(c.recordingMs(at: t0.addingTimeInterval(62.5)), 2_500)
        XCTAssertEqual(c.recordingMs(at: t0.addingTimeInterval(500)), 4_000)    // after the end -> end
        XCTAssertNil(c.recordingMs(at: t0.addingTimeInterval(-60)))             // before the lecture
        XCTAssertTrue(c.covers(t0.addingTimeInterval(63)))
        XCTAssertFalse(c.covers(t0.addingTimeInterval(600)))
    }

    func testFrameParsing() throws {
        let anchor = try XCTUnwrap(LectureAnchor(frame: ["audio_seq": 120, "pipeline_ms": 8000]))
        XCTAssertEqual(anchor, LectureAnchor(audioSeq: 120, pipelineMs: 8_000))
        XCTAssertNil(LectureAnchor(frame: ["pipeline_ms": 1]))
        let frame: [String: Any] = ["type": "lecture_bookmark", "id": "b1", "kind": "exam_hint", "label": "Klausurrelevant",
                                    "text": "das kommt dran", "start_ms": 5000, "audio_seq": 120, "pipeline_ms": 8000,
                                    "created_at": 1_800_000_000.5]
        let bookmark = try XCTUnwrap(LectureBookmark(frame: frame))
        XCTAssertEqual(bookmark.kind, .examHint)
        XCTAssertEqual(bookmark.pipelineStartMs, 5_000)
        XCTAssertEqual(bookmark.anchor, anchor)
        XCTAssertEqual(bookmark.symbol, "exclamationmark.triangle.fill")
        XCTAssertNil(LectureBookmark(frame: ["type": "lecture_bookmark", "kind": "nope"]))
    }

    // MARK: Ink -> audio

    private func stroke(_ points: [CGPoint], created: Date) -> PKStroke {
        let controls = points.enumerated().map { i, p in
            PKStrokePoint(location: p, timeOffset: Double(i) * 0.01, size: CGSize(width: 2, height: 2), opacity: 1, force: 1, azimuth: 0, altitude: .pi / 2)
        }
        return PKStroke(ink: PKInk(.pen, color: .black), path: PKStrokePath(controlPoints: controls, creationDate: created))
    }

    func testNearestStrokePicksClosestWithinTolerance() throws {
        let a = stroke([CGPoint(x: 100, y: 100), CGPoint(x: 200, y: 100)], created: t0.addingTimeInterval(10))
        let b = stroke([CGPoint(x: 100, y: 130), CGPoint(x: 200, y: 130)], created: t0.addingTimeInterval(20))
        let drawing = PKDrawing(strokes: [a, b])
        let hit = try XCTUnwrap(InkAudioLookup.nearestStroke(in: drawing, at: CGPoint(x: 150, y: 125)))
        XCTAssertEqual(hit.path.creationDate, b.path.creationDate)
        XCTAssertNil(InkAudioLookup.nearestStroke(in: drawing, at: CGPoint(x: 400, y: 400)))
        XCTAssertEqual(InkAudioLookup.segmentDistance(CGPoint(x: 5, y: 3), CGPoint(x: 0, y: 0), CGPoint(x: 10, y: 0)), 3, accuracy: 0.001)
        XCTAssertEqual(InkAudioLookup.segmentDistance(CGPoint(x: -4, y: 3), CGPoint(x: 0, y: 0), CGPoint(x: 10, y: 0)), 5, accuracy: 0.001)
    }

    func testStrokeTimeMapsToRecordingAndAISpansWin() {
        let c = clock(blocks: 1...600, start: t0)                 // 60 s lecture
        let handwritten = t0.addingTimeInterval(30)
        XCTAssertEqual(InkAudioLookup.recordingMs(forStrokeCreatedAt: handwritten, spans: [], clock: c), 28_000)
        let span = InkAudioSpan(groupID: "job-0", start: t0.addingTimeInterval(40), end: t0.addingTimeInterval(44), recordingMs: 12_345)
        XCTAssertEqual(InkAudioLookup.recordingMs(forStrokeCreatedAt: t0.addingTimeInterval(42), spans: [span], clock: c), 12_345)
        XCTAssertNil(InkAudioLookup.recordingMs(forStrokeCreatedAt: t0.addingTimeInterval(-3_600), spans: [span], clock: c))
        XCTAssertEqual(InkAudioLookup.timeLabel(83_000), "1:23")
        XCTAssertEqual(InkAudioLookup.timeLabel(3_723_000), "1:02:03")
    }

    // MARK: Recording file

    func testWavHeaderLayout() {
        let header = LectureRecorder.wavHeader(dataBytes: 3_200)
        XCTAssertEqual(header.count, 44)
        XCTAssertEqual(String(decoding: header.prefix(4), as: UTF8.self), "RIFF")
        XCTAssertEqual(String(decoding: header[8..<12], as: UTF8.self), "WAVE")
        let dataSize = header[40..<44].enumerated().reduce(UInt32(0)) { $0 | UInt32($1.element) << (8 * UInt32($1.offset)) }
        XCTAssertEqual(dataSize, 3_200)
        let rate = header[24..<28].enumerated().reduce(UInt32(0)) { $0 | UInt32($1.element) << (8 * UInt32($1.offset)) }
        XCTAssertEqual(rate, 16_000)
    }

    func testRecorderWritesPlayableFileAndSidecar() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("lectures-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: dir) }
        let recorder = LectureRecorder(id: "lecture-test", directory: dir)
        for _ in 0..<25 { recorder.append(Data(repeating: 0, count: 3_200)) }
        var c = LectureClock(); c.append(seq: 1, capturedAt: t0)
        recorder.save(.init(id: "lecture-test", title: "Mathe", clock: c, bookmarks: [LectureBookmark(kind: .manual, label: "x")], spans: []))
        recorder.close()
        let size = try XCTUnwrap(try FileManager.default.attributesOfItem(atPath: recorder.audioURL.path)[.size] as? NSNumber).intValue
        XCTAssertEqual(size, 44 + 25 * 3_200)
        let header = try Data(contentsOf: recorder.audioURL).prefix(44)
        XCTAssertEqual(header, LectureRecorder.wavHeader(dataBytes: 80_000))
        let loaded = LectureRecorder.loadAll(directory: dir)
        XCTAssertEqual(loaded.map(\.title), ["Mathe"])
        XCTAssertEqual(loaded.first?.clock, c)
    }

    // MARK: Batch progress

    func testBatchJobAppliesServerFrames() {
        var job = BatchJob(requestID: "b1", pages: [])
        XCTAssertFalse(job.apply(["type": "batch_progress", "request_id": "other", "page": 1]))
        job.apply(["type": "batch_started", "request_id": "b1", "total": 3,
                   "pages": [["page": 1, "page_index": 4], ["page": 2, "page_index": 5], ["page": 3, "page_index": 6]]])
        XCTAssertEqual(job.pages.map(\.pageIndex), [4, 5, 6])
        job.apply(["type": "batch_progress", "request_id": "b1", "page": 1, "state": "done", "message": "Seite 1/3: Fertig", "items": 2])
        job.apply(["type": "batch_progress", "request_id": "b1", "page": 2, "state": "writing", "message": "Seite 2/3: Schreibt …", "refs": [1]])
        XCTAssertEqual(job.headline, "Seite 2/3: Schreibt …")
        XCTAssertEqual(job.pages[1].refs, [1])
        XCTAssertEqual(job.doneCount, 1)
        XCTAssertEqual(job.progress, 1.0 / 3.0, accuracy: 0.001)
        job.apply(["type": "batch_progress", "request_id": "b1", "page": 3, "state": "error", "message": "Seite 3/3: Fehler"])
        job.apply(["type": "batch_done", "request_id": "b1", "failed": [3]])
        XCTAssertTrue(job.finished)
        XCTAssertEqual(job.headline, "2/3 Seiten fertig")
        var cancelled = BatchJob(requestID: "b2", pages: [BatchPageState(page: 1, pageIndex: 0)])
        cancelled.apply(["type": "cancelled", "request_id": "b2"])
        XCTAssertEqual(cancelled.pages[0].state, .cancelled)
    }

    // MARK: Smart scan plumbing

    func testScanMetaHeaderParsing() throws {
        let meta = try XCTUnwrap(SmartScanMeta(header: #"{"width":1240,"height":1754,"corners":[[0.1,0.2],[0.9,0.2],[0.9,0.95],[0.1,0.9]],"mode":"document","skew_deg":0.0,"flattened":true}"#))
        XCTAssertEqual(meta.width, 1240)
        XCTAssertEqual(meta.corners.count, 4)
        XCTAssertEqual(meta.corners[2], CGPoint(x: 0.9, y: 0.95))
        XCTAssertTrue(meta.flattened)
        XCTAssertNil(SmartScanMeta(header: "not json"))
    }

    func testMultipartBodyFormat() {
        var body = MultipartBody(boundary: "XYZ")
        body.add(field: "mode", value: "auto")
        body.add(file: "image", filename: "a.jpg", mime: "image/jpeg", content: Data([0xFF, 0xD8]))
        let text = String(decoding: body.finished(), as: UTF8.self)
        XCTAssertTrue(text.hasPrefix("--XYZ\r\nContent-Disposition: form-data; name=\"mode\"\r\n\r\nauto\r\n"))
        XCTAssertTrue(text.contains("name=\"image\"; filename=\"a.jpg\"\r\nContent-Type: image/jpeg\r\n\r\n"))
        XCTAssertTrue(text.hasSuffix("\r\n--XYZ--\r\n"))
        XCTAssertEqual(body.contentType, "multipart/form-data; boundary=XYZ")
    }

    func testOnDeviceCleanerKeepsSizeAndBrightensPaper() throws {
        let size = CGSize(width: 300, height: 400)
        let format = UIGraphicsImageRendererFormat(); format.scale = 1
        let photo = UIGraphicsImageRenderer(size: size, format: format).image { ctx in
            // paper with a left-to-right shadow and a dark text bar
            for x in stride(from: 0, to: 300, by: 10) {
                UIColor(white: 0.45 + 0.5 * CGFloat(x) / 300, alpha: 1).setFill()
                ctx.fill(CGRect(x: CGFloat(x), y: 0, width: 10, height: 400))
            }
            UIColor.black.setFill(); ctx.fill(CGRect(x: 40, y: 180, width: 220, height: 12))
        }
        let cleaned = try XCTUnwrap(OnDeviceScanCleaner.clean(photo))
        XCTAssertGreaterThan(cleaned.size.width, 100)
        // paper brightness spread across the page (top rows, away from the text bar) shrinks after flattening
        func spread(_ image: UIImage) -> Double {
            let w = 30, h = 40
            var pixels = [UInt8](repeating: 0, count: w * h)
            let ok = pixels.withUnsafeMutableBytes { buffer -> Bool in
                guard let ctx = CGContext(data: buffer.baseAddress, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w,
                                          space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue),
                      let cg = image.cgImage else { return false }
                ctx.draw(cg, in: CGRect(x: 0, y: 0, width: w, height: h))
                return true
            }
            guard ok else { return .infinity }
            let columns = (2..<(w - 2)).map { x -> Double in
                var sum = 0.0
                for y in 0..<8 {
                    sum += Double(pixels[y * w + x])
                }
                return sum / 8
            }
            return (columns.max() ?? 0) - (columns.min() ?? 0)
        }
        XCTAssertLessThan(spread(cleaned), spread(photo))
    }
}
