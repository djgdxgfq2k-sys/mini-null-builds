import Foundation
import Network

/// One request to the note-agent gateway (`router_gateway.py` on the server, reached over Tailscale).
struct AgentRequest: Encodable, Sendable {
    var requestID = UUID().uuidString
    var transcript: String
    var canvasImageBase64: String?
    var cursor: CGPoint
    var pageText: String

    enum CodingKeys: String, CodingKey {
        case requestID = "request_id", transcript, canvasImageBase64 = "canvas_image_b64"
        case cursorX = "cursor_x", cursorY = "cursor_y", pageText = "page_text"
    }
    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(requestID, forKey: .requestID); try c.encode(transcript, forKey: .transcript)
        try c.encodeIfPresent(canvasImageBase64, forKey: .canvasImageBase64)
        try c.encode(Double(cursor.x), forKey: .cursorX); try c.encode(Double(cursor.y), forKey: .cursorY)
        try c.encode(pageText, forKey: .pageText)
    }
}

/// Server messages for one request, in order: status*, route, token*, then done or failed.
enum AgentEvent: Equatable, Sendable {
    case status(String)
    case route(route: String, backend: String, reason: String, triageMs: Int)
    case token(String)
    case done(backend: String, anchor: CGPoint, elapsedMs: Int)
    case failed(String)

    /// Parses one gateway frame. Returns the request it belongs to (nil for connection-level errors).
    static func parse(_ text: String) -> (requestID: String?, event: AgentEvent)? {
        guard let data = text.data(using: .utf8),
              let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              let type = json["type"] as? String else { return nil }
        let id = json["request_id"] as? String
        func string(_ key: String) -> String { json[key] as? String ?? "" }
        func int(_ key: String) -> Int { (json[key] as? NSNumber)?.intValue ?? 0 }
        switch type {
        case "status": return (id, .status(string("message")))
        case "route": return (id, .route(route: string("route"), backend: string("backend"), reason: string("reason"), triageMs: int("triage_ms")))
        case "token": return (id, .token(string("text")))
        case "done":
            let anchor = json["anchor"] as? [String: Any]
            let x = (anchor?["x"] as? NSNumber)?.doubleValue ?? 0, y = (anchor?["y"] as? NSNumber)?.doubleValue ?? 0
            return (id, .done(backend: string("backend"), anchor: CGPoint(x: x, y: y), elapsedMs: int("elapsed_ms")))
        case "error": return (id, .failed(string("message")))
        default: return nil
        }
    }
}

enum AgentSocketError: LocalizedError, Equatable {
    case invalidAddress, notConnected, disconnected, rejectedToken
    var errorDescription: String? {
        switch self {
        case .invalidAddress: return "Die Adresse des Notiz-Agenten ist ungültig. Prüfe sie unter Verbindungen."
        case .notConnected: return "Der Notiz-Agent ist nicht erreichbar. Weder das WLAN noch Tailscale antwortet."
        case .disconnected: return "Die Verbindung zum Notiz-Agenten wurde unterbrochen."
        case .rejectedToken: return "Der Server hat das Agent-Token abgelehnt. Trage es unter Verbindungen ein."
        }
    }
}

/// Where the server lives. The primary (LAN) address and the Tailscale fallback are in UserDefaults, the token is in
/// the keychain. `load()` returns whichever address currently answers (`ServerRouter`); forms edit `primary()`.
struct AgentSettings: Equatable {
    static let hostKey = "agentHost", portKey = "agentPort", tokenKey = "agentToken"
    static let tailscaleKey = "agentTailscaleURL", tailscaleManualKey = "agentTailscaleManual"
    static let migrationKey = "agentEndpointMigration.v1"
    static let defaultHost = ServerEndpoint.lanDefault.host
    /// Built-in default of versions up to 0.5.0. That machine is no longer in the tailnet.
    static let retiredHost = "100.95.154.45"
    var host: String
    var port: Int
    var token: String
    var tls = false

    static func load() -> AgentSettings {
        let endpoint = ServerRouter.shared.active ?? primary()
        return AgentSettings(host: endpoint.host, port: endpoint.port, token: SecureStore.get(tokenKey), tls: endpoint.tls)
    }

    static func primary(_ defaults: UserDefaults = .standard) -> ServerEndpoint {
        migrate(defaults)
        guard let host = defaults.string(forKey: hostKey), !host.isEmpty else { return .lanDefault }
        let port = defaults.integer(forKey: portKey)
        return ServerEndpoint(host: host, port: port == 0 ? ServerEndpoint.defaultPort : port, tls: defaults.bool(forKey: CompanionConfig.tlsKey))
    }

    static func tailscale(_ defaults: UserDefaults = .standard) -> ServerEndpoint? {
        migrate(defaults)
        return defaults.string(forKey: tailscaleKey).flatMap { ServerEndpoint.parse($0) }
    }

    /// Addresses in the order they are tried.
    static func candidates(_ defaults: UserDefaults = .standard) -> [ServerEndpoint] {
        let first = primary(defaults)
        guard let fallback = tailscale(defaults), fallback != first else { return [first] }
        return [first, fallback]
    }

    static func save(primary endpoint: ServerEndpoint, to defaults: UserDefaults = .standard) {
        migrate(defaults)
        defaults.set(endpoint.host, forKey: hostKey)
        defaults.set(endpoint.port, forKey: portKey)
        defaults.set(endpoint.tls, forKey: CompanionConfig.tlsKey)
        ServerRouter.shared.invalidate()
    }

    /// An address typed by hand wins over the discovered one; nil goes back to automatic discovery.
    static func save(tailscale endpoint: ServerEndpoint?, to defaults: UserDefaults = .standard) {
        migrate(defaults)
        defaults.set(endpoint?.urlString, forKey: tailscaleKey)
        defaults.set(endpoint != nil, forKey: tailscaleManualKey)
        ServerRouter.shared.invalidate()
    }

    /// The server names its own Tailscale address, so the fallback needs no setup.
    static func learn(_ probe: ServerProbe, defaults: UserDefaults = .standard) {
        guard !defaults.bool(forKey: tailscaleManualKey), probe.endpoint.route == .lan, let ip = probe.tailscaleIP,
              let found = ServerEndpoint.parse(ip, defaultPort: probe.endpoint.port), found.route == .tailscale else { return }
        if defaults.string(forKey: tailscaleKey) != found.urlString { defaults.set(found.urlString, forKey: tailscaleKey) }
    }

    /// Once per install: `:8000` addresses and the retired default move to the LAN server; a saved Tailscale
    /// address becomes the fallback so the LAN is tried first.
    static func migrate(_ defaults: UserDefaults) {
        guard !defaults.bool(forKey: migrationKey) else { return }
        defaults.set(true, forKey: migrationKey)
        guard let raw = defaults.string(forKey: hostKey), !raw.isEmpty else {
            if defaults.integer(forKey: portKey) == 8000 { defaults.set(ServerEndpoint.defaultPort, forKey: portKey) }
            return
        }
        let port = defaults.integer(forKey: portKey)
        var target = ServerEndpoint.parse(raw, defaultPort: port == 0 ? ServerEndpoint.defaultPort : port) ?? .lanDefault
        target.tls = target.tls || defaults.bool(forKey: CompanionConfig.tlsKey)
        if target.port == 8000 || port == 8000 || target.host == retiredHost {
            target = .lanDefault
        } else if target.route == .tailscale {
            defaults.set(target.urlString, forKey: tailscaleKey)
            defaults.set(true, forKey: tailscaleManualKey)
            target = .lanDefault
        }
        defaults.set(target.host, forKey: hostKey)
        defaults.set(target.port, forKey: portKey)
        defaults.set(target.tls, forKey: CompanionConfig.tlsKey)
    }

    var url: URL? {
        let endpoint = ServerEndpoint(host: host.trimmingCharacters(in: .whitespaces), port: port, tls: tls)
        guard let url = endpoint.url(path: "/ws/note-agent", webSocket: true) else { return nil }
        return token.isEmpty ? url : url.appending(queryItems: [URLQueryItem(name: "token", value: token)])
    }
}

/// Persistent WebSocket to the gateway with automatic reconnect.
/// - Reconnects with exponential backoff (1 s … 30 s) and immediately when the network comes back.
/// - A ping every 15 s detects dead links (Wi-Fi handover, Tailscale reconnect, iPad sleep).
/// - A rejected token (handshake answered with HTTP 403) stops retrying until settings change.
/// - Requests in flight when the link drops fail with `.disconnected`: the gateway cancels them on its side too.
@MainActor final class TailscaleAgentSocket: ObservableObject {
    enum State: Equatable {
        case idle, connecting, connected
        case waiting(retryIn: Int)
        case failed(String)
    }
    @Published private(set) var state: State = .idle

    private let session: URLSession
    private var task: URLSessionWebSocketTask?
    private var loops: [Task<Void, Never>] = []
    private var reconnect: Task<Void, Never>?
    private var routing: Task<Void, Never>?
    private var attempts = 0
    private var wanted = false
    private var streams: [String: AsyncThrowingStream<AgentEvent, Error>.Continuation] = [:]
    private var settings = AgentSettings.load()
    private let monitor = NWPathMonitor()

    init() {
        let config = URLSessionConfiguration.default
        config.waitsForConnectivity = false
        config.timeoutIntervalForRequest = 10
        session = URLSession(configuration: config)
        monitor.pathUpdateHandler = { [weak self] path in
            let online = path.status == .satisfied
            Task { @MainActor in self?.networkChanged(online: online) }
        }
        monitor.start(queue: DispatchQueue(label: "studio.nullmini.agent.path"))
    }
    deinit { monitor.cancel() }

    func connect() {
        wanted = true
        open()
    }

    func reconnectNow() {
        guard streams.isEmpty else { return }
        disconnect()
        attempts = 0
        ServerRouter.shared.invalidate()
        connect()
    }

    func disconnect() {
        wanted = false
        reconnect?.cancel(); reconnect = nil
        routing?.cancel(); routing = nil
        teardown(failing: AgentSocketError.disconnected)
        state = .idle
    }

    /// Sends a request and streams its events. Cancelling the consuming task cancels the request on the server.
    func send(_ request: AgentRequest) -> AsyncThrowingStream<AgentEvent, Error> {
        let (stream, continuation) = AsyncThrowingStream.makeStream(of: AgentEvent.self, throwing: Error.self)
        streams[request.requestID] = continuation
        let id = request.requestID
        continuation.onTermination = { [weak self] termination in
            guard case .cancelled = termination else { return }
            Task { @MainActor in self?.cancel(id) }
        }
        Task { await transmit(request) }
        return stream
    }

    func cancel(_ requestID: String) {
        guard let continuation = streams.removeValue(forKey: requestID) else { return }
        continuation.finish()
        sendRaw(["type": "cancel", "request_id": requestID])
    }

    // MARK: Connection

    /// Finds the working address first (LAN, then Tailscale); after a failed attempt it always looks again.
    private func open() {
        guard wanted, task == nil, routing == nil else { return }
        if state != .connecting { state = .connecting }
        let maxAge: TimeInterval = attempts > 0 ? 0 : 60
        routing = Task { [weak self] in
            let found = await ServerRouter.shared.resolve(maxAge: maxAge)
            guard let self, !Task.isCancelled else { return }
            self.routing = nil
            guard self.wanted, self.task == nil else { return }
            self.settings = AgentSettings.load()
            if found == nil { self.scheduleReconnect() } else { self.openSocket() }
        }
    }

    private func openSocket() {
        guard let url = settings.url else { state = .failed(AgentSocketError.invalidAddress.localizedDescription); return }
        var request = URLRequest(url: url)
        if !settings.token.isEmpty { request.setValue("Bearer \(settings.token)", forHTTPHeaderField: "Authorization") }
        let socket = session.webSocketTask(with: request)
        socket.maximumMessageSize = 8 << 20
        task = socket
        state = .connecting
        socket.resume()
        loops = [
            Task { [weak self] in await self?.receive(on: socket) },
            Task { [weak self] in await self?.keepAlive(socket) },
        ]
    }

    private func receive(on socket: URLSessionWebSocketTask) async {
        while !Task.isCancelled {
            let message: URLSessionWebSocketTask.Message
            do { message = try await socket.receive() } catch { linkFailed(socket); return }
            guard socket === task else { return }
            markConnected()
            let text: String?
            switch message {
            case .string(let s): text = s
            case .data(let d): text = String(data: d, encoding: .utf8)
            @unknown default: text = nil
            }
            guard let text, let parsed = AgentEvent.parse(text), let id = parsed.requestID,
                  let continuation = streams[id] else { continue }
            let event = parsed.event
            switch event {
            case .done:
                continuation.yield(event); continuation.finish(); streams[id] = nil
            case .failed(let message):
                continuation.finish(throwing: NotebookError.invalid(message)); streams[id] = nil
            default:
                continuation.yield(event)
            }
        }
    }

    /// The first successful ping marks the link usable; later failures trigger a reconnect.
    private func keepAlive(_ socket: URLSessionWebSocketTask) async {
        while !Task.isCancelled, socket === task {
            let ok = await withCheckedContinuation { (done: CheckedContinuation<Bool, Never>) in
                socket.sendPing { error in done.resume(returning: error == nil) }
            }
            guard socket === task else { return }
            if !ok { linkFailed(socket); return }
            markConnected()
            try? await Task.sleep(for: .seconds(15))
        }
    }

    private func markConnected() {
        guard state != .connected else { return }
        state = .connected; attempts = 0
    }

    private func linkFailed(_ socket: URLSessionWebSocketTask) {
        guard socket === task else { return }
        // The gateway rejects a bad token or a foreign address before accepting, which the
        // handshake reports as HTTP 403 (CloseCode cannot represent its custom 4401/4403 codes).
        let rejected = [401, 403].contains((socket.response as? HTTPURLResponse)?.statusCode ?? 0)
        teardown(failing: AgentSocketError.disconnected)
        if rejected {
            wanted = false
            state = .failed(AgentSocketError.rejectedToken.localizedDescription)
            return
        }
        scheduleReconnect()
    }

    private func scheduleReconnect() {
        guard wanted else { state = .idle; return }
        attempts += 1
        let delay = min(30, 1 << min(attempts - 1, 5))
        state = .waiting(retryIn: delay)
        reconnect?.cancel()
        reconnect = Task { [weak self] in
            try? await Task.sleep(for: .seconds(Double(delay) + Double.random(in: 0 ... 0.5)))
            guard !Task.isCancelled else { return }
            self?.reconnect = nil
            self?.open()
        }
    }

    private func networkChanged(online: Bool) {
        guard wanted else { return }
        if !online {
            routing?.cancel()
            routing = nil
            teardown(failing: AgentSocketError.disconnected)
            scheduleReconnect()
            return
        }
        guard case .waiting = state else { return }
        reconnect?.cancel(); reconnect = nil
        open()
    }

    private func teardown(failing error: Error) {
        loops.forEach { $0.cancel() }; loops = []
        task?.cancel(with: .goingAway, reason: nil); task = nil
        let pending = streams; streams = [:]
        for continuation in pending.values { continuation.finish(throwing: error) }
    }

    // MARK: Sending

    private func transmit(_ request: AgentRequest) async {
        let id = request.requestID
        guard streams[id] != nil else { return }
        connect()
        // Wait up to 6 s for the link (covers a reconnect after the iPad woke up).
        let deadline = Date().addingTimeInterval(6)
        while state != .connected, Date() < deadline, streams[id] != nil {
            if case .failed(let message) = state { streams.removeValue(forKey: id)?.finish(throwing: NotebookError.invalid(message)); return }
            try? await Task.sleep(for: .milliseconds(50))
        }
        guard streams[id] != nil else { return }
        guard state == .connected, let socket = task else {
            streams.removeValue(forKey: id)?.finish(throwing: AgentSocketError.notConnected); return
        }
        do {
            let data = try JSONEncoder().encode(request)
            try await socket.send(.string(String(decoding: data, as: UTF8.self)))
        } catch {
            streams.removeValue(forKey: id)?.finish(throwing: AgentSocketError.disconnected)
        }
    }

    private func sendRaw(_ object: [String: String]) {
        guard let socket = task, let data = try? JSONSerialization.data(withJSONObject: object) else { return }
        socket.send(.string(String(decoding: data, as: UTF8.self))) { _ in }
    }
}
