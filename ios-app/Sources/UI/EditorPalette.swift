import SwiftUI

/// Editor chrome colours, sampled as sRGB from the reference photos.
enum EditorColors {
    static let row1 = Color(hex: "#1F325F")
    static let row2 = Color(hex: "#294C7F")
    static let readOnlyRow = Color(hex: "#1F233E")
    static let tabDivider = Color(hex: "#192649")
    static let barDivider = Color(hex: "#57739A")
    static let barLine = Color(referenceHex: "#515256")
    static let inactiveTitle = Color(hex: "#C2CEE3")
    static let activeClose = Color(hex: "#A9B7CC")
    static let selectedPill = Color(hex: "#C8D2DF")
    static let selectedInk = Color(hex: "#1D1B1B")
    static let openButton = Color(hex: "#203B63")
    static let readOnlyPill = Color(hex: "#33354A")
    static let discBar = Color(hex: "#537098")
    static let discCapsule = Color(hex: "#434546")
    static let capsule = Color(hex: "#292C2C")
    static let capsuleBorder = Color(hex: "#686B70")
    static let selectedWidth = Color(hex: "#484A4D")
    static let selectedTool = Color(hex: "#398494")
    static let popover = Color(hex: "#1B1C1C")
    static let card = Color(hex: "#2A2C2C")
    static let separator = Color(referenceHex: "#686A6C")
}

/// Row 2 positions. Left and right groups hang on their edges, the centre group on the middle of the bar;
/// narrow windows first shift and then compress the centre pitch.
struct ToolbarLayout: Equatable {
    static let sidebarX: CGFloat = 22
    static let searchX: CGFloat = 66
    static let assistantX: CGFloat = 111
    static let documentModeX: CGFloat = 155
    /// Distances from the trailing edge.
    static let newPageInset: CGFloat = 110
    static let shareInset: CGFloat = 66
    static let moreInset: CGFloat = 22
    /// Offsets from the centre of the group (590 at a width of 1180).
    static let leadingDivider: CGFloat = -159.5
    static let chevron: CGFloat = 67
    static let trailingDivider: CGFloat = 93
    static let microphone: CGFloat = 120.5
    /// Centre of the 55 pt frame holding the accessories icon (760) and its chevron (779.5).
    static let accessories: CGFloat = 182.5

    private static let leftEnd: CGFloat = 177
    private static let rightInset: CGFloat = 132
    private static let halfSpan: CGFloat = 210
    private static let minimumScale: CGFloat = 0.84
    static let minimumWidth: CGFloat = 662

    let width: CGFloat
    let scale: CGFloat
    let centre: CGFloat

    init(available: CGFloat) {
        let rowWidth: CGFloat = max(Self.minimumWidth, available)
        let region: CGFloat = rowWidth - Self.leftEnd - Self.rightInset
        let fitted: CGFloat = min(1, max(Self.minimumScale, region / (2 * Self.halfSpan)))
        let half: CGFloat = Self.halfSpan * fitted
        let lower: CGFloat = Self.leftEnd + half
        let upper: CGFloat = rowWidth - Self.rightInset - half
        width = rowWidth
        scale = fitted
        centre = min(max(rowWidth / 2, lower), upper)
    }

    func x(_ offset: CGFloat) -> CGFloat { centre + offset * scale }

    /// Keep a slot's target fixed while its highlight expands. At split-view widths
    /// the first target must also clear the read-only button immediately to its left.
    func hitWidth(for item: ToolStripItem) -> CGFloat {
        let preferred = item.showsChevron ? Self.expandedPill : ReferenceLayout.button
        let pitch = ReferenceLayout.toolPitch * scale
        let width = min(preferred, pitch)
        return item == .lasso ? min(width, 2 * (x(item.offset) - Self.leftEnd)) : width
    }

    /// In photos 0884 and 0890 the 24 pt art is 8 pt left of the slot centre.
    /// The chevron is centred 12 pt right and 1 pt below it.
    static let expandedPill: CGFloat = 46
    static let expandedIconX: CGFloat = -8
    static let chevronOffset = CGSize(width: 12, height: 1)
}

/// The ink capsule of row 3: full width, or with one stroke button and as many colours as fit.
struct InkRowLayout: Equatable {
    static let fullWidth: CGFloat = 620
    /// Undo pill plus margin, mirrored on the other side of a centred capsule.
    static let sideRoom: CGFloat = 104

    let narrow: Bool
    let width: CGFloat
    let colorsWidth: CGFloat

    static func resolve(canvasWidth: CGFloat, sidebarOpen: Bool) -> InkRowLayout {
        if !sidebarOpen && canvasWidth - 2 * sideRoom >= fullWidth {
            return InkRowLayout(narrow: false, width: fullWidth, colorsWidth: 292.5)
        }
        let room: CGFloat = max(0, min(fullWidth, canvasWidth - 112))
        let fitting: Int = Int((room - 240) / 44)
        let count: Int = max(1, min(5, fitting))
        let colors: CGFloat = CGFloat(count) * 44
        return InkRowLayout(narrow: true, width: 240 + colors, colorsWidth: colors)
    }
}

/// The three stacked lines that stand for "stroke style".
struct StrokeStyleGlyph: View {
    var body: some View {
        VStack(spacing: 4) {
            Rectangle().fill(.white.opacity(0.9)).frame(width: 16, height: 1.5)
            Capsule().fill(.white.opacity(0.45)).frame(width: 16, height: 4)
            Capsule().fill(.white.opacity(0.45)).frame(width: 16, height: 5)
        }
    }
}
