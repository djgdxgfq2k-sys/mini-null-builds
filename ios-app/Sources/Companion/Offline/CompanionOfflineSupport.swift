import Combine
import Foundation
import Network
import UIKit

/// Uploads queued audio segments to `POST /companion/offline/audio` (backlog transcription on the server).
@MainActor final class OfflineAudioUploadTransport: OfflineTransport {
    var pathSatisfied = true
    /// The live audio session: backlog transcripts are delivered to whatever session the HUD listens to now.
    var currentSessionID: () -> String
    var config: () -> CompanionConfig = { CompanionConfig.load() }
    private let session: URLSession

    init(currentSessionID: @escaping () -> String) {
        self.currentSessionID = currentSessionID
        let configuration = URLSessionConfiguration.default
        configuration.timeoutIntervalForRequest = 20
        configuration.waitsForConnectivity = false
        session = URLSession(configuration: configuration)
    }

    var isReady: Bool { pathSatisfied && !config().host.trimmingCharacters(in: .whitespaces).isEmpty }

    func deliver(_ item: OfflineQueueItem, payload: Data) async -> OfflineDeliveryOutcome {
        let config = config()
        guard var components = config.httpURL(path: "/companion/offline/audio").flatMap({ URLComponents(url: $0, resolvingAgainstBaseURL: false) }) else {
            return .retryLater("Keine Server-Adresse")
        }
        components.queryItems = [URLQueryItem(name: "session_id", value: currentSessionID()),
                                 URLQueryItem(name: "captured_at", value: String(format: "%.3f", item.createdAt.timeIntervalSince1970))]
        guard let url = components.url else { return .retryLater("Ungültige Adresse") }
        var request = URLRequest(url: url, timeoutInterval: 20)
        request.httpMethod = "POST"
        request.setValue(item.id, forHTTPHeaderField: "Idempotency-Key")
        request.setValue("application/octet-stream", forHTTPHeaderField: "Content-Type")
        config.authorize(&request)
        do {
            let (data, response) = try await session.upload(for: request, from: payload)
            let code = (response as? HTTPURLResponse)?.statusCode ?? 0
            return Self.outcome(status: code, body: data)
        } catch {
            return .retryLater(error.localizedDescription)
        }
    }

    /// Maps the server's answer. 401/403/5xx/404 (older server without the route) are "try later", never a drop:
    /// the audio stays on disk until a server that can take it answers.
    nonisolated static func outcome(status: Int, body: Data) -> OfflineDeliveryOutcome {
        switch status {
        case 200..<300:
            let json = (try? JSONSerialization.jsonObject(with: body)) as? [String: Any]
            return (json?["status"] as? String) == "duplicate" ? .duplicate : .delivered
        case 400, 413, 422: return .rejected("Server lehnt Segment ab (\(status))")
        case 0: return .retryLater("Keine Antwort")
        default: return .retryLater("Server antwortet \(status)")
        }
    }
}

/// Sends queued `solve_page` / `write_text` jobs over `/ws/ink`. The job's queue id is its `request_id`, so the
/// server refuses a second run of the same job (`{"type":"duplicate"}`); its frames arrive via resume/replay.
@MainActor final class OfflineInkJobTransport: OfflineTransport {
    weak var socket: CompanionSocket?
    init(socket: CompanionSocket) { self.socket = socket }

    var isReady: Bool { socket?.state == .connected }

    func deliver(_ item: OfflineQueueItem, payload: Data) async -> OfflineDeliveryOutcome {
        guard let socket, socket.state == .connected else { return .retryLater("Tinten-Socket getrennt") }
        guard var message = (try? JSONSerialization.jsonObject(with: payload)) as? [String: Any] else {
            return .rejected("Auftrag beschädigt")
        }
        message["request_id"] = item.id
        message["queued_at"] = item.createdAt.timeIntervalSince1970
        return socket.sendJSON(message) ? .awaitingConfirmation : .retryLater("Senden fehlgeschlagen")
    }
}

/// Server ink that arrived for a page that is not showing (or while Zen mode pauses ink) is kept on disk per
/// notebook until it is drawn, so neither a crash nor iOS terminating the app in the background loses it.
final class ParkedInkStore: @unchecked Sendable {
    let directory: URL
    private let lock = NSLock()

    init(directory: URL = OfflineQueueStore.defaultDirectory.appendingPathComponent("ParkedInk", isDirectory: true)) {
        self.directory = directory
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    static func key(for frame: [String: Any]) -> String {
        let job = (frame["job_id"] as? String) ?? "?"
        let seq = (frame["seq"] as? NSNumber)?.intValue ?? 0
        let group = (frame["group_id"] as? String) ?? ""
        return "\(job)#\(group)#\(seq)"
    }

    private func url(_ notebook: String) -> URL {
        let safe = notebook.replacingOccurrences(of: "/", with: "_")
        return directory.appendingPathComponent(safe.isEmpty ? "default" : safe).appendingPathExtension("json")
    }

    private func read(_ notebook: String) -> [[String: Any]] {
        guard let data = try? Data(contentsOf: url(notebook)) else { return [] }
        return ((try? JSONSerialization.jsonObject(with: data)) as? [[String: Any]]) ?? []
    }

    private func write(_ frames: [[String: Any]], _ notebook: String) {
        if frames.isEmpty { try? FileManager.default.removeItem(at: url(notebook)); return }
        guard let data = try? JSONSerialization.data(withJSONObject: frames) else { return }
        try? data.write(to: url(notebook), options: [.atomic])
    }

    func park(_ frame: [String: Any], notebook: String, limit: Int = 4000) {
        guard JSONSerialization.isValidJSONObject(frame) else { return }
        lock.lock(); defer { lock.unlock() }
        var frames = read(notebook)
        let key = Self.key(for: frame)
        guard !frames.contains(where: { Self.key(for: $0) == key }) else { return }
        var stored = frame
        stored["replay"] = true
        frames.append(stored)
        if frames.count > limit { frames.removeFirst(frames.count - limit) }
        write(frames, notebook)
    }

    func remove(keys: Set<String>, notebook: String) {
        guard !keys.isEmpty else { return }
        lock.lock(); defer { lock.unlock() }
        write(read(notebook).filter { !keys.contains(Self.key(for: $0)) }, notebook)
    }

    func frames(notebook: String) -> [[String: Any]] {
        lock.lock(); defer { lock.unlock() }
        return read(notebook)
    }
}

/// Glue between `CompanionController` and the offline queue: owns the store, the audio overflow spool, the
/// drainer and the parked-ink store, and publishes the numbers for the "Warteschlange" badge.
@MainActor final class CompanionOfflineSupport: ObservableObject {
    @Published private(set) var stats = OfflineQueueStore.Stats()
    @Published private(set) var linkUp = false

    let store: OfflineQueueStore
    let parkedInk: ParkedInkStore
    private(set) var spool: AudioOverflowSpool?
    private(set) var drainer: OfflineQueueDrainer?
    private var audioTransport: OfflineAudioUploadTransport?
    private var inkTransport: OfflineInkJobTransport?
    private weak var inkSocket: CompanionSocket?
    private weak var audioSocket: CompanionSocket?
    private var subscriptions: [AnyCancellable] = []
    // Only touched on the main actor; `nonisolated(unsafe)` so deinit can remove them (same pattern as LiveAudioStreamer).
    nonisolated(unsafe) private var observers: [NSObjectProtocol] = []
    nonisolated(unsafe) private var monitor = NWPathMonitor()

    init(store: OfflineQueueStore = OfflineQueueStore(), parkedInk: ParkedInkStore = ParkedInkStore()) {
        self.store = store
        self.parkedInk = parkedInk
        stats = store.stats
        store.onChange = { [weak self] in Task { @MainActor in self?.refresh() } }
    }

    deinit {
        monitor.cancel()
        observers.forEach(NotificationCenter.default.removeObserver)
    }

    /// Wires the queue to the companion's sockets and streamer. Call once.
    func attach(audioSocket: CompanionSocket, inkSocket: CompanionSocket, streamer: LiveAudioStreamer) {
        guard drainer == nil else { return }
        self.inkSocket = inkSocket
        self.audioSocket = audioSocket
        let liveSessionID = audioSocket.sessionID           // immutable; captured by value so any thread may read it
        let audio = OfflineAudioUploadTransport(currentSessionID: { liveSessionID })
        let ink = OfflineInkJobTransport(socket: inkSocket)
        audioTransport = audio; inkTransport = ink
        drainer = OfflineQueueDrainer(store: store, lanes: [
            .init(name: "audio", kinds: [.audioSegment], transport: audio, maxAwaiting: 1),
            .init(name: "ink", kinds: [.scan, .inkJob], transport: ink, maxAwaiting: 2),
        ])
        let spool = AudioOverflowSpool(store: store, sessionID: { liveSessionID })
        self.spool = spool
        streamer.overflowSpool = spool

        // Socket state -> lanes. `removeDuplicates` so repeated/out-of-order state events cannot double-trigger.
        subscriptions.append(inkSocket.$state.map { $0 == .connected }.removeDuplicates().sink { [weak self] up in
            self?.drainer?.linkChanged(online: up, kinds: [.scan, .inkJob])
            self?.updateLink()
        })
        subscriptions.append(audioSocket.$state.map { $0 == .connected }.removeDuplicates().sink { [weak self] up in
            guard let self else { return }
            if up { self.spool?.flushPartial() }                     // the gap is over: queue what was collected
            self.drainer?.linkChanged(online: up, kinds: [.audioSegment])
            self.updateLink()
        })
        monitor.pathUpdateHandler = { [weak self] path in
            let ok = path.status == .satisfied
            Task { @MainActor in
                guard let self else { return }
                self.audioTransport?.pathSatisfied = ok
                if ok { self.drainer?.kickAll(); self.connectInkIfNeeded() }
                else { self.store.requeueInFlight() }
            }
        }
        monitor.start(queue: DispatchQueue(label: "studio.nullmini.offline.path"))

        let center = NotificationCenter.default
        observers.append(center.addObserver(forName: UIApplication.didEnterBackgroundNotification, object: nil, queue: .main) { [weak self, weak streamer] _ in
            Task { @MainActor in
                // Suspension can kill the app: whatever only exists in memory goes to disk now.
                if self?.audioSocket?.state != .connected { streamer?.spillBufferedAudio() }
                self?.spool?.flushPartial()
            }
        })
        observers.append(center.addObserver(forName: UIApplication.willEnterForegroundNotification, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in self?.drainer?.kickAll(); self?.connectInkIfNeeded() }
        })
        refresh()
        drainer?.kickAll()
        connectInkIfNeeded()
    }

    // MARK: Jobs

    /// Queues a `solve_page` / `write_text` message and returns its id (= `request_id`). Sent right away when the
    /// link is up; otherwise kept on disk and sent in order after the reconnect.
    @discardableResult
    func enqueueInkJob(_ message: [String: Any], kind: OfflineQueueItem.Kind, pageID: String? = nil) -> String? {
        var message = message
        let id = (message["request_id"] as? String).flatMap { $0.count >= 8 ? $0 : nil } ?? OfflineQueueItem.makeID(prefix: kind == .scan ? "scan" : "ink")
        message["request_id"] = id
        // The stable local page ID belongs to the queue only, never the network payload.
        var metadata = ["page_index": String(describing: message["page_index"] ?? "")]
        metadata["target_page_id"] = pageID
        guard JSONSerialization.isValidJSONObject(message), let data = try? JSONSerialization.data(withJSONObject: message),
              (try? store.enqueue(kind: kind, payload: data, id: id, metadata: metadata)) != nil
        else { return nil }
        connectInkIfNeeded()
        drainer?.kickAll()
        return id
    }

    /// Any server frame naming a queued `request_id` proves the server took the job.
    func serverAcknowledged(requestID: String) {
        guard store.item(requestID) != nil else { return }
        drainer?.confirm(requestID)
    }

    /// The queue has jobs for the ink socket: make sure it is (re)connecting.
    private func connectInkIfNeeded() {
        guard let inkSocket, inkSocket.state == .idle else { return }
        if !store.items(kinds: [.scan, .inkJob]).isEmpty { inkSocket.connect() }
    }

    func retryNow() { drainer?.kickAll(); connectInkIfNeeded() }

    // MARK: Badge

    var queuedJobs: Int { (stats.byKind[.scan] ?? 0) + (stats.byKind[.inkJob] ?? 0) }
    var queuedAudioSegments: Int { stats.byKind[.audioSegment] ?? 0 }

    private func updateLink() { linkUp = inkSocket?.state == .connected || audioSocket?.state == .connected }

    private func refresh() { stats = store.stats }
}
