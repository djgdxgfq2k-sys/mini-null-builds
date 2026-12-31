import Foundation
import SwiftUI
import Network

struct SyncLedger: Codable {
    var automatic = false
    var pending: [String: Date] = [:]
    var confirmed: [String: Date] = [:]
    var requested = false
    var revisions: [String: String]?
    var folderCopies: [LibraryItem]?

    enum Action: Equatable { case upload, download, conflict, none }

    func action(_ item: LibraryItem, remote: String?, modified: Double) -> Action {
        guard let remote else {
            let difference = item.modified.timeIntervalSinceReferenceDate - modified
            if abs(difference) < 0.000001 { return .none }
            return difference > 0 ? .upload : .download
        }
        guard let base = revisions?[item.id] else {
            return abs(item.modified.timeIntervalSinceReferenceDate - modified) < 0.000001 ? .none : .conflict
        }
        let dirty = confirmed[item.id] != item.modified
        if base == remote { return dirty ? .upload : .none }
        return dirty ? .conflict : .download
    }

    mutating func record(_ id: String, revision: String?) {
        guard let revision else { return }
        if revisions == nil { revisions = [:] }
        revisions?[id] = revision
    }

    mutating func reconcile(_ items: [LibraryItem]) {
        let ids = Set(items.map(\.id))
        pending = pending.filter { ids.contains($0.key) }
        for item in items where confirmed[item.id] != item.modified {
            pending[item.id] = item.modified
        }
    }

    mutating func acknowledge(_ item: LibraryItem) {
        confirmed[item.id] = item.modified
        if let latest = pending[item.id], latest > item.modified { return }
        pending[item.id] = nil
    }

    static func location(root: URL, endpoint: ServerEndpoint) -> URL {
        let key = Data("\(endpoint.tls)-\(endpoint.host.lowercased())-\(endpoint.port)".utf8)
            .base64EncodedString().replacingOccurrences(of: "/", with: "_")
        return root.appendingPathComponent(".sync-\(key).json")
    }

    static func read(_ url: URL) throws -> Self {
        guard FileManager.default.fileExists(atPath: url.path) else { return Self() }
        return try JSONDecoder().decode(Self.self, from: Data(contentsOf: url))
    }

    func write(_ url: URL) throws {
        try JSONEncoder().encode(self).write(to: url, options: [.atomic, .completeFileProtection])
    }
}

final class SyncConnectivity {
    private let monitor = NWPathMonitor()
    init(onReconnect: @escaping @Sendable () -> Void) {
        monitor.pathUpdateHandler = { path in
            if path.status == .satisfied { onReconnect() }
        }
        monitor.start(queue: DispatchQueue(label: "studio.nullmini.sync-network"))
    }
    deinit { monitor.cancel() }
}

@MainActor struct SyncDiagnostics: View {
    @ObservedObject var sync: LibrarySyncService
    @ObservedObject var store: LibraryStore
    var body: some View {
        NavigationStack {
            List {
                Section("Verbindung") {
                    let endpoint = AgentSettings.primary()
                    LabeledContent("Server", value: "\(endpoint.host):\(endpoint.port)")
                    if let space = try? store.root.resourceValues(forKeys: [.volumeAvailableCapacityKey]).volumeAvailableCapacity {
                        LabeledContent("Frei", value: ByteCountFormatter.string(fromByteCount: Int64(space), countStyle: .file))
                    }
                    Toggle("Automatisch abgleichen", isOn: Binding(get: { sync.ledger.automatic }, set: { sync.setAutomatic($0, store: store) }))
                    Text("Überträgt Änderungen an den eingerichteten Server, sobald die Bibliothek verfügbar ist.").font(.caption)
                    LabeledContent("Ausstehend", value: "\(sync.ledger.pending.count)")
                    if case .failed(let reason) = sync.state { Text(reason).foregroundStyle(.red) }
                    if case .syncing(let detail) = sync.state { Text(detail) }
                }
                if let copies = sync.ledger.folderCopies, !copies.isEmpty {
                    Section("Ordnerkonflikte") {
                        ForEach(Array(copies.enumerated()), id: \.offset) { index, prior in
                            VStack(alignment: .leading) {
                                Text("Jetzt · " + (store.item(prior.id)?.title ?? "–"))
                                Text("Vorher · " + prior.title + " · " + (prior.parent.flatMap { store.item($0) }?.title ?? "Bibliothek"))
                                Button("Früheren Stand übernehmen") { sync.restoreFolder(index, store: store) }
                                    .disabled(sync.isSyncing)
                            }
                        }
                    }
                }
                Section("Dokumente") {
                    ForEach(store.items.filter { !$0.folder && !store.isTrashed($0.id) }) { item in
                        LabeledContent(item.title, value: sync.ledger.pending[item.id] != nil ? "Wartet" :
                            (sync.ledger.confirmed[item.id] == nil ? "Lokal" : "Abgeglichen"))
                    }
                }
            }
            .navigationTitle("Sync-Diagnose")
        }
    }
}
