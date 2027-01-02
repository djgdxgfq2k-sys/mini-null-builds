import XCTest
import SwiftUI
import UIKit
import Combine
@testable import NullMini

@MainActor private final class PopoverModel: ObservableObject {
    @Published var first = false
    @Published var second = false
    let push = PassthroughSubject<Void, Never>()
}

@MainActor private final class PopoverEnvironment: ObservableObject {
    @Published var text = "eins"
}

/// Written by a KVO handler, which carries no actor.
private final class WidthLog: @unchecked Sendable {
    var seen: [String] = []
}

@MainActor private final class PopoverLog {
    var seen: [String] = []
}

private struct EnvironmentProbe: View {
    @EnvironmentObject private var object: PopoverEnvironment
    let log: PopoverLog
    let name: String

    var body: some View {
        Text(object.text)
            .frame(width: 200, height: 120)
            .onAppear { log.seen.append(name + ":" + object.text) }
            .onChange(of: object.text) { _, text in log.seen.append(name + ":" + text) }
    }
}

private struct NavigationProbe: View {
    let model: PopoverModel
    let log: PopoverLog
    @State private var page: Int?

    var body: some View {
        PopoverPages(page: $page, root: Color.clear.frame(width: 200, height: 100)) { _ in
            Color.clear.frame(width: 240, height: 180)
        }
        .onAppear { log.seen.append(page == nil ? "root" : "detail") }
        .onChange(of: page) { _, value in log.seen.append(value == nil ? "root" : "detail") }
        .onReceive(model.push) { page = 1 }
    }
}

private struct CloseProbe: View {
    @Environment(\.closePopover) private var closePopover
    let model: PopoverModel
    let log: PopoverLog

    var body: some View {
        Color.clear.frame(width: 200, height: 120)
            .onAppear { log.seen.append("shown") }
            .onReceive(model.push) { closePopover?() }
    }
}

private struct CloseHarness: View {
    @ObservedObject var model: PopoverModel
    let log: PopoverLog

    var body: some View {
        Color.blue.frame(width: 44, height: 44)
            .goodnotesPopover(isPresented: $model.first) { CloseProbe(model: model, log: log) }
    }
}

private struct PopoverHarness: View {
    @ObservedObject var model: PopoverModel
    let log: PopoverLog
    var navigation = false

    var body: some View {
        VStack(spacing: 40) {
            Color.blue.frame(width: 44, height: 44)
                .goodnotesPopover(isPresented: $model.first) {
                    if navigation { NavigationProbe(model: model, log: log) } else { EnvironmentProbe(log: log, name: "first") }
                }
            Color.red.frame(width: 44, height: 44)
                .goodnotesPopover(isPresented: $model.second) { EnvironmentProbe(log: log, name: "second") }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
    }
}

@MainActor final class GoodnotesPopoverTests: XCTestCase {
    private func makeWindow(_ root: some View) throws -> UIWindow {
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: scene)
        window.frame = CGRect(x: 0, y: 0, width: 800, height: 800)
        window.rootViewController = UIHostingController(rootView: root)
        window.makeKeyAndVisible()
        return window
    }

    private func wait(_ condition: () -> Bool) async throws {
        // Up to 10 s: presentations are slow in a loaded simulator.
        for _ in 0..<1000 {
            if condition() { return }
            try await Task.sleep(for: .milliseconds(10))
        }
        XCTFail("timed out")
    }

    private func popover(in window: UIWindow) -> GoodnotesPopoverHost? {
        window.rootViewController?.presentedViewController as? GoodnotesPopoverHost
    }

    private func isShown(_ window: UIWindow) -> Bool {
        guard let host = popover(in: window) else { return false }
        return !host.isBeingPresented && !host.isBeingDismissed
    }

    func testDetailBackSwipeRequiresIntentionalHorizontalMotion() {
        let flick = CGSize(width: 34, height: 4)
        let fast = CGSize(width: 104, height: 10)
        XCTAssertTrue(PopoverBackSwipe.shouldReturn(flick, predicted: fast, rtl: false))
        XCTAssertFalse(PopoverBackSwipe.shouldReturn(flick, predicted: flick, rtl: false))
        XCTAssertFalse(PopoverBackSwipe.shouldReturn(fast, predicted: fast, rtl: true))
        let vertical = CGSize(width: 72, height: 110)
        XCTAssertFalse(PopoverBackSwipe.shouldReturn(vertical, predicted: fast, rtl: false))
        XCTAssertFalse(PopoverBackSwipe.shouldReturn(CGSize(width: 12, height: 0), predicted: fast, rtl: false))
        let back = CGSize(width: -74, height: 2)
        XCTAssertTrue(PopoverBackSwipe.shouldReturn(back, predicted: back, rtl: true))
    }

    func testBindingOpensAndClosesAndContentFollowsTheEnvironment() async throws {
        let model = PopoverModel(), environment = PopoverEnvironment(), log = PopoverLog()
        let window = try makeWindow(PopoverHarness(model: model, log: log).environmentObject(environment))
        defer { window.isHidden = true }
        model.first = true
        try await wait { isShown(window) && log.seen.contains("first:eins") }
        XCTAssertTrue(popover(in: window)?.presentationController is UIPopoverPresentationController)
        environment.text = "zwei"
        try await wait { log.seen.contains("first:zwei") }
        model.first = false
        try await wait { window.rootViewController?.presentedViewController == nil }
    }

    func testAPopoverRequestedWhileAnotherLeavesIsShown() async throws {
        let model = PopoverModel(), environment = PopoverEnvironment(), log = PopoverLog()
        let window = try makeWindow(PopoverHarness(model: model, log: log).environmentObject(environment))
        defer { window.isHidden = true }
        model.first = true
        try await wait { isShown(window) }
        model.first = false
        model.second = true
        try await wait { log.seen.contains("second:eins") && isShown(window) }
        XCTAssertTrue(model.second, "the request is not dropped")
        model.second = false
        try await wait { window.rootViewController?.presentedViewController == nil }
    }

    func testOutsideTapAndEscapeCloseWithOurAnimationAndResetTheBinding() async throws {
        let model = PopoverModel(), log = PopoverLog()
        let window = try makeWindow(CloseHarness(model: model, log: log))
        defer { window.isHidden = true }

        model.first = true
        try await wait { popover(in: window)?.phase == .open }
        let first = try XCTUnwrap(popover(in: window))
        let controller = try XCTUnwrap(first.presentationController)
        let presenter = try XCTUnwrap(first.presenter)
        XCTAssertFalse(presenter.presentationControllerShouldDismiss(controller), "the system's own dismissal is refused")
        XCTAssertFalse(model.first)
        try await wait { window.rootViewController?.presentedViewController == nil }
        XCTAssertEqual(first.phase, .closed)

        model.first = true
        try await wait { popover(in: window)?.phase == .open }
        let second = try XCTUnwrap(popover(in: window))
        XCTAssertTrue(second.accessibilityPerformEscape())
        XCTAssertFalse(model.first)
        try await wait { window.rootViewController?.presentedViewController == nil }
        XCTAssertEqual(second.phase, .closed)
    }

    func testNothingStaysHiddenOrScaledAfterOpening() async throws {
        let model = PopoverModel(), log = PopoverLog()
        let window = try makeWindow(CloseHarness(model: model, log: log))
        defer { window.isHidden = true }
        // Twice: the second presentation must be as visible as the first.
        for round in 1...2 {
            model.first = true
            try await wait { popover(in: window)?.phase == .open }
            try await Task.sleep(for: .milliseconds(600))
            let host = try XCTUnwrap(popover(in: window))
            let container = try XCTUnwrap(host.popoverPresentationController?.containerView)
            var view: UIView? = host.view
            while let current = view {
                XCTAssertEqual(current.alpha, 1, "round \(round): \(type(of: current))")
                XCTAssertEqual(current.transform, .identity, "round \(round): \(type(of: current))")
                if current === container { break }
                view = current.superview
            }
            XCTAssertNotNil(view, "the walk ends at the container")
            model.first = false
            try await wait { window.rootViewController?.presentedViewController == nil }
        }
    }

    func testTheNextPopoverDoesNotWaitForTheClosingAnimation() async throws {
        let model = PopoverModel(), environment = PopoverEnvironment(), log = PopoverLog()
        let window = try makeWindow(PopoverHarness(model: model, log: log).environmentObject(environment))
        defer { window.isHidden = true }
        model.first = true
        try await wait { popover(in: window)?.phase == .open }
        let old = try XCTUnwrap(popover(in: window))
        model.first = false
        model.second = true
        try await wait { log.seen.contains("second:eins") && popover(in: window)?.phase == .open }
        XCTAssertFalse(popover(in: window) === old)
        XCTAssertEqual(old.phase, .closed)
        // Two looks at the leaving popover are far below the 0.4 s the eye would notice.
        XCTAssertLessThan(2 * PopoverMotion.retryDelay + PopoverMotion.openDuration, 0.4)
        model.second = false
        try await wait { window.rootViewController?.presentedViewController == nil }
    }

    func testAnInterruptedOpeningStartsFadingOutImmediately() {
        XCTAssertEqual(PopoverMotion.fadeOutDelay(interruptedOpening: true), 0)
        XCTAssertEqual(PopoverMotion.fadeOutDelay(interruptedOpening: false), PopoverMotion.closeDuration / 2)
    }

    func testSegmentHighlightFollowsSelectionAndLeavesTheRimClear() throws {
        for selected in [0, 2, 1, -1] {
            let control = ReferenceSegmentedControl(titles: ["A", "B", "C"], selection: .constant(selected),
                                                    height: 32, track: .black, pill: .white)
                .frame(width: 300).environment(\.layoutDirection, .leftToRight)
            let renderer = ImageRenderer(content: control)
            renderer.scale = 1
            let image = try XCTUnwrap(renderer.uiImage?.cgImage)
            let space = try XCTUnwrap(CGColorSpace(name: CGColorSpace.sRGB))
            var pixels = [UInt8](repeating: 0, count: 300 * 32 * 4)
            try pixels.withUnsafeMutableBytes { bytes in
                let context = try XCTUnwrap(CGContext(data: bytes.baseAddress, width: 300, height: 32,
                                                       bitsPerComponent: 8, bytesPerRow: 1200, space: space,
                                                       bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
                context.draw(image, in: CGRect(x: 0, y: 0, width: 300, height: 32))
            }
            for index in 0..<3 {
                let x = index * 100 + 50
                XCTAssertEqual(pixels[x * 4], 0, "The track stays visible around every segment")
                XCTAssertEqual(pixels[(5 * 300 + x) * 4] > 128, index == selected)
            }
        }
    }

    func testRepositioningRedrawsTheArrowAtTheSameSize() throws {
        let background = GoodnotesPopoverBackground(frame: CGRect(x: 0, y: 0, width: 320, height: 240))
        background.arrowDirection = .up
        background.arrowOffset = -40
        background.layoutIfNeeded()
        let first = try XCTUnwrap(background.outline)
        XCTAssertTrue(first.contains(CGPoint(x: 120, y: 4)))
        background.arrowOffset = 40
        background.layoutIfNeeded()
        let moved = try XCTUnwrap(background.outline)
        XCTAssertFalse(moved.contains(CGPoint(x: 120, y: 4)))
        XCTAssertTrue(moved.contains(CGPoint(x: 200, y: 4)))
        background.arrowDirection = .down
        background.layoutIfNeeded()
        let flipped = try XCTUnwrap(background.outline)
        XCTAssertTrue(flipped.contains(CGPoint(x: 200, y: 236)))
        XCTAssertFalse(flipped.contains(CGPoint(x: 120, y: 236)))
    }

    func testPopoverScalesAboutItsArrowTipInEveryDirection() {
        let bounds = CGRect(x: 0, y: 0, width: 320, height: 240)
        let expected: [(UIPopoverArrowDirection, CGPoint)] = [
            (.up, CGPoint(x: 200, y: 0)), (.down, CGPoint(x: 200, y: 240)),
            (.left, CGPoint(x: 0, y: 160)), (.right, CGPoint(x: 320, y: 160))
        ]
        for (arrow, point) in expected {
            let tip: CGPoint = PopoverShape.tip(in: bounds, arrow: arrow, offset: 40)
            XCTAssertEqual(tip, point, "\(arrow.rawValue)")
            let transform = PopoverMotion.transform(scale: PopoverMotion.openScale, tip: tip, in: bounds)
            // A view's transform acts about its centre.
            let moved = CGPoint(x: tip.x - bounds.midX, y: tip.y - bounds.midY).applying(transform)
            XCTAssertEqual(moved.x + bounds.midX, tip.x, accuracy: 0.001, "\(arrow.rawValue)")
            XCTAssertEqual(moved.y + bounds.midY, tip.y, accuracy: 0.001, "\(arrow.rawValue)")
        }
    }

    func testReopeningStartsAtTheRootPage() async throws {
        let model = PopoverModel(), log = PopoverLog()
        let window = try makeWindow(PopoverHarness(model: model, log: log, navigation: true))
        defer { window.isHidden = true }
        model.first = true
        try await wait { isShown(window) && log.seen == ["root"] }
        model.push.send()
        try await wait { log.seen.last == "detail" }
        model.first = false
        try await wait { window.rootViewController?.presentedViewController == nil }
        model.first = true
        try await wait { isShown(window) && log.seen.last == "root" }
        model.first = false
        try await wait { window.rootViewController?.presentedViewController == nil }
    }

    func testOutlineHasOneRadiusAndKeepsItsArrowInside() {
        XCTAssertEqual(GoodnotesPopoverBackground.cornerRadius, 34)
        XCTAssertEqual(GoodnotesPopoverBackground.arrowHeight(), 13)
        XCTAssertEqual(GoodnotesPopoverBackground.arrowBase(), 30)
        let bounds = CGRect(x: 0, y: 0, width: 320, height: 240)
        let arrows: [UIPopoverArrowDirection] = [.up, .down, .left, .right]
        for arrow in arrows {
            for offset: CGFloat in [-1000, 0, 1000] {
                let box: CGRect = PopoverShape.path(in: bounds, arrow: arrow, offset: offset).boundingBoxOfPath
                XCTAssertTrue(bounds.insetBy(dx: -0.5, dy: -0.5).contains(box), "\(arrow.rawValue) \(offset)")
                // The tip reaches the edge the arrow points at.
                XCTAssertEqual(box.width, 320, accuracy: 1)
                XCTAssertEqual(box.height, 240, accuracy: 1)
            }
        }
        let up = PopoverShape.path(in: bounds, arrow: .up, offset: 0)
        XCTAssertTrue(up.contains(CGPoint(x: 160, y: 4)))
        XCTAssertFalse(up.contains(CGPoint(x: 100, y: 4)))
        XCTAssertFalse(up.contains(CGPoint(x: 3, y: 16)), "rounded corner")
    }

    func testArrowEdgeIsKeptUnlessOnlyTheOtherSideHasRoom() {
        let bounds = CGRect(x: 0, y: 0, width: 800, height: 800)
        let top = CGRect(x: 400, y: 50, width: 40, height: 40)
        let low = CGRect(x: 400, y: 700, width: 40, height: 40)
        let size = CGSize(width: 300, height: 400)
        XCTAssertEqual(PopoverShape.directions(for: .top, anchor: top, bounds: bounds, size: size), .up)
        XCTAssertEqual(PopoverShape.directions(for: .bottom, anchor: low, bounds: bounds, size: size), .down)
        XCTAssertEqual(PopoverShape.directions(for: .top, anchor: low, bounds: bounds, size: size), [.up, .down])
    }

    func testSidebarStartsAsItLookedAndSlidesIntoPlace() {
        let motion = CanvasMotion.resolve(width: 1180, drawer: 320, opening: true, pageWidth: 1000, zoom: 1.132,
                                          contentWidth: 1132, whiteboard: false, centred: false)
        XCTAssertEqual(motion.travel, 160)
        XCTAssertEqual(motion.scale, 1132.0 / 812.0, accuracy: 0.001)
        let zoomed = CanvasMotion.resolve(width: 1180, drawer: 320, opening: true, pageWidth: 1000, zoom: 2,
                                          contentWidth: 2000, whiteboard: false, centred: false)
        XCTAssertEqual(zoomed, CanvasMotion(travel: 320, scale: 1, anchor: .top))

        var slide = SidebarSlide(nil)
        slide.prepare(.pages, drawer: 320, motion: motion)
        XCTAssertTrue(slide.reserved)
        XCTAssertEqual(slide.reveal, 0)
        XCTAssertEqual(slide.shift, -160)
        XCTAssertEqual(slide.lead, -320)
        XCTAssertEqual(slide.scale, motion.scale)
        slide.slide()
        XCTAssertEqual([slide.reveal, slide.shift, slide.lead, slide.scale], [1, 0, 0, 1])
        let opened = slide.generation
        slide.prepare(nil, drawer: 320, motion: CanvasMotion(travel: 160, scale: 0.7, anchor: .top))
        XCTAssertNotEqual(slide.generation, opened, "a pending step of the opening is void")
        XCTAssertEqual([slide.reveal, slide.shift, slide.lead, slide.scale], [1, 160, 320, 0.7])
        XCTAssertEqual(slide.panel, .pages, "the content stays while it leaves")
        slide.slide()
        XCTAssertEqual([slide.reveal, slide.shift, slide.lead, slide.scale], [0, 0, 0, 1])
        XCTAssertEqual(SidebarSlide(.search).reveal, 1, "a start sidebar is there from the first frame")
    }

    func testSidebarSlideChangesTheCanvasWidthOnce() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = LibraryStore(root: root)
        let book = try XCTUnwrap(store.items.first(where: { !$0.folder }))
        let requests = PassthroughSubject<EditorPanel?, Never>()
        var editor = EditorView(bookID: book.id)
        editor.sidebarRequests = requests.eraseToAnyPublisher()
        let window = try makeWindow(editor.environmentObject(store))
        defer { window.isHidden = true }
        window.frame = CGRect(x: 0, y: 0, width: 1180, height: 820)
        try await wait { (canvas(in: window)?.bounds.width ?? 0) > 1000 }
        try await Task.sleep(for: .milliseconds(300))
        let viewport = try XCTUnwrap(canvas(in: window))
        let widths = WidthLog()
        let observation = viewport.layer.observe(\.bounds, options: [.old, .new]) { _, change in
            if let old = change.oldValue?.width, let new = change.newValue?.width, old != new { widths.seen.append("\(new)") }
        }
        defer { observation.invalidate() }
        let initialWidth = viewport.bounds.width
        requests.send(.pages)
        try await wait { widths.seen.count >= 1 && viewport.bounds.width < initialWidth }
        // Observe through the transition, not just its first layout on a slow host.
        try await Task.sleep(for: .milliseconds(700))
        XCTAssertEqual(widths.seen.count, 1, "opening: \(widths.seen)")
        requests.send(nil)
        try await wait { widths.seen.count >= 2 && abs(viewport.bounds.width - initialWidth) < 1 }
        try await Task.sleep(for: .milliseconds(700))
        XCTAssertEqual(widths.seen.count, 2, "closing: \(widths.seen)")
        XCTAssertEqual(viewport.bounds.width, initialWidth, accuracy: 1)
    }

    private func canvas(in view: UIView) -> NotebookViewport? {
        if let found = view as? NotebookViewport { return found }
        for child in view.subviews {
            if let found = canvas(in: child) { return found }
        }
        return nil
    }

    func testContentClosesThePopoverAndNotItsPresenter() async throws {
        let model = PopoverModel(), log = PopoverLog()
        let window = try makeWindow(Color.black)
        defer { window.isHidden = true }
        let screen = UIHostingController(rootView: CloseHarness(model: model, log: log))
        screen.modalPresentationStyle = .fullScreen
        window.rootViewController?.present(screen, animated: false)
        model.first = true
        try await wait { (screen.presentedViewController as? GoodnotesPopoverHost)?.isBeingPresented == false && log.seen == ["shown"] }
        try await Task.sleep(for: .milliseconds(400))
        model.push.send()
        try await wait { screen.presentedViewController == nil }
        XCTAssertFalse(model.first)
        XCTAssertTrue(window.rootViewController?.presentedViewController === screen, "the screen behind stays")
        window.rootViewController?.dismiss(animated: false)
    }

    func testToolOptionsNeverStackAPopover() throws {
        let file = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Sources/UI/ToolOptionsView.swift")
        try XCTSkipUnless(FileManager.default.isReadableFile(atPath: file.path), "Sources are not on this machine")
        let source = try String(contentsOf: file, encoding: .utf8)
        XCTAssertFalse(source.contains("goodnotesPopover"))
        XCTAssertFalse(source.contains(".popover("))
    }
}
