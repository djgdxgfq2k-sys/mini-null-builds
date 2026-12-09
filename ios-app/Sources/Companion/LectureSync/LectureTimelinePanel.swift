import SwiftUI

/// Companion panel: lecture recording, key-moment quick-jump list and the "tap note = replay" switch.
struct LectureTimelinePanel: View {
    @ObservedObject var timeline: LectureTimeline
    @State private var filter: LectureBookmark.Kind?

    private var visible: [LectureBookmark] {
        timeline.bookmarks.filter { filter == nil || $0.kind == filter }.sorted { ($0.recordingMs ?? 0) < ($1.recordingMs ?? 0) }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            GoodnotesModalSection(header: timeline.lectureTitle.isEmpty ? "Keine Aufnahme" : timeline.lectureTitle) {
                HStack(spacing: CompanionStyle.m) {
                    Button { timeline.togglePause() } label: {
                        Image(systemName: timeline.isPlaying ? "pause.circle.fill" : "play.circle.fill")
                            .font(.largeTitle).symbolRenderingMode(.hierarchical).foregroundStyle(.white)
                            .frame(minWidth: 44, minHeight: 44).contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(timeline.isPlaying ? "Pause" : "Abspielen")
                    VStack(spacing: 2) {
                        Slider(value: Binding(get: { Double(timeline.playheadMs) }, set: { timeline.seek(toMs: Int($0)) }),
                               in: 0...Double(max(1_000, timeline.durationMs)))
                        HStack {
                            Text(InkAudioLookup.timeLabel(timeline.playheadMs))
                            Spacer()
                            Text(InkAudioLookup.timeLabel(timeline.durationMs))
                        }
                        .font(.caption.monospacedDigit()).foregroundStyle(CompanionStyle.secondary)
                    }
                }
                .padding(.horizontal, 18).padding(.vertical, 12)
                GoodnotesCardDivider()
                GoodnotesToggleRow(title: "Notiz antippen = Audio abspielen", isOn: $timeline.replayMode)
                GoodnotesCardDivider()
                GoodnotesActionRow(title: "Moment jetzt markieren") { timeline.markNow() }
                GoodnotesCardDivider()
                GoodnotesActionRow(title: "Neue Aufnahme starten") { timeline.startLecture() }
            }

            VStack(alignment: .leading, spacing: 10) {
                Text("Schlüsselmomente").font(.subheadline.weight(.medium)).foregroundStyle(GoodnotesModalTheme.sectionHeader)
                    .padding(.horizontal, 18)
                if !timeline.bookmarks.isEmpty {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 6) {
                            chip(nil, "Alle")
                            chip(.examHint, "Klausur")
                            chip(.homework, "Hausaufgabe")
                            chip(.topicShift, "Themen")
                            chip(.manual, "Eigene")
                        }
                    }
                }
                GoodnotesGroupedCard {
                    if visible.isEmpty {
                        Text("Hausaufgaben, Klausurhinweise und Themenwechsel erscheinen hier automatisch.")
                            .font(.subheadline).foregroundStyle(CompanionStyle.secondary)
                            .frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 18).padding(.vertical, 14)
                    } else {
                        ForEach(Array(visible.enumerated()), id: \.element.id) { index, bookmark in
                            if index > 0 { GoodnotesCardDivider() }
                            Button { timeline.play(bookmark: bookmark) } label: { row(bookmark) }.buttonStyle(.plain)
                        }
                    }
                }
                if !timeline.status.isEmpty {
                    Text(timeline.status).font(.footnote).foregroundStyle(CompanionStyle.secondary).lineLimit(2).padding(.horizontal, 18)
                }
            }
        }
    }

    private func chip(_ kind: LectureBookmark.Kind?, _ title: String) -> some View {
        Button(title) { filter = kind }
            .font(.footnote.weight(.medium))
            .foregroundStyle(filter == kind ? .white : CompanionStyle.secondary)
            .padding(.horizontal, 12).padding(.vertical, 6)
            .background(filter == kind ? CompanionStyle.accent : GoodnotesModalTheme.card, in: Capsule())
            .frame(minHeight: 44).contentShape(Rectangle())
            .accessibilityAddTraits(filter == kind ? .isSelected : [])
            .buttonStyle(.plain)
    }

    private func row(_ bookmark: LectureBookmark) -> some View {
        HStack(alignment: .top, spacing: 8) {
            Image(systemName: bookmark.symbol).foregroundStyle(color(bookmark.kind)).frame(width: 18)
            VStack(alignment: .leading, spacing: 2) {
                Text(bookmark.label).font(.subheadline.weight(.semibold))
                if !bookmark.text.isEmpty { Text(bookmark.text).font(.footnote).foregroundStyle(CompanionStyle.secondary).lineLimit(3) }
            }
            Spacer()
            Text(bookmark.recordingMs.map(InkAudioLookup.timeLabel) ?? "–").font(.footnote.monospacedDigit()).foregroundStyle(CompanionStyle.secondary)
        }
        .foregroundStyle(.white)
        .padding(.horizontal, 18).padding(.vertical, 12)
        .contentShape(Rectangle())
    }

    private func color(_ kind: LectureBookmark.Kind) -> Color {
        switch kind {
        case .examHint: return CompanionStyle.bad
        case .homework: return CompanionStyle.warn
        case .topicShift: return CompanionStyle.accent
        case .manual: return Color(hex: "#BF5AF2")
        }
    }
}
