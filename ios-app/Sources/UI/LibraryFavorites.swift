import SwiftUI

/// A bookmarked notebook page, listed under "Favoriten" next to the favourite documents and folders.
struct FavoritePage: Identifiable {
    let bookID: String
    let bookTitle: String
    let modified: Date
    let pageIndex: Int
    let page: NotebookPage
    /// The notebook's first page: its badge when it has no cover.
    let firstPage: NotebookPage

    var id: String { bookID + "/" + page.id }
    var title: String { "\(bookTitle) - P.\(pageIndex + 1)" }

    /// Notebooks by title, the latest page of each first. `books` must not contain trashed items.
    static func list(in books: [LibraryItem]) -> [FavoritePage] {
        var result: [FavoritePage] = []
        let ordered: [LibraryItem] = books.filter { !$0.folder }.sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
        for book in ordered {
            for (index, page) in Array(book.pages.enumerated()).reversed() where page.bookmarked {
                result.append(FavoritePage(bookID: book.id, bookTitle: book.title, modified: book.modified, pageIndex: index, page: page, firstPage: book.pages[0]))
            }
        }
        return result
    }
}

/// Page preview with the red ribbon at the top right and the notebook badge at the bottom right.
@MainActor
struct FavoritePageCard: View {
    let entry: FavoritePage
    let directory: URL
    let revision: Int
    let open: () -> Void

    var body: some View {
        VStack(spacing: 0) {
            Button(action: open) {
                artwork
                    .libraryFrame("fav/" + entry.id)
                    .frame(width: 146, height: 160, alignment: .bottom)
                    .offset(y: -3.5)
                    .contentShape(Rectangle())
            }
            .accessibilityLabel(entry.title)
            Text(entry.title)
                .font(.system(size: 13.5))
                .lineLimit(2)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 132)
                .frame(minHeight: 16.5, alignment: .top)
                .padding(.top, 12)
            Text(Theme.libraryDate.string(from: entry.modified))
                .font(.reference(10, .regular, fallback: .system(size: 8.75)))
                .foregroundStyle(Color(hex: "#8A8989"))
                .lineLimit(1)
                .frame(height: 10.5)
                .padding(.top, 4)
        }
    }

    private var previewSize: CGSize {
        let width: CGFloat = max(entry.page.size.width, 1)
        let height: CGFloat = max(entry.page.size.height, 1)
        let scale: CGFloat = min(112 / width, 160 / height)
        return CGSize(width: width * scale, height: height * scale)
    }

    private var artwork: some View {
        let size: CGSize = previewSize
        return NotebookPreview(page: entry.page, directory: directory, revision: revision)
            .frame(width: size.width, height: size.height)
            .background(Color.white)
            .clipShape(RoundedRectangle(cornerRadius: 3, style: .continuous))
            .overlay(alignment: .topTrailing) {
                FavoriteRibbon()
                    .fill(Color(referenceHex: "#C2513D"))
                    .frame(width: 15, height: 18)
                    .padding(.trailing, 9.5)
            }
            .overlay(alignment: .bottomTrailing) { badge.offset(x: 5, y: 4.5) }
    }

    /// The notebook's own cover, or its first page; cyan only until a preview exists.
    private var badge: some View {
        NotebookPreview(page: entry.firstPage, directory: directory, cover: true, revision: revision, fill: true, placeholder: Color(hex: "#57D9F5"), bare: true)
            .frame(width: 39, height: 50)
            // Square at the spine, rounded at the fore edge.
            .clipShape(UnevenRoundedRectangle(bottomTrailingRadius: 3, topTrailingRadius: 3, style: .continuous))
            .overlay(alignment: .trailing) {
                Rectangle().fill(.black.opacity(0.18)).frame(width: 2).padding(.trailing, 3)
            }
    }
}

private struct FavoriteRibbon: Shape {
    func path(in rect: CGRect) -> Path {
        var path = Path()
        path.move(to: CGPoint(x: rect.minX, y: rect.minY))
        path.addLine(to: CGPoint(x: rect.maxX, y: rect.minY))
        path.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY))
        path.addLine(to: CGPoint(x: rect.midX, y: rect.maxY - 5))
        path.addLine(to: CGPoint(x: rect.minX, y: rect.maxY))
        path.closeSubpath()
        return path
    }
}
