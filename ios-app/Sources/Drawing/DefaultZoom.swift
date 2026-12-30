import CoreGraphics

/// Pure zoom rules for the notebook view: pages open fitted to the width (like Goodnotes) and can be zoomed
/// out until they are clearly smaller than the screen, but not down to a speck.
enum DefaultZoom {
    static let sideMargin: CGFloat = 24
    static let absoluteMinimum: CGFloat = 0.1
    static let absoluteMaximum: CGFloat = 10
    /// Never open larger than this, so tiny pages do not appear blown up.
    static let openingMaximum: CGFloat = 4

    /// Zoom at which `contentWidth` fills `boundsWidth` minus a side margin on both sides.
    static func fitWidth(boundsWidth: CGFloat, contentWidth: CGFloat, margin: CGFloat = sideMargin) -> CGFloat {
        guard boundsWidth.isFinite, contentWidth.isFinite, boundsWidth > 0, contentWidth > 0 else { return 1 }
        let raw = (boundsWidth - 2 * margin) / contentWidth
        guard raw.isFinite else { return 1 }
        return min(openingMaximum, max(absoluteMinimum, raw))
    }

    /// Zoom at which a whole page of `contentHeight` fills the height of the view.
    static func fitHeight(boundsHeight: CGFloat, contentHeight: CGFloat) -> CGFloat {
        guard boundsHeight.isFinite, contentHeight.isFinite, boundsHeight > 0, contentHeight > 0 else { return 1 }
        return boundsHeight / contentHeight
    }

    /// Smallest zoom the user may reach: half of what shows a whole page, so it can get smaller than the screen.
    static func minimumZoom(fitWidth: CGFloat, fitHeight: CGFloat) -> CGFloat {
        min(absoluteMaximum, max(absoluteMinimum, min(fitWidth, fitHeight) * 0.5))
    }

    /// Whether a zoom value counts as "still at the default fit" (no user zoom to preserve).
    static func isAtFit(_ zoom: CGFloat, fit: CGFloat, tolerance: CGFloat = 0.01) -> Bool {
        abs(zoom - fit) <= tolerance * max(1, fit)
    }
}
