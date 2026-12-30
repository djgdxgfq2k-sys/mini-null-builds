import Foundation
import Observation
import PencilKit

/// One pen stroke as the training API takes it: `[[x, y, t, force, width], …]` in page points, y down.
struct HandwritingStroke: Equatable {
    var width: Double
    var points: [[Double]]
    /// Written by the assistant; stays local, not part of the request.
    var assistant = false

    var json: [String: Any] { ["width": width, "points": points] }

    /// Everything written with a pen or pencil. Highlighter, tape and paint strokes carry no handwriting.
    static func collect(from drawing: PKDrawing, applying transform: CGAffineTransform = .identity) -> [HandwritingStroke] {
        drawing.strokes.compactMap { stroke in
            guard [.pen, .pencil, .monoline, .fountainPen].contains(stroke.ink.inkType) else { return nil }
            var moved = stroke
            moved.transform = stroke.transform.concatenating(transform)
            let points = CalibrationSheet.points(of: moved)
            guard points.count >= 2 else { return nil }
            let widths = points.map { $0[4] }
            return HandwritingStroke(width: widths.reduce(0, +) / Double(widths.count), points: points, assistant: AssistantInk.isMarked(stroke))
        }
    }
}

/// The two guided pages. Positions are PDF points on A4; the server matches ink to a prompt by its box.
struct HandwritingTemplate: Equatable {
    struct Box: Equatable, Identifiable { var id: String; var prompt: String; var rect: CGRect; var baseline: CGFloat; var em: CGFloat }
    struct Page: Equatable, Identifiable { var id: Int; var title: String; var boxes: [Box] }
    var size: CGSize
    var pages: [Page]

    /// The same sheet the server sends, for writing it without a connection.
    static let offline: HandwritingTemplate = {
        let titles = ["Kalibrierung Seite 1 – Alphabet, Umlaute & Satzfluss", "Kalibrierung Seite 2 – Ziffern, Symbole & Fachbegriffe"]
        let prompts = [
            ["Aufgabe 1: Größe & Maßstab der Osmose.", "Zwölf Boxkämpfer jagen Viktor quer über den großen Sylter Deich.",
             "ABCDEFGHIJKLMNOPQRSTUVWXYZ", "abcdefghijklmnopqrstuvwxyz", "Änderung, Öffnung, Übertragung, ä ö ü Ä Ö Ü ß",
             "Lösung: Die Zelle nimmt Wasser durch die Membran auf.", "Geg.: Energie, Wärme, Kräfte & Häufigkeit.",
             "Prüfschema: Sachurteil und Werturteil begründen."],
            ["0 1 2 3 4 5 6 7 8 9", "f(x) = 2x + 3 → x = 5 → y = 13", "12,5 cm; 20 °C; 50 %; 3,50 €/kg",
             "Ursache → Mechanismus → Folge = Ergebnis", "Temperatur +25 °C → Reaktion +40 €", "Quantenmechanik, Xylophon, Ypsilon, Zentrum",
             "Außenmembran, Einflussgröße, Prüfungsmaßstab", "Ergebnis: Die Lösung stimmt mit der Annahme überein."],
        ]
        let pages = prompts.enumerated().map { page, lines in
            Page(id: page, title: titles[page], boxes: lines.enumerated().map { line, text in
                let y = 92 + 88 * CGFloat(line)
                return Box(id: "p\(page + 1)_b0\(line + 1)", prompt: text, rect: CGRect(x: 42, y: y, width: 511.28, height: 74), baseline: y + 53.28, em: 24)
            })
        }
        return HandwritingTemplate(size: CGSize(width: 595.28, height: 841.89), pages: pages)
    }()

    static func parse(_ json: [String: Any]) -> HandwritingTemplate? {
        func number(_ value: Any?) -> CGFloat? { (value as? NSNumber).map { CGFloat(truncating: $0) } }
        guard let raw = json["pages"] as? [[String: Any]], !raw.isEmpty else { return nil }
        let size = json["page_size"] as? [String: Any]
        var pages: [Page] = []
        for (index, page) in raw.enumerated() {
            var boxes: [Box] = []
            for box in page["boxes"] as? [[String: Any]] ?? [] {
                guard let id = box["box_id"] as? String, let prompt = box["prompt"] as? String, let frame = box["bbox"] as? [String: Any],
                      let x = number(frame["x"]), let y = number(frame["y"]), let width = number(frame["width"]), let height = number(frame["height"]) else { continue }
                boxes.append(Box(id: id, prompt: prompt, rect: CGRect(x: x, y: y, width: width, height: height),
                                 baseline: number(box["baseline_y"]) ?? y + height * 0.72, em: number(box["em_pt"]) ?? 24))
            }
            guard !boxes.isEmpty else { return nil }
            pages.append(Page(id: (page["page_index"] as? NSNumber)?.intValue ?? index, title: page["title"] as? String ?? "Seite \(index + 1)", boxes: boxes))
        }
        return HandwritingTemplate(size: CGSize(width: number(size?["width"]) ?? 595.28, height: number(size?["height"]) ?? 841.89), pages: pages)
    }

    /// Boxes with at least one stroke in them.
    func written(in drawing: PKDrawing, page: Int) -> Int {
        guard let boxes = pages.first(where: { $0.id == page })?.boxes else { return 0 }
        let centers = drawing.strokes.map { CGPoint(x: $0.renderBounds.midX, y: $0.renderBounds.midY) }
        return boxes.filter { box in centers.contains { box.rect.contains($0) } }.count
    }
}

/// A line the server recognised on the page, waiting for the user's yes or no.
struct HandwritingLine: Equatable, Identifiable {
    var id: String
    var text: String
    var confidence: Double
    var accepted = true
    /// Mostly assistant ink; unticked from the start, the user may still tick it.
    var assistant = false
}

enum HandwritingPayload {
    /// Retraining is started separately, so its answer and errors can be shown on their own.
    static func calibration(_ pages: [Int: [HandwritingStroke]]) -> [String: Any] {
        let filled = pages.filter { !$0.value.isEmpty }.sorted { $0.key < $1.key }
        return ["pages": filled.map { ["page_index": $0.key, "strokes": $0.value.map(\.json)] as [String: Any] }, "auto_retrain": false]
    }
    static func page(_ strokes: [HandwritingStroke], notebook: String) -> [String: Any] {
        ["strokes": strokes.map(\.json), "notebook": notebook, "confirm": false]
    }
    static func confirmation(draft: String, lines: [HandwritingLine]) -> [String: Any] {
        ["draft_id": draft, "lines": lines.map { ["line_id": $0.id, "text": $0.text, "accepted": $0.accepted] as [String: Any] }]
    }
    /// `strokes` are the ones that were sent; the server's line boxes use their coordinates.
    static func lines(_ json: [String: Any], strokes: [HandwritingStroke] = []) -> [HandwritingLine] {
        (json["lines"] as? [[String: Any]] ?? []).compactMap { line in
            guard let id = (line["line_id"] as? String) ?? (line["line_id"] as? NSNumber)?.stringValue else { return nil }
            let text = line["text"] as? String ?? ""
            let assistant = isAssistantLine(line["bbox"], strokes: strokes)
            return HandwritingLine(id: id, text: text, confidence: (line["confidence"] as? NSNumber)?.doubleValue ?? 0,
                                   accepted: !assistant && !text.trimmingCharacters(in: .whitespaces).isEmpty, assistant: assistant)
        }
    }
    /// At least a third of the strokes centred in the line's box were written by the assistant.
    private static func isAssistantLine(_ raw: Any?, strokes: [HandwritingStroke]) -> Bool {
        guard let box = raw as? [String: Any] else { return false }
        func number(_ key: String) -> Double? { (box[key] as? NSNumber)?.doubleValue }
        guard let x = number("x"), let y = number("y"), let width = number("width"), let height = number("height") else { return false }
        let rect = CGRect(x: x, y: y, width: width, height: height)
        let inside = strokes.filter { stroke in
            let xs = stroke.points.map { $0[0] }, ys = stroke.points.map { $0[1] }
            guard let left = xs.min(), let right = xs.max(), let top = ys.min(), let bottom = ys.max() else { return false }
            return rect.contains(CGPoint(x: (left + right) / 2, y: (top + bottom) / 2))
        }
        return !inside.isEmpty && inside.filter(\.assistant).count * 3 >= inside.count
    }
}

struct RetrainStatus: Equatable {
    enum State: String { case idle, queued, running, completed, rejected, failed }
    var state: State = .idle
    var progress: Double = 0
    var message = ""
    var userSamples = 0
    var baseline: Double?
    var candidate: Double?
    var checkpoint = ""

    var active: Bool { state == .queued || state == .running }

    static func parse(_ json: [String: Any]) -> RetrainStatus {
        func number(_ key: String) -> Double? { (json[key] as? NSNumber)?.doubleValue }
        var status = RetrainStatus()
        status.state = (json["state"] as? String).flatMap(State.init(rawValue:)) ?? .idle
        status.progress = min(1, max(0, number("progress") ?? 0))
        status.message = (json["error"] as? String).flatMap { $0.isEmpty ? nil : $0 } ?? json["message"] as? String ?? ""
        status.userSamples = Int(number("user_samples") ?? 0)
        status.baseline = number("baseline_pass_rate"); status.candidate = number("candidate_pass_rate")
        status.checkpoint = (json["live_checkpoint"] as? String).map { ($0 as NSString).lastPathComponent } ?? ""
        return status
    }

    var title: String {
        switch state {
        case .idle: return userSamples > 0 ? "\(userSamples) eigene Zeilen gespeichert" : "Noch keine eigenen Zeilen gespeichert"
        case .queued: return "Training wartet auf den Server"
        case .running: return "Training läuft"
        case .completed: return "Fertig. Deine Schrift ist aktiv."
        case .rejected: return "Neues Modell war nicht besser. Das bisherige bleibt aktiv."
        case .failed: return "Training fehlgeschlagen"
        }
    }
    /// Test results before and after, as soon as the server has both.
    var comparison: String? {
        guard let baseline, let candidate else { return nil }
        return "Lesbarkeit im Test: vorher \(Int((baseline * 100).rounded())) %, jetzt \(Int((candidate * 100).rounded())) %"
    }
}

/// Runs both ways of feeding handwriting and follows the retraining.
@MainActor @Observable final class HandwritingTrainingModel {
    typealias Transport = @MainActor (_ path: String, _ method: String, _ body: [String: Any]?, _ timeout: TimeInterval) async throws -> [String: Any]
    enum Phase: Equatable { case ready, working(String), review }

    private(set) var phase: Phase = .ready
    private(set) var status = RetrainStatus()
    private(set) var note: String?
    private(set) var failure: String?
    var lines: [HandwritingLine] = []
    var acceptedCount: Int { lines.filter(\.accepted).count }

    @ObservationIgnored private var draft = ""
    @ObservationIgnored private var polling: Task<Void, Never>?
    @ObservationIgnored private let transport: Transport
    @ObservationIgnored private let pollInterval: Duration
    private static let base = "/api/handwriting/"

    init(pollInterval: Duration = .seconds(2), transport: Transport? = nil) {
        self.pollInterval = pollInterval
        self.transport = transport ?? { path, method, body, timeout in
            try await CompanionHTTP.request(path, method: method, json: body, timeout: timeout).body
        }
    }

    func template() async -> HandwritingTemplate {
        guard let json = try? await transport(Self.base + "calibration-sheet", "GET", nil, 5) else { return .offline }
        return HandwritingTemplate.parse(json) ?? .offline
    }

    /// Shows where the server stands and joins a training that is already running.
    func refresh() async {
        guard let json = try? await transport(Self.base + "retrain-status", "GET", nil, 8) else { return }
        status = RetrainStatus.parse(json)
        if status.active { follow(started: true) }
    }

    @discardableResult
    func ingestCalibration(_ pages: [Int: [HandwritingStroke]]) async -> Bool {
        guard pages.values.contains(where: { !$0.isEmpty }) else { failure = "Der Bogen ist noch leer."; return false }
        return await run("Bogen wird übertragen …") {
            let json = try await self.transport(Self.base + "ingest-calibration", "POST", HandwritingPayload.calibration(pages), 60)
            self.note = Self.savedNote((json["saved_shards"] as? NSNumber)?.intValue ?? (json["aligned_boxes"] as? NSNumber)?.intValue ?? 0)
            try await self.retrain()
        }
    }

    func ingestPage(_ strokes: [HandwritingStroke], notebook: String) async {
        guard !strokes.isEmpty else { failure = "Auf dieser Seite ist keine Stiftschrift."; return }
        lines = []; draft = ""
        await run("Zeilen werden erkannt …") {
            let json = try await self.transport(Self.base + "ingest-page", "POST", HandwritingPayload.page(strokes, notebook: notebook), 180)
            let found = HandwritingPayload.lines(json, strokes: strokes)
            guard let id = json["draft_id"] as? String, !found.isEmpty else { self.failure = "Keine lesbare Zeile gefunden."; return }
            self.draft = id; self.lines = found
        }
        if !lines.isEmpty { phase = .review }
    }

    func confirmLines() async {
        guard phase == .review, acceptedCount > 0 else { return }
        let body = HandwritingPayload.confirmation(draft: draft, lines: lines), count = acceptedCount
        let saved = await run("Zeilen werden gespeichert …") {
            _ = try await self.transport(Self.base + "ingest-page", "POST", body, 60)
            self.note = Self.savedNote(count)
            self.lines = []; self.draft = ""
            try await self.retrain()
        }
        if !saved, !lines.isEmpty { phase = .review }
    }

    func discardLines() { lines = []; draft = ""; phase = .ready }

    func stop() { polling?.cancel(); polling = nil }

    private static func savedNote(_ count: Int) -> String { count == 1 ? "1 Zeile gespeichert." : "\(count) Zeilen gespeichert." }

    @discardableResult
    private func run(_ label: String, _ work: @MainActor () async throws -> Void) async -> Bool {
        failure = nil; note = nil; phase = .working(label)
        defer { phase = .ready }
        do { try await work(); return failure == nil } catch { failure = error.localizedDescription; return false }
    }

    private func retrain() async throws {
        let json = try await transport(Self.base + "retrain", "POST", [:], 30)
        var next = RetrainStatus.parse(json)
        if !next.active { next.state = .queued; next.progress = 0; next.message = "" }
        next.userSamples = max(next.userSamples, status.userSamples)
        status = next
        follow(started: false)
    }

    /// Polls until the training ends. Right after the start the server may still report the previous run, so a
    /// finished state only counts once the new run was seen (or did not show up for three polls).
    private func follow(started: Bool) {
        polling?.cancel()
        polling = Task { [weak self, pollInterval] in
            var seen = started, stale = 0, misses = 0
            while !Task.isCancelled {
                try? await Task.sleep(for: pollInterval)
                guard let self, !Task.isCancelled else { return }
                do {
                    let next = RetrainStatus.parse(try await self.transport(Self.base + "retrain-status", "GET", nil, 8))
                    guard !Task.isCancelled else { return }
                    misses = 0
                    if next.active { seen = true } else { stale += 1 }
                    if next.active || seen || stale >= 3 { self.status = next }
                    if !next.active && (seen || stale >= 3) { return }
                } catch {
                    misses += 1
                    if misses >= 5 {
                        self.failure = "Verbindung verloren. Das Training läuft auf dem Server weiter."
                        return
                    }
                }
            }
        }
    }
}
