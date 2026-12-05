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
    var destructive: Bool { self == .clear || self == .trash }
    var catalog: Bundle? { self == .clear || self == .window ? OriginalAssets.icons : OriginalAssets.toolbar }
}

struct PageContextPopover: View {
    let action: (PageMenuAction) -> Void
    private let popoverSurface = Color(hex: "#1C1C1E")
    private let cardSurface = Color(hex: "#2A2A2D")
    private let dividerColor = Color(hex: "#3A3A3D")
    private let destructiveRed = Color(hex: "#FF453A")

    private var primaryActions: [PageMenuAction] { PageMenuAction.allCases.filter { !$0.destructive } }
    private var destructiveActions: [PageMenuAction] { PageMenuAction.allCases.filter(\.destructive) }

    var body: some View {
        VStack(spacing: 12) {
            actionCard(primaryActions)
            actionCard(destructiveActions)
        }
        .padding(14)
        .frame(width: 278)
        .background(popoverSurface)
        .presentationBackground(popoverSurface)
        .presentationCompactAdaptation(.popover)
        .buttonStyle(.solidPlain)
    }

    private func actionCard(_ items: [PageMenuAction]) -> some View {
        VStack(spacing: 0) {
            ForEach(Array(items.enumerated()), id: \.element) { idx, item in
                let disabled = item == .window && !UIApplication.shared.supportsMultipleScenes
                Button { action(item) } label: {
                    HStack(spacing: 12) {
                        OriginalIcon(name: item.asset, catalog: item.catalog, size: 22)
                        Text(item.title)
                            .font(.system(size: 15))
                            .multilineTextAlignment(.leading)
                            .fixedSize(horizontal: false, vertical: true)
                        Spacer(minLength: 0)
                    }
                    .padding(.horizontal, 14)
                    .frame(height: item == .outline ? 62 : 48)
                    .contentShape(Rectangle())
                }
                .foregroundStyle(item.destructive ? destructiveRed : .white)
                .disabled(disabled)
                .opacity(disabled ? 0.4 : 1)
                .accessibilityHint(item == .copy ? "Seite als PDF kopieren" : "")
                if idx < items.count - 1 {
                    Rectangle().fill(dividerColor).frame(height: 0.5).padding(.leading, 48).padding(.trailing, 14)
                }
            }
        }
        .background(cardSurface, in: RoundedRectangle(cornerRadius: 18))
    }
}
