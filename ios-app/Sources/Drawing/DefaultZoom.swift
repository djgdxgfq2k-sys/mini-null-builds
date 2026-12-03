import CoreGraphics

/// Pure zoom rules for the notebook view: pages open fitted to the width (like Goodnotes) and zooming out
/// stops at that fit instead of letting the page shrink to a speck.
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

    /// Smallest zoom the user may reach: the fitted zoom, as in Goodnotes.
    static func minimumZoom(fit: CGFloat) -> CGFloat {
        min(absoluteMaximum, max(absoluteMinimum, fit))
    }

    /// Whether a zoom value counts as "still at the default fit" (no user zoom to preserve).
    static func isAtFit(_ zoom: CGFloat, fit: CGFloat, tolerance: CGFloat = 0.01) -> Bool {
        abs(zoom - fit) <= tolerance * max(1, fit)
    }
}
