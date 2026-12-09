import SwiftUI

/// Checks whether the server answers over Tailscale (`GET /health`, then `/ai/status`). Used by the
/// "Server & Tailscale" row in Settings (status text) and the connection screen itself.
@MainActor final class ServerConnectionModel: ObservableObject {
    enum Status: Equatable {
        case unknown, checking
        case online(millis: Int, ai: String?)
        case offline(String)

        var tone: CompanionLinkTone {
            switch self {
            case .unknown: return .idle
            case .checking: return .busy
            case .online: return .ok
            case .offline: return .bad
            }
        }

        /// Short form for the Settings row.
        var short: String {
            switch self {
            case .unknown: return "Nicht geprüft"
            case .checking: return "Prüfe …"
            case .online: return "Verbunden"
            case .offline: return "Nicht erreichbar"
            }
        }
    }

    @Published var host: String
    @Published var port: String
    @Published var token: String
    @Published var tls: Bool
    @Published private(set) var status: Status = .unknown
    @Published var formError: String?

    init() {
        let config = CompanionConfig.load()
        host = config.host; port = String(config.port); token = config.token; tls = config.tls
    }

    var config: CompanionConfig { CompanionConfig.load() }
    var address: String { "\(config.host):\(config.port)" }
    var dashboardURL: URL? { config.httpURL(path: "/dashboard") }

    /// Validates and stores the fields (host/port in UserDefaults, token in the keychain), then checks the link.
    func saveAndCheck() async {
        var cleanHost = host.trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: "^(wss?|https?)://", with: "", options: [.regularExpression, .caseInsensitive])
        if cleanHost.hasSuffix("/") { cleanHost.removeLast() }
        // "100.1.2.3:8000" typed into the address field: move the port where it belongs.
        if let colon = cleanHost.lastIndex(of: ":"), cleanHost.filter({ $0 == ":" }).count == 1,
           let typedPort = Int(cleanHost[cleanHost.index(after: colon)...]) {
            port = String(typedPort); cleanHost = String(cleanHost[..<colon])
        }
        guard !cleanHost.isEmpty, !cleanHost.contains("/"), !cleanHost.contains(" "), !cleanHost.contains(":") else {
            formError = "Bitte nur die Adresse eintragen, z. B. 100.95.154.45 oder dell.tail1234.ts.net."; return
        }
        guard let portNumber = Int(port.trimmingCharacters(in: .whitespaces)), (1...65535).contains(portNumber) else {
            formError = "Der Port muss zwischen 1 und 65535 liegen (Standard: 8000)."; return
        }
        formError = nil
        host = cleanHost
        UserDefaults.standard.set(cleanHost, forKey: AgentSettings.hostKey)
        UserDefaults.standard.set(portNumber, forKey: AgentSettings.portKey)
        UserDefaults.standard.set(tls, forKey: CompanionConfig.tlsKey)
        do { try SecureStore.set(token.trimmingCharacters(in: .whitespacesAndNewlines), key: AgentSettings.tokenKey) }
        catch { formError = error.localizedDescription }
        await check()
    }

    func check() async {
        guard status != .checking else { return }
        status = .checking
        do {
            let (_, ms) = try await CompanionHTTP.request("/health", timeout: 6, config: config)
            var ai: String?
            if let result = try? await CompanionHTTP.request("/ai/status", timeout: 6, config: config) {
                ai = CompanionController.describeAIStatus(result.body).text
            }
            status = .online(millis: ms, ai: ai)
        } catch {
            status = .offline(error.localizedDescription)
        }
    }
}

/// Settings → "Server & Tailscale": the one place where the iPad is pointed at the server. Shows a live
/// connection check, the three Tailscale steps, and a link to the server dashboard.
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

            GoodnotesModalSection(header: "Server-Adresse",
                                  footer: "Die Tailscale-IP des Servers (beginnt mit 100.) oder sein MagicDNS-Name. Den Token findest du in der .env des Servers unter AGENT_TOKEN.") {
                GoodnotesTextFieldRow(title: "Adresse", placeholder: "100.x.y.z oder name.ts.net", text: $model.host, keyboard: .URL)
                GoodnotesCardDivider()
                GoodnotesTextFieldRow(title: "Port", placeholder: "8000", text: $model.port, keyboard: .numberPad)
                GoodnotesCardDivider()
                GoodnotesTextFieldRow(title: "Token", placeholder: "AGENT_TOKEN", text: $model.token, secure: true)
                GoodnotesCardDivider()
                GoodnotesToggleRow(title: "HTTPS (tailscale serve)", isOn: $model.tls)
                GoodnotesCardDivider()
                GoodnotesActionRow(title: model.status == .checking ? "Prüfe …" : "Speichern und testen",
                                   isLoading: model.status == .checking, disabled: model.status == .checking) {
                    Task { await model.saveAndCheck() }
                }
            }
            if let error = model.formError {
                Text(error).font(CompanionStyle.caption).foregroundStyle(CompanionStyle.bad)
                    .frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 20)
            }

            if let companion { TestStrokeSection(companion: companion) }

            GoodnotesModalSection(header: "So verbindest du Tailscale") {
                step(1, "Tailscale-App auf dem iPad öffnen, anmelden und den Schalter einschalten (VPN aktiv).")
                GoodnotesCardDivider()
                step(2, "Auf dem Server dasselbe Tailscale-Konto verwenden. Die Adresse zeigt `tailscale ip -4` oder die Tailscale-App unter „Dieses Gerät“.")
                GoodnotesCardDivider()
                step(3, "Adresse und Token oben eintragen und „Speichern und testen“ tippen. Der Punkt wird grün, wenn der Server antwortet.")
            }

            if let url = model.dashboardURL {
                GoodnotesModalSection(footer: "Öffnet sich nur, wenn dieses Gerät im Tailnet ist. Fragt einmal nach dem Token.") {
                    Link(destination: url) {
                        GoodnotesNavigationRowLabel(title: "Server-Dashboard öffnen", detail: url.host.map { "\($0)/dashboard" })
                    }
                }
            }
        }
        .task { await model.check() }
    }

    private var statusCard: some View {
        HStack(alignment: .top, spacing: CompanionStyle.m) {
            CompanionStatusDot(tone: model.status.tone, size: 12).padding(.top, 5)
            VStack(alignment: .leading, spacing: CompanionStyle.xs) {
                Text(headline).accessibilityAddTraits(.isHeader).font(CompanionStyle.title).foregroundStyle(.white)
                Text(detail).font(CompanionStyle.caption).foregroundStyle(CompanionStyle.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
            Button { Task { await model.check() } } label: {
                Image(systemName: "arrow.clockwise").font(.body.weight(.semibold))
                    .frame(width: 40, height: 40).background(CompanionStyle.raised, in: Circle())
                    .frame(width: 44, height: 44).contentShape(Rectangle())
            }
            .buttonStyle(.plain).foregroundStyle(.white).disabled(model.status == .checking)
            .accessibilityLabel("Verbindung erneut prüfen")
        }
        .padding(CompanionStyle.l)
        .background(GoodnotesModalTheme.card, in: RoundedRectangle(cornerRadius: GoodnotesModalTheme.cardCornerRadius, style: .continuous))
    }

    private var headline: String {
        switch model.status {
        case .unknown, .checking: return "Verbindung wird geprüft …"
        case .online(let ms, _): return "Verbunden · \(ms) ms"
        case .offline: return "Server nicht erreichbar"
        }
    }

    private var detail: String {
        switch model.status {
        case .unknown, .checking: return model.address
        case .online(_, let ai): return [model.address + " über Tailscale", ai].compactMap { $0 }.joined(separator: "\n")
        case .offline(let message): return "\(model.address): \(message)\nIst Tailscale auf dem iPad eingeschaltet und läuft der Server?"
        }
    }

    private func step(_ number: Int, _ text: String) -> some View {
        HStack(alignment: .top, spacing: CompanionStyle.m) {
            Text("\(number)").font(.footnote.weight(.bold)).foregroundStyle(.white)
                .frame(width: 24, height: 24).background(CompanionStyle.accent, in: Circle())
                .accessibilityLabel("Schritt \(number)")
            Text(LocalizedStringKey(text)).font(.subheadline).foregroundStyle(.white).fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 18).padding(.vertical, 14)
        .accessibilityElement(children: .combine)
    }
}

/// Diagnostics from the live assistant: health, AI route and a real ink round trip.
private struct TestStrokeSection: View {
    @ObservedObject var companion: CompanionController

    var body: some View {
        GoodnotesModalSection(header: "Ende-zu-Ende-Test",
                              footer: "Schreibt ein kleines „Test ✓“ oben auf die aktuelle Seite. Einmal Rückgängig entfernt es wieder.") {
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
