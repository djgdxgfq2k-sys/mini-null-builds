import CryptoKit
import SwiftUI
import PencilKit

struct SharedInkEvent: Codable, Identifiable {
    let id: String
    let ink: Data
}

struct SharedInkLog {
    private(set) var order: [SharedInkEvent] = []
    private(set) var pending: [SharedInkEvent] = []
    private var ids = Set<String>()
    mutating func enqueue(_ event: SharedInkEvent) {
        if !ids.contains(event.id), !pending.contains(where: { $0.id == event.id }) { pending.append(event) }
    }
    mutating func receive(_ events: [SharedInkEvent]) {
        for event in events where ids.insert(event.id).inserted { order.append(event) }
        pending.removeAll { ids.contains($0.id) }
    }
}

@MainActor final class RoomInk: ObservableObject {
    struct Batch: Encodable { let cursor: Int; let events: [SharedInkEvent] }
    struct Result: Decodable {
        let cursor: Int
        let events: [SharedInkEvent]
        let role: String
        let participants: [String]
    }
    @Published var note = "Verbindung …"
    @Published var preview: UIImage?
    @Published var writable = false
    @Published var denied = false
    private var log = SharedInkLog()
    private var file: URL?
    private var cursor = 0
    private var strokes = [String: [PKStroke]]()
    private var damaged = false
    private var savingFailed = false
    private var size = CGSize.zero

    func capture(_ drawing: PKDrawing) {
        guard !drawing.strokes.isEmpty, !denied else { return }
        let event = SharedInkEvent(id: UUID().uuidString, ink: drawing.dataRepresentation())
        log.enqueue(event)
        strokes[event.id] = drawing.strokes
        persist()
        render()
    }
    private func persist() {
        guard let file else { return }
        do {
            try JSONEncoder().encode(log.pending).write(to: file, options: [.atomic, .completeFileProtection])
            savingFailed = false
        } catch { savingFailed = true; note = "Offline-Speicherung fehlgeschlagen" }
    }
    private func render() {
        let ink = (log.order + log.pending).flatMap { strokes[$0.id] ?? [] }
        preview = PKDrawing(strokes: ink).image(from: CGRect(origin: .zero, size: size), scale: 1.5)
    }
    func connect(api: SharingAPI, account: String, room: String, page: Int, size: CGSize) async {
        self.size = size
        let key = [api.base.absoluteString, account, room, String(page)].joined(separator: "\n")
        let name = SHA256.hash(data: Data(key.utf8)).map { String(format: "%02x", $0) }.joined()
        do {
            let folder = try FileManager.default.url(for: .applicationSupportDirectory, in: .userDomainMask,
                                                     appropriateFor: nil, create: true)
            let path = folder.appendingPathComponent("pending-" + name)
            if FileManager.default.fileExists(atPath: path.path) {
                for event in try JSONDecoder().decode([SharedInkEvent].self, from: Data(contentsOf: path)) {
                    strokes[event.id] = try PKDrawing(data: event.ink).strokes
                    log.enqueue(event)
                }
            }
            file = path
        } catch { note = "Lokale Änderungen nicht lesbar. Datei bleibt erhalten."; return }
        var first = true
        while !Task.isCancelled {
            var delay: UInt64 = 900_000_000
            let sending = writable && !first ? Array(log.pending.prefix(16)) : []
            do {
                let body = try JSONEncoder().encode(Batch(cursor: cursor, events: sending))
                let result: Result = try await api.send("/\(room)/live/\(page)", body)
                try Task.checkCancellation()
                writable = result.role == "owner" || result.role == "editor"
                for event in result.events {
                    if let drawing = try? PKDrawing(data: event.ink) { strokes[event.id] = drawing.strokes }
                    else { damaged = true }
                }
                let previous = log.pending.count
                log.receive(result.events)
                if previous != log.pending.count || savingFailed { persist() }
                cursor = result.cursor
                if first || !result.events.isEmpty { render() }
                first = false
                note = result.role + " · " + result.participants.joined(separator: ", ")
                if !log.pending.isEmpty { note += " · \(log.pending.count) ausstehend" }
                if damaged { note += " · Ungültige Tinte übersprungen" }
                if savingFailed { note += " · Nicht lokal gesichert" }
                if result.events.count == 32 { delay = 50_000_000 }
            } catch SharingAPI.Failure.denied {
                writable = false
                if sending.isEmpty {
                    denied = true
                    preview = nil
                    note = "Zugriff entzogen"
                    return
                }
                // Retry a read to distinguish a role downgrade from revocation.
                delay = 50_000_000
            } catch {
                if Task.isCancelled { return }
                note = savingFailed ? "Nicht gesichert" : "Verbindung oder Übertragung fehlgeschlagen · \(log.pending.count) ausstehend"
                delay = 3_000_000_000
            }
            try? await Task.sleep(nanoseconds: delay)
        }
    }
}

private struct RoomInput: UIViewRepresentable {
    let capture: (PKDrawing) -> Void
    func makeCoordinator() -> Coordinator { Coordinator(capture) }
    func makeUIView(context: Context) -> PKCanvasView {
        let canvas = PKCanvasView()
        canvas.backgroundColor = .clear
        canvas.isOpaque = false
        canvas.drawingPolicy = .anyInput
        canvas.tool = PKInkingTool(.pen, color: .systemBlue, width: 3)
        canvas.isScrollEnabled = false
        canvas.delegate = context.coordinator
        return canvas
    }
    func updateUIView(_ uiView: PKCanvasView, context: Context) {}
    static func dismantleUIView(_ uiView: PKCanvasView, coordinator: Coordinator) {
        uiView.delegate = nil
        coordinator.flush(uiView)
    }
    final class Coordinator: NSObject, PKCanvasViewDelegate {
        let capture: (PKDrawing) -> Void
        init(_ capture: @escaping (PKDrawing) -> Void) { self.capture = capture }
        private var drawing = false
        func canvasViewDidBeginUsingTool(_ canvasView: PKCanvasView) { drawing = true }
        func canvasViewDrawingDidChange(_ canvasView: PKCanvasView) {
            guard !canvasView.drawing.strokes.isEmpty else { return }
            DispatchQueue.main.async { [weak self, weak canvasView] in
                guard let canvasView, self?.drawing == false else { return }
                self?.flush(canvasView)
            }
        }
        func canvasViewDidEndUsingTool(_ canvasView: PKCanvasView) {
            drawing = false
            DispatchQueue.main.async { [weak self, weak canvasView] in
                if let canvasView, self?.drawing == false { self?.flush(canvasView) }
            }
        }
        func flush(_ view: PKCanvasView) {
            let drawing = view.drawing
            guard !drawing.strokes.isEmpty else { return }
            view.drawing = PKDrawing()
            capture(drawing)
        }
    }
}

struct LiveNotebook: View {
    let image: UIImage
    let api: SharingAPI
    let account: String
    let room: String
    let page: Int
    @StateObject private var ink = RoomInk()
    var body: some View {
        let scale = 1200 / max(1, max(image.size.width, image.size.height))
        let size = CGSize(width: image.size.width * scale, height: image.size.height * scale)
        VStack {
            Text(ink.note).font(.caption)
            if !ink.denied {
                GeometryReader { geo in
                    let fit = min(geo.size.width / size.width, geo.size.height / size.height)
                    ZStack {
                        Image(uiImage: image).resizable()
                        if let preview = ink.preview { Image(uiImage: preview).resizable() }
                        if ink.writable { RoomInput(capture: ink.capture) }
                    }.frame(width: size.width, height: size.height).clipped()
                        .scaleEffect(fit).position(x: geo.size.width / 2, y: geo.size.height / 2)
                }
            }
        }.task { await ink.connect(api: api, account: account, room: room, page: page, size: size) }
    }
}
