import SwiftUI

/// Companion panel: lecture recording, key-moment quick-jump list and the "tap note = replay" switch.
struct LectureTimelinePanel: View {
    @ObservedObject var timeline: LectureTimeline
    @State private var filter: LectureBookmark.Kind?

    private var visible: [LectureBookmark] {
        timeline.bookmarks.filter { filter == nil || $0.kind == filter }.sorted { ($0.recordingMs ?? 0) < ($1.recordingMs ?? 0) }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: CompanionStyle.m) {
            HStack {
                Text(timeline.lectureTitle.isEmpty ? "Keine Aufnahme" : timeline.lectureTitle).font(CompanionStyle.label).lineLimit(1)
                Spacer()
                Button { timeline.startLecture() } label: { Label("Neue Aufnahme", systemImage: "plus") }
                    .buttonStyle(.bordered).buttonBorderShape(.capsule).controlSize(.small)
            }
            HStack(spacing: CompanionStyle.m) {
                Button { timeline.togglePause() } label: {
                    Image(systemName: timeline.isPlaying ? "pause.circle.fill" : "play.circle.fill").font(.title2)
                }
                .accessibilityLabel(timeline.isPlaying ? "Pause" : "Abspielen")
                Slider(value: Binding(get: { Double(timeline.playheadMs) },
                                      set: { timeline.seek(toMs: Int($0)) }),
                       in: 0...Double(max(1_000, timeline.durationMs)))
                Text("\(InkAudioLookup.timeLabel(timeline.playheadMs)) / \(InkAudioLookup.timeLabel(timeline.durationMs))")
                    .font(CompanionStyle.caption.monospacedDigit()).foregroundStyle(CompanionStyle.secondary)
            }
            .padding(CompanionStyle.m)
            .background(CompanionStyle.raised, in: RoundedRectangle(cornerRadius: CompanionStyle.controlRadius, style: .continuous))
            Toggle(isOn: $timeline.replayMode) {
                Label("Notiz antippen = Audio abspielen", systemImage: "hand.tap")
            }
            .font(CompanionStyle.body)
            HStack {
                Text("Schlüsselmomente").font(CompanionStyle.label).foregroundStyle(CompanionStyle.secondary)
                Spacer()
                Button { timeline.markNow() } label: { Label("Jetzt markieren", systemImage: "bookmark") }
                    .buttonStyle(.bordered).buttonBorderShape(.capsule).controlSize(.small)
            }
            if !timeline.bookmarks.isEmpty { ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    chip(nil, "Alle")
                    chip(.examHint, "Klausur")
                    chip(.homework, "Hausaufgabe")
                    chip(.topicShift, "Themen")
                    chip(.manual, "Eigene")
                }
            } }
            if visible.isEmpty {
                Text("Noch keine Schlüsselmomente. Hausaufgaben, Klausurhinweise und Themenwechsel erscheinen hier automatisch.")
                    .font(CompanionStyle.caption).foregroundStyle(CompanionStyle.secondary).fixedSize(horizontal: false, vertical: true)
            } else {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 6) {
                        ForEach(visible) { bookmark in
                            Button { timeline.play(bookmark: bookmark) } label: { row(bookmark) }.buttonStyle(.plain)
                        }
                    }
                }
                .frame(maxHeight: 220)
            }
            if !timeline.status.isEmpty {
                Text(timeline.status).font(.caption).foregroundStyle(.secondary).lineLimit(2)
            }
        }
    }

    private func chip(_ kind: LectureBookmark.Kind?, _ title: String) -> some View {
        Button(title) { filter = kind }
            .font(.caption)
            .padding(.horizontal, 10).padding(.vertical, 4)
            .background(filter == kind ? Color.accentColor.opacity(0.25) : Color.secondary.opacity(0.12), in: Capsule())
            .buttonStyle(.plain)
    }

    private func row(_ bookmark: LectureBookmark) -> some View {
        HStack(alignment: .top, spacing: 8) {
            Image(systemName: bookmark.symbol).foregroundStyle(color(bookmark.kind)).frame(width: 18)
            VStack(alignment: .leading, spacing: 2) {
                Text(bookmark.label).font(.subheadline.weight(.semibold))
                if !bookmark.text.isEmpty { Text(bookmark.text).font(.caption).foregroundStyle(.secondary).lineLimit(2) }
            }
            Spacer()
            Text(bookmark.recordingMs.map(InkAudioLookup.timeLabel) ?? "–").font(.caption.monospacedDigit()).foregroundStyle(.secondary)
        }
        .padding(8)
        .background(Color.secondary.opacity(0.08), in: RoundedRectangle(cornerRadius: 10))
    }

    private func color(_ kind: LectureBookmark.Kind) -> Color {
        switch kind {
        case .examHint: return .red
        case .homework: return .orange
        case .topicShift: return .blue
        case .manual: return .purple
        }
    }
}
