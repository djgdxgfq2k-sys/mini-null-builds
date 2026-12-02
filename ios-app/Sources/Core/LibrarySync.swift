import Foundation
import PencilKit
import SwiftUI
import UIKit

/// Decodes portable v1 JSON strokes (`dell-server/library_sync.py:encode_strokes`) into editable PencilKit strokes.
enum PortableStrokes {
    private struct Payload: Decodable {
        let version: Int
        let strokes: [Stroke]
    }
    private struct Stroke: Decodable {
        let tool: String?
        let color: String?
        let width: Double?
        let opacity: Double?
        let points: [Point]
    }
    private struct Point: Decodable {
        let x: Double
        let y: Double
        let width: Double?
    }

    static func decode(_ data: Data) throws -> PKDrawing {
        let payload = try JSONDecoder().decode(Payload.self, from: data)
        guard payload.version == 1 else { return PKDrawing() }
        let date = Date(timeIntervalSince1970: 0)
        var result: [PKStroke] = []
        result.reserveCapacity(payload.strokes.count)
        for source in payload.strokes {
            var valid = source.points.filter { $0.x.isFinite && $0.y.isFinite }
            guard let first = valid.first else { continue }
            if valid.count == 1 { valid.append(Point(x: first.x + 0.01, y: first.y, width: first.width)) }
            let tool = (source.tool ?? "ballpoint").lowercased()
            let inkType: PKInk.InkType
            switch tool {
            case "highlighter", "marker": inkType = .marker
            case "pencil": inkType = .pencil
            case "fountain", "fountain_pen": inkType = .fountainPen
            default: inkType = .pen
            }
            let alpha = CGFloat(min(1, max(0.05, source.opacity ?? (inkType == .marker ? 0.35 : 1))))
            let baseColor = UIColor(hex: source.color ?? "#1A1A1A").withAlphaComponent(alpha)
            let defaultWidth = CGFloat(max(0.2, min(400, source.width ?? 1.5)))
            let controls = valid.enumerated().map { idx, pt -> PKStrokePoint in
                let w = CGFloat(max(0.2, min(400, pt.width ?? Double(defaultWidth))))
                return PKStrokePoint(
                    location: CGPoint(x: pt.x, y: pt.y),
                    timeOffset: Double(idx) / 60.0,
                    size: CGSize(width: w, height: w),
                    opacity: 1,
                    force: 1,
                    azimuth: 0,
                    altitude: .pi / 2
                )
            }
            result.append(PKStroke(ink: PKInk(inkType, color: baseColor), path: PKStrokePath(controlPoints: controls, creationDate: date)))
        }
        return PKDrawing(strokes: result)
    }
}

/// Two-way `.nullmini` library synchronization between NullMini iOS and `dell-server`.
@MainActor final class LibrarySyncService: ObservableObject {
    enum State: Equatable {
        case idle
        case syncing(String)
        case synced(Date, uploaded: Int, downloaded: Int)
        case failed(String)
    }

    struct RemoteFolder: Codable {
        var id: String
        var parent: String?
        var title: String
        var color: String
        var symbol: String?
        var favorite: Bool
        var trashed: Bool
        var modified: Double
    }

    struct LegacyFolder: Decodable {
        var path: String
        var color: String?
    }

    struct RemoteNotebook: Decodable {
        var id: String
        var parent: String?
        var folder_path: String?
        var title: String
        var kind: String?
        var color: String?
        var favorite: Bool?
        var trashed: Bool?
        var page_count: Int
        var modified: Double
        var updated_at: String?
        var format: String?
    }

    struct SyncIndexResponse: Decodable {
        var version: Int
        var server_time: String?
        var folders: [RemoteFolder]
        var legacy_folders: [LegacyFolder]?
        var notebooks: [RemoteNotebook]
    }

    private struct SyncFoldersBody: Encodable {
        var folders: [RemoteFolder]
    }
    private struct SyncFoldersResponse: Decodable {
        var folders: [RemoteFolder]
    }

    private static let lastSyncKey = "nullmini.lastLibrarySync"

    @Published private(set) var state: State = .idle
    @Published private(set) var lastSynced: Date?

    init() {
        let ts = UserDefaults.standard.double(forKey: Self.lastSyncKey)
        if ts > 0 { lastSynced = Date(timeIntervalSince1970: ts) }
    }

    var isSyncing: Bool {
        if case .syncing = state { return true }
        return false
    }

    static func baseURL(settings: AgentSettings = AgentSettings.load()) throws -> URL {
        var components = URLComponents()
        components.scheme = "http"
        components.host = settings.host.trimmingCharacters(in: .whitespacesAndNewlines)
        components.port = settings.port
        guard let host = components.host, !host.isEmpty, let url = components.url else {
            throw NotebookError.invalid("Ungültige Server-Adresse. Prüfe Host und Port in den Sync-Einstellungen.")
        }
        return url
    }

    private func makeSession() -> URLSession {
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 30
        config.timeoutIntervalForResource = 180
        config.httpShouldSetCookies = false
        return URLSession(configuration: config)
    }

    private func authorizedRequest(url: URL, method: String = "GET", settings: AgentSettings) -> URLRequest {
        var request = URLRequest(url: url)
        request.httpMethod = method
        if !settings.token.isEmpty {
            request.setValue("Bearer \(settings.token)", forHTTPHeaderField: "Authorization")
        }
        return request
    }

    func sync(store: LibraryStore) async {
        guard !isSyncing else { return }
        state = .syncing("Verbinde mit Server …")
        let settings = AgentSettings.load()
        let session = makeSession()
        defer { session.invalidateAndCancel() }

        do {
            let base = try Self.baseURL(settings: settings)
            // 1. Fetch remote sync index.
            let indexURL = base.appendingPathComponent("library/sync/index")
            let (indexData, indexResp) = try await session.data(for: authorizedRequest(url: indexURL, settings: settings))
            try validateHTTP(indexResp, context: "Sync-Index")
            let index = try JSONDecoder().decode(SyncIndexResponse.self, from: indexData)

            // 2. Sync folder tree (two-way last-write-wins).
            state = .syncing("Synchronisiere Ordner …")
            let localFolders = store.items.filter(\.folder).map { folder in
                RemoteFolder(
                    id: folder.id,
                    parent: folder.parent,
                    title: folder.title,
                    color: folder.color,
                    symbol: folder.symbol,
                    favorite: folder.favorite,
                    trashed: folder.trashed == true,
                    modified: folder.modified.timeIntervalSinceReferenceDate
                )
            }
            var folderReq = authorizedRequest(url: base.appendingPathComponent("library/sync/folders"), method: "PUT", settings: settings)
            folderReq.setValue("application/json", forHTTPHeaderField: "Content-Type")
            folderReq.httpBody = try JSONEncoder().encode(SyncFoldersBody(folders: localFolders))
            let (folderData, folderResp) = try await session.data(for: folderReq)
            try validateHTTP(folderResp, context: "Ordner-Sync")
            let mergedFolders = try JSONDecoder().decode(SyncFoldersResponse.self, from: folderData).folders

            for remote in mergedFolders {
                let remoteDate = Date(timeIntervalSinceReferenceDate: remote.modified)
                if let existing = store.item(remote.id) {
                    if remoteDate > existing.modified.addingTimeInterval(0.5) {
                        var updated = existing
                        updated.parent = remote.parent
                        updated.title = remote.title
                        updated.color = remote.color
                        updated.symbol = remote.symbol
                        updated.favorite = remote.favorite
                        updated.trashed = remote.trashed ? true : nil
                        updated.modified = remoteDate
                        try store.acceptSynced(updated)
                    }
                } else {
                    let created = LibraryItem(
                        id: remote.id,
                        parent: remote.parent,
                        title: remote.title,
                        folder: true,
                        color: remote.color,
                        symbol: remote.symbol,
                        trashed: remote.trashed ? true : nil,
                        favorite: remote.favorite,
                        created: remoteDate,
                        modified: remoteDate,
                        pages: []
                    )
                    try FileManager.default.createDirectory(at: store.directory(created.id), withIntermediateDirectories: true)
                    try store.acceptSynced(created)
                }
            }

            // Build lookup for remote notebooks.
            let remoteByID = Dictionary(uniqueKeysWithValues: index.notebooks.map { ($0.id, $0) })
            let legacyFolderColors = Dictionary(uniqueKeysWithValues: (index.legacy_folders ?? []).compactMap { f in
                f.color.map { (f.path, $0) }
            })
            var uploaded = 0
            var downloaded = 0

            // 3. Upload local notebooks that are new or newer than server.
            let localBooks = store.items.filter { !$0.folder && !store.isTrashed($0.id) }
            for book in localBooks {
                let remote = remoteByID[book.id]
                let localMod = book.modified.timeIntervalSinceReferenceDate
                let needsUpload = remote == nil || localMod > (remote?.modified ?? -Double.greatestFiniteMagnitude) + 1.0
                guard needsUpload else { continue }
                state = .syncing("Lade „\(book.title)“ hoch …")
                let tempURL = FileManager.default.temporaryDirectory.appendingPathComponent("sync-up-\(book.id).nullmini")
                defer { try? FileManager.default.removeItem(at: tempURL) }
                let directory = store.directory(book.id)
                let snapshot = book
                try await Task.detached(priority: .userInitiated) {
                    try NotebookArchive.exportNative(item: snapshot, directory: directory, to: tempURL)
                }.value
                let payload = try Data(contentsOf: tempURL)
                var components = URLComponents(url: base.appendingPathComponent("library/sync/notebook/\(book.id)"), resolvingAgainstBaseURL: false)
                let folderPath = self.folderPath(for: book.parent, in: store)
                if !folderPath.isEmpty {
                    components?.queryItems = [URLQueryItem(name: "folder_path", value: folderPath)]
                }
                guard let uploadURL = components?.url else { continue }
                var req = authorizedRequest(url: uploadURL, method: "PUT", settings: settings)
                req.setValue("application/zip", forHTTPHeaderField: "Content-Type")
                let (_, resp) = try await session.upload(for: req, from: payload)
                try validateHTTP(resp, context: "Upload „\(book.title)“")
                uploaded += 1
            }

            // 4. Download remote notebooks that are missing locally or newer on server.
            for remote in index.notebooks where remote.trashed != true {
                let local = store.item(remote.id)
                let localMod = local?.modified.timeIntervalSinceReferenceDate ?? -Double.greatestFiniteMagnitude
                let needsDownload = local == nil || remote.modified > localMod + 1.0
                guard needsDownload else { continue }
                state = .syncing("Lade „\(remote.title)“ herunter …")
                let downloadURL = base.appendingPathComponent("library/sync/notebook/\(remote.id)")
                let (fileURL, resp) = try await session.download(for: authorizedRequest(url: downloadURL, settings: settings))
                defer { try? FileManager.default.removeItem(at: fileURL) }
                try validateHTTP(resp, context: "Download „\(remote.title)“")
                let resolvedParent: String?
                if let explicitParent = remote.parent, store.item(explicitParent) != nil {
                    resolvedParent = explicitParent
                } else if let path = remote.folder_path, !path.isEmpty {
                    resolvedParent = ensureFolderPath(path, colors: legacyFolderColors, in: store)
                } else {
                    resolvedParent = local?.parent
                }
                _ = try await NotebookArchive.importSynced(fileURL, id: remote.id, parent: resolvedParent, into: store)
                downloaded += 1
            }

            let now = Date()
            lastSynced = now
            UserDefaults.standard.set(now.timeIntervalSince1970, forKey: Self.lastSyncKey)
            state = .synced(now, uploaded: uploaded, downloaded: downloaded)
        } catch {
            state = .failed(error.localizedDescription)
        }
    }

    private func validateHTTP(_ response: URLResponse, context: String) throws {
        guard let http = response as? HTTPURLResponse else {
            throw NotebookError.invalid("\(context): Ungültige Server-Antwort.")
        }
        if http.statusCode == 401 || http.statusCode == 403 {
            throw NotebookError.invalid("\(context): Zugriff verweigert (HTTP \(http.statusCode)). Bitte API-Token prüfen.")
        }
        guard (200..<300).contains(http.statusCode) else {
            throw NotebookError.invalid("\(context) fehlgeschlagen (HTTP \(http.statusCode)).")
        }
    }

    private func folderPath(for parentID: String?, in store: LibraryStore) -> String {
        var parts: [String] = []
        var cursor = parentID
        var seen = Set<String>()
        while let id = cursor, seen.insert(id).inserted, let item = store.item(id) {
            parts.insert(item.title, at: 0)
            cursor = item.parent
        }
        return parts.joined(separator: "/")
    }

    private func ensureFolderPath(_ path: String, colors: [String: String], in store: LibraryStore) -> String? {
        let components = path.split(separator: "/").map(String.init).filter { !$0.isEmpty }
        var parentID: String? = nil
        var prefix: [String] = []
        for name in components {
            prefix.append(name)
            let full = prefix.joined(separator: "/")
            if let existing = store.items.first(where: { $0.folder && $0.trashed != true && $0.parent == parentID && $0.title == name }) {
                parentID = existing.id
            } else {
                let color = colors[full] ?? ReferenceLayout.folderPalette[13]
                parentID = store.add(title: name, parent: parentID, folder: true, color: color)?.id ?? parentID
            }
        }
        return parentID
    }
}

@MainActor struct LibrarySyncPopover: View {
    @ObservedObject var sync: LibrarySyncService
    @ObservedObject var store: LibraryStore
    var onSynced: () -> Void = {}
    @State private var host = AgentSettings.load().host
    @State private var port = String(AgentSettings.load().port)
    @State private var token = AgentSettings.load().token
    @State private var validationError: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Image(systemName: statusSymbol).foregroundStyle(statusColor)
                Text("Bibliothek synchronisieren").font(.system(size: 16, weight: .semibold))
                Spacer()
            }

            VStack(alignment: .leading, spacing: 8) {
                Text("Server (dell-server / Tailscale)").font(.system(size: 12, weight: .medium)).foregroundStyle(Theme.secondary)
                HStack(spacing: 8) {
                    TextField("Host oder IP", text: $host)
                        .textInputAutocapitalization(.never).autocorrectionDisabled().keyboardType(.URL)
                        .padding(.horizontal, 10).frame(height: 36).background(Theme.pill, in: RoundedRectangle(cornerRadius: 10))
                    TextField("Port", text: $port)
                        .keyboardType(.numberPad)
                        .padding(.horizontal, 10).frame(width: 74, height: 36).background(Theme.pill, in: RoundedRectangle(cornerRadius: 10))
                }
                SecureField("API-Token (optional)", text: $token)
                    .textInputAutocapitalization(.never).autocorrectionDisabled()
                    .padding(.horizontal, 10).frame(height: 36).background(Theme.pill, in: RoundedRectangle(cornerRadius: 10))
            }

            statusView

            if let validationError {
                Text(validationError).font(.system(size: 12)).foregroundStyle(.red)
            }

            Button {
                saveAndSync()
            } label: {
                HStack(spacing: 8) {
                    if sync.isSyncing { ProgressView().controlSize(.small).tint(.white) }
                    else { Image(systemName: "arrow.triangle.2.circlepath") }
                    Text(sync.isSyncing ? "Synchronisiert …" : "Jetzt synchronisieren").font(.system(size: 15, weight: .semibold))
                }
                .frame(maxWidth: .infinity).frame(height: 40)
                .background(Theme.libraryAccent, in: RoundedRectangle(cornerRadius: 12))
            }
            .disabled(sync.isSyncing)
        }
        .padding(16)
        .frame(width: 320)
        .foregroundStyle(.white)
        .background(Theme.popover)
        .presentationBackground(Theme.popover)
        .presentationCompactAdaptation(.popover)
    }

    private var statusSymbol: String {
        switch sync.state {
        case .idle: return "icloud"
        case .syncing: return "arrow.triangle.2.circlepath.icloud"
        case .synced: return "checkmark.icloud"
        case .failed: return "exclamationmark.icloud"
        }
    }

    private var statusColor: Color {
        switch sync.state {
        case .idle: return Theme.secondary
        case .syncing: return Theme.accent
        case .synced: return Color(hex: "#6FC35D")
        case .failed: return Color(hex: "#E04E47")
        }
    }

    @ViewBuilder private var statusView: some View {
        switch sync.state {
        case .syncing(let message):
            Text(message).font(.system(size: 12)).foregroundStyle(Theme.secondary)
        case .synced(let date, let up, let down):
            Text("Synchronisiert (\(Theme.libraryDate.string(from: date))) · ↑ \(up)  ↓ \(down)")
                .font(.system(size: 12)).foregroundStyle(Color(hex: "#6FC35D"))
        case .failed(let message):
            Text(message).font(.system(size: 12)).foregroundStyle(Color(hex: "#E04E47"))
        case .idle:
            if let last = sync.lastSynced {
                Text("Zuletzt synchronisiert: \(Theme.libraryDate.string(from: last))")
                    .font(.system(size: 12)).foregroundStyle(Theme.secondary)
            } else {
                Text("Synchronisiert Notizbücher (.nullmini) und Ordner in beide Richtungen mit deinem Server.")
                    .font(.system(size: 12)).foregroundStyle(Theme.secondary)
            }
        }
    }

    private func saveAndSync() {
        let cleanHost = host.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanHost.isEmpty, !cleanHost.contains("/"), !cleanHost.contains(" "),
              let portNum = Int(port), (1...65535).contains(portNum) else {
            validationError = "Bitte gültigen Server-Host und Port (1–65535) eingeben."
            return
        }
        validationError = nil
        UserDefaults.standard.set(cleanHost, forKey: AgentSettings.hostKey)
        UserDefaults.standard.set(portNum, forKey: AgentSettings.portKey)
        try? SecureStore.set(token.trimmingCharacters(in: .whitespacesAndNewlines), key: AgentSettings.tokenKey)
        Task {
            await sync.sync(store: store)
            onSynced()
        }
    }
}
