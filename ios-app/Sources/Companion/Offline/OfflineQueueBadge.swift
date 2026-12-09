import SwiftUI

/// "Warteschlange – wartet auf Server" badge for the HUD: queued scans/ink jobs and offline audio.
/// Hidden when nothing is waiting. Tap = retry now.
struct OfflineQueueBadge: View {
    @ObservedObject var offline: CompanionOfflineSupport
    var compact = false

    var body: some View {
        if offline.stats.total > 0 {
            Button { offline.retryNow() } label: {
                HStack(spacing: 6) {
                    Image(systemName: "tray.and.arrow.up.fill")
                    Text(compact ? "\(offline.stats.total)" : title).lineLimit(1)
                }
                .font(.caption.weight(.semibold))
                .padding(.horizontal, 8).padding(.vertical, 4)
                .background(CompanionStyle.warn.opacity(0.22), in: Capsule())
                .overlay { Capsule().stroke(CompanionStyle.warn.opacity(0.55)) }
                .foregroundStyle(CompanionStyle.warn)
                .frame(minHeight: 44).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(title).accessibilityHint("Tippen, um jetzt zu senden")
        }
    }

    private var title: String {
        var parts: [String] = []
        if offline.queuedJobs > 0 { parts.append(offline.queuedJobs == 1 ? "1 Auftrag" : "\(offline.queuedJobs) Aufträge") }
        if offline.queuedAudioSegments > 0 { parts.append(offline.queuedAudioSegments == 1 ? "1 Audioteil" : "\(offline.queuedAudioSegments) Audioteile") }
        return "Wartet auf Server · " + parts.joined(separator: ", ")
    }
}
