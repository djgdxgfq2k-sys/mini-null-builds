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
/// - `/ws/audio`: microphone frames out; `transcript`, `question`, `answer` frames in -> HUD.
/// - `/ws/ink`: `solve_page` / `write_text` out; `explanation` and paced `ink_strokes` in -> HUD + canvas.
@MainActor final class CompanionController: ObservableObject {
    struct SolveOffer: Equatable { var image: UIImage; var pageIndex: Int }

    @Published private(set) var transcript = ""
    @Published private(set) var question = ""
    @Published private(set) var answer = ""
    @Published private(set) var explanation = ""
    @Published private(set) var statusMessage = ""
    @Published private(set) var inkJobRunning = false
    @Published var solveOffer: SolveOffer?

    let audioSocket = CompanionSocket(path: "/ws/audio")
    let inkSocket = CompanionSocket(path: "/ws/ink")
    let streamer: LiveAudioStreamer

    private weak var commands: CanvasCommands?
    private var pageSource: (() -> (pages: [NotebookPage], directory: URL)?)?
    private var currentPageIndex = 0
    private var pendingInk: [ServerInkFrame] = []
    private var activeJob: String?
    private var lastAnswerPageIndex = 0
    private var forwarding: [AnyCancellable] = []

    init() {
        streamer = LiveAudioStreamer(socket: audioSocket)
        // The views observe this controller only; pass the children's changes through.
        forwarding = [audioSocket.objectWillChange, inkSocket.objectWillChange, streamer.objectWillChange]
            .map { $0.sink { [weak self] _ in self?.objectWillChange.send() } }
        audioSocket.onFrame = { [weak self] in self?.handleAudio($0) }
        audioSocket.onConnected = { [weak self] _ in self?.streamer.socketConnected() }
        inkSocket.onFrame = { [weak self] in self?.handleInk($0) }
        inkSocket.onConnected = { [weak self] hello in self?.inkReconnected(hello) }
    }

    // MARK: Wiring

    func attach(commands: CanvasCommands, pageIndex: Int, pageSource: @escaping () -> (pages: [NotebookPage], directory: URL)?) {
        self.commands = commands; self.currentPageIndex = pageIndex; self.pageSource = pageSource
    }

    /// Editor went away: stop the microphone and close both sockets.
    func detach() {
        streamer.stop(); audioSocket.disconnect(); inkSocket.disconnect()
        pendingInk.removeAll()
    }

    /// Applies ink that arrived while another page was showing.
    func pageChanged(to index: Int) {
        currentPageIndex = index
        let ready = pendingInk.filter { $0.pageIndex == index }
        pendingInk.removeAll { $0.pageIndex == index }
        ready.forEach(applyInk)
        if pendingInk.isEmpty, statusMessage.hasPrefix("Antwort wartet") { statusMessage = "" }
    }

    // MARK: Connection status for the HUD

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
    var bufferedSeconds: Double { Double(streamer.bufferedFrames) / 10 }

    // MARK: Live audio

    func setListening(_ on: Bool) {
        if on {
            audioSocket.connect()
            Task { await streamer.start(); if case .failed(let message) = streamer.state { statusMessage = message } }
        } else {
            streamer.stop()
            audioSocket.disconnect()
        }
    }

    /// Manual trigger: "answer what was just asked".
    func answerLastQuestion() {
        Task {
            audioSocket.connect()
            if await audioSocket.sendJSONWhenConnected(["type": "ask_now"]) { statusMessage = "Antwort wird erstellt …" }
            else { statusMessage = "Server nicht erreichbar. Läuft Tailscale?" }
        }
    }

    private func handleAudio(_ frame: [String: Any]) {
        func text(_ key: String) -> String { (frame[key] as? String) ?? "" }
        switch frame["type"] as? String {
        case "transcript":
            let t = text("text")
            transcript = String(t.suffix(220))
        case "question":
            question = text("text"); answer = ""; explanation = ""
            statusMessage = "Frage erkannt …"
        case "answer":
            answer = text("text"); explanation = text("explanation"); statusMessage = ""
        case "error":
            statusMessage = text("message")
        default: break
        }
    }

    // MARK: Solve and write

    /// Renders the current page (background + ink) and asks the server to solve it onto the page.
    func solveCurrentPage(prompt: String = "") {
        guard let source = pageSource?(), source.pages.indices.contains(currentPageIndex) else { return }
        commands?.flush()
        let page = source.pages[currentPageIndex], directory = source.directory, index = currentPageIndex
        statusMessage = "Seite wird gesendet …"
        Task {
            do {
                let image = try await Task.detached(priority: .userInitiated) { try NotebookThumbnail.render(page: page, directory: directory, width: 1240) }.value
                await sendSolve(image: image, pageIndex: index, pageSize: page.size, prompt: prompt)
            } catch { statusMessage = error.localizedDescription }
        }
    }

    /// Called by `EditorPageImport` after a scan/camera import created a page at `pageIndex`.
    func offerSolve(images: [UIImage], pageIndex: Int) {
        guard let first = images.first else { return }
        switch SolveOnImportMode.current {
        case .off: return
        case .auto:
            Task { await sendSolveForImported(first, pageIndex: pageIndex) }
        case .prompt:
            solveOffer = SolveOffer(image: first, pageIndex: pageIndex)
            UserDefaults.standard.set(true, forKey: CompanionDefaults.hudVisibleKey)   // show the HUD so the offer is visible
        }
    }

    func acceptOffer() {
        guard let offer = solveOffer else { return }
        solveOffer = nil
        Task { await sendSolveForImported(offer.image, pageIndex: offer.pageIndex) }
    }
    func declineOffer() { solveOffer = nil }

    private func sendSolveForImported(_ image: UIImage, pageIndex: Int) async {
        let size = pageSource?().flatMap { $0.pages.indices.contains(pageIndex) ? $0.pages[pageIndex].size : nil } ?? CGSize(width: 595, height: 842)
        await sendSolve(image: image, pageIndex: pageIndex, pageSize: size, prompt: "")
    }

    private func sendSolve(image: UIImage, pageIndex: Int, pageSize: CGSize, prompt: String) async {
        // Resize + JPEG + base64 of a full scan takes ~100 ms: keep it off the main thread (Pencil latency).
        let encoded = await Task.detached(priority: .userInitiated) { CompanionController.jpegBase64(image) }.value
        guard let b64 = encoded else { statusMessage = "Bild konnte nicht kodiert werden."; return }
        let id = UUID().uuidString
        var message: [String: Any] = ["type": "solve_page", "request_id": id, "page_index": pageIndex,
                                      "page_size": [Double(pageSize.width), Double(pageSize.height)], "image_b64": b64]
        if !prompt.isEmpty { message["prompt"] = prompt }
        activeJob = id; inkJobRunning = true
        let sent = await inkSocket.sendJSONWhenConnected(message)
        if !sent { inkJobRunning = false; activeJob = nil; statusMessage = "Server nicht erreichbar. Läuft Tailscale?" }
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
                                      "origin": [Double(anchor.x), Double(anchor.y)], "size": Double(style.capHeight * 0.85)]
        activeJob = id; inkJobRunning = true
        Task {
            let sent = await inkSocket.sendJSONWhenConnected(message)
            if !sent { inkJobRunning = false; statusMessage = "Server nicht erreichbar." }
        }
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
        switch frame["type"] as? String {
        case "status": statusMessage = text("message")
        case "explanation":
            let spoken = text("answer")
            if !spoken.isEmpty { answer = spoken }
            explanation = text("why")
            question = ""
            if let warning = frame["warning"] as? String, !warning.isEmpty { statusMessage = warning }
        case "ink_strokes":
            if let parsed = ServerInkDecoder.parse(frame) { lastAnswerPageIndex = parsed.pageIndex; applyInk(parsed) }
        case "done", "cancelled":
            inkJobRunning = false; activeJob = nil
            if statusMessage.hasPrefix("Seite") || statusMessage.hasSuffix("…") { statusMessage = "" }
        case "error":
            inkJobRunning = false; activeJob = nil; statusMessage = text("message")
        default: break
        }
    }

    private func applyInk(_ frame: ServerInkFrame) {
        guard let commands else { return }
        guard frame.pageIndex == currentPageIndex else {
            pendingInk.append(frame)
            if pendingInk.count > 400 { pendingInk.removeFirst() }
            statusMessage = "Antwort wartet auf Seite \(frame.pageIndex + 1)"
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

enum CompanionDefaults {
    static let hudVisibleKey = "nullmini.companion.hud"
}
