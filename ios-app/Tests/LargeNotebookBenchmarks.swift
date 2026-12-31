import XCTest
import PencilKit
import UIKit
@testable import NullMini

@MainActor final class LargeNotebookBenchmarks: XCTestCase {
    private func fixture(_ root: URL) throws -> [NotebookPage] {
        let bounds = CGRect(x: 0, y: 0, width: 595, height: 842)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let image = UIGraphicsImageRenderer(size: bounds.size, format: format).image { c in
            for i in 0..<1500 {
                UIColor(hue: CGFloat(i % 200) / 200, saturation: 0.6, brightness: 0.9, alpha: 1).setFill()
                c.fill(CGRect(x: CGFloat((i * 13) % 595), y: CGFloat((i * 37) % 842), width: 24, height: 24))
            }
        }
        try UIGraphicsPDFRenderer(bounds: bounds).writePDF(to: root.appendingPathComponent("fixture.pdf")) { c in
            for i in 0..<24 {
                c.beginPage()
                image.draw(in: bounds)
                ("Page \(i)" as NSString).draw(at: CGPoint(x: 30, y: 40), withAttributes: nil)
            }
        }
        let pages = (0..<500).map { NotebookPage(pdf: "fixture.pdf", pdfPage: $0 % 24) }
        let strokes = (0..<250).map { row in
            let y = CGFloat(3 * row)
            return StrokeFactory.stroke(points: [CGPoint(x: 10, y: y), CGPoint(x: 550, y: y + 20)], color: .blue, width: 2)
        }
        try DrawingDisk.save(PKDrawing(strokes: strokes), directory: root, page: pages[249].id)
        return pages
    }

    func test500PagesOpenScrollAndZoom() throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["NULLMINI_BENCHMARK"] == "1", "Opt-in large notebook benchmark")
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let pages = try fixture(root)
        let options = XCTMeasureOptions()
        options.iterationCount = 3
        measure(metrics: [XCTClockMetric(), XCTMemoryMetric()], options: options) {
            autoreleasepool {
                let viewport = NotebookViewport(directory: root, commands: CanvasCommands())
                viewport.frame = CGRect(x: 0, y: 0, width: 1180, height: 706)
                for index in [0, 1, 2, 249, 499, 249] {
                    viewport.synchronize(pages: pages, settings: ToolSettings(), selected: index)
                    viewport.layoutIfNeeded()
                    XCTAssertLessThanOrEqual(viewport.livePageCount, 16)
                }
                viewport.scroll.setZoomScale(3, animated: false)
                viewport.flush()
                XCTAssertNotNil(viewport.coordinator(for: pages[249].id))
            }
        }
        XCTAssertEqual(try DrawingDisk.load(root, pages[249].id).strokes.count, 250)
    }
}
