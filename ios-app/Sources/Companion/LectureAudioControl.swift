import SwiftUI

/// The one lecture control in the toolbar: tap starts or stops listening, holding opens every other action.
/// While it listens it wears the selected-tool look; there is no floating bar.
@MainActor struct LectureAudioButton: View {
    let companion: CompanionController
    let openRecordings: () -> Void
    /// Closes the editor's popovers first; UIKit cannot present a sheet on top of one.
    var afterPopovers: (@escaping () -> Void) -> Void = { $0() }

    var body: some View {
        let status = companion.indicator.snapshot
        Menu {
            LectureMenuItems(controller: companion, openRecordings: openRecordings, afterPopovers: afterPopovers)
        } label: {
            OriginalIcon(name: "mediaAndDevices/microphone-01", size: 24)
                .foregroundStyle(status.listening ? EditorColors.selectedInk : Color.white)
                .frame(width: 36, height: 36)
                .background(status.listening ? EditorColors.selectedPill : Color.clear, in: RoundedRectangle(cornerRadius: 11, style: .continuous))
                .frame(width: 40, height: 44)
        } primaryAction: {
            afterPopovers { companion.setListening(!status.listening) }
        }
        .menuStyle(.button)
        .buttonStyle(ToolbarPressStyle())
        .accessibilityLabel("Vorlesung")
        .accessibilityValue(status.label)
        .accessibilityHint(status.listening ? "Tippen beendet das Zuhören, halten zeigt mehr" : "Tippen startet das Zuhören, halten zeigt mehr")
    }
}

@MainActor struct LectureMenuItems: View {
    @ObservedObject var controller: CompanionController
    let openRecordings: () -> Void
    var afterPopovers: (@escaping () -> Void) -> Void = { $0() }

    var body: some View {
        Section(controller.statusMessage.isEmpty ? controller.indicator.snapshot.label : controller.statusMessage) {
            Button("Frage jetzt beantworten", systemImage: "bolt") { controller.answerLastQuestion() }
            Button("Vorlesung", systemImage: "waveform") { afterPopovers { controller.requestedPanel = .lecture } }
            Button("Audioaufnahmen", systemImage: "mic") { afterPopovers(openRecordings) }
            if controller.offline.stats.total > 0 {
                Button("Jetzt senden (\(controller.offline.stats.total) wartet)", systemImage: "tray.and.arrow.up") { controller.offline.retryNow() }
            }
        }
        Section("Auf die Seite") {
            Button("Letzte Antwort schreiben", systemImage: "pencil.line") { controller.writeAnswerOnPage() }.disabled(controller.answer.isEmpty)
            Button("Antwortfelder prüfen …", systemImage: "rectangle.dashed") { afterPopovers { controller.reviewWorksheet() } }.disabled(controller.inkJobRunning)
            Button("Diese Seite lösen", systemImage: "wand.and.stars") { controller.solveCurrentPage() }
            Button("Mehrere Seiten lösen …", systemImage: "square.stack.3d.up") { afterPopovers { controller.requestedPanel = .batch } }
            Button("Diagramm zeichnen …", systemImage: "chart.xyaxis.line") { afterPopovers { controller.askingForDiagram = true } }
            if controller.inkJobRunning { Button("Schreiben abbrechen", systemImage: "stop.circle", role: .destructive) { controller.cancelInkJob() } }
            if !controller.explanation.isEmpty { Button("Erklärung anzeigen", systemImage: "text.bubble") { afterPopovers { controller.showingExplanation = true } } }
        }
        Section {
            Button("Exam Sprint", systemImage: "graduationcap") { afterPopovers { controller.destination = .sprint } }
            SubjectPresetMenu {
                controller.applyStudyContext()
                controller.sendPageContext()
            }
            Menu {
                Button("Mit Obsidian synchronisieren", systemImage: "arrow.triangle.2.circlepath") {
                    controller.syncObsidian(subject: UserDefaults.standard.string(forKey: "nullmini.sprint.subject") ?? "")
                }
                Toggle(isOn: Binding(get: { controller.obsidianAuto }, set: { controller.setObsidianAuto($0) })) {
                    Label("Obsidian automatisch", systemImage: "bolt.horizontal.circle")
                }
                Button("Als .goodnotes exportieren", systemImage: "square.and.arrow.up") {
                    Task {
                        let title = "Mini-Null " + Date().formatted(date: .numeric, time: .omitted)
                        if let url = await controller.exportGoodnotes(title: title) { afterPopovers { controller.destination = .share(url) } }
                    }
                }
            } label: { Label("Teilen & Sync", systemImage: "square.and.arrow.up.on.square") }
        }
        Section {
            Menu {
                Button("Server & Tailscale", systemImage: "network") { afterPopovers { controller.destination = .connection } }
                Button("Gesten & Zen", systemImage: "hand.tap") { afterPopovers { controller.destination = .gestures } }
                Button("Smart-Scan", systemImage: "doc.viewfinder") { afterPopovers { controller.requestedPanel = .scan } }
                Button("Zen-Modus", systemImage: "eye.slash") { controller.setZen(true) }
            } label: { Label("Einstellungen", systemImage: "gearshape") }
        }
    }
}

enum CompanionDestination: Identifiable, Equatable {
    case connection, gestures, sprint, share(URL)
    var id: String {
        switch self {
        case .connection: return "connection"
        case .gestures: return "gestures"
        case .sprint: return "sprint"
        case .share(let url): return url.absoluteString
        }
    }
}

/// Presents what the lecture menu opens. An empty view of its own, so nothing here re-renders the editor.
@MainActor struct CompanionPresenter: View {
    @ObservedObject var controller: CompanionController
    @State private var diagramPrompt = ""

    var body: some View {
        Color.clear
            .sheet(item: $controller.worksheetReview) { review in
                WorksheetReviewView(review: review, submit: controller.solveReviewed)
            }
            .sheet(item: sheet, onDismiss: reconnectIfNeeded) { destination in
                switch destination {
                case .connection: ServerConnectionSettingsView(companion: controller).presentationBackground(GoodnotesModalTheme.background)
                case .gestures: QuickControlsSettingsView(quick: controller.quick) { controller.destination = nil }.presentationBackground(GoodnotesModalTheme.background)
                case .share(let url): ShareView(url: url) { controller.destination = nil }
                case .sprint: EmptyView()
                }
            }
            .fullScreenCover(isPresented: Binding(get: { controller.destination == .sprint }, set: { if !$0 { controller.destination = nil } })) {
                ExamSprintView(controller: controller) { controller.destination = nil }
            }
            .alert("Diagramm zeichnen", isPresented: $controller.askingForDiagram) {
                TextField("z. B. f(x)=x² mit Tangente bei x=1", text: $diagramPrompt)
                Button("Zeichnen") { controller.drawDiagram(prompt: diagramPrompt); diagramPrompt = "" }
                Button("Abbrechen", role: .cancel) {}
            } message: {
                Text("Graph, Kräfte, Schaltkreis, Welle, Linse, Ablauf oder beschriftete Skizze. Wird an eine freie Stelle der Seite gezeichnet.")
            }
            .alert("Erklärung", isPresented: $controller.showingExplanation) {
                Button("OK", role: .cancel) {}
            } message: { Text(controller.explanation) }
            .alert("Gescannte Seite lösen?", isPresented: Binding(get: { controller.solveOffer != nil }, set: { if !$0 { controller.declineOffer() } })) {
                Button("Lösen") { controller.acceptOffer() }
                Button("Nein", role: .cancel) { controller.declineOffer() }
            }
            .allowsHitTesting(false).accessibilityHidden(true)
    }

    private var sheet: Binding<CompanionDestination?> {
        Binding(get: { controller.destination == .sprint ? nil : controller.destination }, set: { if $0 == nil { controller.destination = nil } })
    }

    /// After fixing the address, reconnect right away instead of waiting for the backoff.
    private func reconnectIfNeeded() {
        guard case .failed = controller.link, controller.listening else { return }
        controller.setListening(false); controller.setListening(true)
    }
}
