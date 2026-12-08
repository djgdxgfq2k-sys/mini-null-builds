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
                    .padding(.leading, CompanionStyle.l).padding(.bottom, CompanionStyle.xl)
                    .transition(.opacity.combined(with: .move(edge: .bottom)))
                }
            }
            .animation(.easeInOut(duration: 0.2), value: statusPill?.text)
            .onAppear {
                timeline.attach(to: companion)
                batch.attach(to: companion)
            }
            .sheet(item: $companion.requestedPanel) { which in
                VStack(spacing: 0) {
                    HStack {
                        Text(which.title).font(CompanionStyle.title)
                        Spacer()
                        Button("Fertig") { companion.requestedPanel = nil }.font(CompanionStyle.label)
                    }
                    .padding(.horizontal, CompanionStyle.xl).padding(.top, CompanionStyle.xl).padding(.bottom, CompanionStyle.m)
                    ScrollView { panelView(which).padding(.horizontal, CompanionStyle.xl).padding(.bottom, CompanionStyle.xl) }
                }
                .presentationDetents([.medium, .large])
                .presentationBackground(CompanionStyle.card)
                .preferredColorScheme(.dark)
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
        VStack(alignment: .leading, spacing: 12) {
            Text("Die Seiten werden zusammen gelesen, damit Aufgaben, die sich auf Material anderer Seiten beziehen, den Zusammenhang kennen.")
                .font(CompanionStyle.caption).foregroundStyle(CompanionStyle.secondary).fixedSize(horizontal: false, vertical: true)
            if count > 0 {
                VStack(spacing: 0) {
                    Stepper("Von Seite \(from)", value: $from, in: 1...count).padding(.vertical, CompanionStyle.s)
                    Divider()
                    Stepper("Bis Seite \(to)", value: $to, in: from...count).padding(.vertical, CompanionStyle.s)
                    Divider()
                    TextField("Hinweis für die KI (optional)", text: $prompt).padding(.vertical, CompanionStyle.m)
                }
                .padding(.horizontal, CompanionStyle.l)
                .background(CompanionStyle.raised, in: RoundedRectangle(cornerRadius: CompanionStyle.controlRadius, style: .continuous))
                Button {
                    guard let source = pageSource() else { return }
                    batch.start(pages: source.pages, indices: Array((from - 1)..<to), directory: source.directory, prompt: prompt)
                } label: {
                    Label(to == from ? "1 Seite lösen" : "\(to - from + 1) Seiten lösen", systemImage: "wand.and.stars")
                        .font(CompanionStyle.label).frame(maxWidth: .infinity).frame(height: CompanionStyle.controlHeight)
                }
                .buttonStyle(.borderedProminent).buttonBorderShape(.capsule)
                .disabled(batch.running)
            } else {
                Text("Öffne ein Dokument mit Seiten, um sie zu lösen.").font(CompanionStyle.body).foregroundStyle(CompanionStyle.secondary)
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
        VStack(alignment: .leading, spacing: CompanionStyle.l) {
            Toggle("Fotos beim Import aufräumen", isOn: $enabled).font(CompanionStyle.body)
            Text("Entzerrt schräge Fotos von Tafel, Beamer und Arbeitsblatt, entfernt Schatten und Spiegelungen. Ohne Server läuft eine einfachere Version auf dem iPad.")
                .font(CompanionStyle.caption).foregroundStyle(CompanionStyle.secondary).fixedSize(horizontal: false, vertical: true)
            if enabled {
                VStack(alignment: .leading, spacing: CompanionStyle.s) {
                    Text("Was fotografierst du meistens?").font(CompanionStyle.label).foregroundStyle(CompanionStyle.secondary)
                    Picker("Modus", selection: $mode) {
                        ForEach(SmartScanSettings.Mode.allCases) { Text($0.title).tag($0.rawValue) }
                    }
                    .pickerStyle(.segmented)
                }
                if mode != SmartScanSettings.Mode.document.rawValue {
                    VStack(alignment: .leading, spacing: CompanionStyle.s) {
                        Text("Tafel-Hintergrund").font(CompanionStyle.label).foregroundStyle(CompanionStyle.secondary)
                        Picker("Tafel-Hintergrund", selection: $background) {
                            ForEach(SmartScanSettings.Background.allCases) { Text($0.title).tag($0.rawValue) }
                        }
                        .pickerStyle(.segmented)
                    }
                }
            }
        }
    }
}
