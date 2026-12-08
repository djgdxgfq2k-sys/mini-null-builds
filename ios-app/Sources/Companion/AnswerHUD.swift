import SwiftUI

/// Floating answer HUD: live transcript snippet, the answer, a one-line "why", connection status and two
/// buttons. Draggable, collapsible, and only the card itself takes touches (Pencil strokes pass through everywhere else).
@MainActor struct AnswerHUD: View {
    @ObservedObject var controller: CompanionController
    var onClose: () -> Void
    @AppStorage("nullmini.companion.hud.collapsed") private var collapsed = false
    @State private var center: CGPoint?
    @GestureState private var drag: CGSize = .zero
    @AppStorage("nullmini.companion.hud.diagnostics") private var showDiagnostics = false
    @State private var showCalibration = false
    @State private var showQuickSettings = false
    @State private var showSprint = false
    @State private var showDiagramPrompt = false
    @State private var diagramPrompt = ""
    @State private var exportFile: ExportFile?
    @AppStorage("nullmini.sprint.subject") private var subject = ""

    private struct ExportFile: Identifiable { let url: URL; var id: URL { url } }

    private let cardWidth: CGFloat = 320
    private let margin: CGFloat = 12

    var body: some View {
        GeometryReader { geo in
            let size = collapsed ? CGSize(width: 150, height: 44) : CGSize(width: cardWidth, height: 10)
            let base = center ?? CGPoint(x: geo.size.width - size.width / 2 - margin - 8, y: 110)
            card
                .frame(width: collapsed ? 150 : cardWidth)
                .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: collapsed ? 22 : 18))
                .overlay { RoundedRectangle(cornerRadius: collapsed ? 22 : 18).stroke(.white.opacity(0.12)) }
                // The drag gesture sits on the card BEFORE .position, so only the card (not the full-size
                // container) takes touches and Pencil strokes everywhere else reach the canvas.
                .gesture(DragGesture(coordinateSpace: .named("hud"))
                    .updating($drag) { value, state, _ in state = value.translation }
                    .onEnded { value in center = clamped(CGPoint(x: base.x + value.translation.width, y: base.y + value.translation.height), in: geo.size, card: size) })
                .shadow(color: .black.opacity(0.35), radius: 12, y: 4)
                .position(clamped(CGPoint(x: base.x + drag.width, y: base.y + drag.height), in: geo.size, card: size))
        }
        .coordinateSpace(name: "hud")
        .animation(.easeInOut(duration: 0.18), value: collapsed)
        .fullScreenCover(isPresented: $showCalibration) { HandwritingCalibrationView { showCalibration = false } }
        .sheet(isPresented: $showQuickSettings) { QuickControlsSettingsView(quick: controller.quick) { showQuickSettings = false } }
        .fullScreenCover(isPresented: $showSprint) { ExamSprintView(controller: controller) { showSprint = false } }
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

    private var collapsedCard: some View {
        HStack(spacing: 8) {
            statusDot
            Text(controller.answer.isEmpty ? (controller.listening ? "Hört zu" : "Assistent") : controller.answer)
                .font(.system(size: 13, weight: .medium)).lineLimit(1).foregroundStyle(.white)
            Spacer(minLength: 0)
            OfflineQueueBadge(offline: controller.offline, compact: true)
            Image(systemName: "chevron.down").font(.system(size: 11, weight: .semibold)).foregroundStyle(.secondary)
        }
        .padding(.horizontal, 14).frame(height: 44).contentShape(Rectangle())
        .onTapGesture { collapsed = false }
    }

    private var expandedCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                statusDot
                Text(statusText).font(.system(size: 12, weight: .semibold)).foregroundStyle(.secondary).lineLimit(1)
                Spacer()
                SubjectPresetPicker { controller.applyStudyContext() }
                Button { collapsed = true } label: { Image(systemName: "chevron.up") }.accessibilityLabel("Einklappen")
                Button(action: onClose) { Image(systemName: "xmark") }.accessibilityLabel("Schließen")
            }
            .font(.system(size: 13, weight: .semibold)).foregroundStyle(.secondary)

            OfflineQueueBadge(offline: controller.offline)

            if let offer = controller.solveOffer {
                VStack(alignment: .leading, spacing: 8) {
                    Text("Gescannte Seite vom Server lösen lassen?").font(.system(size: 14, weight: .semibold))
                    Text("Das Seitenbild wird über Tailscale an deinen Server gesendet.").font(.system(size: 12)).foregroundStyle(.secondary)
                    HStack {
                        Button("Lösen") { controller.acceptOffer() }.buttonStyle(.borderedProminent)
                        Button("Nein") { controller.declineOffer() }.buttonStyle(.bordered)
                    }
                }
                .id(offer.pageIndex)
            }

            if !controller.transcript.isEmpty {
                Text(controller.transcript).font(.system(size: 12)).foregroundStyle(.secondary).lineLimit(2)
            }
            if !controller.question.isEmpty {
                Label(controller.question, systemImage: "questionmark.bubble").font(.system(size: 13, weight: .medium)).lineLimit(3)
            }
            if !controller.answer.isEmpty {
                Text(controller.answer).font(.system(size: 17, weight: .semibold)).foregroundStyle(.white)
                    .fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
            }
            if !controller.explanation.isEmpty {
                HStack(alignment: .top, spacing: 6) {
                    Text("Warum:").font(.system(size: 12, weight: .bold))
                    Text(controller.explanation).font(.system(size: 12))
                }.foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            if !controller.busyMessage.isEmpty {
                HStack(spacing: 6) { ProgressView().controlSize(.small); Text(controller.busyMessage).font(.system(size: 12)) }
            }
            if !controller.statusMessage.isEmpty {
                Text(controller.statusMessage).font(.system(size: 12)).foregroundStyle(.orange)
            }
            if showDiagnostics { diagnosticsSection }

            HStack(spacing: 8) {
                Button { controller.setListening(!controller.listening) } label: {
                    Image(systemName: controller.listening ? "mic.fill" : "mic.slash").frame(width: 34, height: 34)
                }
                .buttonStyle(.bordered).tint(controller.listening ? .green : .gray).accessibilityLabel(controller.listening ? "Zuhören beenden" : "Zuhören starten")
                Button { controller.answerLastQuestion() } label: { Label("Letzte Frage", systemImage: "bolt.fill").font(.system(size: 13, weight: .semibold)) }
                    .buttonStyle(.borderedProminent)
                Button { showSprint = true } label: { Image(systemName: "graduationcap.fill").frame(width: 34, height: 34) }
                    .buttonStyle(.bordered).accessibilityLabel("Exam Sprint")
                Spacer(minLength: 0)
                Menu {
                    Button("Antwort auf Seite schreiben", systemImage: "pencil.line") { controller.writeAnswerOnPage() }.disabled(controller.answer.isEmpty)
                    Button("Diese Seite lösen", systemImage: "wand.and.stars") { controller.solveCurrentPage() }
                    Button("Diagramm zeichnen …", systemImage: "chart.xyaxis.line") { diagramPrompt = ""; showDiagramPrompt = true }
                    if controller.inkJobRunning { Button("Schreiben abbrechen", systemImage: "stop.circle", role: .destructive) { controller.cancelInkJob() } }
                    Divider()
                    Button("Zen-Modus", systemImage: "eye.slash") { controller.setZen(true) }
                    Button("Gesten & Zen-Modus …", systemImage: "hand.tap") { showQuickSettings = true }
                    Button("Mit Obsidian synchronisieren", systemImage: "arrow.triangle.2.circlepath") { controller.syncObsidian(subject: subject) }
                    Toggle(isOn: Binding(get: { controller.obsidianAuto }, set: { controller.setObsidianAuto($0) })) {
                        Label("Obsidian Auto-Sync", systemImage: "bolt.horizontal.circle")
                    }
                    Button("Als .goodnotes exportieren", systemImage: "square.and.arrow.up") {
                        Task {
                            let title = "Mini-Null " + Date().formatted(date: .numeric, time: .omitted)
                            if let url = await controller.exportGoodnotes(title: title) { exportFile = ExportFile(url: url) }
                        }
                    }
                    Divider()
                    Button("Handschrift kalibrieren", systemImage: "signature") { showCalibration = true }
                    Button(showDiagnostics ? "Diagnose ausblenden" : "Diagnose anzeigen", systemImage: "stethoscope") { showDiagnostics.toggle() }
                } label: { Image(systemName: "ellipsis.circle").font(.system(size: 20)).frame(width: 34, height: 34) }
            }
        }
        .padding(14)
        .foregroundStyle(.white)
    }

    /// Status strip + "Test connection & send test stroke" for checking the setup on the real iPad.
    private var diagnosticsSection: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(controller.statusStrip).font(.system(size: 11, design: .monospaced)).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            ForEach(controller.diagnostics) { line in
                HStack(alignment: .top, spacing: 6) {
                    Image(systemName: line.ok == nil ? "info.circle" : (line.ok == true ? "checkmark.circle.fill" : "xmark.octagon.fill"))
                        .foregroundStyle(line.ok == nil ? Color.secondary : (line.ok == true ? Color.green : Color.red))
                    Text(line.text).fixedSize(horizontal: false, vertical: true)
                }
                .font(.system(size: 11))
            }
            Button {
                Task { await controller.runDiagnostics() }
            } label: {
                Label(controller.diagnosticsRunning ? "Teste …" : "Verbindung testen & Teststrich senden", systemImage: "antenna.radiowaves.left.and.right")
                    .font(.system(size: 12, weight: .semibold))
            }
            .buttonStyle(.bordered).disabled(controller.diagnosticsRunning)
        }
        .padding(8)
        .background(.black.opacity(0.18), in: RoundedRectangle(cornerRadius: 10))
    }

    private var statusDot: some View { Circle().fill(statusColor).frame(width: 9, height: 9) }

    private var statusColor: Color {
        switch controller.link {
        case .online: return controller.listening ? .green : .blue
        case .connecting, .reconnecting: return .orange
        case .off: return .gray
        case .failed: return .red
        }
    }

    private var statusText: String {
        switch controller.link {
        case .off: return "Nicht verbunden"
        case .connecting: return "Verbinde …"
        case .reconnecting: return controller.bufferedSeconds > 0.5 ? "Getrennt · \(Int(controller.bufferedSeconds)) s gepuffert" : "Getrennt · verbinde neu"
        case .online: return controller.listening ? "Hört zu" : "Verbunden"
        case .failed(let message): return message
        }
    }
}
