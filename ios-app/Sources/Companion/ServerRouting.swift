import Foundation
import Network

/// One address of the server. The same server is reachable on the home LAN and through Tailscale.
struct ServerEndpoint: Equatable, Hashable, Sendable {
    enum Route: String, Sendable {
        case lan, tailscale
        var title: String { self == .lan ? "LAN" : "Tailscale" }
    }

    static let defaultPort = 8088
    static let lanDefault = ServerEndpoint(host: "192.168.0.12", port: defaultPort, tls: false)

    var host: String
    var port: Int
    var tls: Bool

    /// 100.64.0.0/10 and `*.ts.net` belong to Tailscale, everything else counts as local.
    var route: Route {
        if host.lowercased().hasSuffix(".ts.net") { return .tailscale }
        let parts = host.split(separator: ".").compactMap { Int($0) }
        return parts.count == 4 && parts[0] == 100 && (64...127).contains(parts[1]) ? .tailscale : .lan
    }
    var display: String { "\(host):\(port)" }
    /// The form stored in UserDefaults: `http://host:port`.
    var urlString: String { "\(tls ? "https" : "http")://\(host):\(port)" }

    func url(path: String, webSocket: Bool = false) -> URL? {
        var c = URLComponents()
        c.scheme = webSocket ? (tls ? "wss" : "ws") : (tls ? "https" : "http")
        c.host = host; c.port = port; c.path = path
        return host.isEmpty ? nil : c.url
    }

    /// Accepts what people type: `192.168.0.12`, `192.168.0.12:8088`, `http://…/`, `wss://name.ts.net`.
    static func parse(_ raw: String, defaultPort: Int = ServerEndpoint.defaultPort) -> ServerEndpoint? {
        var text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        var tls = false
        if let scheme = text.range(of: "://") {
            switch text[..<scheme.lowerBound].lowercased() {
            case "http", "ws": break
            case "https", "wss": tls = true
            default: return nil
            }
            text = String(text[scheme.upperBound...])
        }
        if let slash = text.firstIndex(where: { "/?#".contains($0) }) { text = String(text[..<slash]) }
        var port: Int?
        if let colon = text.firstIndex(of: ":") {
            guard let typed = Int(text[text.index(after: colon)...]) else { return nil }
            port = typed; text = String(text[..<colon])
        }
        let allowed = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789.-_")
        guard !text.isEmpty, text.unicodeScalars.allSatisfy(allowed.contains) else { return nil }
        // `tailscale serve` answers https on 443 unless a port was typed.
        let resolved = port ?? (tls && defaultPort == Self.defaultPort ? 443 : defaultPort)
        guard (1...65535).contains(resolved) else { return nil }
        return ServerEndpoint(host: text, port: resolved, tls: tls)
    }
}

/// What a reachable server said about itself (`GET /api/connection-info`).
struct ServerProbe: Equatable, Sendable {
    var endpoint: ServerEndpoint
    var millis: Int
    var checkpoint: String?
    var tailscaleIP: String?
    var authRequired = false

    static func parse(_ body: [String: Any], endpoint: ServerEndpoint, millis: Int) -> ServerProbe? {
        // A captive portal or a router page also answers 200; only our server names its ink engine or port.
        guard body["ink_engine"] != nil || body["port"] != nil else { return nil }
        return ServerProbe(endpoint: endpoint, millis: millis, checkpoint: body["checkpoint"] as? String,
                           tailscaleIP: body["tailscale_ip"] as? String, authRequired: (body["auth_required"] as? Bool) ?? false)
    }
}

struct ServerProbeFailure: Error, Equatable, Sendable {
    var endpoint: ServerEndpoint
    var message: String
}

struct ServerRouteReport: Sendable {
    var winner: ServerProbe?
    var failures: [ServerProbeFailure]
}

/// Picks the address every client uses: the LAN gets a short head start, Tailscale follows, the first answer wins.
/// Thread-safe because settings are read from background queues (offline uploads, library sync).
final class ServerRouter: @unchecked Sendable {
    typealias Probe = @Sendable (ServerEndpoint) async -> Result<ServerProbe, ServerProbeFailure>
    static let shared = ServerRouter()

    private let probe: Probe
    private let candidates: @Sendable () -> [ServerEndpoint]
    private let learn: @Sendable (ServerProbe) -> Void
    private let headStart: Duration
    private let lock = NSLock()
    private var current: ServerProbe?
    private var checkedAt = Date.distantPast
    private var inflight: Task<ServerRouteReport, Never>?
    private var generation = 0
    private var monitor: NWPathMonitor?
    private var pathSignature = ""

    init(headStart: Duration = .milliseconds(400),
         candidates: @escaping @Sendable () -> [ServerEndpoint] = { AgentSettings.candidates() },
         learn: @escaping @Sendable (ServerProbe) -> Void = { AgentSettings.learn($0) },
         probe: @escaping Probe = { await ServerRouter.liveProbe($0) }) {
        self.headStart = headStart; self.candidates = candidates; self.learn = learn; self.probe = probe
    }

    /// The address that answered last, or nil while nothing is known.
    var active: ServerEndpoint? { lock.withLock { current?.endpoint } }

    /// Forgets the route (settings or network changed). A probe still running for the old state is ignored.
    func invalidate() { lock.withLock { current = nil; checkedAt = .distantPast; inflight = nil; generation += 1 } }

    /// The working route; probes again when the last answer is older than `maxAge` seconds.
    func resolve(maxAge: TimeInterval = 60) async -> ServerProbe? {
        if let fresh = recent(maxAge) { return fresh }
        return await startProbe().value.winner
    }

    /// Always probes and says why each address failed ("Verbindung testen").
    func test() async -> ServerRouteReport {
        invalidate()
        return await startProbe().value
    }

    /// Follows Wi-Fi changes so leaving the house switches to Tailscale before the first request fails.
    func startMonitoring() {
        let created: NWPathMonitor? = lock.withLock {
            guard monitor == nil else { return nil }
            let m = NWPathMonitor(); monitor = m; return m
        }
        guard let created else { return }
        created.pathUpdateHandler = { [weak self] path in self?.pathChanged(path) }
        created.start(queue: DispatchQueue(label: "studio.nullmini.router.path"))
    }

    private func pathChanged(_ path: NWPath) {
        let signature = "\(path.status)|" + path.availableInterfaces.map(\.name).joined(separator: ",")
        let changed = lock.withLock { () -> Bool in
            defer { pathSignature = signature }
            return pathSignature != signature
        }
        guard changed, path.status == .satisfied else { return }
        invalidate()
        Task { _ = await self.resolve() }
    }

    private func recent(_ maxAge: TimeInterval) -> ServerProbe? {
        lock.withLock { Date().timeIntervalSince(checkedAt) < maxAge ? current : nil }
    }

    private func startProbe() -> Task<ServerRouteReport, Never> {
        lock.withLock {
            if let inflight { return inflight }
            let started = generation
            let task = Task { () -> ServerRouteReport in
                let report = await Self.race(self.candidates(), headStart: self.headStart, probe: self.probe)
                self.finish(report, generation: started)
                return report
            }
            inflight = task
            return task
        }
    }

    private func finish(_ report: ServerRouteReport, generation started: Int) {
        let accepted = lock.withLock { () -> Bool in
            guard started == generation else { return false }
            inflight = nil
            current = report.winner
            checkedAt = report.winner == nil ? .distantPast : Date()
            return true
        }
        if accepted, let winner = report.winner { learn(winner) }
    }

    static func race(_ candidates: [ServerEndpoint], headStart: Duration, probe: @escaping Probe) async -> ServerRouteReport {
        await withTaskGroup(of: Result<ServerProbe, ServerProbeFailure>.self) { group in
            for (index, endpoint) in candidates.enumerated() {
                group.addTask {
                    if index > 0 {
                        do { try await Task.sleep(for: headStart * index) }
                        catch { return .failure(ServerProbeFailure(endpoint: endpoint, message: "Abgebrochen")) }
                    }
                    return await probe(endpoint)
                }
            }
            var failures: [ServerProbeFailure] = []
            for await result in group {
                switch result {
                case .success(let winner):
                    group.cancelAll()
                    return ServerRouteReport(winner: winner, failures: failures)
                case .failure(let failure): failures.append(failure)
                }
            }
            return ServerRouteReport(winner: nil, failures: failures)
        }
    }

    // MARK: Live probe

    private static let session: URLSession = {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.waitsForConnectivity = false
        configuration.timeoutIntervalForRequest = 4
        configuration.timeoutIntervalForResource = 5
        return URLSession(configuration: configuration)
    }()

    /// Sent without the token: on a foreign Wi-Fi 192.168.0.12 is somebody else's device.
    static func liveProbe(_ endpoint: ServerEndpoint) async -> Result<ServerProbe, ServerProbeFailure> {
        func failure(_ message: String) -> Result<ServerProbe, ServerProbeFailure> { .failure(ServerProbeFailure(endpoint: endpoint, message: message)) }
        guard let url = endpoint.url(path: "/api/connection-info") else { return failure("Die Adresse ist ungültig.") }
        let started = Date()
        do {
            let (data, response) = try await session.data(from: url)
            let millis = max(1, Int(Date().timeIntervalSince(started) * 1000))
            let status = (response as? HTTPURLResponse)?.statusCode ?? 0
            switch status {
            case 200..<300:
                let body = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] ?? [:]
                guard let probe = ServerProbe.parse(body, endpoint: endpoint, millis: millis) else {
                    return failure("Unter dieser Adresse antwortet ein anderer Dienst.")
                }
                return .success(probe)
            case 401, 403: return .success(ServerProbe(endpoint: endpoint, millis: millis, authRequired: true))
            case 404: return .success(ServerProbe(endpoint: endpoint, millis: millis))   // older server without the route
            default: return failure("Der Server antwortet mit Fehler \(status).")
            }
        } catch { return failure(ServerDiagnostics.message(for: error)) }
    }
}

/// Connection errors in words that say what to do next.
enum ServerDiagnostics {
    static func message(for error: Error) -> String {
        guard let code = (error as? URLError)?.code else { return error.localizedDescription }
        switch code {
        case .timedOut: return "Keine Antwort. Ist der Server eingeschaltet und im selben Netz?"
        case .cannotConnectToHost: return "Das Gerät ist da, aber auf diesem Port läuft kein Dienst."
        case .cannotFindHost, .dnsLookupFailed: return "Der Name wurde nicht gefunden. Ist Tailscale eingeschaltet?"
        case .notConnectedToInternet: return "Kein Netz, oder iPadOS blockiert das lokale Netzwerk (Einstellungen → Apps → NullMini → Lokales Netzwerk)."
        case .networkConnectionLost: return "Die Verbindung wurde unterbrochen."
        case .appTransportSecurityRequiresSecureConnection: return "iPadOS hat die unverschlüsselte Verbindung blockiert."
        case .secureConnectionFailed, .serverCertificateUntrusted, .serverCertificateHasBadDate, .serverCertificateHasUnknownRoot:
            return "HTTPS ist fehlgeschlagen. Ohne `tailscale serve` HTTPS ausschalten."
        default: return error.localizedDescription
        }
    }

    /// Safe to send again on the other route: the server cannot have seen the request (or it only reads).
    static func canRetry(_ error: Error, method: String) -> Bool {
        guard let code = (error as? URLError)?.code else { return false }
        switch code {
        case .cannotConnectToHost, .cannotFindHost, .dnsLookupFailed, .notConnectedToInternet: return true
        case .timedOut, .networkConnectionLost: return method == "GET"
        default: return false
        }
    }
}
