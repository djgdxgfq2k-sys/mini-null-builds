import SwiftUI

/// Lecture / batch / scan panels the HUD's "Mehr" menu can open.
enum CompanionExtrasPanel: String, Identifiable {
    case lecture, batch, scan
    var id: String { rawValue }
    var title: String {
        switch self {
        case .lecture: return "Vorlesung"
        case .batch: return "Mehrere Seiten lösen"
        case .scan: return "Smart-Scan"
        }
    }
}

/// Editor overlay for the smart-scan / lecture-timeline / batch features. The panels open from the HUD's
/// "Mehr" menu as one sheet. A small status pill appears bottom-left only while something runs in the
/// background (a batch, or "tap note = replay"), so the page stays clean the rest of the time.
@MainActor struct CompanionExtrasLayer: ViewModifier {
    @ObservedObject var companion: CompanionController
    @Binding var pageIndex: Int
    let pageSource: () -> (pages: [NotebookPage], directory: URL)?

    @StateObject private var batch = BatchSolveController()
    @ObservedObject private var timeline = LectureTimeline.shared
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        content
            .overlay(alignment: .bottomLeading) {
                if let pill = statusPill {
                    Button { companion.requestedPanel = pill.panel } label: {
                        HStack(spacing: CompanionStyle.s) {
                            if pill.spinning { ProgressView().controlSize(.small) } else { Image(systemName: pill.symbol) }
                            Text(pill.text).font(CompanionStyle.label).lineLimit(1)
                        }
                        .foregroundStyle(.white)
                        .padding(.horizontal, CompanionStyle.l).frame(height: 40)
                        .companionCard(radius: 20)
                    }
                    .buttonStyle(.plain)
                    .accessibilityHint("Öffnet \(pill.panel.title)")
                    .padding(.leading, CompanionStyle.l).padding(.bottom, CompanionStyle.xl)
                    .transition(.opacity.combined(with: .move(edge: .bottom)))
                }
            }
            .animation(reduceMotion ? nil : .easeInOut(duration: 0.2), value: statusPill?.text)
            .onAppear {
                timeline.attach(to: companion)
                batch.attach(to: companion)
            }
            .sheet(item: $companion.requestedPanel) { which in
                GoodnotesModalContainer(title: which.title, onDone: { companion.requestedPanel = nil }) {
                    panelView(which)
                }
                .presentationDetents([.medium, .large])
                .presentationBackground(GoodnotesModalTheme.background)
            }
    }

    private struct Pill { let text: String; let symbol: String; let spinning: Bool; let panel: CompanionExtrasPanel }

    private var statusPill: Pill? {
        if let job = batch.job, !job.finished { return Pill(text: job.headline, symbol: "square.stack.3d.up", spinning: true, panel: .batch) }
        if timeline.isPlaying { return Pill(text: "Wiedergabe · " + InkAudioLookup.timeLabel(timeline.playheadMs), symbol: "waveform", spinning: false, panel: .lecture) }
        if timeline.replayMode { return Pill(text: "Notiz antippen = abspielen", symbol: "hand.tap", spinning: false, panel: .lecture) }
        return nil
    }

    @ViewBuilder private func panelView(_ which: CompanionExtrasPanel) -> some View {
        switch which {
        case .lecture:
            LectureTimelinePanel(timeline: timeline)
        case .batch:
            BatchPanel(batch: batch, pageIndex: $pageIndex, pageSource: pageSource, close: { companion.requestedPanel = nil })
        case .scan:
            SmartScanSettingsView()
        }
    }
}

/// Range picker + start button + live queue.
private struct BatchPanel: View {
    @ObservedObject var batch: BatchSolveController
    @Binding var pageIndex: Int
    let pageSource: () -> (pages: [NotebookPage], directory: URL)?
    var close: () -> Void
    @State private var from = 1
    @State private var to = 1
    @State private var prompt = ""
    @State private var initialized = false

    var body: some View {
        let count = pageSource()?.pages.count ?? 0
        VStack(alignment: .leading, spacing: 20) {
            if count > 0 {
                GoodnotesModalSection(footer: "Die Seiten werden zusammen gelesen, damit Aufgaben, die sich auf Material anderer Seiten beziehen, den Zusammenhang kennen.") {
                    CompanionStepperRow(title: "Von Seite \(from)", value: $from, range: 1...count)
                    GoodnotesCardDivider()
                    CompanionStepperRow(title: "Bis Seite \(to)", value: $to, range: from...count)
                    GoodnotesCardDivider()
                    GoodnotesTextFieldRow(title: "Hinweis", placeholder: "optional", text: $prompt)
                    GoodnotesCardDivider()
                    GoodnotesActionRow(title: to == from ? "1 Seite lösen" : "\(to - from + 1) Seiten lösen", disabled: batch.running) {
                        guard let source = pageSource() else { return }
                        batch.start(pages: source.pages, indices: Array((from - 1)..<to), directory: source.directory, prompt: prompt)
                    }
                }
            } else {
                Text("Öffne ein Dokument mit Seiten, um sie zu lösen.").font(CompanionStyle.body).foregroundStyle(CompanionStyle.secondary)
            }
            if batch.job != nil || batch.sending || !batch.error.isEmpty {
                GoodnotesModalSection(header: "Fortschritt") {
                    BatchQueueView(controller: batch) { index in pageIndex = index }
                }
            }
        }
        .onAppear {
            guard !initialized, count > 0 else { return }
            initialized = true
            from = min(max(1, pageIndex + 1), count)
            to = min(count, from + 3)
        }
        .onChange(of: from) { _, value in if to < value { to = value } }
    }
}

/// Smart-scan options used for camera/scan imports.
struct SmartScanSettingsView: View {
    @AppStorage(SmartScanSettings.enabledKey) private var enabled = true
    @AppStorage(SmartScanSettings.modeKey) private var mode = SmartScanSettings.Mode.auto.rawValue
    @AppStorage(SmartScanSettings.backgroundKey) private var background = SmartScanSettings.Background.plain.rawValue

    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            GoodnotesModalSection(footer: "Entzerrt schräge Fotos von Tafel, Beamer und Arbeitsblatt und entfernt Schatten und Spiegelungen. Ohne Server läuft eine einfachere Version auf dem iPad.") {
                GoodnotesToggleRow(title: "Fotos beim Import aufräumen", isOn: $enabled)
            }
            if enabled {
                GoodnotesModalSection(header: "Was fotografierst du meistens?") {
                    CompanionSegmentRow(items: SmartScanSettings.Mode.allCases, selection: $mode, tag: { $0.rawValue }, title: { $0.title })
                }
                if mode != SmartScanSettings.Mode.document.rawValue {
                    GoodnotesModalSection(header: "Tafel-Hintergrund") {
                        CompanionSegmentRow(items: SmartScanSettings.Background.allCases, selection: $background, tag: { $0.rawValue }, title: { $0.title })
                    }
                }
            }
        }
    }
}
