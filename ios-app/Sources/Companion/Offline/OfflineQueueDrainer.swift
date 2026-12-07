import Foundation

/// What a transport reports for one delivery attempt.
enum OfflineDeliveryOutcome: Equatable, Sendable {
    /// The server stored it (HTTP 2xx `stored`). Item is confirmed and deleted.
    case delivered
    /// The server already had it (same id). Also confirmed and deleted, nothing is sent twice.
    case duplicate
    /// Handed to a socket; the server confirms later (first frame with this `request_id`). Stays in flight.
    case awaitingConfirmation
    /// Link not usable right now: stop this lane, keep order, retry with backoff.
    case retryLater(String)
    /// The server refused the item itself (e.g. HTTP 4xx). Retried up to `maxAttempts`, then discarded.
    case rejected(String)
}

/// Sends one kind of item (one "lane"). Items of a lane are delivered strictly in capture order: an item is only
/// sent after every older item of the same lane was delivered or is awaiting confirmation.
@MainActor protocol OfflineTransport: AnyObject {
    var isReady: Bool { get }
    func deliver(_ item: OfflineQueueItem, payload: Data) async -> OfflineDeliveryOutcome
}

/// Drains `OfflineQueueStore` whenever the link comes back. Lanes are independent (audio uploads over HTTP,
/// scans and ink jobs over the `/ws/ink` socket), so a stuck socket never blocks the audio backlog.
@MainActor final class OfflineQueueDrainer {
    struct Lane {
        let name: String
        let kinds: Set<OfflineQueueItem.Kind>
        weak var transport: (any OfflineTransport)?
        /// At most this many items may wait for a server confirmation at once.
        var maxAwaiting = 2
    }

    let store: OfflineQueueStore
    private(set) var lanes: [Lane]
    var maxAttempts = 6
    /// An unconfirmed send older than this is sent again (the server dedups by id).
    var confirmTimeout: TimeInterval = 45
    var backoff: (Int) -> TimeInterval = { attempt in min(60, pow(2, Double(max(0, attempt - 1)))) }
    var now: () -> Date = Date.init

    private var running: Set<String> = []
    private var rerun: Set<String> = []
    private var failures: [String: Int] = [:]
    private var retryTasks: [String: Task<Void, Never>] = [:]
    private(set) var lastError: String?
    /// Fired after each pass (tests, badge refresh).
    var onPass: ((String) -> Void)?

    init(store: OfflineQueueStore, lanes: [Lane]) {
        self.store = store
        self.lanes = lanes
    }

    // MARK: Triggers

    /// Link up/down for the lanes that use `kinds`. Down: unconfirmed sends go back in line for the resend.
    func linkChanged(online: Bool, kinds: Set<OfflineQueueItem.Kind>) {
        if online {
            for lane in lanes where !lane.kinds.isDisjoint(with: kinds) { failures[lane.name] = 0; kick(lane.name) }
        } else {
            store.requeueInFlight(kinds: kinds)
        }
    }

    /// New item, app returned to the foreground, or a manual "retry now".
    func kickAll() { lanes.forEach { kick($0.name) } }

    /// The server confirmed `id` (first frame for that request arrived). Frees a slot in its lane.
    func confirm(_ id: String) {
        guard let item = store.item(id) else { return }
        store.confirm(id)
        if let lane = lanes.first(where: { $0.kinds.contains(item.kind) }) { kick(lane.name) }
    }

    /// Runs one lane until it is empty, blocked, or waiting for confirmations. Returns when the pass ends.
    func drain(laneNamed name: String) async {
        guard let laneIndex = lanes.firstIndex(where: { $0.name == name }) else { return }
        if running.contains(name) { rerun.insert(name); return }
        running.insert(name)
        defer { running.remove(name); onPass?(name) }
        repeat {
            rerun.remove(name)
            await pass(lanes[laneIndex])
        } while rerun.contains(name)
    }

    func drainAll() async {
        for lane in lanes { await drain(laneNamed: lane.name) }
    }

    private func kick(_ name: String) {
        retryTasks[name]?.cancel(); retryTasks[name] = nil
        Task { await self.drain(laneNamed: name) }
    }

    // MARK: One pass

    private func pass(_ lane: Lane) async {
        guard let transport = lane.transport else { return }
        // Sends that were never confirmed (half-open socket, server restarted mid-job): back in line.
        store.requeueInFlight(kinds: lane.kinds, olderThan: now().addingTimeInterval(-confirmTimeout))
        while transport.isReady {
            if store.items(kinds: lane.kinds, status: .inFlight).count >= lane.maxAwaiting { return }
            guard let next = store.items(kinds: lane.kinds, status: .queued).first else { return }
            guard let payload = store.payload(for: next.id) else { store.discard(next.id); continue }
            store.markInFlight(next.id, at: now())
            let outcome = await transport.deliver(next, payload: payload)
            switch outcome {
            case .delivered, .duplicate:
                store.confirm(next.id)
                failures[lane.name] = 0
            case .awaitingConfirmation:
                failures[lane.name] = 0
                if store.wasConfirmed(next.id) { continue }      // confirmation raced ahead of us
            case .retryLater(let why):
                store.markQueued(next.id, error: why)
                lastError = why
                scheduleRetry(lane.name)
                return
            case .rejected(let why):
                lastError = why
                if (store.item(next.id)?.attempts ?? maxAttempts) >= maxAttempts { store.discard(next.id) }
                else { store.markQueued(next.id, error: why); scheduleRetry(lane.name); return }
            }
        }
    }

    private func scheduleRetry(_ name: String) {
        let attempt = (failures[name] ?? 0) + 1
        failures[name] = attempt
        let delay = backoff(attempt)
        retryTasks[name]?.cancel()
        retryTasks[name] = Task { [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(delay * 1_000_000_000))
            guard !Task.isCancelled else { return }
            await self?.drain(laneNamed: name)
        }
    }
}
