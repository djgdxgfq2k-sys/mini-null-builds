import Foundation
import Network

/// A question ID ties the provisional and checked answers together across reconnects.
struct AnswerHUDState: Equatable {
    enum Phase { case idle, pending, flash, verified, failed }
    enum Source: String {
        case notebook, worksheet, modelKnowledge = "model_knowledge"
        var label: String {
            switch self {
            case .notebook: return "Heft"
            case .worksheet: return "Blatt"
            case .modelKnowledge: return "Fachwissen"
            }
        }
    }

    private(set) var phase: Phase = .idle
    private(set) var questionID = ""
    private(set) var headline = ""
    private(set) var anchor = ""
    private(set) var bullets: [String] = []
    private(set) var source: Source?
    private(set) var confidence: Double?
    private(set) var corrected = false

    @discardableResult
    mutating func apply(_ frame: [String: Any]) -> Bool {
        guard let kind = frame["type"] as? String, let id = frame["question_id"] as? String, !id.isEmpty else { return false }
        if kind == "question" {
            guard id != questionID else { return false }
            self = AnswerHUDState()
            questionID = id
            phase = .pending
            return true
        }
        guard id == questionID, phase == .pending || phase == .flash else { return false }
        if kind == "error" {
            phase = .failed
            return true
        }
        guard let core = frame["headline"] as? String, !core.isEmpty,
              let term = frame["anchor"] as? String, !term.isEmpty else { return false }
        if kind == "hud_flash" {
            guard phase == .pending else { return false }
            phase = .flash
        } else if kind == "hud_verified" {
            guard let points = frame["bullets"] as? [String], (2...3).contains(points.count),
                  points.allSatisfy({ !$0.isEmpty }), let raw = frame["grounding_source"] as? String,
                  let grounding = Source(rawValue: raw), let score = (frame["confidence"] as? NSNumber)?.doubleValue,
                  (0...1).contains(score), let isCorrected = frame["correction_override"] as? Bool else { return false }
            phase = .verified
            bullets = points
            source = grounding
            confidence = score
            corrected = isCorrected
        } else { return false }
        headline = core
        anchor = term
        return true
    }
}

/// Remembers the highest server sequence number seen so far. After a reconnect the server replays frames
/// newer than `resume_from`; anything at or below `last` is dropped here so no frame is applied twice.
struct SeqTracker: Equatable {
    private(set) var last = 0
    var ackEvery = 16
    private var sinceAck = 0

    /// `true` when the frame is new. Frames without a `seq` (pong, hello_ack) always pass.
    mutating func accept(_ seq: Int?) -> Bool {
        guard let seq else { return true }
        guard seq > last else { return false }
        last = seq; sinceAck += 1
        return true
    }
    /// `true` every `ackEvery` accepted frames: the caller then sends `{"type":"ack","seq":last}`.
    mutating func shouldAck() -> Bool {
        guard sinceAck >= ackEvery else { return false }
        sinceAck = 0
        return true
    }
    mutating func reset() { last = 0; sinceAck = 0 }
}

/// Where the companion routes (`/ws/audio`, `/ws/ink`) live. Host, port and token are shared with the note
/// agent (`AgentSettings`); TLS is only for `tailscale serve` (wss on the MagicDNS name).
struct CompanionConfig: Equatable {
    static let tlsKey = "companionTLS"
    var host: String
    var port: Int
    var token: String
    var tls: Bool

    static func load() -> CompanionConfig {
        let agent = AgentSettings.load()
        return CompanionConfig(host: agent.host, port: agent.port, token: agent.token, tls: agent.tls)
    }

    /// `ws://host:port/path?session_id=…&resume_from=N`, or `wss://` when TLS is on.
    /// `metadata` is appended after the resume items (subject / notebook_memory, see `StudyContextDefaults`).
    func url(path: String, sessionID: String, resumeFrom: Int, metadata: [URLQueryItem] = []) -> URL? {
        var c = URLComponents()
        c.scheme = tls ? "wss" : "ws"
        c.host = host.trimmingCharacters(in: .whitespaces)
        c.port = port
        c.path = path
        var items = [URLQueryItem(name: "session_id", value: sessionID), URLQueryItem(name: "resume_from", value: String(max(0, resumeFrom)))]
        if path == "/ws/audio" { items.append(URLQueryItem(name: "hud", value: "2")) }
        c.queryItems = items + metadata + (token.isEmpty ? [] : [URLQueryItem(name: "token", value: token)])
        guard let host = c.host, !host.isEmpty else { return nil }
        return c.url
    }

    /// `http(s)://host:port/path` for the companion's HTTP routes (`/health`, `/ai/status`, `/handwriting/…`).
    func httpURL(path: String) -> URL? {
        var c = URLComponents()
        c.scheme = tls ? "https" : "http"
        c.host = host.trimmingCharacters(in: .whitespaces)
        c.port = port
        c.path = path
        guard let host = c.host, !host.isEmpty else { return nil }
        return c.url
    }

    /// Adds `AGENT_TOKEN` as bearer header and `?token=`; does nothing on a server that trusts the network.
    func authorize(_ request: inout URLRequest) {
        guard !token.isEmpty else { return }
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        request.url = request.url?.appending(queryItems: [URLQueryItem(name: "token", value: token)])
    }
}

/// Small authenticated JSON client for the companion HTTP routes.
enum CompanionHTTP {
    enum Failure: LocalizedError {
        case noAddress, unreachable, status(Int, String), badResponse
        var errorDescription: String? {
            switch self {
            case .noAddress: return "Keine Server-Adresse eingestellt."
            case .unreachable: return "Server weder im WLAN noch über Tailscale erreichbar."
            case .status(401, _), .status(403, _): return "Token abgelehnt. Prüfe das Agent-Token."
            case .status(let code, let body): return "Server antwortet \(code): \(body.prefix(140))"
            case .badResponse: return "Unerwartete Server-Antwort."
            }
        }
    }

    /// The configuration for the route that works right now.
    static func routed() async throws -> CompanionConfig {
        guard await ServerRouter.shared.resolve() != nil else { throw Failure.unreachable }
        return .load()
    }

    /// Sends a request and returns the decoded JSON object and the round-trip time in milliseconds. Without an
    /// explicit `config` the working route is used, and a dead route is replaced once by the other one.
    static func request(_ path: String, method: String = "GET", json: Any? = nil, timeout: TimeInterval = 8,
                        config: CompanionConfig? = nil) async throws -> (body: [String: Any], millis: Int) {
        if let config { return try await send(path, method: method, json: json, timeout: timeout, config: config) }
        let first = try await routed()
        do { return try await send(path, method: method, json: json, timeout: timeout, config: first) }
        catch where ServerDiagnostics.canRetry(error, method: method) {
            ServerRouter.shared.invalidate()
            let second = try await routed()
            guard second != first else { throw error }
            return try await send(path, method: method, json: json, timeout: timeout, config: second)
        }
    }

    private static func send(_ path: String, method: String, json: Any?, timeout: TimeInterval,
                             config: CompanionConfig) async throws -> (body: [String: Any], millis: Int) {
        guard let url = config.httpURL(path: path) else { throw Failure.noAddress }
        var request = URLRequest(url: url, timeoutInterval: timeout)
        request.httpMethod = method
        config.authorize(&request)
        if let json {
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.httpBody = try JSONSerialization.data(withJSONObject: json)
        }
        let started = Date()
        let (data, response) = try await URLSession.shared.data(for: request)
        let millis = Int(Date().timeIntervalSince(started) * 1000)
        guard let http = response as? HTTPURLResponse else { throw Failure.badResponse }
        guard (200..<300).contains(http.statusCode) else { throw Failure.status(http.statusCode, String(decoding: data, as: UTF8.self)) }
        let body = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] ?? [:]
        return (body, millis)
    }
}

/// One persistent, auto-reconnecting WebSocket to a companion route. Same behaviour as `TailscaleAgentSocket`
/// (bearer token, backoff 1 … 30 s, ping every 15 s, immediate retry when the network returns, HTTP 403 stops
/// retrying) plus a session: every server frame carries `seq`; on reconnect the socket asks for everything after
/// the last frame it saw (`resume_from`) and the server replays what was missed.
@MainActor final class CompanionSocket: ObservableObject {
    enum State: Equatable {
        case idle, connecting, connected
        case waiting(retryIn: Int)
        case failed(String)
    }
    @Published private(set) var state: State = .idle
    /// Every new (non-duplicate) server frame, already parsed. Includes replayed frames (`"replay": true`).
    var onFrame: (([String: Any]) -> Void)?
    /// Fired for each `hello_ack` (the link is usable now). The argument is the raw hello frame.
    var onConnected: (([String: Any]) -> Void)?

    let path: String
    let sessionID: String
    private(set) var tracker = SeqTracker()

    private let session: URLSession
    private var task: URLSessionWebSocketTask?
    private var loops: [Task<Void, Never>] = []
    private var reconnect: Task<Void, Never>?
    private var routing: Task<Void, Never>?
    private var attempts = 0
    private var wanted = false
    private var config = CompanionConfig.load()
    private let monitor = NWPathMonitor()

    init(path: String, sessionID: String = CompanionSocket.makeSessionID()) {
        self.path = path
        self.sessionID = sessionID
        let configuration = URLSessionConfiguration.default
        configuration.waitsForConnectivity = false
        configuration.timeoutIntervalForRequest = 10
        session = URLSession(configuration: configuration)
        monitor.pathUpdateHandler = { [weak self] path in
            let online = path.status == .satisfied
            Task { @MainActor in self?.networkChanged(online: online) }
        }
        monitor.start(queue: DispatchQueue(label: "studio.nullmini.companion.path"))
    }
    deinit { monitor.cancel() }

    /// 8 … 64 characters of `A-Za-z0-9_-` (what the server accepts).
    nonisolated static func makeSessionID() -> String {
        "ipad-" + UUID().uuidString.replacingOccurrences(of: "-", with: "").lowercased()
    }

    func connect() {
        wanted = true
        open()
    }

    func disconnect() {
        wanted = false
        reconnect?.cancel(); reconnect = nil
        routing?.cancel(); routing = nil
        teardown()
        if state != .idle { state = .idle }
    }

    /// Called when the app returns to the foreground: do not wait for the backoff timer.
    func reconnectNow() {
        guard wanted else { return }
        if state == .connected { return }
        reconnect?.cancel(); reconnect = nil
        attempts = 0
        open()
    }

    @discardableResult
    func sendJSON(_ object: [String: Any]) -> Bool {
        guard state == .connected, let socket = task, JSONSerialization.isValidJSONObject(object),
              let data = try? JSONSerialization.data(withJSONObject: object) else { return false }
        socket.send(.string(String(decoding: data, as: UTF8.self))) { _ in }
        return true
    }

    /// Binary frame (microphone audio). Returns `false` when the link is down or the send failed, so the caller keeps the frame.
    func sendBinary(_ data: Data) async -> Bool {
        guard state == .connected, let socket = task else { return false }
        do { try await socket.send(.data(data)); return true } catch { return false }
    }

    /// Connects if needed and waits up to `timeout` seconds for the link before sending.
    func sendJSONWhenConnected(_ object: [String: Any], timeout: TimeInterval = 6) async -> Bool {
        connect()
        let deadline = Date().addingTimeInterval(timeout)
        while state != .connected, Date() < deadline {
            if case .failed = state { return false }
            try? await Task.sleep(for: .milliseconds(50))
        }
        return sendJSON(object)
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
            self.config = CompanionConfig.load()
            if found == nil { self.scheduleReconnect() } else { self.openSocket() }
        }
    }

    private func openSocket() {
        guard let url = config.url(path: path, sessionID: sessionID, resumeFrom: tracker.last, metadata: StudyContextDefaults.queryItems()) else {
            state = .failed(AgentSocketError.invalidAddress.localizedDescription); return
        }
        var request = URLRequest(url: url)
        if !config.token.isEmpty { request.setValue("Bearer \(config.token)", forHTTPHeaderField: "Authorization") }
        let socket = session.webSocketTask(with: request)
        socket.maximumMessageSize = 16 << 20
        task = socket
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
            let text: String?
            switch message {
            case .string(let s): text = s
            case .data(let d): text = String(data: d, encoding: .utf8)
            @unknown default: text = nil
            }
            guard let text, let data = text.data(using: .utf8),
                  let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else { continue }
            let type = json["type"] as? String
            if type == "hello_ack" {
                // Server restarted or the session expired: its seq starts again at 1. Without this reset every new
                // frame (seq <= our old `last`) would be dropped as a duplicate.
                let serverSeq = (json["server_seq"] as? NSNumber)?.intValue ?? 0
                if (json["reset"] as? Bool) == true || serverSeq < tracker.last { tracker.reset() }
                if state != .connected { state = .connected; attempts = 0 }
                onConnected?(json)
                continue
            }
            if type == "pong" { continue }
            guard tracker.accept((json["seq"] as? NSNumber)?.intValue) else { continue }
            onFrame?(json)
            if tracker.shouldAck() { sendJSON(["type": "ack", "seq": tracker.last]) }
        }
    }

    private func keepAlive(_ socket: URLSessionWebSocketTask) async {
        while !Task.isCancelled, socket === task {
            try? await Task.sleep(for: .seconds(15))
            guard !Task.isCancelled, socket === task else { return }
            let ok = await withCheckedContinuation { (done: CheckedContinuation<Bool, Never>) in
                socket.sendPing { error in done.resume(returning: error == nil) }
            }
            guard socket === task else { return }
            if !ok { linkFailed(socket); return }
        }
    }

    private func linkFailed(_ socket: URLSessionWebSocketTask) {
        guard socket === task else { return }
        // A bad token is answered with HTTP 403 during the handshake (the server closes before accepting).
        let rejected = [401, 403].contains((socket.response as? HTTPURLResponse)?.statusCode ?? 0)
        teardown()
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
        guard wanted, online, case .waiting = state else { return }
        reconnect?.cancel(); reconnect = nil
        open()
    }

    private func teardown() {
        loops.forEach { $0.cancel() }; loops = []
        task?.cancel(with: .goingAway, reason: nil); task = nil
    }
}
