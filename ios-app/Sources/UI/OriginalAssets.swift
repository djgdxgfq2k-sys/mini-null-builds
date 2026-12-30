import SwiftUI
import UIKit

/// Data-only catalogs copied byte-for-byte from the supplied Goodnotes.app.
enum OriginalAssets {
    static let toolbar = bundle("GN6DesignSystemIcons_GN6ToolbarIcons")
    static let icons = bundle("GN6DesignSystemIcons_GN6DesignSystemIcons")
    static let library = bundle("GNLibraryUI_GNLibraryUIAssets")
    static let colors = bundle("GN6DesignSystemColor_GN6DesignSystemColor")
    static let newDocument = bundle("GNLibraryUI_GNNewDocumentPopover")
    /// Empty-state artwork. Optional: builds without it draw their own.
    static let app = bundle("GN6App_GN6App")

    private static func bundle(_ name: String) -> Bundle? {
        guard let root = Bundle.main.resourceURL else { return nil }
        return Bundle(url: root.appendingPathComponent("OriginalAssets/\(name).bundle"))
    }
    static func image(_ name: String, in bundle: Bundle?) -> UIImage? {
        guard let bundle else { return nil }
        return UIImage(named: name, in: bundle, compatibleWith: UITraitCollection(userInterfaceStyle: .dark))
    }
    static func color(_ name: String, fallback: String) -> Color {
        guard let colors, let value = UIColor(named: name, in: colors, compatibleWith: UITraitCollection(userInterfaceStyle: .dark)) else { return Color(hex: fallback) }
        return Color(uiColor: value)
    }
}

struct OriginalIcon: View {
    let name: String
    var catalog: Bundle? = OriginalAssets.toolbar
    var size: CGFloat = 24
    var original = false
    /// System symbols for builds without the local catalogs, so no button is ever blank.
    private static let symbols: [String: String] = [
        "navbar/home": "house", "navbar/sidebar": "sidebar.left", "navbar/search": "magnifyingglass", "navbar/bookmark": "bookmark",
        "navbar/microphone": "mic", "navbar/addPage": "doc.badge.plus", "navbar/share": "square.and.arrow.up", "navbar/more-circle": "ellipsis.circle",
        "navbar/pen": "pencil.slash", "nexus/agent": "sparkles",
        "newToolbar/writing_tools/tools/fountain_pen": "pencil.tip", "newToolbar/writing_tools/tools/ball_pen": "pencil",
        "newToolbar/writing_tools/tools/brush_pen": "paintbrush.pointed", "newToolbar/writing_tools/tools/highlighter": "highlighter",
        "newToolbar/writing_tools/tools/pencil": "pencil.line", "newToolbar/writing_tools/tools/tape": "bandage",
        "newToolbar/eraser/eraser_stroke": "eraser", "newToolbar/shapes": "square.on.circle", "newToolbar/pen_shapes": "scribble.variable",
        "newToolbar/lasso/lasso": "lasso", "newToolbar/lasso/lasso_rectangular": "rectangle.dashed", "newToolbar/element": "face.smiling",
        "newToolbar/text": "character.textbox", "newToolbar/laser_pointer": "laser.burst", "newToolbar/selection": "hand.draw",
        "newToolbar/laser_pointer_dot": "smallcircle.filled.circle", "newToolbar/laser_pointer_trail": "scribble.variable",
        "newToolbar/image": "photo", "newToolbar/sticky_note": "note.text", "newToolbar/document-recording-mode": "waveform.badge.mic",
        "newToolbar/accessories/zoom": "plus.magnifyingglass", "newToolbar/accessories/ruler": "ruler", "newToolbar/accessories/timer": "timer",
        "toolbar/tool_undo": "arrow.uturn.backward", "toolbar/tool_redo": "arrow.uturn.forward", "general/search-lg": "magnifyingglass",
        "tabbar/documents": "folder", "tabbar/documents-active": "folder.fill", "tabbar/favorite": "bookmark", "tabbar/favorite-active": "bookmark.fill",
        "tabbar/shared-documents": "person.2", "tabbar/shared-documents-active": "person.2.fill", "tabbar/marketplace": "storefront", "tabbar/marketplace-active": "storefront.fill",
        "segmentedControl/file-04": "doc", "files/file-04": "doc", "segmentedControl/document-outline": "list.bullet.indent", "segmentedControl/Transcripts": "mic",
        "newToolbar/toggles-some": "switch.2", "newToolbar/tool_settings": "slider.horizontal.3",
        "thumbnails/add-page-before": "arrow.up.doc", "thumbnails/add-page-after": "doc.badge.plus", "thumbnails/copy": "doc.on.doc",
        "thumbnails/duplicate": "plus.square.on.square", "thumbnails/rotate": "rotate.right", "thumbnails/move": "folder",
        "thumbnails/document-outline": "list.bullet.indent", "thumbnails/export": "square.and.arrow.up", "thumbnails/trash": "trash",
        "files/file-x-03": "xmark.bin", "arrows/arrow-square-right": "arrow.right.square", "documentActionPopover/open-in-new-window": "macwindow.badge.plus",
        "images/image-01": "photo", "images/camera-01": "camera", "general/download-01": "square.and.arrow.down",
        "newDocumentPopover/scan-document": "doc.viewfinder",
        "toolbar/tool_fountainpen": "pencil.tip", "toolbar/tool_ballpen": "pencil", "toolbar/tool_brushpen": "paintbrush.pointed",
        "toolbar/tool_eraser": "eraser", "toolbar/tool_segment_eraser": "eraser", "toolbar/tool_object_eraser": "eraser",
        "newToolbar/lasso/lasso_mode_rectangular": "rectangle.dashed", "newToolbar/lasso/lasso_mode_freehand": "lasso",
    ]
    /// Stand-ins that are closer to the references drawn light; all others are drawn medium.
    private static let lightSymbols: Set<String> = [
        "thumbnails/add-page-before", "thumbnails/add-page-after", "thumbnails/copy", "thumbnails/move",
        "thumbnails/document-outline", "thumbnails/export", "thumbnails/trash",
        "documentActionPopover/open-in-new-window", "files/file-x-03",
    ]
    var body: some View {
        Group {
            if let image = OriginalAssets.image(name, in: catalog) {
                Image(uiImage: image).renderingMode(original ? .original : .template).resizable().scaledToFit()
            } else if let kind = EditorGlyph.kind(for: name) {
                let side: CGFloat = min(size, 24)
                EditorGlyph(kind: kind)
                    .stroke(style: StrokeStyle(lineWidth: 1.5, lineCap: .round, lineJoin: .round))
                    .frame(width: side, height: side)
            } else if let symbol = Self.symbols[name.replacingOccurrences(of: "_selected_alternate", with: "").replacingOccurrences(of: "_selected", with: "")] {
                // Capped: a 36 or 44 pt art canvas holds a normal-sized glyph.
                let glyph = min(size, 24) * 0.84
                Image(systemName: symbol).resizable().scaledToFit().fontWeight(Self.lightSymbols.contains(name) ? .light : .medium).frame(width: glyph, height: glyph)
            }
        }.frame(width: size, height: size).accessibilityHidden(true)
    }
}

/// Original artwork when the local catalog has it, otherwise exactly the given system-symbol view.
struct CatalogIcon<Fallback: View>: View {
    let name: String
    var catalog: Bundle? = OriginalAssets.icons
    var size: CGFloat = 24
    @ViewBuilder let fallback: Fallback
    var body: some View {
        if OriginalAssets.image(name, in: catalog) != nil { OriginalIcon(name: name, catalog: catalog, size: size) }
        else { fallback }
    }
}

/// Point measurements at 1180 × 820, verified against the supplied iPad captures.
enum ReferenceLayout {
    static let tabs: CGFloat = 36
    /// Row 1 colour above the tabs: 34-70 tabs and 70-114 toolbar under the iPad's 32 pt safe area.
    static let tabsTop: CGFloat = 2
    static let home: CGFloat = 68
    static let tabMax: CGFloat = 552
    static let toolbar: CGFloat = 44
    static let button: CGFloat = 44
    static let toolPitch: CGFloat = 50
    static let selected: CGFloat = 36
    static let floatingHeight: CGFloat = 45
    static let floatingGap: CGFloat = 8
    static let undoWidth: CGFloat = 89
    static let penWidth: CGFloat = InkRowLayout.fullWidth
    static let popoverWidth: CGFloat = 320
    static let sidebar: CGFloat = 320
    static let pageSidebar: CGFloat = 375
    static let folderPalette = [
        "#8E2E27", "#904424", "#8A5E1D", "#316F29", "#3A5AAA", "#69469D", "#8A3B6D", "#5D5C59", "#1D1B1B",
        "#EC6A6B", "#F1A35A", "#F0CC4A", "#84DA69", "#8EBFFA", "#C7A5F4", "#ED91C4", "#BDBBB5", "#FFFFFF",
        "#F3B1B3", "#F7D0A3", "#F7E887", "#BCF39F", "#D1E4FC", "#E8D8FC", "#F5CEE7", "#E4E2DC"
    ].map { "display-p3:" + $0 }
}
