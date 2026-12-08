import Foundation

/// One unit of work that must reach the server even if Wi-Fi or Tailscale drops: a compressed audio segment,
/// a scanned page to solve, or a handwriting (ink) job. The payload lives in its own file next to the index.
struct OfflineQueueItem: Codable, Equatable, Identifiable, Sendable {
    enum Kind: String, Codable, CaseIterable, Sendable { case audioSegment, scan, inkJob }
    enum Status: String, Codable, Sendable { case queued, inFlight }

    /// Stable across retries: the server deduplicates on it (`Idempotency-Key` / `request_id`).
    let id: String
    let kind: Kind
    /// When the content was captured (audio: first sample). Drain order is (createdAt, order).
    let createdAt: Date
    /// Monotonic tiebreaker for items with the same timestamp.
    let order: UInt64
    var status: Status = .queued
    var attempts = 0
    var inFlightSince: Date?
    var lastError: String?
    var payloadBytes = 0
    var metadata: [String: String] = [:]

    static func chronological(_ a: OfflineQueueItem, _ b: OfflineQueueItem) -> Bool {
        a.createdAt == b.createdAt ? a.order < b.order : a.createdAt < b.createdAt
    }

    /// 8 … 64 characters of `A-Za-z0-9_-` (what the server accepts as an id).
    static func makeID(prefix: String) -> String {
        prefix + "-" + UUID().uuidString.replacingOccurrences(of: "-", with: "").lowercased()
    }
}

/// Durable, crash-safe FIFO on disk (Application Support/OfflineQueue by default).
///
/// - Every mutation rewrites `index.json` atomically; payloads are written *before* the index so a crash never
///   leaves an index entry without its payload (orphaned payloads are swept on the next load).
/// - `inFlight` items found at launch are put back to `queued`: the app may have been killed mid-send. The server
///   deduplicates by id, so a resend never produces a duplicate.
/// - Confirmed ids are kept as tombstones so a late duplicate enqueue (e.g. a replayed request) is ignored.
/// - Thread safe (the audio spool writes from a background queue, the drainer reads on the main actor).
final class OfflineQueueStore: @unchecked Sendable {
    struct Stats: Equatable, Sendable {
        var queued = 0, inFlight = 0, bytes = 0, droppedForSpace = 0, failed = 0
        var byKind: [OfflineQueueItem.Kind: Int] = [:]
        var oldest: Date?
        var total: Int { queued + inFlight }
    }

    private struct Index: Codable {
        var items: [OfflineQueueItem] = []
        var nextOrder: UInt64 = 1
        var tombstones: [String] = []
        var droppedForSpace = 0
        var failed = 0
    }

    let directory: URL
    let maxBytes: Int
    let tombstoneLimit: Int
    private let lock = NSLock()
    private var index = Index()
    private var tombstoneSet: Set<String> = []
    /// Called after every change (on an arbitrary thread). The integration layer hops to the main actor.
    var onChange: (@Sendable () -> Void)?

    static var defaultDirectory: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        return base.appendingPathComponent("OfflineQueue", isDirectory: true)
    }

    init(directory: URL = OfflineQueueStore.defaultDirectory, maxBytes: Int = 512 << 20, tombstoneLimit: Int = 2000) {
        self.directory = directory
        self.maxBytes = maxBytes
        self.tombstoneLimit = tombstoneLimit
        try? FileManager.default.createDirectory(at: payloadDirectory, withIntermediateDirectories: true)
        load()
    }

    private var indexURL: URL { directory.appendingPathComponent("index.json") }
    private var payloadDirectory: URL { directory.appendingPathComponent("payloads", isDirectory: true) }
    private func payloadURL(_ id: String) -> URL { payloadDirectory.appendingPathComponent(id + ".bin") }

    // MARK: Load / save

    private func load() {
        lock.lock(); defer { lock.unlock() }
        if let data = try? Data(contentsOf: indexURL), let decoded = try? JSONDecoder().decode(Index.self, from: data) {
            index = decoded
        }
        let fm = FileManager.default
        // Drop entries whose payload is gone; put interrupted sends back in line (app was killed or suspended).
        index.items = index.items.filter { fm.fileExists(atPath: payloadURL($0.id).path) }
        for i in index.items.indices where index.items[i].status == .inFlight {
            index.items[i].status = .queued; index.items[i].inFlightSince = nil
        }
        tombstoneSet = Set(index.tombstones)
        // Sweep payloads that never made it into the index (crash between the two writes).
        let known = Set(index.items.map { $0.id + ".bin" })
        for name in (try? fm.contentsOfDirectory(atPath: payloadDirectory.path)) ?? [] where !known.contains(name) {
            try? fm.removeItem(at: payloadDirectory.appendingPathComponent(name))
        }
        saveLocked()
    }

    private func saveLocked() {
        guard let data = try? JSONEncoder().encode(index) else { return }
        try? data.write(to: indexURL, options: [.atomic])
    }

    private func changed() { onChange?() }

    // MARK: Writing

    /// Adds an item. Returns `nil` when the id is already queued or was already confirmed (deduplicated).
    @discardableResult
    func enqueue(kind: OfflineQueueItem.Kind, payload: Data, id: String? = nil, createdAt: Date = Date(),
                 metadata: [String: String] = [:]) throws -> OfflineQueueItem? {
        let itemID = id ?? OfflineQueueItem.makeID(prefix: kind == .audioSegment ? "aud" : (kind == .scan ? "scan" : "ink"))
        lock.lock()
        if tombstoneSet.contains(itemID) || index.items.contains(where: { $0.id == itemID }) { lock.unlock(); return nil }
        makeRoomLocked(for: payload.count)
        let item = OfflineQueueItem(id: itemID, kind: kind, createdAt: createdAt, order: index.nextOrder,
                                    payloadBytes: payload.count, metadata: metadata)
        index.nextOrder &+= 1
        do {
            try payload.write(to: payloadURL(itemID), options: [.atomic])
        } catch {
            lock.unlock(); throw error
        }
        index.items.append(item)
        saveLocked()
        lock.unlock()
        changed()
        return item
    }

    /// Over budget: drop the oldest audio segments first (scans and ink jobs are small and matter more).
    private func makeRoomLocked(for incoming: Int) {
        var total = index.items.reduce(0) { $0 + $1.payloadBytes } + incoming
        guard total > maxBytes else { return }
        let victims = index.items.filter { $0.kind == .audioSegment && $0.status == .queued }.sorted(by: OfflineQueueItem.chronological)
        for victim in victims where total > maxBytes {
            index.items.removeAll { $0.id == victim.id }
            try? FileManager.default.removeItem(at: payloadURL(victim.id))
            total -= victim.payloadBytes
            index.droppedForSpace += 1
        }
    }

    func markInFlight(_ id: String, at date: Date = Date()) {
        mutate(id) { $0.status = .inFlight; $0.inFlightSince = date; $0.attempts += 1 }
    }

    /// Back in line after a failed or unconfirmed send. Keeps its place: order is by capture time, not by retry.
    func markQueued(_ id: String, error: String? = nil) {
        mutate(id) { $0.status = .queued; $0.inFlightSince = nil; if let error { $0.lastError = error } }
    }

    /// The server has it: delete the payload and remember the id so it is never sent again.
    @discardableResult
    func confirm(_ id: String) -> Bool {
        lock.lock()
        guard let i = index.items.firstIndex(where: { $0.id == id }) else { lock.unlock(); return false }
        index.items.remove(at: i)
        addTombstoneLocked(id)
        try? FileManager.default.removeItem(at: payloadURL(id))
        saveLocked()
        lock.unlock()
        changed()
        return true
    }

    /// Gives up on an item (server rejected it permanently). Counted in `Stats.failed`.
    func discard(_ id: String) {
        lock.lock()
        guard let i = index.items.firstIndex(where: { $0.id == id }) else { lock.unlock(); return }
        index.items.remove(at: i)
        index.failed += 1
        addTombstoneLocked(id)
        try? FileManager.default.removeItem(at: payloadURL(id))
        saveLocked()
        lock.unlock()
        changed()
    }

    /// Link dropped or the app is about to be suspended: every unconfirmed send goes back in line.
    func requeueInFlight(kinds: Set<OfflineQueueItem.Kind> = Set(OfflineQueueItem.Kind.allCases), olderThan cutoff: Date? = nil) {
        lock.lock()
        var touched = false
        for i in index.items.indices where index.items[i].status == .inFlight && kinds.contains(index.items[i].kind) {
            if let cutoff, let since = index.items[i].inFlightSince, since > cutoff { continue }
            index.items[i].status = .queued; index.items[i].inFlightSince = nil
            touched = true
        }
        if touched { saveLocked() }
        lock.unlock()
        if touched { changed() }
    }

    private func addTombstoneLocked(_ id: String) {
        index.tombstones.append(id); tombstoneSet.insert(id)
        if index.tombstones.count > tombstoneLimit {
            let drop = index.tombstones.count - tombstoneLimit
            index.tombstones.prefix(drop).forEach { tombstoneSet.remove($0) }
            index.tombstones.removeFirst(drop)
        }
    }

    private func mutate(_ id: String, _ change: (inout OfflineQueueItem) -> Void) {
        lock.lock()
        guard let i = index.items.firstIndex(where: { $0.id == id }) else { lock.unlock(); return }
        change(&index.items[i])
        saveLocked()
        lock.unlock()
        changed()
    }

    // MARK: Reading

    /// Items in drain order (capture time, then enqueue order).
    func items(kinds: Set<OfflineQueueItem.Kind> = Set(OfflineQueueItem.Kind.allCases), status: OfflineQueueItem.Status? = nil) -> [OfflineQueueItem] {
        lock.lock(); defer { lock.unlock() }
        return index.items.filter { kinds.contains($0.kind) && (status == nil || $0.status == status) }.sorted(by: OfflineQueueItem.chronological)
    }

    func item(_ id: String) -> OfflineQueueItem? {
        lock.lock(); defer { lock.unlock() }
        return index.items.first { $0.id == id }
    }

    func payload(for id: String) -> Data? { try? Data(contentsOf: payloadURL(id)) }

    func wasConfirmed(_ id: String) -> Bool {
        lock.lock(); defer { lock.unlock() }
        return tombstoneSet.contains(id)
    }

    var stats: Stats {
        lock.lock(); defer { lock.unlock() }
        var s = Stats(droppedForSpace: index.droppedForSpace, failed: index.failed)
        for item in index.items {
            if item.status == .queued { s.queued += 1 } else { s.inFlight += 1 }
            s.bytes += item.payloadBytes
            s.byKind[item.kind, default: 0] += 1
            if s.oldest == nil || item.createdAt < s.oldest! { s.oldest = item.createdAt }
        }
        return s
    }
}
