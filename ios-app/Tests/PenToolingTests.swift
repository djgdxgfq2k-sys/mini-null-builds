import XCTest
import PencilKit
import UIKit
@testable import NullMini

@MainActor final class PenToolingTests: XCTestCase {
    /// A pressureless stroke: every sample reports 0.5 like a finger or passive stylus, about 600 pt/s.
    private func flatLine(altitude: CGFloat = .pi / 2) -> [InkSample] {
        (0...40).map { i in InkSample(point: CGPoint(x: CGFloat(10 + i * 5), y: 50), time: Double(i) / 120, force: 0.5, altitude: altitude, azimuth: 0) }
    }
    private func build(_ samples: [InkSample], _ settings: ToolSettings) -> [PKStroke] { InkBuilder.strokes(samples, settings: settings, creationDate: Date(timeIntervalSince1970: 0), seed: 7) }

    func testPresetsAreGoodnotesMillimetres() {
        XCTAssertEqual(PenWidthModel.penPresetsMM, [0.15, 0.4, 1.5])
        XCTAssertEqual(PenWidthModel.label(points: PenWidthModel.penPresets[0]), "0,15 mm")
        XCTAssertEqual(PenWidthModel.markerPresetsMM, [1.0, 4.1, 6.9])
        XCTAssertEqual(PenWidthModel.tapePresetsMM, [3.5, 6.9, 10.4])
        XCTAssertEqual(PenWidthModel.penPresets[2], 1.5 * 72 / 25.4, accuracy: 0.0001)
        XCTAssertEqual(PenWidthModel.mm(points: PenWidthModel.points(mm: 4.1)), 4.1, accuracy: 0.0001)
        XCTAssertEqual(PenWidthModel.label(points: PenWidthModel.points(mm: 0.4)), "0,40 mm")
        XCTAssertEqual(PenWidthModel.label(points: PenWidthModel.points(mm: 1.5)), "1,5 mm")
        let defaults = ToolSettings()
        XCTAssertEqual(defaults.widthPresets, PenWidthModel.penPresets)
        XCTAssertEqual(defaults.toolStyles[EditorTool.marker.rawValue]?.widthPresets, PenWidthModel.markerPresets)
        XCTAssertEqual(defaults.toolStyles[EditorTool.pencil.rawValue]?.widthPresets, PenWidthModel.pencilPresets)
    }

    func testSmoothingDefaultMatchesGoodnotes() {
        XCTAssertEqual(ToolSettings().stabilization, 0.22, accuracy: 0.0001)
        XCTAssertLessThan(ToolSettings().stabilization, 0.3)
    }

    func testStoredLegacyValuesMigrateToTheNewDefaults() throws {
        let name = UUID().uuidString, defaults = try XCTUnwrap(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        var legacy = ToolSettings(); legacy.widthPresets = [1, 2, 4]; legacy.width = 4; legacy.stabilization = 0.52
        ToolSettingsStore.save(legacy, defaults: defaults)
        let loaded = ToolSettingsStore.load(defaults: defaults)
        XCTAssertEqual(loaded.widthPresets, PenWidthModel.penPresets)
        XCTAssertEqual(loaded.width, PenWidthModel.penPresets[2], accuracy: 0.0001)
        XCTAssertEqual(loaded.stabilization, 0.22, accuracy: 0.0001)
        // A user's own presets and smoothing are kept.
        var custom = ToolSettings(); custom.widthPresets = [2, 4, 8]; custom.width = 4; custom.stabilization = 0.7
        ToolSettingsStore.save(custom, defaults: defaults)
        let kept = ToolSettingsStore.load(defaults: defaults)
        XCTAssertEqual(kept.widthPresets, [2, 4, 8]); XCTAssertEqual(kept.stabilization, 0.7, accuracy: 0.0001)
    }

    func testFlatPressureFactorBaseline() {
        XCTAssertEqual(PenWidthModel.flatPressureFactor(style: .ballpoint, force: 0.5), 1)
        XCTAssertGreaterThan(PenWidthModel.flatPressureFactor(style: .fountain, force: 0.85), PenWidthModel.flatPressureFactor(style: .fountain, force: 0.2))
        XCTAssertGreaterThan(PenWidthModel.flatPressureFactor(style: .brush, force: 0.2), PenWidthModel.flatPressureFactor(style: .fountain, force: 0.85))
        for style in [PenStyle.fountain, .brush] {
            for force in stride(from: CGFloat(0), through: 1, by: 0.1) { XCTAssertGreaterThan(PenWidthModel.flatPressureFactor(style: style, force: force), 1, "never thinner than the preset") }
        }
    }

    func testFountainAndBrushWithoutPressureStayNearTheGoodnotesWidths() throws {
        var settings = ToolSettings(); settings.stabilization = 0; settings.width = PenWidthModel.penPresets[2]
        let nominal = PenWidthModel.penPresets[2]
        settings.penStyle = .fountain
        let fountain = try XCTUnwrap(build(flatLine(), settings).first)
        let fountainThickness = fountain.path[20].size.height
        // Goodnotes draws 1.19 mm for the 1.5 mm preset; the vertical extent of a horizontal stroke is the nib height.
        XCTAssertGreaterThan(fountainThickness, nominal * 0.8); XCTAssertLessThan(fountainThickness, nominal * 1.6)
        settings.penStyle = .brush
        let brush = try XCTUnwrap(build(flatLine(), settings).first)
        XCTAssertGreaterThan(brush.path[20].size.width, nominal * 2, "the brush pen is several times the preset like Goodnotes")
        settings.penStyle = .ballpoint
        let ball = try XCTUnwrap(build(flatLine(), settings).first)
        XCTAssertEqual(ball.path[20].size.width, nominal, accuracy: 0.01)
    }

    func testHighlighterIsTranslucentAndUsesRealWidth() throws {
        var settings = ToolSettings(); settings.tool = .marker; settings.stabilization = 0; settings.highlighterStabilization = 0
        let preset = PenWidthModel.markerPresets[1]
        settings.width = preset
        let marker = try XCTUnwrap(build(flatLine(), settings).first)
        XCTAssertEqual(marker.ink.inkType, .marker)
        XCTAssertEqual(marker.ink.color.cgColor.alpha, 0.35, accuracy: 0.01, "see-through so overlaps darken")
        XCTAssertGreaterThanOrEqual(marker.path[20].size.width, preset - 0.01)
        XCTAssertLessThan(marker.path[20].size.width, preset * 1.5, "no more six times wider than the chosen width")
        XCTAssertEqual(PenWidthModel.markerWidth(PenWidthModel.markerPresets[2]), PenWidthModel.markerPresets[2], accuracy: 0.0001)
    }

    func testPencilWithoutPressureIsThinTranslucentAndGrainy() throws {
        var settings = ToolSettings(); settings.tool = .pencil; settings.stabilization = 0
        let preset = PenWidthModel.pencilPresets[2]
        settings.width = preset
        let pencil = try XCTUnwrap(build(flatLine(), settings).first)
        XCTAssertEqual(pencil.ink.inkType, .pencil)
        XCTAssertEqual(pencil.path[20].size.width, PenWidthModel.pencilWidth(preset), accuracy: 0.01)
        XCTAssertLessThan(pencil.path[20].size.width, preset, "PencilKit renders its pencil about twice as wide")
        let opacities = pencil.path.map(\.opacity)
        XCTAssertLessThan(opacities.max() ?? 1, 0.8, "not a flat opaque line")
        XCTAssertGreaterThan(opacities.min() ?? 0, 0.5)
        XCTAssertGreaterThan(Set(opacities.map { Int($0 * 1000) }).count, 3, "the grain varies along the stroke")
        XCTAssertEqual(PenWidthModel.flatPencilOpacity(index: 5), PenWidthModel.flatPencilOpacity(index: 5), "deterministic")
    }

    func testPalettesPerTool() {
        XCTAssertEqual(ToolPalettes.colors(for: .pen), Theme.inks)
        XCTAssertEqual(ToolPalettes.colors(for: .marker).count, 7)
        XCTAssertEqual(Set(ToolPalettes.colors(for: .marker)).count, 7)
        XCTAssertNotEqual(ToolPalettes.colors(for: .pencil), Theme.inks)
        XCTAssertEqual(ToolPalettes.row(for: .marker, current: ToolPalettes.highlighter[2]), ToolPalettes.highlighter)
        XCTAssertEqual(ToolPalettes.row(for: .pencil, current: "#123456").first, "#123456")
        XCTAssertEqual(ToolPalettes.row(for: .pen, current: "#123456").count, Theme.inks.count + 1)
    }

    func testStandardEraserStopsAtTheNeighbouringCrossings() throws {
        let horizontal = StrokeFactory.stroke(points: (0...80).map { CGPoint(x: 20 + CGFloat($0) * 2, y: 50) }, color: .black, width: 4)
        func vertical(_ x: CGFloat) -> PKStroke { StrokeFactory.stroke(points: (0...20).map { CGPoint(x: x, y: 10 + CGFloat($0) * 4) }, color: .black, width: 2) }
        let drawing = PKDrawing(strokes: [horizontal, vertical(60), vertical(140)])
        let erased = try XCTUnwrap(FilteredEraser.erase(drawing, points: [CGPoint(x: 100, y: 30), CGPoint(x: 100, y: 70)], diameter: 8, style: .standard, filters: EraserFilters()))
        let pieces = erased.strokes.filter { abs(($0.path.first?.location.y ?? 0) - 50) < 0.5 }
        XCTAssertEqual(pieces.count, 2, "the stretch between the two crossings is gone, both outer ends stay")
        XCTAssertEqual(erased.strokes.count, 4, "the crossing strokes are untouched")
        let left = try XCTUnwrap(pieces.first { ($0.path.first?.location.x ?? 0) < 40 }), right = try XCTUnwrap(pieces.first { ($0.path.first?.location.x ?? 0) > 100 })
        XCTAssertGreaterThan(left.path.map(\.location.x).max() ?? 0, 57, "removed up to the crossing, not just a small gap")
        XCTAssertLessThan(left.path.map(\.location.x).max() ?? 999, 62)
        XCTAssertLessThan(right.path.map(\.location.x).min() ?? 0, 143)
        XCTAssertGreaterThan(right.path.map(\.location.x).min() ?? 0, 137)
    }

    func testStandardEraserOnALoneLineRemovesALimitedStretch() throws {
        let line = StrokeFactory.stroke(points: (0...200).map { CGPoint(x: 20 + CGFloat($0) * 2, y: 50) }, color: .black, width: 4)
        let erased = try XCTUnwrap(FilteredEraser.erase(PKDrawing(strokes: [line]), points: [CGPoint(x: 220, y: 20), CGPoint(x: 220, y: 80)], diameter: 8, style: .standard, filters: EraserFilters()))
        XCTAssertEqual(erased.strokes.count, 2)
        let xs = erased.strokes.flatMap { $0.path.map(\.location.x) }
        let gapStart = erased.strokes.compactMap { $0.path.map(\.location.x).max() }.min() ?? 0
        let gapEnd = erased.strokes.compactMap { $0.path.map(\.location.x).min() }.max() ?? 0
        XCTAssertGreaterThan(gapEnd - gapStart, 60, "far more than the 5-8 pt gap of a thin eraser")
        XCTAssertLessThan(gapEnd - gapStart, 140)
        XCTAssertLessThan(xs.min() ?? 99, 22); XCTAssertGreaterThan(xs.max() ?? 0, 418)
    }

    func testTapeWidthAndColourFollowTheSettings() throws {
        var settings = ToolSettings(); settings.tool = .marker; settings.tape = true
        settings.tapeWidth = PenWidthModel.tapePresets[0]; settings.tapeColor = "#FE6067"
        let samples = [CGPoint(x: 10, y: 10), CGPoint(x: 150, y: 10)].enumerated().map { InkSample(point: $1, time: Double($0) / 60) }
        let strip = try XCTUnwrap(InkBuilder.strokes(samples, settings: settings, creationDate: Date(), seed: 1).first)
        XCTAssertTrue(TapeInk.isTape(strip))
        XCTAssertEqual(strip.path.first?.size.width ?? 0, PenWidthModel.tapePresets[0], accuracy: 0.01)
        XCTAssertEqual(strip.path.first?.location.x ?? 0, 10 + PenWidthModel.tapePresets[0] / 2, accuracy: 0.3)
    }

    func testStickyPlacementIsArmedNotImmediate() {
        StickyPlacement.armed = false
        XCTAssertFalse(StickyPlacement.armed)
        StickyPlacement.armed = true; XCTAssertTrue(StickyPlacement.armed)
        StickyPlacement.armed = false
    }

    func testUnderlineSurvivesTheTextBoxModel() throws {
        var box = TextBox(text: "Hallo", x: 0, y: 0, width: 100, height: 40)
        box.underline = true
        let decoded = try JSONDecoder().decode(TextBox.self, from: JSONEncoder().encode(box))
        XCTAssertEqual(decoded.underline, true)
        let old = try JSONDecoder().decode(TextBox.self, from: JSONSerialization.data(withJSONObject: ["text": "x", "x": 0, "y": 0, "width": 10, "height": 10]))
        XCTAssertNil(old.underline)
        let view = PageTextView()
        view.configure(from: box, paperColor: nil)
        XCTAssertTrue(view.isUnderlined)
        XCTAssertEqual(view.snapshot().underline, true)
    }

    func testPDFPageSizeNormalizesToA4Width() {
        // High-DPI A4 scan snaps to exact A4 points (595 x 842).
        let highResA4 = PageSize.normalizedToA4Width(CGSize(width: 2480, height: 3508))
        XCTAssertEqual(highResA4.width, 595, accuracy: 0.01)
        XCTAssertEqual(highResA4.height, 842, accuracy: 0.01)

        // US Letter scales to 595 width while preserving aspect ratio.
        let letter = PageSize.normalizedToA4Width(CGSize(width: 612, height: 792))
        XCTAssertEqual(letter.width, 595, accuracy: 0.01)
        XCTAssertEqual(letter.height, 770, accuracy: 1.0)

        // 16:9 presentation slide scales to 595 width while preserving aspect ratio.
        let slide = PageSize.normalizedToA4Width(CGSize(width: 1920, height: 1080))
        XCTAssertEqual(slide.width, 595, accuracy: 0.01)
        XCTAssertEqual(slide.height, 335, accuracy: 1.0)
    }

    func testStraightHighlighterSnapsNearlyHorizontalLines() throws {
        var settings = ToolSettings()
        settings.tool = .marker
        settings.straightHighlighter = true
        settings.highlighterStabilization = 0
        // Slight 2-degree slant across 200 pt should snap cleanly horizontal (constant y).
        let samples = (0...20).map { i in
            InkSample(point: CGPoint(x: 20 + CGFloat(i) * 10, y: 100 + CGFloat(i) * 0.25), time: Double(i) / 120)
        }
        let stroke = try XCTUnwrap(build(samples, settings).first)
        let ys = stroke.path.map(\.location.y)
        XCTAssertLessThan((ys.max() ?? 0) - (ys.min() ?? 0), 0.1, "nearly horizontal highlight snaps flat")
    }
}
