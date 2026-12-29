import SwiftUI

/// Lecture / batch / scan panels the lecture menu can open.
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

/// The smart-scan, lecture and batch sheets. A view of its own with nothing on screen, so progress updates
/// never re-render the editor.
@MainActor struct CompanionExtras: View {
    @ObservedObject var companion: CompanionController
    @Binding var pageIndex: Int
    let pageSource: () -> (pages: [NotebookPage], directory: URL)?

    @StateObject private var batch = BatchSolveController()

    var body: some View {
        Color.clear
            .allowsHitTesting(false).accessibilityHidden(true)
            .onAppear {
                LectureTimeline.shared.attach(to: companion)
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

    @ViewBuilder private func panelView(_ which: CompanionExtrasPanel) -> some View {
        switch which {
        case .lecture:
            LectureTimelinePanel(timeline: .shared)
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
                GoodnotesModalSection(footer: "Die Seiten werden zusammen gelesen, Bezüge zwischen Aufgaben bleiben erhalten.") {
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
            GoodnotesModalSection(footer: "Entzerrt Fotos von Tafel und Arbeitsblatt und entfernt Schatten.") {
                GoodnotesToggleRow(title: "Fotos beim Import aufräumen", isOn: $enabled)
            }
            if enabled {
                GoodnotesModalSection(header: "Motiv") {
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
