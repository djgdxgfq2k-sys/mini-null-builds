import Foundation
import CoreGraphics
import PencilKit

/// Server anchor `(audio_seq, pipeline_ms)`: after block `audioSeq` the server's pipeline clock stood at
/// `pipelineMs`. Lets the iPad convert any server time (`start_ms` of a transcript or bookmark) into a
/// position in its own recording, also after a server restart.
struct LectureAnchor: Codable, Equatable {
    var audioSeq: UInt32
    var pipelineMs: Int

    init(audioSeq: UInt32, pipelineMs: Int) { self.audioSeq = audioSeq; self.pipelineMs = pipelineMs }

    init?(frame: [String: Any]) {
        guard let seq = (frame["audio_seq"] as? NSNumber)?.intValue, seq > 0,
              let pipeline = (frame["pipeline_ms"] as? NSNumber)?.intValue else { return nil }
        self.init(audioSeq: UInt32(truncatingIfNeeded: seq), pipelineMs: pipeline)
    }
}

/// Maps the iPad's audio block numbers and wall-clock times to positions in the local lecture recording.
///
/// Every block (100 ms of PCM16, numbered `seq` by `AudioSeqWindow`) is appended to the recording in order.
/// A *segment* is a run of consecutive blocks whose capture times are also consecutive; a gap in `seq`, a
/// restart or blocks dropped while offline (time jumps) start a new segment, so both lookups stay exact.
struct LectureClock: Codable, Equatable {
    struct Segment: Codable, Equatable {
        var firstSeq: UInt32
        var count: Int
        var startMs: Int          // position of the first block in the recording
        var wallStart: Date       // capture time of the first block
    }

    var blockMs: Int = 100
    /// A block whose capture time differs from the expected one by more than this starts a new segment.
    var maxDriftMs: Int = 1_000
    private(set) var segments: [Segment] = []

    init(blockMs: Int = 100) { self.blockMs = max(1, blockMs) }

    var durationMs: Int { segments.last.map { $0.startMs + $0.count * blockMs } ?? 0 }
    var lastSeq: UInt32? { segments.last.map { $0.firstSeq &+ UInt32($0.count - 1) } }
    var startDate: Date? { segments.first?.wallStart }
    var endDate: Date? { segments.last.map { $0.wallStart.addingTimeInterval(Double($0.count * blockMs) / 1000) } }

    /// Registers the next recorded block and returns its start position (ms) in the recording.
    @discardableResult
    mutating func append(seq: UInt32, capturedAt: Date) -> Int {
        let start = durationMs
        if var last = segments.last, seq == last.firstSeq &+ UInt32(last.count) {
            let expected = last.wallStart.addingTimeInterval(Double(last.count * blockMs) / 1000)
            if abs(capturedAt.timeIntervalSince(expected)) * 1000 <= Double(maxDriftMs) {
                last.count += 1
                segments[segments.count - 1] = last
                return start
            }
        }
        segments.append(Segment(firstSeq: seq, count: 1, startMs: start, wallStart: capturedAt))
        return start
    }

    /// End of block `seq` in the recording (ms). The newest segment wins if a number was used twice.
    func endMs(ofSeq seq: UInt32) -> Int? {
        for s in segments.reversed() where seq >= s.firstSeq && Int(seq - s.firstSeq) < s.count {
            return s.startMs + Int(seq - s.firstSeq + 1) * blockMs
        }
        return nil
    }

    /// Server pipeline time -> recording position: `end(anchor.seq) - (anchor.pipeline_ms - pipelineMs)`.
    func recordingMs(pipelineMs: Int, anchor: LectureAnchor) -> Int? {
        guard let end = endMs(ofSeq: anchor.audioSeq) else { return nil }
        return min(durationMs, max(0, end - (anchor.pipelineMs - pipelineMs)))
    }

    /// Wall-clock time -> recording position. Times inside a gap snap to the next recorded block; times after the
    /// end snap to the end; `nil` before the recording started (more than `tolerance` seconds).
    func recordingMs(at date: Date, tolerance: TimeInterval = 5) -> Int? {
        guard let first = segments.first else { return nil }
        if date < first.wallStart.addingTimeInterval(-tolerance) { return nil }
        for s in segments {
            let offset = date.timeIntervalSince(s.wallStart) * 1000
            if offset < 0 { return s.startMs }
            if offset <= Double(s.count * blockMs) { return s.startMs + Int(offset) }
        }
        return durationMs
    }

    /// Does `date` fall inside this recording (with a little slack at both ends)?
    func covers(_ date: Date, slack: TimeInterval = 5) -> Bool {
        guard let start = startDate, let end = endDate else { return false }
        return date >= start.addingTimeInterval(-slack) && date <= end.addingTimeInterval(slack)
    }
}

/// A clickable moment on the lecture timeline (server-detected or set by hand).
struct LectureBookmark: Codable, Equatable, Identifiable {
    enum Kind: String, Codable, CaseIterable { case homework, examHint = "exam_hint", topicShift = "topic_shift", manual }

    var id: String
    var kind: Kind
    var label: String
    var text: String
    var pipelineStartMs: Int
    var anchor: LectureAnchor?
    var recordingMs: Int?
    var createdAt: Date

    init(id: String = UUID().uuidString, kind: Kind, label: String, text: String = "", pipelineStartMs: Int = 0,
         anchor: LectureAnchor? = nil, recordingMs: Int? = nil, createdAt: Date = Date()) {
        self.id = id; self.kind = kind; self.label = label; self.text = text
        self.pipelineStartMs = pipelineStartMs; self.anchor = anchor; self.recordingMs = recordingMs; self.createdAt = createdAt
    }

    /// Parses a server `lecture_bookmark` frame.
    init?(frame: [String: Any]) {
        guard frame["type"] as? String == "lecture_bookmark", let raw = frame["kind"] as? String,
              let kind = Kind(rawValue: raw) else { return nil }
        let created = (frame["created_at"] as? NSNumber).map { Date(timeIntervalSince1970: $0.doubleValue) } ?? Date()
        self.init(id: frame["id"] as? String ?? UUID().uuidString, kind: kind,
                  label: frame["label"] as? String ?? kind.rawValue, text: frame["text"] as? String ?? "",
                  pipelineStartMs: (frame["start_ms"] as? NSNumber)?.intValue ?? 0, anchor: LectureAnchor(frame: frame),
                  createdAt: created)
    }

    var symbol: String {
        switch kind {
        case .homework: return "book.closed"
        case .examHint: return "exclamationmark.triangle.fill"
        case .topicShift: return "arrow.triangle.branch"
        case .manual: return "bookmark.fill"
        }
    }
}

/// AI ink that arrived during a lecture: strokes created in `start...end` belong to the moment `recordingMs`
/// (the teacher's question it answers, or the moment the job was written).
struct InkAudioSpan: Codable, Equatable {
    var groupID: String
    var start: Date
    var end: Date
    var recordingMs: Int

    func contains(_ date: Date, slack: TimeInterval = 1) -> Bool {
        date >= start.addingTimeInterval(-slack) && date <= end.addingTimeInterval(slack)
    }
}

/// Finds the stroke under a tap and the recording position it belongs to.
enum InkAudioLookup {
    /// Nearest stroke to `point` (canvas coordinates) within `tolerance` points, or `nil`.
    static func nearestStroke(in drawing: PKDrawing, at point: CGPoint, tolerance: CGFloat = 14) -> PKStroke? {
        var best: (stroke: PKStroke, distance: CGFloat)?
        for stroke in drawing.strokes where stroke.renderBounds.insetBy(dx: -tolerance, dy: -tolerance).contains(point) {
            // Distance to the polyline (segments, not just control points: a straight line has only two).
            var minimum = CGFloat.greatestFiniteMagnitude
            var previous: CGPoint?
            for p in stroke.path {
                let q = p.location.applying(stroke.transform)
                let d = previous.map { segmentDistance(point, $0, q) } ?? hypot(q.x - point.x, q.y - point.y)
                minimum = min(minimum, d - p.size.width / 2)
                previous = q
            }
            if minimum <= tolerance, minimum < (best?.distance ?? .greatestFiniteMagnitude) { best = (stroke, minimum) }
        }
        return best?.stroke
    }

    static func segmentDistance(_ p: CGPoint, _ a: CGPoint, _ b: CGPoint) -> CGFloat {
        let dx = b.x - a.x, dy = b.y - a.y
        let length2 = dx * dx + dy * dy
        let t = length2 > 0 ? max(0, min(1, ((p.x - a.x) * dx + (p.y - a.y) * dy) / length2)) : 0
        return hypot(p.x - (a.x + t * dx), p.y - (a.y + t * dy))
    }

    /// Recording position for a stroke: an AI span covering its creation time wins (it points at the explanation);
    /// a hand-written stroke maps by its creation time, `leadMs` earlier (the teacher said it just before).
    static func recordingMs(forStrokeCreatedAt date: Date, spans: [InkAudioSpan], clock: LectureClock,
                            leadMs: Int = 2_000) -> Int? {
        if let span = spans.last(where: { $0.contains(date) }) { return span.recordingMs }
        guard clock.covers(date), let ms = clock.recordingMs(at: date) else { return nil }
        return max(0, ms - leadMs)
    }

    static func timeLabel(_ ms: Int) -> String {
        let s = max(0, ms) / 1000
        return s >= 3600 ? String(format: "%d:%02d:%02d", s / 3600, (s / 60) % 60, s % 60) : String(format: "%d:%02d", s / 60, s % 60)
    }
}
