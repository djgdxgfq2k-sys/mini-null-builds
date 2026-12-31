import SwiftUI

enum PageMenuAction: String, CaseIterable {
    case before, after, copy, duplicate, rotate, move, outline, export, window, clear, trash
    var title: String {
        switch self {
        case .before: return "Seite oberhalb einfügen"
        case .after: return "Seite unterhalb einfügen"
        case .copy: return "Kopieren"
        case .duplicate: return "Duplizieren"
        case .rotate: return "Drehen"
        case .move: return "Bewegen in …"
        case .outline: return "Seite zur Gliederung hinzufügen"
        case .export: return "Exportieren"
        case .window: return "In neuem Fenster öffnen"
        case .clear: return "Seite leeren"
        case .trash: return "In den Papierkorb"
        }
    }
    var asset: String {
        switch self {
        case .before: return "thumbnails/add-page-before"
        case .after: return "thumbnails/add-page-after"
        case .copy: return "thumbnails/copy"
        case .duplicate: return "thumbnails/duplicate"
        case .rotate: return "thumbnails/rotate"
        case .move: return "thumbnails/move"
        case .outline: return "thumbnails/document-outline"
        case .export: return "thumbnails/export"
        case .window: return "documentActionPopover/open-in-new-window"
        case .clear: return "files/file-x-03"
        case .trash: return "thumbnails/trash"
        }
    }
    var availableWhenReading: Bool { self == .copy || self == .export || self == .window }
    var destructive: Bool { self == .clear || self == .trash }
    var catalog: Bundle? { self == .clear || self == .window ? OriginalAssets.icons : OriginalAssets.toolbar }
}

struct PageContextPopover: View {
    var readOnly = false
    let action: (PageMenuAction) -> Void
    private let popoverSurface = Theme.surface
    private let cardSurface = Theme.card
    private let dividerColor = Theme.divider
    private let destructiveRed = Theme.destructive

    var body: some View {
        actionCard(readOnly ? PageMenuAction.allCases.filter(\.availableWhenReading) : PageMenuAction.allCases)
            .padding(16)
            .frame(width: 280)
            .background(popoverSurface)
            .paintsPopover(popoverSurface)
            .buttonStyle(.solidPlain)
    }

    /// One card for every row; destructive rows are only tinted red.
    private func actionCard(_ items: [PageMenuAction]) -> some View {
        VStack(spacing: 0) {
            ForEach(Array(items.enumerated()), id: \.element) { idx, item in
                let disabled = item == .window && !UIApplication.shared.supportsMultipleScenes
                Button { action(item) } label: {
                    HStack(spacing: 15) {
                        OriginalIcon(name: item.asset, catalog: item.catalog, size: 24)
                        Text(item.title)
                            .font(.reference(15))
                            .multilineTextAlignment(.leading)
                            .fixedSize(horizontal: false, vertical: true)
                        Spacer(minLength: 0)
                    }
                    .padding(.leading, 13)
                    .padding(.trailing, 13)
                    .frame(height: item == .outline ? 66 : 52)
                    .contentShape(Rectangle())
                }
                .foregroundStyle(item.destructive ? destructiveRed : .white)
                .disabled(disabled)
                .opacity(disabled ? 0.4 : 1)
                .accessibilityHint(item == .copy ? "Seite als PDF kopieren" : "")
                .overlay(alignment: .bottom) {
                    if idx < items.count - 1 {
                        Rectangle().fill(dividerColor).frame(height: 1).padding(.leading, 52).padding(.trailing, 16)
                    }
                }
            }
        }
        .background(cardSurface, in: RoundedRectangle(cornerRadius: 26, style: .continuous))
    }
}
