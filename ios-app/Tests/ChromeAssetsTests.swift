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

    func testContextRowForEveryTool() {
        let expected: [EditorTool: ContextRow] = [.pen: .ink, .pencil: .ink, .marker: .ink, .shapes: .ink, .eraser: .eraser, .geometry: .shapes, .text: .text]
        for tool in EditorTool.allCases {
            XCTAssertEqual(ContextRow.resolve(tool: tool, readOnly: false), expected[tool], tool.rawValue)
            XCTAssertNil(ContextRow.resolve(tool: tool, readOnly: true), tool.rawValue)
        }
        XCTAssertEqual(ContextRow.ink.width, 290)
        XCTAssertEqual(ContextRow.eraser.width, 362)
        XCTAssertEqual(ContextRow.shapes.width, 459)
        XCTAssertEqual(ContextRow.text.width, 500)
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
