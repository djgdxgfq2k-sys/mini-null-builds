import SwiftUI

/// Finds the server (LAN first, then Tailscale) and says what is wrong when it does not answer. Used by the
/// "Server & Tailscale" row in Settings (status text) and the connection screen itself.
@MainActor final class ServerConnectionModel: ObservableObject {
    struct Online: Equatable {
        var probe: ServerProbe
        var ai: String?
        var route: ServerEndpoint.Route { probe.endpoint.route }
    }
    enum Status: Equatable {
        case unknown, checking
        case online(Online)
        case offline([ServerProbeFailure])
        case rejected(ServerEndpoint)

        var tone: CompanionLinkTone {
            switch self {
            case .unknown: return .idle
            case .checking: return .busy
            case .online: return .ok
            case .offline, .rejected: return .bad
            }
        }

        /// Short form for the Settings row.
        var short: String {
            switch self {
            case .unknown: return "Nicht geprüft"
            case .checking: return "Prüfe …"
            case .online(let online): return "\(online.route.title) · \(online.probe.millis) ms"
            case .offline: return "Nicht erreichbar"
            case .rejected: return "Token abgelehnt"
            }
        }
    }

    @Published var host: String
    @Published var port: String
    @Published var tailscale: String
    @Published var token: String
    @Published var tls: Bool
    @Published private(set) var status: Status = .unknown
    @Published var formError: String?

    init() {
        let primary = AgentSettings.primary()
        host = primary.host; port = String(primary.port); tls = primary.tls
        tailscale = AgentSettings.tailscale()?.display ?? ""
        token = SecureStore.get(AgentSettings.tokenKey)
    }

    var dashboardURL: URL? { CompanionConfig.load().httpURL(path: "/dashboard") }

    /// Validates and stores the fields (addresses in UserDefaults, token in the keychain), then tests the link.
    func saveAndCheck() async {
        guard let typedPort = Int(port.trimmingCharacters(in: .whitespaces)), (1...65535).contains(typedPort) else {
            formError = "Der Port muss zwischen 1 und 65535 liegen (Standard: 8088)."; return
        }
        guard var primary = ServerEndpoint.parse(host, defaultPort: typedPort) else {
            formError = "Bitte nur die Adresse eintragen, z. B. 192.168.0.12."; return
        }
        primary.tls = primary.tls || tls
        let fallback = tailscale.trimmingCharacters(in: .whitespacesAndNewlines)
        if fallback.isEmpty {
            AgentSettings.save(tailscale: nil)
        } else if let typed = ServerEndpoint.parse(fallback) {
            // Unchanged discovered addresses stay automatic, so a new Tailscale IP is still picked up.
            if typed.display != AgentSettings.tailscale()?.display { AgentSettings.save(tailscale: typed) }
        } else {
            formError = "Die Tailscale-Adresse ist ungültig, z. B. 100.x.y.z oder name.ts.net."; return
        }
        formError = nil
        host = primary.host; port = String(primary.port); tls = primary.tls
        AgentSettings.save(primary: primary)
        do { try SecureStore.set(token.trimmingCharacters(in: .whitespacesAndNewlines), key: AgentSettings.tokenKey) }
        catch { formError = error.localizedDescription }
        await check()
    }

    func check() async {
        guard status != .checking else { return }
        status = .checking
        let report = await ServerRouter.shared.test()
        guard var probe = report.winner else { status = .offline(report.failures); return }
        if tailscale.isEmpty { tailscale = AgentSettings.tailscale()?.display ?? "" }
        let config = CompanionConfig.load()
        var ai: String?
        do {
            if probe.checkpoint == nil {
                let info = try await CompanionHTTP.request("/api/connection-info", timeout: 6, config: config)
                probe.checkpoint = info.body["checkpoint"] as? String
            }
            ai = CompanionController.describeAIStatus(try await CompanionHTTP.request("/ai/status", timeout: 6, config: config).body).text
        } catch CompanionHTTP.Failure.status(let code, _) where code == 401 || code == 403 {
            status = .rejected(probe.endpoint); return
        } catch {}   // reachable, but an optional route is missing or slow
        status = .online(Online(probe: probe, ai: ai))
    }

    /// Measures again on the open connection while the screen is visible.
    func refreshLatency() async {
        guard case .online(var online) = status else { return }
        let endpoint = online.probe.endpoint
        let config = CompanionConfig(host: endpoint.host, port: endpoint.port, token: SecureStore.get(AgentSettings.tokenKey), tls: endpoint.tls)
        do {
            let (_, millis) = try await CompanionHTTP.request("/api/connection-info", timeout: 4, config: config)
            guard case .online(let latest) = status, latest.probe.endpoint == endpoint, latest.probe.millis != millis else { return }
            online.probe.millis = max(1, millis)
            status = .online(online)
        } catch is CancellationError {
        } catch where (error as? URLError)?.code == .cancelled {
        } catch CompanionHTTP.Failure.status(_, _) {   // answered, so still reachable
        } catch { await check() }
    }
}

/// Settings → "Server & Tailscale": the one place where the iPad is pointed at the server. Shows the active route,
/// live latency and the handwriting checkpoint, or why neither address answers.
@MainActor struct ServerConnectionSettingsView: View {
    @Environment(\.dismiss) private var dismiss
    @StateObject private var model = ServerConnectionModel()
    /// Set when opened from the live assistant: adds "Teststrich senden" (needs an open page).
    var companion: CompanionController? = nil
    var showBack = false
    var onDismissSheet: (() -> Void)? = nil

    var body: some View {
        GoodnotesModalContainer(title: "Server & Tailscale", showBack: showBack, onBack: { dismiss() },
                                onDone: { (onDismissSheet ?? { dismiss() })() }) {
            statusCard

            GoodnotesGroupedCard {
                GoodnotesActionRow(title: model.status == .checking ? "Verbindung wird getestet …" : "Verbindung testen",
                                   isLoading: model.status == .checking, disabled: model.status == .checking) {
                    Task { await model.saveAndCheck() }
                }
            }
            if let error = model.formError {
                Text(error).font(CompanionStyle.caption).foregroundStyle(CompanionStyle.bad)
                    .frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 20)
            }

            GoodnotesModalSection(header: "Adressen",
                                  footer: "Zu Hause läuft alles über das WLAN, unterwegs automatisch über Tailscale. Die Tailscale-Adresse meldet der Server selbst; du musst sie nur eintragen, wenn sie fehlt.") {
                GoodnotesTextFieldRow(title: "WLAN", placeholder: ServerEndpoint.lanDefault.host, text: $model.host, keyboard: .URL)
                GoodnotesCardDivider()
                GoodnotesTextFieldRow(title: "Port", placeholder: "8088", text: $model.port, keyboard: .numberPad)
                GoodnotesCardDivider()
                GoodnotesTextFieldRow(title: "Tailscale", placeholder: "wird automatisch erkannt", text: $model.tailscale, keyboard: .URL)
            }

            GoodnotesModalSection(header: "Zugang", footer: "Nur nötig, wenn der Server im vertrauten Netz ein Token verlangt (AGENT_TOKEN).") {
                GoodnotesTextFieldRow(title: "Token", placeholder: "optional", text: $model.token, secure: true)
                GoodnotesCardDivider()
                GoodnotesToggleRow(title: "HTTPS (tailscale serve)", isOn: $model.tls)
            }

            if let companion { TestStrokeSection(companion: companion) }

            if case .online = model.status, let url = model.dashboardURL {
                GoodnotesModalSection {
                    Link(destination: url) {
                        GoodnotesNavigationRowLabel(title: "Server-Dashboard öffnen", detail: url.host.map { "\($0)/dashboard" })
                    }
                }
            }
        }
        .task {
            await model.check()
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(3))
                if !Task.isCancelled { await model.refreshLatency() }
            }
        }
    }

    private var statusCard: some View {
        VStack(alignment: .leading, spacing: CompanionStyle.m) {
            HStack(spacing: CompanionStyle.m) {
                CompanionStatusDot(tone: model.status.tone, size: 10)
                Text(headline).accessibilityAddTraits(.isHeader).font(CompanionStyle.title).foregroundStyle(.white)
                Spacer(minLength: 0)
                if case .online(let online) = model.status {
                    Text("\(online.probe.millis) ms").font(CompanionStyle.title.monospacedDigit()).foregroundStyle(.white)
                        .contentTransition(.numericText())
                }
            }
            switch model.status {
            case .unknown, .checking: EmptyView()
            case .online(let online):
                fact("Route", "\(online.route.title) · \(online.probe.endpoint.display)")
                fact("Handschrift", online.probe.checkpoint ?? "unbekannt")
                if let ai = online.ai { fact("KI", ai.replacingOccurrences(of: "KI-Route: ", with: "")) }
            case .offline(let failures):
                ForEach(failures, id: \.endpoint) { failure in
                    fact(failure.endpoint.route.title, "\(failure.endpoint.display)\n\(failure.message)")
                }
                if !failures.contains(where: { $0.endpoint.route == .tailscale }) {
                    fact("Tailscale", "Noch keine Adresse bekannt. Einmal zu Hause verbinden oder unten eintragen.")
                }
            case .rejected(let endpoint):
                fact(endpoint.route.title, "\(endpoint.display) antwortet, lehnt aber das Token ab.")
            }
        }
        .padding(CompanionStyle.l)
        .background(GoodnotesModalTheme.card, in: RoundedRectangle(cornerRadius: GoodnotesModalTheme.cardCornerRadius, style: .continuous))
    }

    private var headline: String {
        switch model.status {
        case .unknown, .checking: return "Verbindung wird geprüft …"
        case .online(let online): return "Verbunden über \(online.route.title)"
        case .offline: return "Server nicht erreichbar"
        case .rejected: return "Token abgelehnt"
        }
    }

    private func fact(_ name: String, _ value: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: CompanionStyle.m) {
            Text(name).font(CompanionStyle.caption).foregroundStyle(CompanionStyle.secondary).frame(width: 92, alignment: .leading)
            Text(value).font(CompanionStyle.caption).foregroundStyle(.white).fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
        .accessibilityElement(children: .combine)
    }
}

/// Diagnostics from the live assistant: health, AI route and a real ink round trip.
private struct TestStrokeSection: View {
    @ObservedObject var companion: CompanionController

    var body: some View {
        GoodnotesModalSection(header: "Test",
                              footer: "Schreibt „Test ✓“ oben auf die Seite. Rückgängig entfernt es.") {
            ForEach(companion.diagnostics) { line in
                HStack(alignment: .top, spacing: CompanionStyle.s) {
                    Image(systemName: line.ok == nil ? "info.circle" : (line.ok == true ? "checkmark.circle.fill" : "xmark.octagon.fill"))
                        .foregroundStyle(line.ok == nil ? CompanionStyle.secondary : (line.ok == true ? CompanionStyle.ok : CompanionStyle.bad))
                    Text(line.text).font(.subheadline).foregroundStyle(.white).fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 0)
                }
                .padding(.horizontal, 18).padding(.vertical, 10)
                GoodnotesCardDivider()
            }
            GoodnotesActionRow(title: companion.diagnosticsRunning ? "Teste …" : "Teststrich senden",
                               isLoading: companion.diagnosticsRunning, disabled: companion.diagnosticsRunning) {
                Task { await companion.runDiagnostics() }
            }
        }
    }
}
