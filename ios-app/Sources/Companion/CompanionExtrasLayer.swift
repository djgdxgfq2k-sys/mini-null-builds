import SwiftUI

/// Editor overlay for the smart-scan / lecture-timeline / batch features. Adds a small dock (only while the
/// companion HUD is visible, or while a batch runs) with three panels:
/// * Vorlesung: recording, key-moment quick-jump list, "tap note = replay audio"
/// * Stapel: solve a range of pages (multi-page PDF or photo packet) with per-page progress
/// * Scan: smart-scan settings used for camera/scan imports
@MainActor struct CompanionExtrasLayer: ViewModifier {
    @ObservedObject var companion: CompanionController
    @Binding var pageIndex: Int
    let pageSource: () -> (pages: [NotebookPage], directory: URL)?

    @StateObject private var batch = BatchSolveController()
    @ObservedObject private var timeline = LectureTimeline.shared
    @AppStorage(CompanionDefaults.hudVisibleKey) private var hudVisible = false
    @State private var panel: Panel?

    enum Panel: String, Identifiable { case lecture, batch, scan; var id: String { rawValue } }

    func body(content: Content) -> some View {
        content
            .overlay(alignment: .bottomLeading) {
                if hudVisible || batch.running || timeline.replayMode { dock.padding(.leading, 16).padding(.bottom, 24) }
            }
            .onAppear {
                timeline.attach(to: companion)
                batch.attach(to: companion)
            }
            .popover(item: $panel) { which in
                ScrollView { panelView(which).padding(16) }
                    .frame(minWidth: 340, idealWidth: 380, minHeight: 260)
                    .presentationCompactAdaptation(.popover)
            }
    }

    private var dock: some View {
        HStack(spacing: 4) {
            dockButton(.lecture, "waveform", active: timeline.replayMode || timeline.isPlaying)
            dockButton(.batch, "square.stack.3d.up", active: batch.running)
            dockButton(.scan, "doc.viewfinder", active: false)
            if let job = batch.job, !job.finished {
                Button { panel = .batch } label: {
                    Text(job.headline).font(.caption).lineLimit(1).frame(maxWidth: 200)
                }
                .buttonStyle(.plain).padding(.trailing, 6)
            } else if timeline.replayMode {
                Text("Notiz antippen ▶︎").font(.caption).foregroundStyle(.secondary).padding(.trailing, 6)
            }
        }
        .padding(4)
        .background(.ultraThinMaterial, in: Capsule())
        .overlay { Capsule().stroke(.white.opacity(0.12)) }
        .shadow(color: .black.opacity(0.25), radius: 8, y: 3)
    }

    private func dockButton(_ which: Panel, _ symbol: String, active: Bool) -> some View {
        Button { panel = which } label: {
            Image(systemName: symbol)
                .frame(width: 36, height: 36)
                .foregroundStyle(active ? Color.accentColor : Color.primary)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(which == .lecture ? "Vorlesung" : which == .batch ? "Mehrseitig lösen" : "Smart-Scan")
    }

    @ViewBuilder private func panelView(_ which: Panel) -> some View {
        switch which {
        case .lecture:
            LectureTimelinePanel(timeline: timeline)
        case .batch:
            BatchPanel(batch: batch, pageIndex: $pageIndex, pageSource: pageSource, close: { panel = nil })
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
        VStack(alignment: .leading, spacing: 12) {
            Text("Mehrseitig lösen").font(.headline)
            Text("Alle Seiten werden zusammen analysiert. Aufgaben, die sich auf Texte oder Material anderer Seiten beziehen, bekommen diese Seiten als Kontext.")
                .font(.caption).foregroundStyle(.secondary)
            if count > 0 {
                Stepper("Von Seite \(from)", value: $from, in: 1...count)
                Stepper("Bis Seite \(to)", value: $to, in: from...count)
                TextField("Zusatzhinweis (optional)", text: $prompt).textFieldStyle(.roundedBorder)
                Button {
                    guard let source = pageSource() else { return }
                    batch.start(pages: source.pages, indices: Array((from - 1)..<to), directory: source.directory, prompt: prompt)
                } label: {
                    Label("\(to - from + 1) Seite(n) lösen", systemImage: "wand.and.stars")
                }
                .buttonStyle(.borderedProminent)
                .disabled(batch.running)
            }
            BatchQueueView(controller: batch) { index in pageIndex = index }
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
        VStack(alignment: .leading, spacing: 12) {
            Text("Smart-Scan").font(.headline)
            Toggle("Fotos beim Import aufräumen", isOn: $enabled)
            Text("Entzerrt schräge Fotos von Tafel, Beamer und Arbeitsblatt, entfernt Schatten und Spiegelungen und macht Schrift kontrastreich. Ohne Server-Verbindung läuft eine einfachere Version auf dem iPad.")
                .font(.caption).foregroundStyle(.secondary)
            Picker("Modus", selection: $mode) {
                ForEach(SmartScanSettings.Mode.allCases) { Text($0.title).tag($0.rawValue) }
            }
            .pickerStyle(.segmented)
            .disabled(!enabled)
            if mode != SmartScanSettings.Mode.document.rawValue {
                Picker("Tafel-Hintergrund", selection: $background) {
                    ForEach(SmartScanSettings.Background.allCases) { Text($0.title).tag($0.rawValue) }
                }
                .pickerStyle(.segmented)
                .disabled(!enabled)
            }
        }
    }
}
