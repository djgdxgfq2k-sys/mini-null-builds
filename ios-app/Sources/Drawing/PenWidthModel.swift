import CoreGraphics
import Foundation

/// Pure width, pressure and palette rules for the writing tools. Everything here is free of UIKit state so it can
/// be unit tested. Widths are PDF points (1 pt = 0.3528 mm, `pointsPerMM` = 2.8346); Goodnotes labels are millimetres.
enum PenWidthModel {
    static let pointsPerMM: CGFloat = 72 / 25.4
    static func points(mm: CGFloat) -> CGFloat { mm * pointsPerMM }
    static func mm(points: CGFloat) -> CGFloat { points / pointsPerMM }

    /// Goodnotes 6 width presets as measured on the iPad: pen 0.15 / 0.4 / 1.5 mm, pencil 0.1 / 0.3 / 1.5 mm,
    /// highlighter 1.0 / 4.1 / 6.9 mm, tape 3.5 / 6.9 / 10.4 mm.
    static let penPresetsMM: [CGFloat] = [0.15, 0.4, 1.5]
    static let pencilPresetsMM: [CGFloat] = [0.1, 0.3, 1.5]
    static let markerPresetsMM: [CGFloat] = [1.0, 4.1, 6.9]
    static let tapePresetsMM: [CGFloat] = [3.5, 6.9, 10.4]
    /// The presets older builds stored (unitless "Stärke 1 / 2 / 4" in points).
    static let legacyPresets: [CGFloat] = [1, 2, 4]

    static var penPresets: [CGFloat] { penPresetsMM.map { points(mm: $0) } }
    static var pencilPresets: [CGFloat] { pencilPresetsMM.map { points(mm: $0) } }
    static var markerPresets: [CGFloat] { markerPresetsMM.map { points(mm: $0) } }
    static var tapePresets: [CGFloat] { tapePresetsMM.map { points(mm: $0) } }

    /// Preset points for the tools that keep their own stroke style.
    static func presets(for tool: EditorTool) -> [CGFloat] {
        switch tool {
        case .pencil: return pencilPresets
        case .marker: return markerPresets
        default: return penPresets
        }
    }
    static func isLegacy(_ presets: [CGFloat]) -> Bool {
        presets.count == legacyPresets.count && zip(presets, legacyPresets).allSatisfy { abs($0 - $1) < 0.0001 }
    }

    /// Replaces the unitless 1 / 2 / 4 presets of older builds with the millimetre presets. A style with
    /// presets the user chose themselves is left alone.
    static func migrated(_ style: ToolStrokeStyle, tool: EditorTool) -> ToolStrokeStyle {
        guard isLegacy(style.widthPresets) else { return style }
        let target = presets(for: tool)
        var result = style
        result.widthPresets = target
        if let index = legacyPresets.firstIndex(where: { abs($0 - style.width) < 0.0001 }) { result.width = target[index] } else { result.width = target[1] }
        return result
    }

    /// Short German label such as "0,4 mm" for a width in points.
    static func label(points width: CGFloat) -> String {
        let value = mm(points: width)
        let text = String(format: value < 1 ? "%.2f" : "%.1f", locale: Locale(identifier: "de_DE"), Double(value))
        return text + " mm"
    }

    // MARK: Stroke width without pressure

    /// Default pen smoothing of Goodnotes (22-23 %).
    static let defaultStabilization = 0.22
    /// Values older builds persisted as their default; they are migrated to `defaultStabilization`.
    static let legacyStabilization = 0.52

    /// Fountain and brush pens swell and thin with writing speed when the stylus reports no pressure.
    /// `force` is the speed-derived pseudo pressure of `InkBuilder.applySpeedPressure` (0.2 fast ... 0.85 slow).
    /// The factors are tuned so a stroke drawn with a finger or passive stylus lands near the Goodnotes widths:
    /// fountain 1.19 mm at the 1.5 mm preset, brush several times thicker than the preset.
    static func flatPressureFactor(style: PenStyle, force: CGFloat) -> CGFloat {
        let slow = min(1, max(0, (force - 0.2) / 0.65))
        switch style {
        case .ballpoint: return 1
        case .fountain: return 1.1 + 0.7 * slow
        case .brush: return 2.6 + 0.8 * slow
        }
    }

    /// PencilKit draws its pencil ink about twice as wide as the requested size; the Goodnotes pencil is a thin
    /// 1.5 mm at its widest preset.
    static func pencilWidth(_ width: CGFloat) -> CGFloat { max(0.5, width * 0.5) }
    /// The highlighter width is the real width of the marker (the old unitless "x6" scale is gone).
    static func markerWidth(_ width: CGFloat) -> CGFloat { max(2, width) }

    /// Graphite opacity of one point drawn without pressure: semi transparent with a fine deterministic grain,
    /// instead of one flat opaque line.
    static func flatPencilOpacity(index: Int) -> CGFloat {
        let hash = (UInt32(truncatingIfNeeded: index) &* 2_654_435_761) >> 24
        return 0.58 + 0.14 * CGFloat(hash) / 255
    }
}

/// Default colour rows per writing tool. The pen row keeps `Theme.inks`, whose rendered colours already match
/// the Goodnotes palette within a few RGB units; highlighter, pencil and tape get their own rows like Goodnotes.
enum ToolPalettes {
    static let highlighter = ["#FFD60A", "#FF9F40", "#FF6FA8", "#B08CE8", "#54AAFE", "#4CC74F", "#FF5C5C"]
    static let pencil = ["#000001", "#4D4D4F", "#8A8A8E", "#B8B8BC", "display-p3:#69A7F8", "display-p3:#6FC35D"]
    static let tape = ["#E9B949", "#FE6067", "#F28B82", "#81C995", "#8AB4F8", "#C58AF9", "#BDBBB5"]

    static func colors(for tool: EditorTool) -> [String] {
        switch tool {
        case .pencil: return pencil
        case .marker: return highlighter
        default: return Theme.inks
        }
    }
    /// The row shown in the tool bar: the palette, with the current colour put first when it is not part of it.
    static func row(for tool: EditorTool, current: String) -> [String] {
        let palette = colors(for: tool)
        return palette.contains(current) ? palette : [current] + palette
    }
}
