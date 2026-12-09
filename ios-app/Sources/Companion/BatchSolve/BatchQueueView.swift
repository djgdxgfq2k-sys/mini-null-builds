import SwiftUI

/// Per-page progress of a batch ("Seite 2/4: Schreibt …"); tapping a row jumps to that page without
/// interrupting the background ink generation.
struct BatchQueueView: View {
    @ObservedObject var controller: BatchSolveController
    var jump: (Int) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if let job = controller.job {
                HStack {
                    Text(job.headline).font(CompanionStyle.label).foregroundStyle(.white).lineLimit(2)
                    Spacer()
                    if !job.finished {
                        Button("Abbrechen", role: .destructive) { controller.cancel() }.font(.subheadline)
                            .foregroundStyle(CompanionStyle.bad).frame(minHeight: 44)
                    } else {
                        Button("Fertig") { controller.clear() }.font(.subheadline.weight(.semibold))
                            .foregroundStyle(CompanionStyle.action).frame(minHeight: 44)
                    }
                }
                .padding(.horizontal, 18)
                ProgressView(value: job.progress).tint(CompanionStyle.accent).padding(.horizontal, 18).padding(.bottom, 10)
                ForEach(job.pages) { page in
                    GoodnotesCardDivider()
                    Button { jump(page.pageIndex) } label: {
                        HStack(spacing: 10) {
                            Image(systemName: page.symbol).foregroundStyle(tint(page.state)).frame(width: 22)
                            Text(page.message.isEmpty ? "Seite \(page.page) von \(job.total): wartet" : page.message)
                                .font(.subheadline).foregroundStyle(.white).lineLimit(2)
                            Spacer()
                            if !page.refs.isEmpty {
                                Text("nutzt S. " + page.refs.map(String.init).joined(separator: ", "))
                                    .font(.footnote).foregroundStyle(CompanionStyle.secondary)
                            }
                            if page.state == .writing { ProgressView().controlSize(.small) }
                        }
                        .padding(.horizontal, 18).frame(minHeight: 44).contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityHint("Springt zu dieser Seite")
                }
            } else if controller.sending {
                HStack(spacing: 10) { ProgressView(); Text("Seiten werden gesendet …").font(.subheadline) }
                    .padding(.horizontal, 18).frame(minHeight: 44)
            }
            if !controller.error.isEmpty {
                Label(controller.error, systemImage: "exclamationmark.triangle.fill").font(.footnote)
                    .foregroundStyle(CompanionStyle.bad).padding(18)
            }
        }
        .padding(.vertical, 6)
    }

    private func tint(_ state: BatchPageState.State) -> Color {
        switch state {
        case .done: return CompanionStyle.ok
        case .error: return CompanionStyle.bad
        case .writing: return CompanionStyle.accent
        case .cancelled: return CompanionStyle.secondary
        default: return CompanionStyle.warn
        }
    }
}
