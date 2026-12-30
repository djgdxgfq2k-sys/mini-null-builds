import PencilKit
import SwiftUI
import UIKit
import XCTest
@testable import NullMini

@MainActor final class ChromeAssetsTests: XCTestCase {
    func testToolTapOutcomes() {
        XCTAssertEqual(ToolTap.resolve(selected: false, hasOptions: true, optionsOpen: false), .select)
        XCTAssertEqual(ToolTap.resolve(selected: true, hasOptions: false, optionsOpen: false), ToolTap.none)
        XCTAssertEqual(ToolTap.resolve(selected: true, hasOptions: true, optionsOpen: false), .openOptions)
        XCTAssertEqual(ToolTap.resolve(selected: true, hasOptions: true, optionsOpen: true), .closeOptions)
    }

    func testFirstTapOnEveryToolOnlySelects() {
        for item in ToolStripItem.allCases {
            for open in [false, true] {
                XCTAssertEqual(ToolTap.resolve(selected: false, hasOptions: true, optionsOpen: open), .select, item.rawValue)
            }
        }
    }

    func testSecondTapOnEveryToolTogglesItsRowOrItsOptions() {
        let withRow: Set<EditorTool> = [.pen, .pencil, .marker, .shapes, .eraser, .geometry, .text]
        let withPopover: Set<EditorTool> = [.lasso, .laser]
        for tool in EditorTool.allCases {
            let hasRow = ContextRow.resolve(tool: tool, readOnly: false) != nil
            XCTAssertEqual(hasRow, withRow.contains(tool), tool.rawValue)
            let hasOptions = hasRow || withPopover.contains(tool)
            let closed = ToolTap.resolve(selected: true, hasRow: hasRow, hasOptions: hasOptions, optionsOpen: false)
            let open = ToolTap.resolve(selected: true, hasRow: hasRow, hasOptions: hasOptions, optionsOpen: true)
            if withRow.contains(tool) {
                // Also with a popover open: it closes and the row goes, none is opened.
                XCTAssertEqual(closed, .toggleRow, tool.rawValue)
                XCTAssertEqual(open, .toggleRow, tool.rawValue)
                XCTAssertNil(ContextRow.resolve(tool: tool, readOnly: false, hidden: true), tool.rawValue)
                XCTAssertNotNil(ContextRow.resolve(tool: tool, readOnly: false, hidden: false), tool.rawValue)
            } else if withPopover.contains(tool) {
                XCTAssertEqual(closed, .openOptions, tool.rawValue)
                XCTAssertEqual(open, .closeOptions, tool.rawValue)
            } else {
                XCTAssertEqual(closed, ToolTap.none, tool.rawValue)
            }
        }
    }

    func testContextRowForEveryTool() {
        let expected: [EditorTool: ContextRow] = [.pen: .ink, .pencil: .ink, .marker: .ink, .shapes: .ink, .eraser: .eraser, .geometry: .shapes, .text: .text]
        for tool in EditorTool.allCases {
            XCTAssertEqual(ContextRow.resolve(tool: tool, readOnly: false), expected[tool], tool.rawValue)
            XCTAssertNil(ContextRow.resolve(tool: tool, readOnly: true), tool.rawValue)
        }
        XCTAssertEqual(ContextRow.ink.width, 620)
        XCTAssertEqual(ContextRow.eraser.width, 362)
        XCTAssertEqual(ContextRow.shapes.width, 459)
        XCTAssertEqual(ContextRow.text.width, 500)
    }

    func testRowTwoOrderAndCentres() {
        XCTAssertEqual(ToolStripItem.allCases, [.lasso, .writing, .eraser, .shapes, .laser])
        let layout = ToolbarLayout(available: 1180)
        XCTAssertEqual(ToolStripItem.allCases.map { layout.x($0.offset) }, [403.5, 458, 508, 558, 608])
        let others: [CGFloat] = [ToolbarLayout.leadingDivider, ToolbarLayout.chevron, ToolbarLayout.trailingDivider, ToolbarLayout.microphone]
        XCTAssertEqual(others.map { layout.x($0) }, [430.5, 657, 683, 710.5])
        XCTAssertEqual(ToolStripItem.visible(ToolSettings()), ToolStripItem.allCases)
    }

    func testNarrowRowTwoNeverOverlaps() {
        for width in [CGFloat(1180), 820, 700, 662, 500] {
            let layout = ToolbarLayout(available: width)
            // The widened lasso pill clears the 36 pt pill at 155; the chevron at 790 clears the new page button.
            XCTAssertGreaterThanOrEqual(layout.x(ToolStripItem.lasso.offset) - 23, 173, "\(width)")
            XCTAssertLessThanOrEqual(layout.x(ToolbarLayout.accessories) + 22.5, layout.width - 132, "\(width)")
            XCTAssertGreaterThanOrEqual(layout.x(ToolStripItem.writing.offset) - layout.x(ToolStripItem.lasso.offset), 41, "\(width)")
        }
    }

    func testToolHitAreasStaySeparateAcrossSplitViewWidths() {
        for points in 640...840 {
            let layout = ToolbarLayout(available: CGFloat(points))
            var previousEnd = ToolbarLayout.documentModeX + ReferenceLayout.button / 2
            for slot in ToolStripItem.allCases {
                let center = layout.x(slot.offset)
                let width = layout.hitWidth(for: slot)
                XCTAssertGreaterThanOrEqual(width, 39)
                XCTAssertGreaterThanOrEqual(center - width / 2, previousEnd - 0.001, "\(points) pt, \(slot)")
                previousEnd = center + width / 2
            }
            XCTAssertLessThanOrEqual(previousEnd, layout.x(ToolbarLayout.chevron) - 18)
        }
    }

    func testExpandedLassoAndLaserArtworkMatchesPhotoCentres() {
        let layout = ToolbarLayout(available: 1180)
        let slots: [(ToolStripItem, CGFloat)] = [(.lasso, 403.5), (.laser, 608)]
        for (slot, center) in slots {
            XCTAssertEqual(layout.hitWidth(for: slot), 46)
            XCTAssertEqual(layout.x(slot.offset) + ToolbarLayout.expandedIconX, center - 8)
            XCTAssertEqual(layout.x(slot.offset) + ToolbarLayout.chevronOffset.width, center + 12)
        }
    }

    func testBorrowedToolKeepsOneSlotAndRespectsHiddenLaserWhenDone() {
        var settings = ToolSettings()
        for tool in [EditorTool.text, .elements, .hand] {
            settings.tool = tool
            XCTAssertEqual(ToolStripItem.displayed(settings), ToolStripItem.allCases)
            settings.toolbarTools.remove(.laser)
            XCTAssertEqual(ToolStripItem.displayed(settings), ToolStripItem.allCases)
            settings.tool = .pen
            XCTAssertFalse(ToolStripItem.displayed(settings).contains(.laser))
            settings.toolbarTools.insert(.laser)
        }
    }

    func testEraserModeChangesBothCatalogAndFallbackArtwork() throws {
        var settings = ToolSettings()
        let names: [EraserStyle: String] = [.stroke: "stroke", .precision: "precision", .standard: "standard"]
        for (style, suffix) in names {
            settings.eraserStyle = style
            let asset = ToolStripItem.eraser.asset(settings)
            XCTAssertEqual(asset, "newToolbar/eraser/eraser_" + suffix)
            for name in [asset, asset + "_selected"] {
                if let toolbar = OriginalAssets.toolbar {
                    XCTAssertNotNil(OriginalAssets.image(name, in: toolbar), name)
                }
                let kind = try XCTUnwrap(EditorGlyph.kind(for: name))
                guard case .eraser(let rendered) = kind else { return XCTFail(name) }
                XCTAssertEqual(rendered, style)
            }
        }
    }

    func testWritingButtonRemembersTheLastWritingTool() {
        var settings = ToolSettings()
        XCTAssertEqual(ToolStripItem.writing.tool(settings), .pen)
        settings.tool = .shapes
        settings.tool = .eraser
        XCTAssertFalse(ToolStripItem.writing.isSelected(settings))
        ToolStripItem.writing.select(in: &settings)
        XCTAssertEqual(settings.tool, .shapes)
        XCTAssertTrue(ToolStripItem.writing.isSelected(settings))
    }

    func testStoredWritingToolSurvivesAndOldSettingsStillLoad() throws {
        let suite = "chrome-" + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        var old = ToolSettings()
        old.tool = .marker
        var json = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(old)) as? [String: Any])
        json.removeValue(forKey: "writingTool")
        defaults.set(try JSONSerialization.data(withJSONObject: json), forKey: "nullmini.toolSettings.v1")
        let loaded = ToolSettingsStore.load(defaults: defaults)
        XCTAssertEqual(loaded.tool, .marker)
        XCTAssertEqual(loaded.writingTool, .marker)
    }

    func testPaletteMigrationKeepsCustomColours() throws {
        XCTAssertEqual(InkColorSlots.count, 12)
        for tool in [EditorTool.pen, .pencil, .marker, .shapes] {
            XCTAssertEqual(InkColorSlots.defaults(tool, tape: false).count, 12, tool.rawValue)
        }
        XCTAssertEqual(InkColorSlots.defaults(.marker, tape: true).count, 12)
        let fallback = InkColorSlots.penDefaults
        let custom = ["#123456", "#ABCDEF", "#F33E3E"]
        let migrated = InkColorSlots.migrated(custom, fallback: fallback)
        XCTAssertEqual(migrated.count, 12)
        XCTAssertEqual(Array(migrated.prefix(3)), custom)
        XCTAssertEqual(migrated.filter { InkColorSlots.same($0, "#F33E3E") }.count, 1)

        let suite = "palette-" + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        XCTAssertEqual(InkColorSlots.load("row", fallback: fallback, from: defaults), fallback)
        defaults.set(custom, forKey: "row")
        XCTAssertEqual(InkColorSlots.load("row", fallback: fallback, from: defaults), migrated)
        defaults.set(migrated, forKey: "row")
        XCTAssertEqual(InkColorSlots.load("row", fallback: fallback, from: defaults), migrated)
    }

    func testDisplayP3AndSRGBSpellingsAreOneColour() {
        XCTAssertTrue(InkColorSlots.same("display-p3:#69A7F8", "#53A9FF"))
        XCTAssertFalse(InkColorSlots.same("#53A9FF", "#4CC64D"))
    }

    func testReplacingTheSecondOfTwoWhiteSlots() {
        let slots = ["#FFFFFF", "#000000", "#FFFFFF"]
        XCTAssertEqual(InkColorSlots.updated(slots, from: "#FFFFFF", to: "#53A9FF", at: 2), ["#FFFFFF", "#000000", "#53A9FF"])
    }

    func testLaserInkIsAlwaysRed() {
        XCTAssertEqual(ToolSettings.laserInk, "#FF2D20")
    }

    func testInkCapsuleNarrowVariant() {
        let wide = InkRowLayout.resolve(canvasWidth: 1180, sidebarOpen: false)
        XCTAssertEqual(wide, InkRowLayout(narrow: false, width: 620, colorsWidth: 292.5))
        let sidebar = InkRowLayout.resolve(canvasWidth: 805, sidebarOpen: true)
        XCTAssertEqual(sidebar, InkRowLayout(narrow: true, width: 460, colorsWidth: 220))
        XCTAssertTrue(InkRowLayout.resolve(canvasWidth: 820, sidebarOpen: false).narrow)
        let tiny = InkRowLayout.resolve(canvasWidth: 445, sidebarOpen: true)
        XCTAssertTrue(tiny.narrow)
        XCTAssertLessThanOrEqual(tiny.width, 445 - 112)
    }

    func testFallbackGlyphsCoverTheToolbarArt() {
        let names = ["newToolbar/document_mode", "nexus/agent", "mediaAndDevices/microphone-01", "newToolbar/accessories3",
                     "newToolbar/writing_tools/writing_tools", "newToolbar/shapes", "newToolbar/laser_pointer_selected"]
        for name in names { XCTAssertNotNil(EditorGlyph.kind(for: name), name) }
    }

    func testSelectedVectorToolsRenderTheirColourAccents() throws {
        let samples: [(EditorGlyph.Kind, Int, Int, Int)] = [
            (.writingPen, 0, 194, 223), (.eraser(.stroke), 0, 194, 223),
            (.lassoRectangle, 185, 244, 254), (.lassoFreehand, 185, 244, 254),
            (.shapes, 200, 218, 116), (.laser, 229, 1, 9)
        ]
        let space = try XCTUnwrap(CGColorSpace(name: CGColorSpace.sRGB))
        for (kind, red, green, blue) in samples {
            let renderer = ImageRenderer(content: EditorGlyph(kind: kind).selectedArtwork)
            renderer.scale = 2
            let image = try XCTUnwrap(renderer.uiImage?.cgImage)
            XCTAssertEqual(image.width, 48)
            XCTAssertEqual(image.height, 48)
            var pixels = [UInt8](repeating: 0, count: 48 * 48 * 4)
            pixels.withUnsafeMutableBytes { bytes in
                let context = CGContext(data: bytes.baseAddress, width: 48, height: 48, bitsPerComponent: 8,
                                        bytesPerRow: 48 * 4, space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
                context?.draw(image, in: CGRect(x: 0, y: 0, width: 48, height: 48))
            }
            let hasAccent = stride(from: 0, to: pixels.count, by: 4).contains { i in
                pixels[i + 3] > 245 && abs(Int(pixels[i]) - red) < 10 &&
                    abs(Int(pixels[i + 1]) - green) < 10 && abs(Int(pixels[i + 2]) - blue) < 10
            }
            XCTAssertTrue(hasAccent, "\(kind)")
        }
    }

    func testFreshInstallMatchesThePhotos() {
        var settings = ToolSettings()
        XCTAssertEqual(settings.color, "#000000")
        XCTAssertEqual(settings.width, PenWidthModel.penPresets[0], accuracy: 0.0001)
        XCTAssertTrue(settings.fillShapes)
        XCTAssertTrue(settings.roundedShapes)
        XCTAssertTrue(settings.straightHighlighter)
        XCTAssertTrue(settings.rectangularLasso)
        XCTAssertFalse(settings.eraserAutoDeselect)
        XCTAssertTrue(settings.eraserFilters.allEnabled)
        settings.tool = .marker
        XCTAssertEqual(settings.color, "#FF0000")
        XCTAssertEqual(settings.width, PenWidthModel.markerPresets[0], accuracy: 0.0001)
        XCTAssertEqual(InkColorSlots.index(of: settings.color, in: InkColorSlots.highlighterDefaults), 6)
        settings.tool = .geometry
        XCTAssertEqual(settings.color, "#FFFFFF")
        settings.tool = .pen
        XCTAssertEqual(settings.color, "#000000")
    }

    func testFillAppliesOnlyToDrawShapeAndShapesBar() throws {
        let square = RecognizedShape(points: [CGPoint(x: 0, y: 0), CGPoint(x: 40, y: 0), CGPoint(x: 40, y: 40), CGPoint(x: 0, y: 40)], closed: true)
        var settings = ToolSettings()
        for tool in [EditorTool.pen, .pencil, .marker] {
            settings.tool = tool
            XCTAssertNil(try XCTUnwrap(PageShape.fromRecognized(square, settings: settings)).fillColor, tool.rawValue)
        }
        for tool in [EditorTool.shapes, .geometry] {
            settings.tool = tool
            XCTAssertNotNil(try XCTUnwrap(PageShape.fromRecognized(square, settings: settings)).fillColor, tool.rawValue)
        }
    }

    func testExistingInstallKeepsOldDefaultsForMissingKeys() throws {
        let suite = "old-defaults-" + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        defaults.set(try JSONSerialization.data(withJSONObject: ["finger": true]), forKey: "nullmini.toolSettings.v1")
        var loaded = ToolSettingsStore.load(defaults: defaults)
        XCTAssertTrue(loaded.finger)
        XCTAssertFalse(loaded.fillShapes)
        XCTAssertFalse(loaded.roundedShapes)
        XCTAssertFalse(loaded.straightHighlighter)
        XCTAssertFalse(loaded.rectangularLasso)
        XCTAssertTrue(loaded.eraserAutoDeselect)
        XCTAssertFalse(loaded.eraserFilters.marker)
        XCTAssertEqual(loaded.color, "display-p3:#69A7F8")
        XCTAssertEqual(loaded.width, PenWidthModel.penPresets[1], accuracy: 0.0001)
        loaded.tool = .marker
        XCTAssertEqual(loaded.color, "display-p3:#EFCB4A")
        XCTAssertEqual(loaded.width, PenWidthModel.markerPresets[1], accuracy: 0.0001)
        loaded.tool = .geometry
        XCTAssertEqual(loaded.color, "display-p3:#69A7F8")
    }

    func testStoredShapeColourIsKept() throws {
        let suite = "shape-colour-" + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        var saved = ToolSettings()
        saved.tool = .geometry
        saved.color = "#4CC64D"
        saved.tool = .pen
        ToolSettingsStore.save(saved, defaults: defaults)
        XCTAssertEqual(ToolSettingsStore.load(defaults: defaults).color(for: .geometry), "#4CC64D")
    }

    func testTabWidthsAndSeparators() {
        XCTAssertEqual(EditorTabLayout.width(available: 1100, count: 0), 552)
        XCTAssertEqual(EditorTabLayout.width(available: 1100, count: 1), 552)
        XCTAssertEqual(EditorTabLayout.width(available: 1100, count: 4), 275)
        XCTAssertEqual(EditorTabLayout.width(available: 1100, count: 10), 196)
        let tabs = ["a", "b", "c"]
        XCTAssertEqual(tabs.indices.map { EditorTabLayout.showsSeparator(at: $0, tabs: tabs, active: "b") }, [true, false, false])
        XCTAssertEqual(tabs.indices.map { EditorTabLayout.showsSeparator(at: $0, tabs: tabs, active: "c") }, [true, true, false])
    }

    func testPageIndicatorHidesAfterLinger() async throws {
        let state = PageIndicatorState(linger: .milliseconds(60))
        XCTAssertFalse(state.visible)
        state.poke()
        state.poke()
        XCTAssertTrue(state.visible)
        for _ in 0..<300 where state.visible { try await Task.sleep(for: .milliseconds(10)) }
        XCTAssertFalse(state.visible)
        state.poke()
        XCTAssertTrue(state.visible, "a later scroll shows it again")
    }

    func testPassthroughRegionIsNotHitWithoutAPopover() {
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 200, height: 200))
        let controller = UIViewController()
        window.rootViewController = controller; window.makeKeyAndVisible()
        let region = PopoverPassthroughView(frame: window.bounds)
        controller.view.addSubview(region)
        XCTAssertFalse(PopoverPassthrough.presentsPopover(window))
        XCTAssertNil(region.hitTest(CGPoint(x: 20, y: 20), with: nil))
        window.isHidden = true
    }

    func testFolderBackTonesMatchTheOriginalSamples() {
        for (front, back) in [("#FF9F49", "#FA861F"), ("#63DD57", "#42D234"), ("#6F44A3", "#593783"), ("#1E1B1B", "#090808")] {
            assertEqualColors(FolderTone.back(front), UIColor(hex: back), front)
        }
    }

    func testDrawnFolderShowsTheSubjectColour() throws {
        try XCTSkipIf(OriginalAssets.library != nil, "Checks the vector folder used without the local catalog")
        let renderer = ImageRenderer(content: FolderArtwork(color: Theme.folders[0]).frame(width: 156, height: 136))
        renderer.scale = 1
        let image = try XCTUnwrap(renderer.uiImage?.cgImage)
        let space = try XCTUnwrap(CGColorSpace(name: CGColorSpace.sRGB))
        var pixels = [UInt8](repeating: 0, count: 156 * 136 * 4)
        pixels.withUnsafeMutableBytes { bytes in
            let context = CGContext(data: bytes.baseAddress, width: 156, height: 136, bitsPerComponent: 8, bytesPerRow: 156 * 4, space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
            context?.draw(image, in: CGRect(x: 0, y: 0, width: 156, height: 136))
        }
        let offset = (68 * 156 + 78) * 4
        let centre = UIColor(red: CGFloat(pixels[offset]) / 255, green: CGFloat(pixels[offset + 1]) / 255, blue: CGFloat(pixels[offset + 2]) / 255, alpha: 1)
        let subject = try XCTUnwrap(UIColor(hex: Theme.folders[0]).cgColor.converted(to: space, intent: .defaultIntent, options: nil))
        assertEqualColors(centre, UIColor(cgColor: subject), "folder front")
    }

    func testAssistantMarkSurvivesSavingAndUserInkStaysUnmarked() throws {
        let mine = stroke(y: 10, seed: 7), theirs = stroke(y: 40, seed: 3)
        let marked = AssistantInk.mark([theirs])
        XCTAssertEqual(marked.first.map { $0.randomSeed & 0xFFFF }, 3)
        let data = PKDrawing(strokes: marked + [mine]).dataRepresentation()
        let loaded = try PKDrawing(data: data).strokes
        XCTAssertEqual(loaded.map(AssistantInk.isMarked), [true, false])
        XCTAssertEqual(HandwritingStroke.collect(from: PKDrawing(strokes: loaded)).map(\.assistant), [true, false])
    }

    func testSynthesisedHandwritingIsMarkedAndTheSeedCannotCarry() throws {
        let high = AssistantInk.mark([stroke(y: 10, seed: 0xFFFF)])
        XCTAssertEqual(high.first.map { $0.randomSeed & 0xFFFF }, 0x7FFF)
        let library = HandwritingLibrary(directory: FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString))
        library.profile.glyphs["a"] = [PKDrawing(strokes: [stroke(y: 10, seed: 1), stroke(y: 40, seed: 2)]).dataRepresentation()]
        let written = try library.synthesize("a", page: CGSize(width: 800, height: 600))
        XCTAssertEqual(written.map(AssistantInk.isMarked), [true, true])
    }

    func testLinesMostlyWrittenByTheAssistantStartUnticked() {
        func ink(_ y: Double, assistant: Bool) -> HandwritingStroke {
            HandwritingStroke(width: 2, points: [[10, y, 0, 0.5, 2], [30, y, 0.1, 0.5, 2]], assistant: assistant)
        }
        let strokes = [ink(10, assistant: true), ink(12, assistant: false), ink(14, assistant: false),
                       ink(110, assistant: true), ink(112, assistant: false), ink(114, assistant: false), ink(116, assistant: false)]
        func line(_ id: String, y: Int) -> [String: Any] { ["line_id": id, "text": "Osmose", "bbox": ["x": 0, "y": y, "width": 100, "height": 40]] }
        let json: [String: Any] = ["lines": [line("third", y: 0), line("quarter", y: 100), ["line_id": "nobox", "text": "Osmose"]]]
        let lines = HandwritingPayload.lines(json, strokes: strokes)
        XCTAssertEqual(lines.map(\.assistant), [true, false, false])
        XCTAssertEqual(lines.map(\.accepted), [false, true, true])
        let sent = HandwritingPayload.confirmation(draft: "d", lines: lines)["lines"] as? [[String: Any]]
        XCTAssertEqual(sent?.map { $0["accepted"] as? Bool }, [false, true, true])
        XCTAssertNil(strokes[0].json["assistant"], "the flag stays on the device")
    }

    private func stroke(y: CGFloat, seed: UInt32) -> PKStroke {
        let points = (0..<8).map { i in
            PKStrokePoint(location: CGPoint(x: 10 + CGFloat(i) * 6, y: y), timeOffset: Double(i) * 0.01,
                          size: CGSize(width: 2, height: 2), opacity: 1, force: 0.5, azimuth: 0, altitude: 1)
        }
        let path = PKStrokePath(controlPoints: points, creationDate: Date())
        return PKStroke(ink: PKInk(.pen, color: .black), path: path, transform: .identity, mask: nil, randomSeed: seed)
    }

    private func components(_ color: UIColor) -> [CGFloat] {
        var red: CGFloat = 0, green: CGFloat = 0, blue: CGFloat = 0, alpha: CGFloat = 0
        color.getRed(&red, green: &green, blue: &blue, alpha: &alpha)
        return [red, green, blue, alpha]
    }

    private func assertEqualColors(_ actual: UIColor, _ expected: UIColor, _ message: String, file: StaticString = #filePath, line: UInt = #line) {
        let a = components(actual), b = components(expected)
        for channel in 0..<3 { XCTAssertEqual(a[channel], b[channel], accuracy: 0.03, message, file: file, line: line) }
    }
}
