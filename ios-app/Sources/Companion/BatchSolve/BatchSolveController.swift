import Foundation
import SwiftUI
import UIKit

/// One page of a multi-page batch as the server reports it (`batch_progress`).
struct BatchPageState: Identifiable, Equatable {
    enum State: String { case queued, analyzing, analyzed, solving, writing, done, error, cancelled }

    var page: Int                  // 1-based within the packet
    var pageIndex: Int             // target page in the notebook
    var state: State = .queued
    var message: String = ""
    var items = 0
    var refs: [Int] = []           // packet pages this page draws on (cross-page context)
    var id: Int { page }

    var finished: Bool { state == .done || state == .error || state == .cancelled }

    var symbol: String {
        switch state {
        case .queued: return "clock"
        case .analyzing, .analyzed: return "doc.text.magnifyingglass"
        case .solving: return "brain"
        case .writing: return "pencil.and.scribble"
        case .done: return "checkmark.circle.fill"
        case .error: return "exclamationmark.circle.fill"
        case .cancelled: return "xmark.circle"
        }
    }
}

/// A running or finished batch.
struct BatchJob: Equatable {
    var requestID: String
    var pages: [BatchPageState]
    var finished = false
    var failed: [Int] = []

    var total: Int { pages.count }
    var doneCount: Int { pages.filter(\.finished).count }
    var progress: Double { total == 0 ? 0 : Double(doneCount) / Double(total) }
    var headline: String {
        if finished { return failed.isEmpty ? "Alle \(total) Seiten fertig" : "\(total - failed.count)/\(total) Seiten fertig" }
        return pages.first(where: { $0.state == .writing })?.message
            ?? pages.first(where: { !$0.finished && $0.state != .queued })?.message
            ?? "Seiten werden vorbereitet …"
    }

    /// Applies a server frame for this job. Returns `true` if it changed something.
    @discardableResult
    mutating func apply(_ frame: [String: Any]) -> Bool {
        guard frame["request_id"] as? String == requestID else { return false }
        func int(_ key: String) -> Int? { (frame[key] as? NSNumber)?.intValue }
        switch frame["type"] as? String {
        case "batch_started":
            let listed = (frame["pages"] as? [[String: Any]] ?? []).compactMap { p -> BatchPageState? in
                guard let page = (p["page"] as? NSNumber)?.intValue, let index = (p["page_index"] as? NSNumber)?.intValue else { return nil }
                return BatchPageState(page: page, pageIndex: index)
            }
            if !listed.isEmpty { pages = listed }
        case "batch_progress":
            guard let page = int("page") else { return false }
            var entry = pages.first(where: { $0.page == page }) ?? BatchPageState(page: page, pageIndex: int("page_index") ?? page - 1)
            entry.state = BatchPageState.State(rawValue: frame["state"] as? String ?? "") ?? entry.state
            entry.message = frame["message"] as? String ?? entry.message
            entry.items = int("items") ?? entry.items
            entry.refs = (frame["refs"] as? [NSNumber])?.map(\.intValue) ?? entry.refs
            if let i = pages.firstIndex(where: { $0.page == page }) { pages[i] = entry } else { pages.append(entry); pages.sort { $0.page < $1.page } }
        case "batch_done":
            finished = true
            failed = (frame["failed"] as? [NSNumber])?.map(\.intValue) ?? []
        case "cancelled":
            finished = true
            for i in pages.indices where !pages[i].finished { pages[i].state = .cancelled }
        case "error":
            finished = true
            for i in pages.indices where !pages[i].finished { pages[i].state = .error; pages[i].message = frame["message"] as? String ?? "" }
        default:
            return false
        }
        return true
    }
}

/// Sends a whole notebook range (multi-page PDF or photo packet) to the server's batch solver and tracks per-page
/// progress from the `/ws/ink` stream. Ink for every page lands through the companion's normal ink path, which
/// buffers ink for pages that are not on screen, so the user can flip pages while it writes.
@MainActor final class BatchSolveController: ObservableObject {
    @Published private(set) var job: BatchJob?
    @Published private(set) var sending = false
    @Published var error = ""

    private weak var companion: CompanionController?

    func attach(to companion: CompanionController) {
        guard self.companion !== companion else { return }
        self.companion = companion
        let previous = companion.inkSocket.onFrame
        companion.inkSocket.onFrame = { [weak self] frame in previous?(frame); self?.handle(frame) }
    }

    func handle(_ frame: [String: Any]) {
        guard var current = job, current.apply(frame) else { return }
        job = current
    }

    var running: Bool { sending || (job.map { !$0.finished } ?? false) }

    /// Renders `indices` of the notebook and starts the batch. `prompt` is optional extra instruction.
    func start(pages: [NotebookPage], indices: [Int], directory: URL, prompt: String = "") {
        guard let companion, !running else { return }
        let chosen = indices.filter { pages.indices.contains($0) }
        guard !chosen.isEmpty else { error = "Keine Seiten ausgewählt."; return }
        sending = true; error = ""
        let requestID = "batch-" + UUID().uuidString.prefix(8)
        let sessionID = companion.inkSocket.sessionID
        companion.inkSocket.connect()
        job = BatchJob(requestID: String(requestID), pages: chosen.enumerated().map { BatchPageState(page: $0.offset + 1, pageIndex: $0.element) })
        Task {
            defer { sending = false }
            do {
                var body = MultipartBody()
                body.add(field: "session_id", value: sessionID)
                body.add(field: "request_id", value: String(requestID))
                body.add(field: "subject", value: StudyContextDefaults.subject().rawValue)
                body.add(field: "notebook_pages", value: companion.canAppendAnswerPage ? "1" : "0")
                if !prompt.isEmpty { body.add(field: "prompt", value: prompt) }
                var sizes: [[Double]] = []
                for (n, index) in chosen.enumerated() {
                    let page = pages[index]
                    let jpeg = try await Task.detached(priority: .userInitiated) { () throws -> Data in
                        let image = try NotebookThumbnail.render(page: page, directory: directory, width: 1240)
                        guard let data = image.jpegData(compressionQuality: 0.82) else { throw CompanionHTTP.Failure.badResponse }
                        return data
                    }.value
                    body.add(file: "pages", filename: "page\(n + 1).jpg", mime: "image/jpeg", content: jpeg)
                    sizes.append([Double(page.size.width), Double(page.size.height)])
                }
                body.add(field: "page_sizes", value: Self.json(sizes))
                body.add(field: "page_indices", value: Self.json(chosen))
                _ = try await body.post("/companion/batch/solve", timeout: 120)
            } catch {
                self.error = error.localizedDescription
                if var failed = job, failed.requestID == String(requestID) {
                    failed.apply(["type": "error", "request_id": failed.requestID, "message": error.localizedDescription])
                    job = failed
                }
            }
        }
    }

    func cancel() {
        guard let job, !job.finished, let companion else { return }
        _ = companion.inkSocket.sendJSON(["type": "cancel", "request_id": job.requestID])
    }

    func clear() { if job?.finished ?? true { job = nil } }

    nonisolated static func json(_ value: Any) -> String {
        (try? JSONSerialization.data(withJSONObject: value)).map { String(decoding: $0, as: UTF8.self) } ?? "[]"
    }
}
