import AVFoundation
import Combine
import PencilKit
import SwiftUI

/// Links ink to the lecture audio: records the audio blocks the companion streams, collects the server's
/// anchors and key-moment bookmarks, remembers which AI ink belongs to which moment, and plays the recording
/// from the right spot when the user taps a note (replay mode) or a bookmark.
@MainActor final class LectureTimeline: ObservableObject {
    static let shared = LectureTimeline()

    @Published private(set) var bookmarks: [LectureBookmark] = []
    @Published private(set) var durationMs = 0
    @Published private(set) var isPlaying = false
    @Published private(set) var playheadMs = 0
    @Published private(set) var lectureTitle = ""
    @Published var replayMode = false { didSet { LectureReplay.isActive = replayMode } }
    @Published var status = ""

    private var recorder: LectureRecorder?
    private var clock = LectureClock()
    private var spans: [InkAudioSpan] = []
    private var archive: [LectureRecorder.Sidecar] = []
    private var utterances: [String: (startMs: Int, anchor: LectureAnchor)] = [:]
    private var lastQuestion: (utteranceID: String, at: Date)?
    private var player: AVAudioPlayer?
    private var playerLectureID: String?
    private var ticker: AnyCancellable?
    private var saveScheduled = false
    private weak var attached: CompanionController?

    private init() {
        archive = LectureRecorder.loadAll()
        LectureReplay.onTap = { [weak self] point, drawing in self?.replay(at: point, in: drawing) ?? false }
    }

    // MARK: Wiring

    /// Hooks the timeline into a companion: audio blocks, audio frames (anchors, bookmarks) and ink frames.
    /// Existing frame handlers keep running first.
    func attach(to companion: CompanionController) {
        guard attached !== companion else { return }
        attached = companion
        companion.streamer.onNumberedFrame = { [weak self] seq, pcm, capturedAt in
            self?.record(seq: seq, pcm: pcm, capturedAt: capturedAt)
        }
        let audio = companion.audioSocket.onFrame
        companion.audioSocket.onFrame = { [weak self] frame in audio?(frame); self?.handleAudio(frame) }
        let ink = companion.inkSocket.onFrame
        companion.inkSocket.onFrame = { [weak self] frame in ink?(frame); self?.handleInk(frame) }
    }

    var audioSessionID: String? { attached?.audioSocket.sessionID }

    // MARK: Recording

    func record(seq: UInt32, pcm: Data, capturedAt: Date) {
        if recorder == nil || (clock.lastSeq.map { seq <= $0 } ?? false) { startLecture() }
        clock.append(seq: seq, capturedAt: capturedAt)
        recorder?.append(pcm)
        durationMs = clock.durationMs
        scheduleSave()
    }

    /// Closes the current recording; the next audio block starts a new lecture.
    func startLecture(title: String = "") {
        finishLecture()
        let rec = LectureRecorder()
        recorder = rec
        clock = LectureClock()
        spans = []; bookmarks = []; utterances = [:]; lastQuestion = nil
        let f = DateFormatter(); f.dateStyle = .medium; f.timeStyle = .short
        lectureTitle = title.isEmpty ? "Vorlesung \(f.string(from: Date()))" : title
        durationMs = 0
    }

    func finishLecture() {
        guard let recorder else { return }
        let sidecar = currentSidecar(recorder)
        recorder.save(sidecar)
        recorder.close()
        archive.removeAll { $0.id == sidecar.id }
        archive.append(sidecar)
        self.recorder = nil
    }

    private func currentSidecar(_ recorder: LectureRecorder) -> LectureRecorder.Sidecar {
        LectureRecorder.Sidecar(id: recorder.id, title: lectureTitle, clock: clock, bookmarks: bookmarks, spans: spans)
    }

    private func scheduleSave() {
        guard !saveScheduled else { return }
        saveScheduled = true
        Task { [weak self] in
            try? await Task.sleep(for: .seconds(5))
            guard let self else { return }
            self.saveScheduled = false
            if let recorder = self.recorder { recorder.save(self.currentSidecar(recorder)) }
        }
    }

    // MARK: Server frames

    func handleAudio(_ frame: [String: Any]) {
        switch frame["type"] as? String {
        case "lecture_anchor":
            guard let id = frame["utterance_id"] as? String, let anchor = LectureAnchor(frame: frame) else { return }
            utterances[id] = ((frame["start_ms"] as? NSNumber)?.intValue ?? anchor.pipelineMs, anchor)
            if utterances.count > 2000, let first = utterances.keys.first { utterances.removeValue(forKey: first) }
        case "lecture_bookmark":
            guard var bookmark = LectureBookmark(frame: frame), !bookmarks.contains(where: { $0.id == bookmark.id }) else { return }
            if let anchor = bookmark.anchor {
                bookmark.recordingMs = clock.recordingMs(pipelineMs: bookmark.pipelineStartMs, anchor: anchor)
            } else if bookmark.kind == .manual {
                bookmark.recordingMs = clock.durationMs
            }
            bookmarks.append(bookmark)
            scheduleSave()
            if bookmark.kind != .manual { status = "\(bookmark.label): \(bookmark.text.prefix(60))" }
        case "question":
            if let id = frame["utterance_id"] as? String { lastQuestion = (id, Date()) }
        default: break
        }
    }

    func handleInk(_ frame: [String: Any]) {
        guard frame["type"] as? String == "ink_strokes", recorder != nil else { return }
        let group = (frame["group_id"] as? String) ?? (frame["job_id"] as? String) ?? "ink"
        let now = Date()
        if let i = spans.lastIndex(where: { $0.groupID == group }) {
            spans[i].end = now
            return
        }
        spans.append(InkAudioSpan(groupID: group, start: now, end: now, recordingMs: momentForNewInk(now)))
        if spans.count > 3000 { spans.removeFirst(spans.count - 3000) }
    }

    /// AI ink that answers a question heard in the last 5 minutes points at that question; otherwise at "now".
    private func momentForNewInk(_ now: Date) -> Int {
        if let q = lastQuestion, now.timeIntervalSince(q.at) < 300, let u = utterances[q.utteranceID],
           let ms = clock.recordingMs(pipelineMs: u.startMs, anchor: u.anchor) {
            return ms
        }
        return max(0, (clock.recordingMs(at: now) ?? clock.durationMs) - 2_000)
    }

    // MARK: Bookmarks

    /// "Mark this moment": asks the server (so the anchor is exact); falls back to a local bookmark offline.
    func markNow(label: String = "Markierung") {
        let fallback = LectureBookmark(kind: .manual, label: label, recordingMs: max(0, clock.durationMs - 1_000))
        guard let sid = audioSessionID else { bookmarks.append(fallback); return }
        Task {
            do {
                _ = try await CompanionHTTP.request("/companion/lecture/bookmark", method: "POST",
                                                    json: ["session_id": sid, "label": label])
            } catch {
                bookmarks.append(fallback); scheduleSave()
            }
        }
    }

    // MARK: Playback

    /// Replay-mode tap on a page: plays from the moment the tapped ink was written/explained.
    func replay(at point: CGPoint, in drawing: PKDrawing) -> Bool {
        guard replayMode else { return false }
        guard let stroke = InkAudioLookup.nearestStroke(in: drawing, at: point) else { return false }
        return play(strokeCreatedAt: stroke.path.creationDate)
    }

    /// Plays the lecture that covers `date` from the stroke's moment. Returns `false` if no recording covers it.
    @discardableResult
    func play(strokeCreatedAt date: Date) -> Bool {
        if recorder != nil, let ms = InkAudioLookup.recordingMs(forStrokeCreatedAt: date, spans: spans, clock: clock) {
            play(lectureID: recorder?.id, atMs: ms)
            return true
        }
        for lecture in archive.reversed() {
            if let ms = InkAudioLookup.recordingMs(forStrokeCreatedAt: date, spans: lecture.spans, clock: lecture.clock) {
                play(lectureID: lecture.id, atMs: ms)
                return true
            }
        }
        status = "Zu dieser Notiz gibt es keine Aufnahme."
        return false
    }

    /// Plays the selected strokes' moment (lasso "Audio abspielen").
    @discardableResult
    func play(strokes: [PKStroke]) -> Bool {
        guard let first = strokes.map(\.path.creationDate).min() else { return false }
        return play(strokeCreatedAt: first)
    }

    func play(bookmark: LectureBookmark) {
        guard let ms = bookmark.recordingMs ?? bookmark.anchor.flatMap({ clock.recordingMs(pipelineMs: bookmark.pipelineStartMs, anchor: $0) }) else {
            status = "Lesezeichen liegt außerhalb der Aufnahme."; return
        }
        play(lectureID: recorder?.id, atMs: max(0, ms - 1_500))
    }

    func play(lectureID: String?, atMs ms: Int) {
        guard let lectureID else { return }
        if lectureID == recorder?.id { recorder?.sync() }
        do {
            if playerLectureID != lectureID || lectureID == recorder?.id || player == nil {
                // The live file grows: reopen so the player sees the newest blocks.
                player = try AVAudioPlayer(contentsOf: LectureRecorder.audioURL(id: lectureID))
                player?.prepareToPlay()
                playerLectureID = lectureID
            }
            guard let player else { return }
            let session = AVAudioSession.sharedInstance()
            if session.category != .playAndRecord { try? session.setCategory(.playAndRecord, options: [.mixWithOthers, .defaultToSpeaker]) }
            try? session.setActive(true)
            player.currentTime = Double(ms) / 1000
            player.play()
            isPlaying = true
            status = "▶︎ \(InkAudioLookup.timeLabel(ms))"
            startTicker()
        } catch {
            status = "Aufnahme kann nicht abgespielt werden: \(error.localizedDescription)"
        }
    }

    func togglePause() {
        guard let player else { return }
        if player.isPlaying { player.pause(); isPlaying = false } else { player.play(); isPlaying = true; startTicker() }
    }

    func seek(toMs ms: Int) {
        guard let player else { play(lectureID: recorder?.id, atMs: ms); return }
        player.currentTime = Double(ms) / 1000
        playheadMs = ms
    }

    private func startTicker() {
        ticker = Timer.publish(every: 0.25, on: .main, in: .common).autoconnect().sink { [weak self] _ in
            guard let self, let player = self.player else { return }
            self.playheadMs = Int(player.currentTime * 1000)
            if !player.isPlaying { self.isPlaying = false; self.ticker = nil }
        }
    }
}

/// Bridge for the page canvas: a tap in replay mode goes to the lecture timeline instead of the active tool.
@MainActor enum LectureReplay {
    static var isActive = false
    static var onTap: ((CGPoint, PKDrawing) -> Bool)?

    /// Called by the page's tap recognizer; `true` = handled (play started), skip the tool's tap behaviour.
    static func handleTap(at point: CGPoint, drawing: PKDrawing) -> Bool {
        guard isActive, let onTap else { return false }
        return onTap(point, drawing)
    }

    /// Lasso menu "Audio abspielen".
    static func play(strokes: [PKStroke]) { _ = LectureTimeline.shared.play(strokes: strokes) }
}
