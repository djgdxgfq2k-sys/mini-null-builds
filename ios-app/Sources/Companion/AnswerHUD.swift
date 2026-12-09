import SwiftUI

/// Floating answer HUD: live transcript snippet, the answer, a one-line "why", connection status and two
/// buttons. Draggable, collapsible, and only the card itself takes touches (Pencil strokes pass through everywhere else).
@MainActor struct AnswerHUD: View {
    @ObservedObject var controller: CompanionController
    var onClose: () -> Void
    @AppStorage("nullmini.companion.hud.collapsed") private var collapsed = false
    @State private var center: CGPoint?
    @GestureState private var drag: CGSize = .zero
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var showCalibration = false
    @State private var showQuickSettings = false
    @State private var showSprint = false
    @State private var showConnection = false
    @State private var showDiagramPrompt = false
    @State private var diagramPrompt = ""
    @State private var exportFile: ExportFile?
    @AppStorage("nullmini.sprint.subject") private var subject = ""
    @AppStorage(StudyContextDefaults.subjectKey) private var subjectRaw = SubjectPreset.general.rawValue

    private struct ExportFile: Identifiable { let url: URL; var id: URL { url } }

    @Environment(\.dynamicTypeSize) private var typeSize
    /// Wider with large accessibility text sizes, never wider than the screen.
    private var cardWidth: CGFloat { typeSize.isAccessibilitySize ? 440 : CompanionStyle.hudWidth }
    private let margin: CGFloat = 12

    var body: some View {
        GeometryReader { geo in
            let width = min(collapsed ? 220 : cardWidth, geo.size.width - 2 * margin)
            let size = collapsed ? CGSize(width: width, height: 44) : CGSize(width: width, height: 10)
            let base = center ?? CGPoint(x: geo.size.width - size.width / 2 - margin - 8, y: 110)
            card
                .frame(width: width)
                .companionCard(radius: collapsed ? 22 : CompanionStyle.cardRadius)
                // The drag gesture sits on the card BEFORE .position, so only the card (not the full-size
                // container) takes touches and Pencil strokes everywhere else reach the canvas.
                .gesture(DragGesture(coordinateSpace: .named("hud"))
                    .updating($drag) { value, state, _ in state = value.translation }
                    .onEnded { value in center = clamped(CGPoint(x: base.x + value.translation.width, y: base.y + value.translation.height), in: geo.size, card: size) })
                .position(clamped(CGPoint(x: base.x + drag.width, y: base.y + drag.height), in: geo.size, card: size))
        }
        .coordinateSpace(name: "hud")
        .animation(reduceMotion ? nil : .easeInOut(duration: 0.18), value: collapsed)
        // VoiceOver: say new answers and connection changes out loud.
        .onChange(of: controller.answer) { _, answer in if !answer.isEmpty { AccessibilityNotification.Announcement(answer).post() } }
        .onChange(of: tone) { _, _ in AccessibilityNotification.Announcement(statusText).post() }
        .accessibilityAction(named: "Position zurücksetzen") { center = nil }
        .fullScreenCover(isPresented: $showCalibration) { HandwritingCalibrationView { showCalibration = false } }
        .sheet(isPresented: $showQuickSettings) { QuickControlsSettingsView(quick: controller.quick) { showQuickSettings = false }.presentationBackground(GoodnotesModalTheme.background) }
        .fullScreenCover(isPresented: $showSprint) { ExamSprintView(controller: controller) { showSprint = false } }
        .sheet(isPresented: $showConnection, onDismiss: reconnectIfNeeded) { ServerConnectionSettingsView(companion: controller).presentationBackground(GoodnotesModalTheme.background) }
        .sheet(item: $exportFile) { file in ShareView(url: file.url) { exportFile = nil } }
        .alert("Diagramm zeichnen", isPresented: $showDiagramPrompt) {
            TextField("z.B. f(x)=x² mit Tangente bei x=1", text: $diagramPrompt)
            Button("Zeichnen") { controller.drawDiagram(prompt: diagramPrompt) }
            Button("Abbrechen", role: .cancel) {}
        } message: {
            Text("Graph, Kräfte, Schaltkreis, Welle, Linse, Ablauf oder beschriftete Skizze. Wird an eine freie Stelle der Seite gezeichnet.")
        }
        .task { await controller.refreshObsidian() }
    }

    private func clamped(_ p: CGPoint, in bounds: CGSize, card: CGSize) -> CGPoint {
        let halfW = card.width / 2 + margin, halfH = max(card.height, 44) / 2 + margin
        return CGPoint(x: min(max(p.x, halfW), max(halfW, bounds.width - halfW)), y: min(max(p.y, halfH), max(halfH, bounds.height - halfH)))
    }

    @ViewBuilder private var card: some View {
        if collapsed { collapsedCard } else { expandedCard }
    }

    /// Collapsed: one pill with the status dot and the latest answer.
    private var collapsedCard: some View {
        HStack(spacing: CompanionStyle.s) {
            Button { collapsed = false } label: {
                HStack(spacing: CompanionStyle.s) {
                    CompanionStatusDot(tone: tone)
                    Text(controller.answer.isEmpty ? statusText : controller.answer)
                        .font(CompanionStyle.label).lineLimit(1).foregroundStyle(.white)
                    Spacer(minLength: 0)
                    Image(systemName: "chevron.down").font(.caption.weight(.bold)).foregroundStyle(CompanionStyle.secondary)
                }
                .frame(minHeight: 44).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Assistent")
            .accessibilityValue(controller.answer.isEmpty ? statusText : controller.answer)
            .accessibilityHint("Zum Aufklappen tippen")
            OfflineQueueBadge(offline: controller.offline, compact: true)
        }
        .padding(.horizontal, CompanionStyle.l)
    }

    /// Expanded: status line, the answer, and three controls (mic, answer, more). Everything else is in "Mehr".
    private var expandedCard: some View {
        VStack(alignment: .leading, spacing: CompanionStyle.m) {
            header
            if let offer = controller.solveOffer { solveOfferCard.id(offer.pageIndex) }
            content
            footer
        }
        .padding(CompanionStyle.l)
        .foregroundStyle(.white)
    }

    private var header: some View {
        HStack(spacing: CompanionStyle.s) {
            CompanionStatusDot(tone: tone)
            Text(statusText).font(CompanionStyle.label).foregroundStyle(CompanionStyle.secondary).lineLimit(1)
            if needsSetup {
                Button("Einrichten") { showConnection = true }
                    .font(CompanionStyle.label).foregroundStyle(CompanionStyle.accent).buttonStyle(.plain)
                    .frame(minHeight: 44).contentShape(Rectangle())
            }
            OfflineQueueBadge(offline: controller.offline, compact: true)
            Spacer(minLength: 0)
            Button { collapsed = true } label: { Image(systemName: "chevron.up").frame(width: 44, height: 44).contentShape(Rectangle()) }
                .buttonStyle(.plain).accessibilityLabel("Einklappen")
            Button(action: onClose) { Image(systemName: "xmark").frame(width: 44, height: 44).contentShape(Rectangle()) }
                .buttonStyle(.plain).accessibilityLabel("Fertig")
                .padding(.trailing, -10)
        }
        .font(.subheadline.weight(.semibold)).foregroundStyle(CompanionStyle.secondary)
        .padding(.vertical, -6)
    }

    @ViewBuilder private var content: some View {
        let empty = controller.answer.isEmpty && controller.question.isEmpty && controller.transcript.isEmpty
        if empty && controller.busyMessage.isEmpty {
            Text(controller.listening ? "Ich höre zu. Fragen aus der Stunde werden hier beantwortet."
                                      : "Tippe auf das Mikrofon, damit ich zuhöre, oder auf „Antworten“ für die letzte Frage.")
                .font(CompanionStyle.body).foregroundStyle(CompanionStyle.secondary).fixedSize(horizontal: false, vertical: true)
        }
        if !controller.question.isEmpty {
            Text(controller.question).font(CompanionStyle.label).foregroundStyle(CompanionStyle.secondary).lineLimit(3)
        } else if !controller.transcript.isEmpty {
            Text(controller.transcript).font(CompanionStyle.caption).foregroundStyle(CompanionStyle.secondary).lineLimit(2)
        }
        if !controller.answer.isEmpty {
            Text(controller.answer).font(CompanionStyle.answer)
                .fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
        }
        if !controller.explanation.isEmpty {
            Text(controller.explanation).font(CompanionStyle.caption).foregroundStyle(CompanionStyle.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        if !controller.busyMessage.isEmpty {
            HStack(spacing: CompanionStyle.s) { ProgressView().controlSize(.small); Text(controller.busyMessage).font(CompanionStyle.caption) }
        }
        if !controller.statusMessage.isEmpty {
            Text(controller.statusMessage).font(CompanionStyle.caption).foregroundStyle(CompanionStyle.warn).lineLimit(2)
        }
    }

    private var solveOfferCard: some View {
        VStack(alignment: .leading, spacing: CompanionStyle.s) {
            Text("Gescannte Seite lösen lassen?").font(CompanionStyle.label)
            Text("Das Seitenbild geht über Tailscale an deinen Server.").font(CompanionStyle.caption).foregroundStyle(CompanionStyle.secondary)
            HStack(spacing: CompanionStyle.s) {
                Button("Lösen") { controller.acceptOffer() }.buttonStyle(.borderedProminent)
                Button("Nein") { controller.declineOffer() }.buttonStyle(.bordered).tint(.gray)
            }
            .controlSize(.small)
        }
        .padding(CompanionStyle.m)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(CompanionStyle.raised, in: RoundedRectangle(cornerRadius: CompanionStyle.controlRadius, style: .continuous))
    }

    private var footer: some View {
        HStack(spacing: CompanionStyle.s) {
            CompanionIconButton(symbol: controller.listening ? "mic.fill" : "mic.slash",
                                label: controller.listening ? "Zuhören beenden" : "Zuhören starten",
                                tint: controller.listening ? CompanionStyle.ok : .white, filled: controller.listening) {
                controller.setListening(!controller.listening)
            }
            Button { controller.answerLastQuestion() } label: {
                Label("Antworten", systemImage: "bolt.fill").font(CompanionStyle.label)
                    .frame(maxWidth: .infinity).frame(height: CompanionStyle.controlHeight)
                    .background(CompanionStyle.accent, in: Capsule())
                    .foregroundStyle(.white)
            }
            .buttonStyle(.plain)
            .accessibilityHint("Beantwortet die letzte Frage aus der Stunde")
            moreMenu
        }
    }

    /// Every secondary action, grouped. Nothing here needs to be visible all the time.
    private var moreMenu: some View {
        Menu {
            Section("Auf die Seite") {
                Button("Antwort auf Seite schreiben", systemImage: "pencil.line") { controller.writeAnswerOnPage() }.disabled(controller.answer.isEmpty)
                Button("Diese Seite lösen", systemImage: "wand.and.stars") { controller.solveCurrentPage() }
                Button("Mehrere Seiten lösen …", systemImage: "square.stack.3d.up") { controller.requestedPanel = .batch }
                Button("Diagramm zeichnen …", systemImage: "chart.xyaxis.line") { diagramPrompt = ""; showDiagramPrompt = true }
                if controller.inkJobRunning { Button("Schreiben abbrechen", systemImage: "stop.circle", role: .destructive) { controller.cancelInkJob() } }
            }
            Section("Lernen") {
                Button("Exam Sprint", systemImage: "graduationcap") { showSprint = true }
                Button("Vorlesung & Momente", systemImage: "waveform") { controller.requestedPanel = .lecture }
                SubjectPresetMenu { controller.applyStudyContext() }
            }
            Menu {
                Button("Mit Obsidian synchronisieren", systemImage: "arrow.triangle.2.circlepath") { controller.syncObsidian(subject: subject) }
                Toggle(isOn: Binding(get: { controller.obsidianAuto }, set: { controller.setObsidianAuto($0) })) {
                    Label("Obsidian automatisch", systemImage: "bolt.horizontal.circle")
                }
                Button("Als .goodnotes exportieren", systemImage: "square.and.arrow.up") {
                    Task {
                        let title = "Mini-Null " + Date().formatted(date: .numeric, time: .omitted)
                        if let url = await controller.exportGoodnotes(title: title) { exportFile = ExportFile(url: url) }
                    }
                }
            } label: { Label("Teilen & Sync", systemImage: "square.and.arrow.up.on.square") }
            Section {
                Button("Zen-Modus", systemImage: "eye.slash") { controller.setZen(true) }
                Menu {
                    Button("Server & Tailscale …", systemImage: "network") { showConnection = true }
                    Button("Gesten & Zen-Modus …", systemImage: "hand.tap") { showQuickSettings = true }
                    Button("Smart-Scan …", systemImage: "doc.viewfinder") { controller.requestedPanel = .scan }
                    Button("Handschrift kalibrieren …", systemImage: "signature") { showCalibration = true }
                } label: { Label("Einstellungen", systemImage: "gearshape") }
            }
        } label: {
            Image(systemName: "ellipsis").font(.body.weight(.bold)).foregroundStyle(.white)
                .frame(width: CompanionStyle.controlHeight, height: CompanionStyle.controlHeight)
                .background(CompanionStyle.raised, in: Circle())
                .frame(width: 44, height: 44).contentShape(Rectangle())
        }
        .accessibilityLabel("Mehr")
    }

    /// After fixing the address in "Server & Tailscale", reconnect right away instead of waiting for the backoff.
    private func reconnectIfNeeded() {
        guard case .failed = controller.link, controller.listening else { return }
        controller.setListening(false); controller.setListening(true)
    }

    private var needsSetup: Bool {
        if case .failed = controller.link { return true }
        return UserDefaults.standard.string(forKey: AgentSettings.hostKey) == nil
    }

    private var tone: CompanionLinkTone {
        switch controller.link {
        case .online: return controller.listening ? .ok : .busy
        case .connecting, .reconnecting: return .warn
        case .off: return .idle
        case .failed: return .bad
        }
    }

    private var statusText: String {
        let preset = SubjectPreset(rawValue: subjectRaw) ?? .general
        let suffix = preset == .general ? "" : " · \(preset.title)"
        switch controller.link {
        case .off: return "Bereit" + suffix
        case .connecting: return "Verbinde …"
        case .reconnecting: return controller.bufferedSeconds > 0.5 ? "Getrennt · \(Int(controller.bufferedSeconds)) s gepuffert" : "Getrennt · verbinde neu"
        case .online: return (controller.listening ? "Hört zu" : "Verbunden") + suffix
        case .failed(let message): return message.isEmpty ? "Server nicht erreichbar" : message
        }
    }
}
