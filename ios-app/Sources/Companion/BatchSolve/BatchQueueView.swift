import SwiftUI

/// Per-page progress of a batch ("Seite 2/4: Schreibt …"); tapping a row jumps to that page without
/// interrupting the background ink generation.
struct BatchQueueView: View {
    @ObservedObject var controller: BatchSolveController
    var jump: (Int) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let job = controller.job {
                HStack {
                    Text(job.headline).font(.subheadline.weight(.semibold)).lineLimit(1)
                    Spacer()
                    if !job.finished {
                        Button("Abbrechen", role: .destructive) { controller.cancel() }.font(.caption)
                    } else {
                        Button("Schließen") { controller.clear() }.font(.caption)
                    }
                }
                ProgressView(value: job.progress)
                ForEach(job.pages) { page in
                    Button { jump(page.pageIndex) } label: {
                        HStack(spacing: 8) {
                            Image(systemName: page.symbol).foregroundStyle(tint(page.state)).frame(width: 18)
                            Text(page.message.isEmpty ? "Seite \(page.page)/\(job.total): Wartet" : page.message)
                                .font(.caption).lineLimit(1)
                            Spacer()
                            if !page.refs.isEmpty {
                                Text("nutzt S. " + page.refs.map(String.init).joined(separator: ", "))
                                    .font(.caption2).foregroundStyle(.secondary)
                            }
                            if page.state == .writing { ProgressView().controlSize(.mini) }
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            } else if controller.sending {
                ProgressView("Seiten werden gesendet …")
            }
            if !controller.error.isEmpty {
                Text(controller.error).font(.caption).foregroundStyle(.red).lineLimit(3)
            }
        }
    }

    private func tint(_ state: BatchPageState.State) -> Color {
        switch state {
        case .done: return .green
        case .error: return .red
        case .writing: return .accentColor
        case .cancelled: return .secondary
        default: return .orange
        }
    }
}
