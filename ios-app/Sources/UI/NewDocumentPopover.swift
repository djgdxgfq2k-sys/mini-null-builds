import SwiftUI

struct NewDocumentPopover: View {
    let notebook: () -> Void
    let whiteboard: () -> Void
    let importFile: () -> Void
    let quickNote: () -> Void
    let scan: () -> Void
    let image: () -> Void
    let camera: () -> Void
    let folder: () -> Void
    var textDocument: () -> Void = {}
    var quickRecording: () -> Void = {}
    var flashcards: () -> Void = {}
    var canScan = true
    var canUseCamera = true

    var body: some View {
        VStack(spacing: 24.5) {
            tiles
            VStack(spacing: 0) {
                row("QuickNote", asset: "newDocumentPopover/quicknote", action: quickNote)
                rowDivider
                row("Dokumente scannen", asset: "newDocumentPopover/scan-document", catalog: OriginalAssets.toolbar, action: scan)
                    .disabled(!canScan)
                    .opacity(canScan ? 1 : 0.45)
                rowDivider
                row("Lernset", asset: "newDocumentPopover/flashcards", action: flashcards)
                rowDivider
                row("Bild", asset: "newDocumentPopover/image", action: image)
                rowDivider
                row("Foto aufnehmen", asset: "newDocumentPopover/take-photo", action: camera)
                    .disabled(!canUseCamera)
                    .opacity(canUseCamera ? 1 : 0.45)
            }.background(Theme.pill, in: RoundedRectangle(cornerRadius: 20))
            row("Ordner", asset: "newDocumentPopover/folder", action: folder).background(Theme.pill, in: RoundedRectangle(cornerRadius: 20))
        }.padding(.horizontal, 16).padding(.vertical, 24).frame(width: 393).foregroundStyle(.white).background(Theme.popover).presentationBackground(Theme.popover).presentationCompactAdaptation(.popover).buttonStyle(.solidPlain)
    }
    private var tiles: some View {
        VStack(spacing: 16.5) {
            HStack(spacing: 16.5) {
                tile("Notizbuch", asset: "notebook", action: notebook)
                tile("Whiteboard", asset: "canvas", badge: true, action: whiteboard)
                tile("Txt-Dok.", asset: "nexus", badge: true, action: textDocument)
            }
            HStack(spacing: 16.5) {
                tile("Importieren", asset: "import", action: importFile)
                tile("Schnellaufnahme", asset: "add-recording", action: quickRecording)
            }
        }
    }
    /// Original artwork, or a system symbol in builds without the local catalogs.
    private func icon(_ name: String, catalog: Bundle? = OriginalAssets.icons, size: CGFloat) -> some View {
        CatalogIcon(name: name, catalog: catalog, size: size) {
            Image(systemName: Self.symbol(for: name)).font(.system(size: size * 0.8, weight: .medium)).frame(width: size, height: size)
        }.accessibilityHidden(true)
    }
    private static func symbol(for name: String) -> String {
        switch name.replacingOccurrences(of: "newDocumentPopover/", with: "") {
        case "notebook": return "book.closed"
        case "canvas": return "rectangle.grid.3x2"
        case "nexus": return "doc.text"
        case "import": return "square.and.arrow.down"
        case "add-recording": return "mic"
        case "quicknote": return "square.and.pencil"
        case "scan-document": return "doc.viewfinder"
        case "flashcards": return "square.on.square"
        case "image": return "photo"
        case "take-photo": return "camera"
        default: return "folder"
        }
    }
    private var rowDivider: some View {
        Divider().overlay(Theme.border).padding(.leading, 54)
    }
    private func tile(_ title: String, asset: String, badge: Bool = false, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 8) {
                icon("newDocumentPopover/" + asset, size: 24)
                Text(title).font(.reference(14)).referenceTracking(14)
            }
            .frame(maxWidth: .infinity).frame(height: 81.5).background(Theme.pill, in: RoundedRectangle(cornerRadius: 20))
            .overlay(alignment: .topTrailing) {
                if badge {
                    Text("NEU").font(.reference(10.5, .medium)).foregroundStyle(Color(hex: "#D3D987")).padding(.horizontal, 8).padding(.vertical, 3).background(Color(hex: "#383F13"), in: Capsule()).offset(x: 6, y: -9)
                        .accessibilityHidden(true)
                }
            }
        }
        .accessibilityLabel(title)
        .accessibilityValue(badge ? "Neu" : "")
    }
    private func row(_ title: String, asset: String, catalog: Bundle? = OriginalAssets.icons, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 12) {
                icon(asset, catalog: catalog, size: 22)
                Text(title).font(.reference(15)).referenceTracking(15)
                Spacer()
            }.padding(.horizontal, 20).frame(height: 51.5).contentShape(Rectangle())
        }
        .accessibilityLabel(title)
    }
}
