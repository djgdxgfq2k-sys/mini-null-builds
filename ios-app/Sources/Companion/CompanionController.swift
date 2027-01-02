import Combine
import PencilKit
import SwiftUI
import UIKit

/// What to do with a freshly scanned worksheet. Default: ask first (never surprise the user with an upload).
enum SolveOnImportMode: String, CaseIterable, Identifiable {
    case off, prompt, auto
    static let key = "companionSolveOnImport"
    static var current: SolveOnImportMode { SolveOnImportMode(rawValue: UserDefaults.standard.string(forKey: key) ?? "") ?? .prompt }
    var id: String { rawValue }
    var title: String {
        switch self {
        case .off: return "Aus"
        case .prompt: return "Nachfragen"
        case .auto: return "Automatisch lösen"
        }
    }
}

/// Ties the live audio stream, the answer HUD and the server ink stream together for one editor window.
/// - `/ws/audio`: microphone frames out; transcript, question and progressive HUD frames in.
/// - `/ws/ink`: `solve_page` / `write_text` out; `explanation` and paced `ink_strokes` in -> HUD + canvas.
@MainActor final class CompanionController: ObservableObject {
    struct SolveOffer: Equatable { var image: UIImage; var pageIndex: Int; var pageID: String }

    /// Live transcript: changes several times per second and nothing on the page shows it, so it is not published.
    private(set) var transcript = ""
    @Published private(set) var answer = ""
    @Published private(set) var explanation = ""
    @Published private(set) var statusMessage = ""
    @Published private(set) var inkJobRunning = false
    @Published var solveOffer: SolveOffer?
    @Published private(set) var diagnostics: [DiagnosticLine] = []
    @Published private(set) var diagnosticsRunning = false
    @Published private(set) var aiRoute = "–"
    @Published private(set) var obsidianAuto = false
    @Published private(set) var obsidianReady = false
    @Published private(set) var busyMessage = ""
    /// Lecture / batch / scan panel to open (shown by `CompanionExtras`).
    @Published var requestedPanel: CompanionExtrasPanel?
    /// Sheet or alert opened from the lecture menu (shown by `CompanionPresenter`).
    @Published var destination: CompanionDestination?
    @Published var askingForDiagram = false
    @Published var showingExplanation = false

    /// Summary card and status dot. Each is observed by one small view only.
    let hud = LectureHUDModel()
    let indicator = LectureIndicatorModel()

    let audioSocket = CompanionSocket(path: "/ws/audio")
    let inkSocket = CompanionSocket(path: "/ws/ink")
    let streamer: LiveAudioStreamer
    /// Offline queue: scans, ink jobs and overflow audio survive Wi-Fi/Tailscale drops (`Offline/`).
    let offline = CompanionOfflineSupport()
    /// Zen mode + quick gestures (`QuickControls/`).
    let quick = QuickControlsState()

    private weak var commands: CanvasCommands?
    private var pageSource: (() -> (pages: [NotebookPage], directory: URL)?)?
    private var currentPageIndex = 0
    private var pageContextTask: Task<Void, Never>?
    private var pendingInk: [ServerInkFrame] = []
    private var activeJob: String?
    @Published var worksheetReview: WorksheetReview?
    private var pendingReview: (id: String, review: WorksheetReview)?
    private var requestedTargets: [String: String] = [:]
    private var lastAnswerPageIndex = 0
    private var indicatorUpdates: AnyCancellable?
    private var diagJob: (id: String, started: Date)?
    private var diagFirstInkMillis: Int?

    init() {
        streamer = LiveAudioStreamer(socket: audioSocket)
        // Socket and microphone changes reach the status dot only, never this object's observers.
        indicatorUpdates = Publishers.CombineLatest3(audioSocket.$state, inkSocket.$state, streamer.$state)
            .sink { [weak self] audio, ink, microphone in self?.indicator.update(audio: audio, ink: ink, microphone: microphone) }
        audioSocket.onFrame = { [weak self] in self?.handleAudio($0) }
        audioSocket.onConnected = { [weak self] hello in
            guard let self else { return }
            if hello["reset"] as? Bool == true || hello["gap"] as? Bool == true {
                self.hud.connectionReset()
            }
            self.sendPageContext()
            self.streamer.socketConnected(hello)
        }
        inkSocket.onFrame = { [weak self] in self?.handleInk($0) }
        inkSocket.onConnected = { [weak self] hello in self?.inkReconnected(hello) }
        offline.attach(audioSocket: audioSocket, inkSocket: inkSocket, streamer: streamer)
        quick.onZenChange = { [weak self] on in
            guard let self, !on else { return }
            self.pageChanged(to: self.currentPageIndex)          // draw the ink that was parked during Zen mode
        }
    }

    /// Zen mode: HUD hidden, ink parked, audio untouched.
    func setZen(_ on: Bool) { quick.setZen(on) }

    // MARK: Wiring

    func attach(commands: CanvasCommands, pageIndex: Int, pageSource: @escaping () -> (pages: [NotebookPage], directory: URL)?) {
        self.commands = commands; self.currentPageIndex = pageIndex; self.pageSource = pageSource
        commands.onWritablePage = { [weak self] in
            guard let self, !self.pendingInk.isEmpty else { return }
            self.pageChanged(to: self.currentPageIndex)
        }
        restoreParkedInk()
        sendPageContext()
    }

    /// Editor went away: stop the microphone and close both sockets.
    func detach() {
        appendAnswerPage = nil
        pageContextTask?.cancel()
        streamer.stop(); audioSocket.disconnect(); inkSocket.disconnect()
        commands?.onWritablePage = nil
        pendingInk.removeAll()
    }

    /// Applies ink that arrived while another page was showing.
    func pageChanged(to index: Int) {
        let changed = index != currentPageIndex
        currentPageIndex = index
        if changed { sendPageContext() }
        if !pendingInk.isEmpty, let pages = pageSource?()?.pages {
            let indices = Dictionary(pages.enumerated().map { ($0.element.id, $0.offset) }, uniquingKeysWith: { first, _ in first })
            for i in pendingInk.indices {
                if let id = pendingInk[i].targetPageID { pendingInk[i].pageIndex = indices[id] ?? -1 }
            }
        }
        guard !pendingInk.isEmpty, let pages = pageSource?()?.pages, pages.indices.contains(index),
              commands?.writablePageID == pages[index].id else { return }
        let (ready, remaining) = InkParkingPolicy.release(pendingInk, page: { $0.pageIndex }, currentPage: index, zen: quick.zen)
        pendingInk = remaining
        ready.forEach(applyInk)
        unparkStored(ready)
        if pendingInk.isEmpty, statusMessage.hasPrefix("Antwort wartet") { statusMessage = "" }
    }

    // MARK: Connection status

    enum Link { case off, connecting, online, reconnecting, failed(String) }
    var link: Link {
        let socket = streamer.isStreaming ? audioSocket : (inkSocket.state == .idle ? audioSocket : inkSocket)
        switch socket.state {
        case .idle: return .off
        case .connecting: return .connecting
        case .connected: return .online
        case .waiting: return .reconnecting
        case .failed(let message): return .failed(message)
        }
    }
    var listening: Bool { streamer.isStreaming }

    // MARK: Live audio

    /// Send the page identity immediately, then enrich it with a short on-device OCR excerpt.
    /// Rendering and recognition use the existing thumbnail queue and a detached task.
    func sendPageContext() {
        pageContextTask?.cancel()
        guard audioSocket.state == .connected, let source = pageSource?(),
              source.pages.indices.contains(currentPageIndex) else { return }
        let page = source.pages[currentPageIndex]
        var fields = StudyContextDefaults.messageFields()
        fields["type"] = "set_context"
        if fields["notebook"] == nil { fields["notebook"] = source.directory.lastPathComponent }
        fields["page_id"] = page.id
        fields["worksheet"] = page.pdf != nil
        let title = page.outlineTitle ?? ""
        let enabled = StudyContextDefaults.notebookMemory()
        fields["page_summary"] = enabled ? String(title.prefix(3000)) : ""
        audioSocket.sendJSON(fields)
        guard enabled else { return }
        pageContextTask = Task { [weak self] in
            guard let image = await NotebookThumbnail.image(page: page, directory: source.directory, width: 900),
                  let cg = image.cgImage, !Task.isCancelled else { return }
            let excerpt = await Task.detached(priority: .utility) {
                PageAssistant.recognizeText(cg).joined(separator: "\n")
            }.value
            guard let self, !Task.isCancelled, !excerpt.isEmpty,
                  self.audioSocket.state == .connected, StudyContextDefaults.notebookMemory() else { return }
            let summary = [title, excerpt].filter { !$0.isEmpty }.joined(separator: "\n")
            self.audioSocket.sendJSON(["type": "set_context", "page_id": page.id,
                                       "worksheet": page.pdf != nil, "page_summary": String(summary.prefix(3000))])
        }
    }

    func setListening(_ on: Bool) {
        if on {
            audioSocket.connect()
            Task { await refreshObsidian() }
            Task { await streamer.start(); if case .failed(let message) = streamer.state { statusMessage = message } }
        } else {
            pageContextTask?.cancel()
            streamer.stop()
            audioSocket.disconnect()
        }
    }

    /// Manual trigger: "answer what was just asked".
    func answerLastQuestion() {
        Task {
            audioSocket.connect()
            if await audioSocket.sendJSONWhenConnected(["type": "ask_now"]) { statusMessage = "Antwort wird erstellt …" }
            else { statusMessage = "Server nicht erreichbar" }
        }
    }

    private func handleAudio(_ frame: [String: Any]) {
        func text(_ key: String) -> String { (frame[key] as? String) ?? "" }
        switch frame["type"] as? String {
        case "transcript":
            let t = text("text")
            transcript = String(t.suffix(220))
        case "question":
            guard hud.apply(frame) else { return }
            answer = ""; explanation = ""
            statusMessage = "Frage erkannt …"
        case "hud_flash", "hud_verified":
            guard hud.apply(frame) else { return }
            answer = hud.state.headline
            statusMessage = ""
        case "answer":
            hud.clear()
            answer = text("text"); explanation = text("explanation"); statusMessage = ""
        case "error":
            if frame["question_id"] != nil, !hud.apply(frame) { return }
            statusMessage = text("message")
        default: break
        }
    }

    // MARK: Solve and write

    var appendAnswerPage: ((String) -> String?)?
    var canAppendAnswerPage: Bool { appendAnswerPage != nil }
    private var answerPages = NotebookAnswerPages()

    func recordPractice(_ card: SprintCard, known: Bool) throws {
        guard let source = pageSource?(), source.pages.indices.contains(currentPageIndex) else { return }
        let root = source.directory.deletingLastPathComponent(), book = source.directory.lastPathComponent
        var data = try StudyRecords.read(root, book: book)
        data.review(question: card.q, solution: card.a, pageID: source.pages[currentPageIndex].id, known: known)
        try data.save(root, book: book)
    }

    func reviewWorksheet() {
        guard !inkJobRunning, let source = pageSource?(), source.pages.indices.contains(currentPageIndex) else { return }
        let page = source.pages[currentPageIndex], index = currentPageIndex
        guard page.quarterTurns == 0 else { statusMessage = "Bitte die Seite vor der Bereichsauswahl zurückdrehen."; return }
        commands?.flush()
        statusMessage = "Antwortfelder werden gesucht …"
        Task {
            do {
                let image = try await Task.detached(priority: .userInitiated) {
                    try NotebookThumbnail.render(page: page, directory: source.directory, width: 1500)
                }.value
                guard !inkJobRunning, pageSource?()?.pages.firstIndex(where: { $0.id == page.id }) == index else { return }
                await sendSolve(image: image, pageIndex: index, pageSize: page.size, prompt: "", preview: page)
            } catch { statusMessage = error.localizedDescription }
        }
    }

    func solveReviewed(_ review: WorksheetReview) {
        guard let source = pageSource?(), let index = source.pages.firstIndex(of: review.page),
              !review.fields.isEmpty, !review.overlaps else {
            statusMessage = "Die Seite wurde geändert. Bitte erneut prüfen."
            return
        }
        Task {
            await sendSolve(image: review.image, pageIndex: index, pageSize: review.page.size,
                            prompt: "Nur die bestätigten Felder lösen. Gib für jedes Feld die exakte cell_id an.", review: review)
        }
    }

    /// Renders the current page (background + ink) and asks the server to solve it onto the page.
    func solveCurrentPage(prompt: String = "") {
        guard let source = pageSource?(), source.pages.indices.contains(currentPageIndex) else { return }
        commands?.flush()
        let page = source.pages[currentPageIndex], directory = source.directory, index = currentPageIndex
        statusMessage = "Seite wird gesendet …"
        Task {
            do {
                let image = try await Task.detached(priority: .userInitiated) { try NotebookThumbnail.render(page: page, directory: directory, width: 1240) }.value
                await sendSolve(image: image, pageIndex: index, pageSize: page.size, prompt: prompt, sourceID: page.id)
            } catch { statusMessage = error.localizedDescription }
        }
    }

    /// Called by `EditorPageImport` after a scan/camera import created a page at `pageIndex`.
    func offerSolve(images: [UIImage], pageIndex: Int) {
        guard let first = images.first, let pages = pageSource?()?.pages, pages.indices.contains(pageIndex) else { return }
        let pageID = pages[pageIndex].id
        switch SolveOnImportMode.current {
        case .off: return
        case .auto:
            Task { await sendSolveForImported(first, pageID: pageID) }
        case .prompt:
            Task {
                try? await Task.sleep(for: .milliseconds(700))   // the scanner is still closing
                solveOffer = SolveOffer(image: first, pageIndex: pageIndex, pageID: pageID)
            }
        }
    }

    func acceptOffer() {
        guard let offer = solveOffer else { return }
        solveOffer = nil
        Task { await sendSolveForImported(offer.image, pageID: offer.pageID) }
    }
    func declineOffer() { solveOffer = nil }

    private func sendSolveForImported(_ image: UIImage, pageID: String) async {
        guard let pages = pageSource?()?.pages, let index = pages.firstIndex(where: { $0.id == pageID }) else {
            statusMessage = "Die importierte Seite fehlt."
            return
        }
        await sendSolve(image: image, pageIndex: index, pageSize: pages[index].size, prompt: "", sourceID: pageID)
    }

    private func sendSolve(image: UIImage, pageIndex: Int, pageSize: CGSize, prompt: String, preview: NotebookPage? = nil, review: WorksheetReview? = nil, sourceID: String? = nil) async {
        // Resize + JPEG + base64 of a full scan takes ~100 ms: keep it off the main thread (Pencil latency).
        let encoded = await Task.detached(priority: .userInitiated) { CompanionController.jpegBase64(image) }.value
        guard let b64 = encoded else { statusMessage = "Bild konnte nicht kodiert werden."; return }
        let id = UUID().uuidString
        var message: [String: Any] = ["type": "solve_page", "request_id": id, "page_index": pageIndex,
                                      "notebook_pages": canAppendAnswerPage,
                                      "page_size": [Double(pageSize.width), Double(pageSize.height)], "image_b64": b64]
        if let preview {
            message["mode"] = "layout_only"
            pendingReview = (id, WorksheetReview(image: image, page: preview))
        } else if let review {
            message["reviewed_cells"] = review.fields.map(\.payload)
            message["notebook_pages"] = false
        }
        requestedTargets[id] = review?.page.id ?? preview?.id ?? sourceID
        if !prompt.isEmpty { message["prompt"] = prompt }
        message.merge(StudyContextDefaults.messageFields()) { current, _ in current }
        activeJob = id; inkJobRunning = true
        // Through the offline queue: sent at once when the link is up, otherwise kept on disk and sent in order
        // after the reconnect (same request_id, so the server never solves it twice).
        guard offline.enqueueInkJob(message, kind: .scan, pageID: requestedTargets[id]) != nil else {
            requestedTargets[id] = nil
            if pendingReview?.id == id { pendingReview = nil }
            inkJobRunning = false; activeJob = nil; statusMessage = "Seite konnte nicht gespeichert werden."; return
        }
        if inkSocket.state != .connected { statusMessage = "Warteschlange – wartet auf Server" }
    }

    /// Writes the HUD answer onto the page in the user's handwriting, below the last line of ink.
    func writeAnswerOnPage() {
        guard !answer.isEmpty, let commands, let source = pageSource?(), source.pages.indices.contains(currentPageIndex) else { return }
        let page = source.pages[currentPageIndex]
        let drawing = commands.snapshot()
        let style = SynthInkStyle.matching(drawing)
        // The drawing is in native (unrotated) page space; the server expects displayed page points.
        let toNative = ServerInkDecoder.displayToNative(quarterTurns: page.quarterTurns, nativeSize: page.nativeSize)
        let anchor = PKStrokeSynthesizer.anchor(below: drawing, pageSize: page.nativeSize, style: style).applying(toNative.inverted())
        let id = UUID().uuidString, index = currentPageIndex
        let message: [String: Any] = ["type": "write_text", "request_id": id, "page_index": index, "text": answer,
                                      "page_size": [Double(page.size.width), Double(page.size.height)],
                                      "origin": [Double(anchor.x), Double(anchor.y)], "size": Double(style.capHeight * 0.85),
                                      "neatness": HandwritingNeatness.current]
        activeJob = id; inkJobRunning = true
        requestedTargets[id] = page.id
        guard offline.enqueueInkJob(message, kind: .inkJob, pageID: page.id) != nil else {
            requestedTargets[id] = nil
            inkJobRunning = false; activeJob = nil; statusMessage = "Auftrag konnte nicht gespeichert werden."; return
        }
        if inkSocket.state != .connected { statusMessage = "Warteschlange – wartet auf Server" }
    }

    func cancelInkJob() {
        guard let id = activeJob else { return }
        inkSocket.sendJSON(["type": "cancel", "request_id": id])
        activeJob = nil; inkJobRunning = false
    }

    // MARK: Ink frames

    /// The server lost frames we never saw (restart, session expired, replay buffer overflow): the running job's
    /// ink may be incomplete or gone. Say so instead of waiting forever for `done`.
    private func inkReconnected(_ hello: [String: Any]) {
        let lost = (hello["gap"] as? Bool) == true || (hello["reset"] as? Bool) == true
        guard lost, inkJobRunning else { return }
        inkJobRunning = false; activeJob = nil
        statusMessage = "Verbindung unterbrochen – Antwort evtl. unvollständig. Bitte erneut lösen."
    }

    private func handleInk(_ frame: [String: Any]) {
        func text(_ key: String) -> String { (frame[key] as? String) ?? "" }
        // Any frame for a queued job proves the server has it: the queue entry is done.
        if let rid = (frame["request_id"] as? String) ?? (frame["job_id"] as? String) {
            if requestedTargets[rid] == nil {
                requestedTargets[rid] = offline.store.item(rid)?.metadata["target_page_id"]
            }
            offline.serverAcknowledged(requestID: rid)
        }
        if statusMessage.hasPrefix("Warteschlange"), offline.queuedJobs == 0 { statusMessage = "" }
        switch frame["type"] as? String {
        case "duplicate": return
        case "layout":
            guard var pending = pendingReview, pending.id == text("request_id") else { return }
            pendingReview = nil
            guard frame["review_version"] as? Int == 1 else {
                statusMessage = "Server unterstützt die Bereichsauswahl noch nicht."
                return
            }
            pending.review.receive(frame)
            worksheetReview = pending.review
            statusMessage = ""
        case "notebook_page":
            if let sourceID = requestedTargets[text("job_id")],
               pageSource?()?.pages.contains(where: { $0.id == sourceID }) != true {
                statusMessage = "Die Ausgangsseite fehlt."
                return
            }
            guard let append = appendAnswerPage, answerPages.register(frame, append: append) else {
                statusMessage = "Lösungsseite konnte nicht angelegt werden."
                return
            }
        case "status": statusMessage = text("message")
        case "diagram": statusMessage = "Zeichne Diagramm …"
        case "explanation":
            hud.clear()
            let spoken = text("answer")
            if !spoken.isEmpty { answer = spoken }
            explanation = text("why")
            if let check = frame["verification"] as? [String: String], let note = check["message"] {
                let steps = frame["steps"] as? [String] ?? []
                explanation = ([note] + steps + [explanation]).filter { !$0.isEmpty }.joined(separator: "\n")
                statusMessage = note
            }
            if let warning = frame["warning"] as? String, !warning.isEmpty { statusMessage = warning }
        case "ink_strokes":
            let requested = requestedTargets[text("job_id")] ?? requestedTargets[text("request_id")]
            guard let local = answerPages.resolve(frame, pages: pageSource?()?.pages ?? [], requestedID: requested) else {
                statusMessage = "Die Lösungsseite fehlt. Bitte erneut lösen."
                return
            }
            if let parsed = ServerInkDecoder.parse(local) {
                if let job = diagJob, parsed.jobID == job.id, diagFirstInkMillis == nil {
                    diagFirstInkMillis = Int(Date().timeIntervalSince(job.started) * 1000)
                }
                lastAnswerPageIndex = parsed.pageIndex
                if shouldPark(parsed),
                   let notebook = notebookKey {
                    offline.parkedInk.park(local, notebook: notebook)   // survives a crash or background kill
                }
                applyInk(parsed)
            }
        case "done", "cancelled", "error":
            let id = text("request_id").isEmpty ? text("job_id") : text("request_id")
            requestedTargets[id] = nil
            if pendingReview?.id == id { pendingReview = nil }
            answerPages.finish(id)
            guard activeJob == nil || id.isEmpty || activeJob == id else { return }
            inkJobRunning = false; activeJob = nil
            if statusMessage.hasPrefix("Seite") || statusMessage.hasSuffix("…") { statusMessage = "" }
            if text("type") == "error" { statusMessage = text("message") }
        default: break
        }
    }

    private func shouldPark(_ frame: ServerInkFrame) -> Bool {
        guard let id = commands?.writablePageID else { return true }
        if let target = frame.targetPageID, id != target { return true }
        return InkParkingPolicy.shouldPark(framePage: frame.pageIndex, currentPage: currentPageIndex, zen: quick.zen)
    }

    private func applyInk(_ frame: ServerInkFrame) {
        guard let commands, !shouldPark(frame) else {
            if !pendingInk.contains(where: { Self.parkKey($0) == Self.parkKey(frame) }) { pendingInk.append(frame) }
            if pendingInk.count > 4000 { pendingInk.removeFirst() }
            if !quick.zen { statusMessage = "Antwort wartet auf Seite \(frame.pageIndex + 1)" }
            return
        }
        var pageSize: CGSize?
        var transform = CGAffineTransform.identity
        if let pages = pageSource?()?.pages, pages.indices.contains(frame.pageIndex) {
            let page = pages[frame.pageIndex]
            pageSize = page.size
            transform = ServerInkDecoder.displayToNative(quarterTurns: page.quarterTurns, nativeSize: page.nativeSize)
        }
        let strokes = ServerInkDecoder.strokes(from: frame, targetPageSize: pageSize, pageTransform: transform)
        guard !strokes.isEmpty else { return }
        // One undo group per answer: only the first chunk of a group registers an undo step.
        commands.appendStreaming(strokes, startsUndoGroup: frame.startsUndoGroup)
    }

    // MARK: Parked ink (other page / Zen mode), persisted per notebook

    private var notebookKey: String? { pageSource?()?.directory.lastPathComponent }

    nonisolated static func parkKey(_ frame: ServerInkFrame) -> String { "\(frame.jobID)#\(frame.groupID)#\(frame.seq)" }

    private func unparkStored(_ frames: [ServerInkFrame]) {
        guard !frames.isEmpty, let notebook = notebookKey else { return }
        offline.parkedInk.remove(keys: Set(frames.map(Self.parkKey)), notebook: notebook)
    }

    /// Editor opened: ink parked in an earlier run (app was killed) goes back in line and is drawn when its page shows.
    private func restoreParkedInk() {
        guard let notebook = notebookKey else { return }
        let known = Set(pendingInk.map(Self.parkKey))
        let restored = offline.parkedInk.frames(notebook: notebook).compactMap(ServerInkDecoder.parse).filter { !known.contains(Self.parkKey($0)) }
        guard !restored.isEmpty else { return }
        pendingInk.append(contentsOf: restored)
        pageChanged(to: currentPageIndex)
    }

    // MARK: Real-device diagnostics

    struct DiagnosticLine: Identifiable, Equatable {
        let id = UUID()
        var ok: Bool?            // nil = info
        var text: String
    }

    /// "Test connection & send test stroke": health check, AI route, then a real `write_text` round trip that writes
    /// a small "Test ✓" in the top margin of the current page (one undo step removes it).
    func runDiagnostics() async {
        guard !diagnosticsRunning else { return }
        diagnosticsRunning = true
        defer { diagnosticsRunning = false; diagJob = nil }
        let probe = await ServerRouter.shared.resolve(maxAge: 0)
        let config = CompanionConfig.load()
        diagnostics = [DiagnosticLine(ok: nil, text: "Server: \(config.host):\(config.port)\(config.tls ? " (TLS)" : "")")]
        do {
            let (_, ms) = try await CompanionHTTP.request("/health", config: config)
            diagnostics.append(DiagnosticLine(ok: true, text: "Erreichbar über \(probe?.endpoint.route.title ?? "LAN") · \(ms) ms"))
        } catch {
            diagnostics.append(DiagnosticLine(ok: false, text: "Nicht erreichbar: \(ServerDiagnostics.message(for: error))"))
            return
        }
        do {
            let (status, _) = try await CompanionHTTP.request("/ai/status", config: config)
            diagnostics.append(Self.describeAIStatus(status))
            aiRoute = (status["active"] as? String) ?? "keiner"
        } catch {
            diagnostics.append(DiagnosticLine(ok: false, text: "KI-Status: \(error.localizedDescription)"))
        }
        guard let source = pageSource?(), source.pages.indices.contains(currentPageIndex) else {
            diagnostics.append(DiagnosticLine(ok: nil, text: "Teststrich übersprungen: kein Dokument offen."))
            return
        }
        let page = source.pages[currentPageIndex]
        let id = "diag-" + UUID().uuidString.prefix(8)
        diagJob = (id, Date()); diagFirstInkMillis = nil
        let sent = await inkSocket.sendJSONWhenConnected(["type": "write_text", "request_id": id, "page_index": currentPageIndex, "text": "Test ✓",
                                                          "page_size": [Double(page.size.width), Double(page.size.height)],
                                                          "origin": [36.0, 34.0], "size": 12.0])
        guard sent else { diagnostics.append(DiagnosticLine(ok: false, text: "Tinten-WebSocket nicht verbunden.")); return }
        let deadline = Date().addingTimeInterval(10)
        while diagFirstInkMillis == nil, Date() < deadline { try? await Task.sleep(for: .milliseconds(100)) }
        if let ms = diagFirstInkMillis {
            diagnostics.append(DiagnosticLine(ok: true, text: "Teststrich angekommen nach \(ms) ms (oben links, mit Rückgängig entfernbar)."))
        } else {
            diagnostics.append(DiagnosticLine(ok: false, text: "Kein Teststrich innerhalb von 10 s erhalten."))
        }
    }

    nonisolated static func describeAIStatus(_ status: [String: Any]) -> DiagnosticLine {
        let providers = status["providers"] as? [[String: Any]] ?? []
        let active = status["active"] as? String
        var text = "KI-Route: \(active ?? "kein gesunder Anbieter")"
        if let gemini = providers.first(where: { ($0["name"] as? String) == "gemini" }), let keys = gemini["keys"] as? [[String: Any]] {
            let ready = keys.filter { ($0["disabled"] as? Bool) != true && (($0["cooldown_s"] as? NSNumber)?.doubleValue ?? 0) == 0 }.count
            text += " · Gemini-Schlüssel \(ready)/\(keys.count) bereit"
        }
        if let browser = providers.first(where: { ($0["name"] as? String) == "browser" }) {
            text += ((browser["available"] as? Bool) == true) ? " · Browser-Worker bereit" : " · Browser-Worker nicht bereit"
        }
        if let last = (status["last_route"] as? [String: Any])?["provider"] as? String { text += " · zuletzt: \(last)" }
        return DiagnosticLine(ok: active != nil, text: text)
    }

    // MARK: Diagrams, Obsidian, .goodnotes export, Exam Sprint material

    /// Asks the server to sketch a diagram (free text like "Kräftediagramm schiefe Ebene" or "f(x)=x² mit Tangente
    /// bei x=1") in a free spot of the current page. Existing ink and the printed page are sent so nothing is covered.
    func drawDiagram(prompt: String) {
        let text = prompt.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, let commands, let source = pageSource?(), source.pages.indices.contains(currentPageIndex) else { return }
        commands.flush()
        let page = source.pages[currentPageIndex], directory = source.directory, index = currentPageIndex
        let toDisplay = ServerInkDecoder.displayToNative(quarterTurns: page.quarterTurns, nativeSize: page.nativeSize).inverted()
        let bounds = commands.snapshot().strokes.map { $0.renderBounds.applying(toDisplay) }
        statusMessage = "Diagramm wird geplant …"
        Task {
            let boxes = await Task.detached(priority: .userInitiated) { CompanionController.mergedBoxes(bounds) }.value
            let image = try? await Task.detached(priority: .userInitiated) { try NotebookThumbnail.render(page: page, directory: directory, width: 1240) }.value
            let b64 = await Task.detached(priority: .userInitiated) { image.flatMap { CompanionController.jpegBase64($0) } }.value
            let id = UUID().uuidString
            var message: [String: Any] = ["type": "draw_diagram", "request_id": id, "page_index": index, "prompt": text,
                                          "page_size": [Double(page.size.width), Double(page.size.height)],
                                          "existing_boxes": boxes.map { [Double($0.minX), Double($0.minY), Double($0.width), Double($0.height)] }]
            if let b64 { message["image_b64"] = b64 }
            message.merge(StudyContextDefaults.messageFields()) { current, _ in current }
            activeJob = id; inkJobRunning = true
            requestedTargets[id] = page.id
            let sent = await inkSocket.sendJSONWhenConnected(message)
            if !sent { requestedTargets[id] = nil }
            guard activeJob == id else { return }
            if !sent { inkJobRunning = false; activeJob = nil; statusMessage = "Server nicht erreichbar" }
        }
    }

    /// Stroke bounds merged into blocks (fewer, larger boxes for the server's collision check; at most `limit`).
    nonisolated static func mergedBoxes(_ rects: [CGRect], gap: CGFloat = 6, limit: Int = 500) -> [CGRect] {
        var merged: [CGRect] = []
        for r in rects.filter({ !$0.isNull && !$0.isInfinite && $0.width.isFinite && $0.height.isFinite }).sorted(by: { $0.minY < $1.minY }) {
            var box = r
            while let i = merged.firstIndex(where: { $0.insetBy(dx: -gap, dy: -gap).intersects(box) }) {
                box = box.union(merged.remove(at: i))
            }
            merged.append(box)
        }
        if merged.count > limit {   // still too many: fold the smallest into horizontal bands
            merged.sort { $0.width * $0.height > $1.width * $1.height }
            let rest = merged[limit - 1 ..< merged.count].reduce(CGRect.null) { $0.union($1) }
            merged = Array(merged.prefix(limit - 1)) + [rest]
        }
        return merged
    }

    func refreshObsidian() async {
        guard let result = try? await CompanionHTTP.request("/companion/obsidian/settings") else { obsidianReady = false; return }
        let body = result.body
        obsidianAuto = (body["auto"] as? Bool) ?? false
        obsidianReady = (body["vault_exists"] as? Bool) ?? false
    }

    func setObsidianAuto(_ on: Bool) {
        Task {
            do {
                let (body, _) = try await CompanionHTTP.request("/companion/obsidian/settings", method: "POST", json: ["auto": on])
                obsidianAuto = (body["auto"] as? Bool) ?? on
                obsidianReady = (body["vault_exists"] as? Bool) ?? false
                statusMessage = on ? (obsidianReady ? "Obsidian-Auto-Sync an" : "Auto-Sync an, aber Vault-Ordner fehlt am Server") : "Obsidian-Auto-Sync aus"
            } catch { statusMessage = error.localizedDescription }
        }
    }

    func setObsidianNote(subject: String, title: String) {
        Task { _ = try? await CompanionHTTP.request("/companion/obsidian/settings", method: "POST", json: ["subject": subject, "title": title]) }
    }

    func syncObsidian(subject: String = "", title: String = "") {
        Task {
            do {
                let (body, _) = try await CompanionHTTP.request("/companion/obsidian/sync", method: "POST", json: ["subject": subject, "title": title], timeout: 20)
                let added = (body["added"] as? NSNumber)?.intValue ?? 0
                let name = ((body["path"] as? String).map { URL(fileURLWithPath: $0).lastPathComponent }) ?? ""
                statusMessage = added > 0 ? "Obsidian: \(added) Abschnitt(e) → \(name)" : "Obsidian: nichts Neues"
            } catch { statusMessage = error.localizedDescription }
        }
    }

    /// Exports every page of the open notebook (own + AI strokes) as an editable .goodnotes file and returns its URL.
    func exportGoodnotes(title: String) async -> URL? {
        guard let source = pageSource?() else { statusMessage = "Kein Dokument offen."; return nil }
        commands?.flush()
        busyMessage = "Exportiere \(source.pages.count) Seite(n) …"
        defer { busyMessage = "" }
        do {
            let pages = source.pages, directory = source.directory
            let payload = try await Task.detached(priority: .userInitiated) { try GoodnotesInkExport.payload(pages: pages, directory: directory, title: title) }.value
            let data = try await CompanionHTTP.download("/companion/export-goodnotes", json: payload, timeout: 180)
            let url = FileManager.default.temporaryDirectory.appendingPathComponent(GoodnotesInkExport.fileName(title))
            try data.write(to: url, options: .atomic)
            return url
        } catch {
            statusMessage = error.localizedDescription
            return nil
        }
    }

    /// The current page as JPEG base64 (Exam Sprint material). `nil` when no notebook is open.
    func currentPageImageBase64() async -> String? {
        guard let source = pageSource?(), source.pages.indices.contains(currentPageIndex) else { return nil }
        commands?.flush()
        let page = source.pages[currentPageIndex], directory = source.directory
        let image = try? await Task.detached(priority: .userInitiated) { try NotebookThumbnail.render(page: page, directory: directory, width: 1240) }.value
        guard let image else { return nil }
        return await Task.detached(priority: .userInitiated) { CompanionController.jpegBase64(image) }.value
    }

    // MARK: Helpers

    /// JPEG (quality 0.8, longest side <= `maxSide` px) as plain base64 (no data-URL prefix).
    nonisolated static func jpegBase64(_ image: UIImage, maxSide: CGFloat = 1600) -> String? {
        let longest = max(image.size.width, image.size.height)
        let scale = longest > maxSide ? maxSide / longest : 1
        let size = CGSize(width: image.size.width * scale, height: image.size.height * scale)
        let format = UIGraphicsImageRendererFormat(); format.scale = 1; format.opaque = true
        let resized = UIGraphicsImageRenderer(size: size, format: format).image { _ in image.draw(in: CGRect(origin: .zero, size: size)) }
        return resized.jpegData(compressionQuality: 0.8)?.base64EncodedString()
    }
}
