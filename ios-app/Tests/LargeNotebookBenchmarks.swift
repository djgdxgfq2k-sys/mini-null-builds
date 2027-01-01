import XCTest
import PencilKit
import UIKit
import Darwin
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

    func test500PagesOpenScrollAndZoom() async throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["NULLMINI_BENCHMARK"] == "1", "Opt-in large notebook benchmark")
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let pages = try fixture(root)
        // A real user leaves time for PencilKit's asynchronous recognition/rendering to
        // settle between jumps. Tight synchronous churn overloaded the simulator's
        // handwriting daemon; sample each operation separately from the settle time.
        for iteration in 1...3 {
            let initial = try residentBytes()
            var peak = initial
            var elapsed: CFTimeInterval = 0
            do {
                let viewport = NotebookViewport(directory: root, commands: CanvasCommands())
                viewport.frame = CGRect(x: 0, y: 0, width: 1180, height: 706)
                for index in [0, 1, 2, 249, 499, 249] {
                    print("LargeNotebookBenchmark iteration=\(iteration) page=\(index)")
                    let start = CACurrentMediaTime()
                    autoreleasepool {
                        viewport.synchronize(pages: pages, settings: ToolSettings(), selected: index)
                        viewport.layoutIfNeeded()
                    }
                    elapsed += CACurrentMediaTime() - start
                    XCTAssertEqual(viewport.visiblePageIndex, index)
                    XCTAssertLessThanOrEqual(viewport.livePageCount, 16)
                    peak = max(peak, try residentBytes())
                    // Yield the main actor and let pending PencilKit work complete.
                    try await Task.sleep(for: .seconds(1))
                    peak = max(peak, try residentBytes())
                }
                print("LargeNotebookBenchmark iteration=\(iteration) zoom")
                let start = CACurrentMediaTime()
                try autoreleasepool {
                    let page = try XCTUnwrap(viewport.coordinator(for: pages[249].id)?.viewport)
                    let size = CGSize(width: viewport.scroll.bounds.width / 3, height: viewport.scroll.bounds.height / 3)
                    let frame = page.content.frame
                    let target = CGRect(x: frame.midX - size.width / 2, y: frame.midY - size.height / 2,
                                        width: size.width, height: size.height)
                    let beforeZoom = viewport.scroll.zoomScale
                    viewport.scroll.zoom(to: target, animated: false)
                    viewport.layoutIfNeeded()
                    viewport.flush()
                    XCTAssertGreaterThan(viewport.scroll.zoomScale, beforeZoom)
                    XCTAssertEqual(viewport.visiblePageIndex, 249)
                    XCTAssertNotNil(viewport.coordinator(for: pages[249].id))
                    XCTAssertLessThanOrEqual(viewport.livePageCount, 16)
                }
                elapsed += CACurrentMediaTime() - start
                peak = max(peak, try residentBytes())
                try await Task.sleep(for: .seconds(1))
                peak = max(peak, try residentBytes())
                // Close the notebook explicitly, as a user would, before the next open.
                viewport.synchronize(pages: [], settings: ToolSettings(), selected: 0)
                XCTAssertEqual(viewport.livePageCount, 0)
            }
            try await Task.sleep(for: .seconds(2))
            let final = try residentBytes()
            peak = max(peak, final)
            print("LargeNotebookBenchmark iteration=\(iteration) activeElapsedSeconds=\(elapsed) rssStartBytes=\(initial) rssSampledPeakBytes=\(peak) rssEndBytes=\(final)")
        }
        XCTAssertEqual(try DrawingDisk.load(root, pages[249].id).strokes.count, 250)
    }

    private func residentBytes() throws -> UInt64 {
        var info = mach_task_basic_info()
        var count = mach_msg_type_number_t(MemoryLayout<mach_task_basic_info>.size / MemoryLayout<integer_t>.size)
        let capacity = Int(count)
        let status = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: capacity) {
                task_info(mach_task_self_, task_flavor_t(MACH_TASK_BASIC_INFO), $0, &count)
            }
        }
        return try XCTUnwrap(status == KERN_SUCCESS ? UInt64(info.resident_size) : nil, "Direct process RSS unavailable")
    }
}
