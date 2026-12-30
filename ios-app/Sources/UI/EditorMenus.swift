import SwiftUI

struct EditorMenuRow: Identifiable {
    let title: String
    let asset: String
    let action: () -> Void
    var id: String { title }
}

/// "Werkzeuge", "Schreibwerkzeug" and "Zubehör": a title, one card of rows and the separate customise card.
struct EditorMenuPopover: View {
    static let width: CGFloat = 320
    static let row: CGFloat = 44.5

    let title: String
    let rows: [EditorMenuRow]
    let customize: () -> Void

    var body: some View {
        VStack(spacing: 0) {
            Text(title)
                .font(.reference(17, .semibold))
                .frame(maxWidth: .infinity)
                .frame(height: 63)
            card
            customizeCard
                .padding(.top, 16)
                .padding(.bottom, 15)
        }
        .padding(.horizontal, 16)
        .frame(width: Self.width)
        .foregroundStyle(.white)
        .background(EditorColors.popover)
        .presentationBackground(EditorColors.popover)
        .presentationCompactAdaptation(.popover)
        .buttonStyle(.solidPlain)
    }

    private var card: some View {
        VStack(spacing: 0) {
            ForEach(rows) { entry in
                menuRow(entry, separated: entry.id != rows.last?.id)
            }
        }
        .background(EditorColors.card, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
    }

    private func menuRow(_ entry: EditorMenuRow, separated: Bool) -> some View {
        Button(action: entry.action) {
            HStack(spacing: 8) {
                OriginalIcon(name: entry.asset, size: 24).frame(width: 24)
                Text(entry.title).font(.system(size: 15))
                Spacer(minLength: 0)
            }
            .padding(.leading, 16)
            .frame(height: Self.row)
            .overlay(alignment: .bottom) {
                if separated {
                    Rectangle().fill(EditorColors.separator).frame(height: 0.5).padding(.leading, 48)
                }
            }
            .contentShape(Rectangle())
        }
        .accessibilityLabel(entry.title)
    }

    private var customizeCard: some View {
        Button(action: customize) {
            Text("Werkzeugleiste anpassen")
                .font(.system(size: 15))
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.leading, 16.5)
                .frame(height: 44)
                .contentShape(Rectangle())
        }
        .background(EditorColors.card, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
    }
}
