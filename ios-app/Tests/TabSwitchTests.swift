import XCTest
import SwiftUI
import UIKit
@testable import NullMini

@MainActor final class TabSwitchTests: XCTestCase {
    func testBurstOfTabSwitchesNeverRestartsFadeFromBlank() {
        var gate = TabCrossFade.Gate()
        gate.request(at: 0)
        XCTAssertTrue(gate.consume(at: 0, reduceMotion: false))
        XCTAssertFalse(gate.consume(at: 0.01, reduceMotion: false))
        for time in [0.1, 0.2, 0.3] {
            gate.request(at: time)
            XCTAssertFalse(gate.consume(at: time, reduceMotion: false))
        }
        gate.request(at: 0.5)
        XCTAssertTrue(gate.consume(at: 0.5, reduceMotion: false))
    }

    func testReducedMotionAndExpiredRequestsLeaveNoPendingFade() {
        var gate = TabCrossFade.Gate()
        gate.request(at: 0)
        XCTAssertFalse(gate.consume(at: 0.01, reduceMotion: true))
        XCTAssertFalse(gate.consume(at: 0.5, reduceMotion: false))
        gate.request(at: 1)
        XCTAssertFalse(gate.consume(at: 2, reduceMotion: false))
        gate.request(at: 2.01)
        XCTAssertTrue(gate.consume(at: 2.02, reduceMotion: false))
    }

    private func views<T: UIView>(in view: UIView) -> [T] {
        ((view as? T).map { [$0] } ?? []) + view.subviews.flatMap { views(in: $0) as [T] }
    }

    /// Up to 10 s for a canvas other than `other`, because a loaded simulator is slow, then a second to settle.
    private func waitForCanvas(in root: UIView, other: UIView?) async throws {
        for _ in 0..<200 {
            let found: [NotebookViewport] = views(in: root)
            if found.count == 1, let canvas = found.first, canvas !== other { break }
            try await Task.sleep(for: .milliseconds(50))
        }
        try await Task.sleep(for: .seconds(1))
    }

    /// Switching tabs rebuilds the editor; its page must be on screen, with nothing hiding it.
    func testPageIsVisibleAfterSwitchingTabs() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = LibraryStore(root: root)
        let first: NullMini.LibraryItem = try XCTUnwrap(store.add(title: "Erstes", color: "#FFFFFF"))
        let second: NullMini.LibraryItem = try XCTUnwrap(store.add(title: "Zweites", color: "#FFFFFF"))
        store.open(second.id)
        store.open(first.id)
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: scene)
        window.frame = CGRect(x: 0, y: 0, width: 1180, height: 820)
        let host = UIHostingController(rootView: RootView().environmentObject(store).preferredColorScheme(.dark))
        window.rootViewController = host
        window.makeKeyAndVisible()
        defer { window.isHidden = true }
        try await waitForCanvas(in: host.view, other: nil)
        let before: [NotebookViewport] = views(in: host.view)
        let old: NotebookViewport = try XCTUnwrap(before.first)

        TabCrossFade.request()
        store.active = second.id
        try await waitForCanvas(in: host.view, other: old)

        let canvases: [NotebookViewport] = views(in: host.view)
        XCTAssertEqual(canvases.count, 1)
        let canvas: NotebookViewport = try XCTUnwrap(canvases.first)
        XCTAssertFalse(canvas === old, "the canvas of the new notebook")
        let markers: [ActiveTabMarker.Marker] = views(in: host.view)
        XCTAssertEqual(markers.map { $0.title }, ["Zweites"])
        var view: UIView? = canvas
        while let current = view {
            XCTAssertFalse(current.isHidden, "\(type(of: current))")
            XCTAssertGreaterThan(current.alpha, 0.99, "\(type(of: current))")
            XCTAssertGreaterThan(current.layer.presentation()?.opacity ?? current.layer.opacity, 0.99, "\(type(of: current))")
            view = current.superview
        }

        // Nothing opaque lies over the page: its centre renders white.
        let centre: CGPoint = canvas.convert(CGPoint(x: canvas.bounds.midX, y: canvas.bounds.midY), to: window)
        let format = UIGraphicsImageRendererFormat(); format.scale = 1
        let image = UIGraphicsImageRenderer(size: window.bounds.size, format: format).image { _ in
            host.view.drawHierarchy(in: window.bounds, afterScreenUpdates: true)
        }
        let area = CGRect(x: centre.x - 8, y: centre.y - 8, width: 16, height: 16)
        let crop: CGImage = try XCTUnwrap(image.cgImage?.cropping(to: area))
        var pixel = [UInt8](repeating: 0, count: 4)
        pixel.withUnsafeMutableBytes { bytes in
            let context = CGContext(data: bytes.baseAddress, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
            context?.draw(crop, in: CGRect(x: 0, y: 0, width: 1, height: 1))
        }
        for channel in pixel.prefix(3) { XCTAssertGreaterThan(channel, 225, "page at its centre: \(pixel)") }
    }
}
