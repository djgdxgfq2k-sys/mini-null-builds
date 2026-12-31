import SwiftUI
import PencilKit
import UIKit
import Combine

/// One continuous zooming surface (vertical scroll, horizontal swipe/paging, or single infinite whiteboard); every page keeps its own authoritative coordinator.
@MainActor struct NotebookCanvas: UIViewRepresentable {
    let pages: [NotebookPage]
    let directory: URL
    let settings: ToolSettings
    let commands: CanvasCommands
    @Binding var pageIndex: Int
    var zoomState: ZoomState? = nil
    var isInfiniteWhiteboard: Bool = false
    var onPullToAddPage: (() -> Void)? = nil

    func makeUIView(context: Context) -> NotebookViewport {
        let view = NotebookViewport(directory: directory, commands: commands)
        view.onVisiblePage = { [weak view] index in DispatchQueue.main.async { guard view?.visiblePageIndex == index else { return }; if pageIndex != index { pageIndex = index } } }
        view.onPullToAddPage = onPullToAddPage
        view.onZoomOriginChanged = { origin in
            guard let zoomState else { return }
            DispatchQueue.main.async { zoomState.origin = origin }
        }
        view.synchronize(pages: pages, settings: settings, selected: pageIndex, isInfiniteWhiteboard: isInfiniteWhiteboard)
        view.updateZoomOverlay(visible: zoomState?.visible == true, rect: zoomState?.sourceRect ?? .zero)
        return view
    }
    func updateUIView(_ view: NotebookViewport, context: Context) {
        view.onPullToAddPage = onPullToAddPage
        view.onZoomOriginChanged = { origin in
            guard let zoomState else { return }
            DispatchQueue.main.async { zoomState.origin = origin }
        }
        view.synchronize(pages: pages, settings: settings, selected: pageIndex, isInfiniteWhiteboard: isInfiniteWhiteboard)
        view.updateZoomOverlay(visible: zoomState?.visible == true, rect: zoomState?.sourceRect ?? .zero)
    }
    static func dismantleUIView(_ view: NotebookViewport, coordinator: ()) { view.flush() }
}

/// Seamless Retina-crisp tiled background for infinite whiteboards. Draws only within each visible tile rect.
private final class InfiniteWhiteboardPatternView: UIView {
    override class var layerClass: AnyClass { SharpTiledLayer.self }
    private let lock = NSLock()
    private var paper: String
    private var paperColor: String

    init(frame: CGRect, paper: String, paperColor: String) {
        self.paper = paper
        self.paperColor = paperColor
        super.init(frame: frame)
        isUserInteractionEnabled = false
        isOpaque = true
        backgroundColor = UIColor(hex: paperColor)
        if let tiled = layer as? CATiledLayer {
            tiled.levelsOfDetail = 5
            tiled.levelsOfDetailBias = 3
            tiled.tileSize = CGSize(width: 512, height: 512)
        }
    }
    required init?(coder: NSCoder) { nil }

    func update(paper: String, paperColor: String, frame: CGRect) {
        lock.lock()
        let changed = self.paper != paper || self.paperColor != paperColor
        self.paper = paper
        self.paperColor = paperColor
        lock.unlock()
        if self.frame != frame { self.frame = frame }
        if changed {
            backgroundColor = UIColor(hex: paperColor)
            setNeedsDisplay()
        }
    }

    override func draw(_ rect: CGRect) {
        guard let c = UIGraphicsGetCurrentContext() else { return }
        lock.lock()
        let currentPaper = paper
        let currentColor = paperColor
        lock.unlock()
        let bg = UIColor(hex: currentColor)
        c.setFillColor(bg.cgColor)
        c.fill(rect)
        guard currentPaper != "blank" else { return }

        var r: CGFloat = 1, g: CGFloat = 1, b: CGFloat = 1, a: CGFloat = 1
        bg.getRed(&r, green: &g, blue: &b, alpha: &a)
        let luminance = 0.299 * r + 0.587 * g + 0.114 * b
        let patternColor = luminance < 0.35
            ? UIColor(white: 1.0, alpha: 0.18)
            : UIColor(hex: "#D0D2D3")

        let spacing: CGFloat = currentPaper == "wide" ? 28 : 20
        let startX = floor(rect.minX / spacing) * spacing
        let endX = ceil(rect.maxX / spacing) * spacing
        let startY = floor(rect.minY / spacing) * spacing
        let endY = ceil(rect.maxY / spacing) * spacing

        if currentPaper == "dotted" {
            c.setFillColor(patternColor.cgColor)
            let dotSize: CGFloat = 1.6
            let half = dotSize / 2
            var y = startY
            while y <= endY {
                var x = startX
                while x <= endX {
                    c.fillEllipse(in: CGRect(x: x - half, y: y - half, width: dotSize, height: dotSize))
                    x += spacing
                }
                y += spacing
            }
            return
        }

        c.setStrokeColor(patternColor.cgColor)
        c.setLineWidth(0.5)
        var y = startY
        while y <= endY {
            c.move(to: CGPoint(x: rect.minX, y: y))
            c.addLine(to: CGPoint(x: rect.maxX, y: y))
            y += spacing
        }
        if currentPaper == "grid" {
            var x = startX
            while x <= endX {
                c.move(to: CGPoint(x: x, y: rect.minY))
                c.addLine(to: CGPoint(x: x, y: rect.maxY))
                x += spacing
            }
        }
        c.strokePath()
    }
}

@MainActor final class NotebookViewport: UIView, UIScrollViewDelegate, UIGestureRecognizerDelegate {
    private struct Entry {
        var page: NotebookPage
        let viewport: PageViewport
        let coordinator: CanvasSurface.Coordinator
    }
    let scroll = UIScrollView()
    override func didMoveToWindow() {
        super.didMoveToWindow()
        guard window != nil, TabCrossFade.consume() else { return }
        let fade = CABasicAnimation(keyPath: "opacity")
        fade.fromValue = 0
        fade.toValue = 1
        fade.duration = TabCrossFade.duration
        layer.add(fade, forKey: "tabSwitch")
    }
    private let stack = UIView()
    private var entries: [String: Entry] = [:]
    private var placeholders: [String: UIView] = [:]
    private var whiteboardPatterns: [String: InfiniteWhiteboardPatternView] = [:]
    private var pageFrames: [String: CGRect] = [:]
    private var pagePositions: [String: Int] = [:]
    private var orderedFrames: [CGRect] = []
    private var retainedRange: ClosedRange<Int>?
    /// Neighbour pages still to be built while the user scrolls, one per frame.
    private var deferredPages: [String] = []
    private var prefetch: Task<Void, Never>?
    private var currentSettings = ToolSettings()
    private var pages: [NotebookPage] = []
    private var isInfiniteWhiteboard = false
    private static let whiteboardMinZoom: CGFloat = 0.2
    private static let whiteboardMaxZoom: CGFloat = 6.0
    private static let whiteboardInitialZoom: CGFloat = 1.0
    private static let whiteboardEdgeThreshold: CGFloat = 800
    private static let whiteboardExpansionStep: CGFloat = 4000
    private static let whiteboardMaxDimension: CGFloat = 32000
    private var whiteboardLogicalSize: CGSize = .zero
    private var whiteboardOrigin: CGPoint = .zero
    private let whiteboardRecenterPill = UIButton(type: .system)
    private var lastPillZoomPercent: Int = -1
    private var lastPillShowIcon: Bool = false
    private var drawingRevisionCancellable: AnyCancellable?
    private let directory: URL
    private let commands: CanvasCommands
    private var selectedID: String?
    private var lastSize = CGSize.zero
    private var fitted = false
    private var fittedZoomScale: CGFloat = 1
    /// True once the user zoomed away from the fitted width; the fit then stops following size changes.
    private var userZoomed = false
    // Store only the last viewed page. A search result or favourite on another page
    // must still open at its own beginning. Infinite boards have a moving origin.
    private struct ReadingPosition: Codable {
        let pageID: String
        let horizontal: Bool
        let relativeZoom: CGFloat
        let center: CGPoint
    }

    private var readingKey: String { "nullmini.readingPosition." + directory.lastPathComponent }

    private func saveReadingPosition() {
        guard fitted, !isInfiniteWhiteboard, !changingLayout, !LibraryMotion.captureRun,
              !bounds.isEmpty, let selectedID, let frame = pageFrames[selectedID], !frame.isEmpty,
              scroll.zoomScale > 0, fittedZoomScale > 0 else { return }
        let visible = stack.convert(scroll.bounds, from: scroll)
        guard frame.intersects(visible) else { return }
        let center = CGPoint(x: (visible.midX - frame.minX) / frame.width,
                             y: (visible.midY - frame.minY) / frame.height)
        let position = ReadingPosition(pageID: selectedID, horizontal: currentSettings.horizontalPaging,
                                       relativeZoom: scroll.zoomScale / fittedZoomScale, center: center)
        if let data = try? JSONEncoder().encode(position) { UserDefaults.standard.set(data, forKey: readingKey) }
    }

    private func restoreReadingPosition() -> Bool {
        guard !LibraryMotion.captureRun, let selectedID, let page = pageFrames[selectedID],
              let data = UserDefaults.standard.data(forKey: readingKey),
              let saved = try? JSONDecoder().decode(ReadingPosition.self, from: data),
              saved.pageID == selectedID, saved.horizontal == currentSettings.horizontalPaging,
              saved.relativeZoom > 0 else { return false }
        let scale = min(scroll.maximumZoomScale, max(scroll.minimumZoomScale, fittedZoomScale * saved.relativeZoom))
        scroll.zoomScale = scale
        userZoomed = !DefaultZoom.isAtFit(scale, fit: fittedZoomScale)
        centerContent()
        let inset = scroll.contentInset
        let x = (page.minX + saved.center.x * page.width) * scale - bounds.width / 2
        let y = (page.minY + saved.center.y * page.height) * scale - bounds.height / 2
        let offset = CGPoint(x: max(-inset.left, min(x, scroll.contentSize.width + inset.right - bounds.width)),
                             y: max(-inset.top, min(y, scroll.contentSize.height + inset.bottom - bounds.height)))
        scroll.setContentOffset(offset, animated: false)
        return true
    }
    private var changingLayout = false
    private var backgroundObserver: NSObjectProtocol?
    private let pullIndicator = PullAddPageIndicator()
    private let lightHaptic = UIImpactFeedbackGenerator(style: .light)
    private let mediumHaptic = UIImpactFeedbackGenerator(style: .medium)
    private var pullReady = false
    private var pullStarted = false
    private var animateNextPageJump = false
    private var dragStartOffset = CGPoint.zero
    private var zoomOverlayVisible = false
    private var zoomOverlayRect = CGRect.zero
    private let zoomTargetOverlay = ZoomTargetBoxOverlayView()
    private(set) var doubleTap: UITapGestureRecognizer?
    private(set) var longPress: UILongPressGestureRecognizer?
    private(set) var pointerPan: UIPanGestureRecognizer?
    private var inputObserver: AnyCancellable?
    private let inputPreferences: GoodnotesSettingsStore
    private var twoFingerUndo: UITapGestureRecognizer?
    private var threeFingerRedo: UITapGestureRecognizer?
    var onVisiblePage: ((Int) -> Void)?
    var onPullToAddPage: (() -> Void)?
    var onZoomOriginChanged: ((CGPoint) -> Void)?

    init(directory: URL, commands: CanvasCommands, inputPreferences: GoodnotesSettingsStore? = nil) {
        self.directory = directory; self.commands = commands
        self.inputPreferences = inputPreferences ?? GoodnotesSettingsStore.shared
        super.init(frame: .zero)
        backgroundColor = UIColor(hex: "#1B1C1C")
        addSubview(scroll); scroll.addSubview(stack)
        scroll.delegate = self; scroll.minimumZoomScale = 0.1; scroll.maximumZoomScale = PageViewport.maximumZoom
        scroll.panGestureRecognizer.minimumNumberOfTouches = 2
        scroll.panGestureRecognizer.allowedTouchTypes = [NSNumber(value: UITouch.TouchType.direct.rawValue), NSNumber(value: UITouch.TouchType.indirectPointer.rawValue)]
        scroll.bounces = true
        scroll.bouncesZoom = true
        scroll.alwaysBounceVertical = true
        scroll.alwaysBounceHorizontal = true
        scroll.decelerationRate = .normal
        scroll.delaysContentTouches = false
        scroll.canCancelContentTouches = true
        scroll.showsHorizontalScrollIndicator = false

        pullIndicator.alpha = 0
        pullIndicator.isUserInteractionEnabled = false
        addSubview(pullIndicator)

        var pillConfig = UIButton.Configuration.plain()
        pillConfig.baseForegroundColor = UIColor.white.withAlphaComponent(0.94)
        pillConfig.contentInsets = NSDirectionalEdgeInsets(top: 0, leading: 12, bottom: 0, trailing: 12)
        whiteboardRecenterPill.configuration = pillConfig
        whiteboardRecenterPill.backgroundColor = UIColor(hex: "#1C1C1E").withAlphaComponent(0.88)
        whiteboardRecenterPill.layer.cornerRadius = 16
        whiteboardRecenterPill.layer.cornerCurve = .continuous
        whiteboardRecenterPill.layer.borderWidth = 0.75
        whiteboardRecenterPill.layer.borderColor = UIColor.white.withAlphaComponent(0.14).cgColor
        whiteboardRecenterPill.layer.shadowColor = UIColor.black.cgColor
        whiteboardRecenterPill.layer.shadowOpacity = 0.28
        whiteboardRecenterPill.layer.shadowRadius = 8
        whiteboardRecenterPill.layer.shadowOffset = CGSize(width: 0, height: 3)
        whiteboardRecenterPill.accessibilityIdentifier = "whiteboard-recenter-pill"
        whiteboardRecenterPill.accessibilityLabel = "Zoom zurücksetzen und zentrieren"
        whiteboardRecenterPill.isHidden = true
        whiteboardRecenterPill.addTarget(self, action: #selector(handleRecenterWhiteboard), for: .touchUpInside)
        whiteboardRecenterPill.addTarget(self, action: #selector(handleRecenterPillTouchDown), for: .touchDown)
        whiteboardRecenterPill.addTarget(self, action: #selector(handleRecenterPillTouchUp), for: [.touchUpInside, .touchUpOutside, .touchCancel, .touchDragExit])
        addSubview(whiteboardRecenterPill)

        drawingRevisionCancellable = commands.$drawingRevision
            .dropFirst()
            .sink { [weak self] _ in
                Task { @MainActor [weak self] in
                    self?.handleWhiteboardDrawingChanged()
                }
            }

        zoomTargetOverlay.isHidden = true
        zoomTargetOverlay.onMoveOrigin = { [weak self] origin in
            self?.zoomOverlayRect.origin = origin
            self?.onZoomOriginChanged?(origin)
        }

        let palm = CanvasPalmFilter(target: nil, action: nil)
        palm.allowedTouchTypes = [NSNumber(value: UITouch.TouchType.direct.rawValue)]
        palm.delaysTouchesEnded = false
        palm.cancelsTouchesInView = false
        addGestureRecognizer(palm)

        let dt = UITapGestureRecognizer(target: self, action: #selector(handleFingerAction(_:)))
        dt.numberOfTapsRequired = 2; dt.numberOfTouchesRequired = 1
        dt.allowedTouchTypes = [NSNumber(value: UITouch.TouchType.direct.rawValue), NSNumber(value: UITouch.TouchType.indirectPointer.rawValue)]
        dt.cancelsTouchesInView = false
        dt.delegate = self
        doubleTap = dt
        scroll.addGestureRecognizer(dt)
        let press = UILongPressGestureRecognizer(target: self, action: #selector(handleFingerAction(_:)))
        press.allowedTouchTypes = [NSNumber(value: UITouch.TouchType.direct.rawValue)]
        press.delegate = self
        press.cancelsTouchesInView = false
        longPress = press
        scroll.addGestureRecognizer(press)
        // The scroll view has a single minimum touch count for every device.
        // Keep Pencil and pointer drags available when fingers need two contacts.
        let pointer = UIPanGestureRecognizer(target: self, action: #selector(handlePointerPan(_:)))
        pointer.maximumNumberOfTouches = 1
        pointerPan = pointer
        scroll.addGestureRecognizer(pointer)
        inputObserver = self.inputPreferences.$state.sink { [weak self] state in
            self?.configureFingerInput(state)
        }

        // Two-finger tap undo & three-finger tap redo across the whole notebook viewport.
        let undoTap = UITapGestureRecognizer(target: self, action: #selector(handleTwoFingerUndo(_:)))
        undoTap.numberOfTouchesRequired = 2; undoTap.numberOfTapsRequired = 1
        undoTap.allowedTouchTypes = [NSNumber(value: UITouch.TouchType.direct.rawValue)]
        undoTap.cancelsTouchesInView = false; undoTap.delaysTouchesBegan = false; undoTap.delaysTouchesEnded = false
        let redoTap = UITapGestureRecognizer(target: self, action: #selector(handleThreeFingerRedo(_:)))
        redoTap.numberOfTouchesRequired = 3; redoTap.numberOfTapsRequired = 1
        redoTap.allowedTouchTypes = [NSNumber(value: UITouch.TouchType.direct.rawValue)]
        redoTap.cancelsTouchesInView = false; redoTap.delaysTouchesBegan = false; redoTap.delaysTouchesEnded = false
        undoTap.require(toFail: redoTap)
        twoFingerUndo = undoTap; threeFingerRedo = redoTap
        addGestureRecognizer(undoTap)
        addGestureRecognizer(redoTap)

        backgroundObserver = NotificationCenter.default.addObserver(forName: UIApplication.didEnterBackgroundNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { guard let self else { return }; self.flush() }
        }
    }
    deinit { if let backgroundObserver { NotificationCenter.default.removeObserver(backgroundObserver) } }
    required init?(coder: NSCoder) { nil }

    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool {
        gestureRecognizer === doubleTap || gestureRecognizer === twoFingerUndo || gestureRecognizer === threeFingerRedo
    }

    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
        guard !CanvasTouchPolicy.rejects(touch, event: nil) else { return false }
        var host = touch.view
        while let view = host, view !== scroll {
            if view is UIControl || view is UITextView || view is PageShapeOverlayView ||
                view is PageImageOverlayView || (gestureRecognizer === longPress && view is PDFInteractionOverlayView) {
                return false
            }
            host = view.superview
        }
        return true
    }

    private func configureFingerInput(_ state: GoodnotesSettingsState) {
        let tools = currentSettings
        let minimum = CanvasTouchPolicy.panMinimum(tools, singleFinger: state.singleFingerPanning)
        let pointers: [UITouch.TouchType] = tools.tool == .hand || tools.readOnly ? [.indirectPointer, .pencil] : [.indirectPointer]
        scroll.panGestureRecognizer.minimumNumberOfTouches = minimum
        scroll.panGestureRecognizer.allowedTouchTypes = ([UITouch.TouchType.direct] + (minimum == 1 ? pointers : [])).map { NSNumber(value: $0.rawValue) }
        pointerPan?.allowedTouchTypes = pointers.map { NSNumber(value: $0.rawValue) }
        let navigate = CanvasTouchPolicy.canNavigateWithFinger(tools)
        pointerPan?.isEnabled = minimum == 2 && navigate
        doubleTap?.isEnabled = navigate && state.doubleTapAction.allowed(readOnly: tools.readOnly)
        longPress?.isEnabled = navigate && state.longPressAction.allowed(readOnly: tools.readOnly)
    }

    @objc private func handlePointerPan(_ pan: UIPanGestureRecognizer) {
        guard pan.state == .began || pan.state == .changed else { return }
        let delta = pan.translation(in: self)
        pan.setTranslation(.zero, in: self)
        let inset = scroll.adjustedContentInset
        let x = scroll.contentOffset.x - delta.x
        let y = scroll.contentOffset.y - delta.y
        scroll.contentOffset = CGPoint(
            x: max(-inset.left, min(x, scroll.contentSize.width + inset.right - scroll.bounds.width)),
            y: max(-inset.top, min(y, scroll.contentSize.height + inset.bottom - scroll.bounds.height))
        )
    }

    func updateZoomOverlay(visible: Bool, rect: CGRect) {
        zoomOverlayVisible = visible
        zoomOverlayRect = rect
        attachZoomTargetOverlay()
    }

    private func attachZoomTargetOverlay() {
        guard zoomOverlayVisible, let selectedID, let entry = entries[selectedID] else {
            zoomTargetOverlay.isHidden = true
            zoomTargetOverlay.removeFromSuperview()
            return
        }
        let doc = entry.viewport.document
        if zoomTargetOverlay.superview !== doc {
            zoomTargetOverlay.removeFromSuperview()
            zoomTargetOverlay.frame = doc.bounds
            doc.addSubview(zoomTargetOverlay)
        } else {
            zoomTargetOverlay.frame = doc.bounds
            doc.bringSubviewToFront(zoomTargetOverlay)
        }
        zoomTargetOverlay.update(rect: zoomOverlayRect, visible: true)
    }

    func synchronize(pages: [NotebookPage], settings: ToolSettings, selected: Int, isInfiniteWhiteboard: Bool = false) {
        let activePages = isInfiniteWhiteboard ? Array(pages.prefix(1)) : pages
        let modeChanged = isInfiniteWhiteboard != self.isInfiniteWhiteboard
        let changed = activePages != self.pages || modeChanged
        guard changed || settings != currentSettings || visiblePageIndex != selected || modeChanged else { return }
        changingLayout = true
        defer { changingLayout = false }
        let flowChanged = modeChanged || settings.horizontalPaging != currentSettings.horizontalPaging
        self.isInfiniteWhiteboard = isInfiniteWhiteboard
        currentSettings = settings
        var layoutChanged = flowChanged
        var addedIDs: [String] = []
        if changed {
            let previousIDs = Set(self.pages.map(\.id))
            // Pages just added to the open notebook slide in; opening a notebook does not.
            addedIDs = !modeChanged && !isInfiniteWhiteboard && activePages.contains(where: { previousIDs.contains($0.id) })
                ? activePages.map(\.id).filter { !previousIDs.contains($0) } : []
            let ids = Set(activePages.map(\.id))
            let changedLayers = Set(activePages.compactMap { page -> String? in
                guard let old = entries[page.id]?.page else { return nil }
                return old.layers != page.layers || old.activeLayer != page.activeLayer ? page.id : nil
            })
            if !changedLayers.isEmpty { retainedRange = nil }
            for id in Array(entries.keys) where !ids.contains(id) || changedLayers.contains(id) {
                if let entry = entries.removeValue(forKey: id) { entry.coordinator.finishHeldShape(); entry.viewport.endEditing(true); entry.coordinator.persist(force: false); entry.viewport.canvas.delegate = nil; entry.viewport.content.removeFromSuperview() }
                whiteboardPatterns.removeValue(forKey: id)?.removeFromSuperview()
            }
            for id in Array(placeholders.keys) where !ids.contains(id) { placeholders.removeValue(forKey: id)?.removeFromSuperview() }
            layoutChanged = flowChanged || self.pages.count != activePages.count || zip(self.pages, activePages).contains { before, after in before.id != after.id || before.size != after.size }
            let boardChanged = modeChanged || self.pages.first?.id != activePages.first?.id
            if self.pages.map(\.id) != activePages.map(\.id) {
                retainedRange = nil
                pagePositions.removeAll(keepingCapacity: true)
                for (i, page) in activePages.enumerated() { pagePositions[page.id] = i }
                let start = min(activePages.count, max(0, selected - 3))
                PaperView.prewarm(Array(activePages.dropFirst(start).prefix(12)), directory: directory)
            }
            self.pages = activePages
            if isInfiniteWhiteboard, let board = activePages.first {
                if boardChanged || whiteboardLogicalSize.width <= 0 || whiteboardLogicalSize.height <= 0 {
                    whiteboardLogicalSize = board.size
                    whiteboardOrigin = CGPoint(x: board.size.width / 2, y: board.size.height / 2)
                } else {
                    whiteboardLogicalSize = CGSize(
                        width: max(whiteboardLogicalSize.width, board.size.width),
                        height: max(whiteboardLogicalSize.height, board.size.height)
                    )
                }
                let boardBG = UIColor(hex: board.paperColor ?? "#FFFFFF")
                backgroundColor = boardBG
                scroll.backgroundColor = boardBG
            } else {
                whiteboardLogicalSize = .zero
                whiteboardOrigin = .zero
                backgroundColor = UIColor(hex: "#1B1C1C")
                scroll.backgroundColor = nil
            }
            for page in activePages {
                if placeholders[page.id] == nil {
                    let placeholder = UIView(); placeholder.isUserInteractionEnabled = false
                    stack.insertSubview(placeholder, at: 0); placeholders[page.id] = placeholder
                }
                placeholders[page.id]?.backgroundColor = UIColor(hex: page.paperColor ?? "#FFFFFF")
                if var entry = entries[page.id], entry.page != page || modeChanged {
                    entry.page = page; entries[page.id] = entry
                    entry.viewport.updatePage(effectivePage(page))
                    configureWhiteboardSurface(for: entry)
                }
            }
        }
        configureFingerInput(inputPreferences.state)
        if isInfiniteWhiteboard {
            scroll.alwaysBounceVertical = true
            scroll.alwaysBounceHorizontal = true
            scroll.decelerationRate = .normal
            scroll.showsHorizontalScrollIndicator = false
            scroll.showsVerticalScrollIndicator = false
            scroll.minimumZoomScale = Self.whiteboardMinZoom
            scroll.maximumZoomScale = Self.whiteboardMaxZoom
        } else {
            scroll.alwaysBounceVertical = true
            scroll.alwaysBounceHorizontal = true
            scroll.decelerationRate = settings.horizontalPaging ? .fast : .normal
            scroll.showsHorizontalScrollIndicator = settings.horizontalPaging
            scroll.showsVerticalScrollIndicator = !settings.horizontalPaging
            scroll.maximumZoomScale = PageViewport.maximumZoom
        }
        twoFingerUndo?.isEnabled = !settings.readOnly
        threeFingerRedo?.isEnabled = !settings.readOnly
        if modeChanged { fitted = false; lastSize = .zero }
        if layoutChanged { layoutPages() }
        if !fitted { setNeedsLayout() }
        let index = min(max(selected, 0), max(0, activePages.count - 1))
        let requestedID = activePages.indices.contains(index) ? activePages[index].id : nil
        let jump = requestedID != selectedID
        ensureEntries(around: index, includeVisible: !jump)
        if let requestedID {
            select(requestedID, notify: false)
            if (jump || layoutChanged) && fitted {
                let shouldAnimate = animateNextPageJump && ChromeMotion.enabled
                // A jump from the page overview dissolves; scrolling there would turn pages on the way.
                if jump && !animateNextPageJump && !layoutChanged && window != nil && ChromeMotion.enabled {
                    let dissolve = CATransition(); dissolve.type = .fade; dissolve.duration = 0.18
                    scroll.layer.add(dissolve, forKey: "page-jump")
                }
                animateNextPageJump = false
                scrollToPage(requestedID, animated: shouldAnimate)
            }
        }
        for entry in entries.values { entry.coordinator.configure(settings) }
        if let selectedID { commands.target = entries[selectedID]?.coordinator }
        attachZoomTargetOverlay()
        updateWhiteboardPill()
        if window != nil && ChromeMotion.enabled && addedIDs.count <= 3 {
            for id in addedIDs {
                for layer in [placeholders[id]?.layer, entries[id]?.viewport.content.layer] { if let layer { ChromeMotion.slideIn(layer) } }
            }
        }
    }

    private func effectivePage(_ page: NotebookPage) -> NotebookPage {
        guard isInfiniteWhiteboard, whiteboardLogicalSize.width > 0, whiteboardLogicalSize.height > 0 else { return page }
        var expanded = page
        if expanded.quarterTurns % 2 == 0 {
            expanded.width = Double(whiteboardLogicalSize.width)
            expanded.height = Double(whiteboardLogicalSize.height)
        } else {
            expanded.width = Double(whiteboardLogicalSize.height)
            expanded.height = Double(whiteboardLogicalSize.width)
        }
        return expanded
    }

    private func configureWhiteboardSurface(for entry: Entry) {
        let page = entry.page
        let viewport = entry.viewport
        if isInfiniteWhiteboard {
            viewport.content.layer.shadowOpacity = 0
            viewport.content.layer.shadowRadius = 0
            viewport.content.layer.shadowPath = nil
            if page.pdf == nil {
                viewport.paperView.isHidden = true
                let colorHex = page.paperColor ?? "#FFFFFF"
                if let existing = whiteboardPatterns[page.id] {
                    existing.update(paper: page.paper, paperColor: colorHex, frame: viewport.document.bounds)
                    if existing.superview !== viewport.document {
                        viewport.document.insertSubview(existing, aboveSubview: viewport.paperView)
                    }
                } else {
                    let pattern = InfiniteWhiteboardPatternView(frame: viewport.document.bounds, paper: page.paper, paperColor: colorHex)
                    viewport.document.insertSubview(pattern, aboveSubview: viewport.paperView)
                    whiteboardPatterns[page.id] = pattern
                }
            } else {
                viewport.paperView.isHidden = false
                whiteboardPatterns.removeValue(forKey: page.id)?.removeFromSuperview()
            }
        } else {
            viewport.paperView.isHidden = false
            whiteboardPatterns.removeValue(forKey: page.id)?.removeFromSuperview()
        }
    }

    private func ensureEntries(around index: Int, includeVisible: Bool) {
        guard !pages.isEmpty else { return }
        let initialRadius = fitted ? 3 : 1
        var lower = max(0, index - initialRadius), upper = min(pages.count - 1, index + initialRadius)
        if includeVisible && fitted {
            let visible = stack.convert(scroll.bounds, from: scroll)
            let indices = visibleIndices(in: visible)
            if let first = indices.first, let last = indices.last { lower = max(0, first - 2); upper = min(pages.count - 1, last + 2) }
        }
        if upper - lower + 1 > 16 { lower = max(lower, index - 8); upper = min(upper, lower + 15) }
        let range = lower...upper
        guard retainedRange != range || !deferredPages.isEmpty else { return }
        retainedRange = range
        let wanted = Set(pages[lower...upper].map(\.id))
        for id in Array(entries.keys) where !wanted.contains(id) {
            guard let entry = entries[id] else { continue }
            guard !entry.coordinator.usingTool else { retainedRange = nil; continue }
            entry.viewport.endEditing(true)
            guard entry.coordinator.persist(force: false) else { retainedRange = nil; continue }
            entry.viewport.canvas.delegate = nil; entry.viewport.content.removeFromSuperview(); entries.removeValue(forKey: id)
            whiteboardPatterns.removeValue(forKey: id)?.removeFromSuperview()
        }
        // Building a page costs several milliseconds. While the finger or the momentum moves the notebook only the
        // pages on screen are built at once, the neighbours follow one per frame.
        var urgent = range
        if fitted, scroll.isDragging || scroll.isDecelerating || scroll.isZooming {
            let onScreen = visibleIndices(in: stack.convert(scroll.bounds, from: scroll))
            if let first = onScreen.first, let last = onScreen.last, range.contains(first), range.contains(last) { urgent = first...last }
        }
        for position in urgent where entries[pages[position].id] == nil { buildEntry(pages[position]) }
        deferredPages = range.filter { !urgent.contains($0) && entries[pages[$0].id] == nil }.map { pages[$0].id }
        startPrefetch()
    }

    private func startPrefetch() {
        guard !deferredPages.isEmpty, prefetch == nil else { return }
        prefetch = Task { @MainActor [weak self] in
            while true {
                try? await Task.sleep(for: .milliseconds(16))
                guard let self else { return }
                guard !self.deferredPages.isEmpty else { self.prefetch = nil; return }
                let id = self.deferredPages.removeFirst()
                if self.entries[id] == nil, let i = self.pagePositions[id], self.pages.indices.contains(i) { self.buildEntry(self.pages[i]) }
            }
        }
    }

    private func buildEntry(_ page: NotebookPage) {
        let buildPage = effectivePage(page)
        let (viewport, coordinator) = HangMonitor.measure("build page") { () -> (PageViewport, CanvasSurface.Coordinator) in
            let viewport = PageViewport(page: buildPage, directory: directory)
            let coordinator = CanvasSurface.Coordinator(page: buildPage, directory: directory, commands: commands)
            coordinator.attach(viewport)
            return (viewport, coordinator)
        }
        coordinator.onActivate = { [weak self] in self?.select(page.id, notify: true) }
        stack.addSubview(viewport.content)
        viewport.content.frame = pageFrames[page.id] ?? CGRect(origin: .zero, size: buildPage.size)
        let visible = stack.convert(scroll.bounds, from: scroll)
        viewport.outerZoom = pageFrames[page.id]?.intersects(visible) == true ? scroll.zoomScale : 1
        coordinator.configure(currentSettings)
        let entry = Entry(page: page, viewport: viewport, coordinator: coordinator)
        entries[page.id] = entry
        configureWhiteboardSurface(for: entry)
    }

    override func safeAreaInsetsDidChange() {
        super.safeAreaInsetsDidChange()
        layoutWhiteboardPill()
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        let offsetBefore: CGPoint = scroll.contentOffset
        scroll.frame = bounds
        layoutWhiteboardPill()
        guard bounds.width > 0, bounds.height > 0, bounds.size != lastSize, let first = pages.first else { return }
        lastSize = bounds.size
        defer { DeviceRun.shared.laidOut(directory.lastPathComponent) }
        changingLayout = true
        let initiallyFitted = fitted
        var refitted = false
        if isInfiniteWhiteboard {
            fittedZoomScale = Self.whiteboardInitialZoom
            scroll.minimumZoomScale = Self.whiteboardMinZoom
            scroll.maximumZoomScale = Self.whiteboardMaxZoom
            if !initiallyFitted {
                scroll.zoomScale = Self.whiteboardInitialZoom
            } else if scroll.zoomScale < scroll.minimumZoomScale {
                scroll.zoomScale = scroll.minimumZoomScale
            } else if scroll.zoomScale > scroll.maximumZoomScale {
                scroll.zoomScale = scroll.maximumZoomScale
            }
            fitted = true; centerContent(); applyRenderZoom()
            if !initiallyFitted, let selectedID { scrollToPage(selectedID) }
        } else {
            // Open fitted to the page width (Goodnotes). The fit follows later size changes (the first layout can
            // be smaller than the final one) until the user zooms by hand; it depends on the width only, so
            // toolbars appearing or the keyboard never make the page jump.
            let contentWidth = currentSettings.horizontalPaging ? first.size.width : (pages.map { $0.size.width }.max() ?? first.size.width)
            let fit = DefaultZoom.fitWidth(boundsWidth: bounds.width, contentWidth: contentWidth)
            let followFit = !initiallyFitted || !userZoomed
            let fitChanged = !DefaultZoom.isAtFit(fittedZoomScale, fit: fit, tolerance: 0.001)
            fittedZoomScale = fit
            // A refit keeps the document line at the top of the view, as the sliding drawer scales about it.
            let keptTop: CGFloat? = initiallyFitted && followFit && fitChanged && !currentSettings.horizontalPaging && scroll.zoomScale > 0
                ? offsetBefore.y / scroll.zoomScale : nil
            let contentHeight = currentSettings.horizontalPaging ? first.size.height : (pages.map { $0.size.height }.max() ?? first.size.height)
            let minimum = DefaultZoom.minimumZoom(fitWidth: fit, fitHeight: DefaultZoom.fitHeight(boundsHeight: bounds.height, contentHeight: contentHeight))
            // A size the user chose is never pushed back up by a layout change.
            scroll.minimumZoomScale = followFit ? minimum : min(minimum, scroll.zoomScale)
            if followFit, !DefaultZoom.isAtFit(scroll.zoomScale, fit: fit, tolerance: 0.001) { scroll.zoomScale = fit }
            else if scroll.zoomScale < scroll.minimumZoomScale { scroll.zoomScale = scroll.minimumZoomScale }
            fitted = true; centerContent(); applyRenderZoom()
            if !initiallyFitted && restoreReadingPosition() {
                refitted = true
            } else if let keptTop {
                let top: CGFloat = -scroll.contentInset.top
                let bottom: CGFloat = max(top, scroll.contentSize.height + scroll.contentInset.bottom - bounds.height)
                let y: CGFloat = min(max(top, keptTop * scroll.zoomScale), bottom)
                scroll.setContentOffset(CGPoint(x: -scroll.contentInset.left, y: y), animated: false)
                refitted = true
            } else if !initiallyFitted || (followFit && fitChanged), let selectedID {
                scrollToPage(selectedID)
            }
        }
        changingLayout = false
        // A refit never turns the page by itself: the selection stays while its page is still in view.
        if refitted, let selectedID, let index = pages.firstIndex(where: { $0.id == selectedID }),
           pageFrames[selectedID]?.intersects(stack.convert(scroll.bounds, from: scroll)) == true {
            changingLayout = true
            ensureEntries(around: index, includeVisible: true)
            changingLayout = false
            applyRenderZoom()
        } else {
            updateVisiblePage()
        }
        updateWhiteboardPill()
    }
    private func layoutPages() {
        pageFrames = [:]; orderedFrames = []
        let totalSize: CGSize
        if isInfiniteWhiteboard, let board = pages.first {
            let logicalSize = whiteboardLogicalSize.width > 0 && whiteboardLogicalSize.height > 0 ? whiteboardLogicalSize : board.size
            let frame = CGRect(origin: .zero, size: logicalSize)
            pageFrames[board.id] = frame
            orderedFrames.append(frame)
            placeholders[board.id]?.frame = frame
            entries[board.id]?.viewport.content.frame = frame
            totalSize = logicalSize
        } else if currentSettings.horizontalPaging {
            let maxHeight = pages.map { $0.size.height }.max() ?? 0
            var x: CGFloat = 0
            for page in pages {
                let frame = CGRect(x: x, y: (maxHeight - page.size.height) / 2, width: page.size.width, height: page.size.height)
                pageFrames[page.id] = frame
                orderedFrames.append(frame)
                placeholders[page.id]?.frame = frame
                entries[page.id]?.viewport.content.frame = frame
                x += page.size.width + 24
            }
            totalSize = CGSize(width: max(0, x - 24), height: maxHeight)
        } else {
            let width = pages.map { $0.size.width }.max() ?? 0
            var y: CGFloat = 0
            for page in pages {
                let frame = CGRect(x: (width - page.size.width) / 2, y: y, width: page.size.width, height: page.size.height)
                pageFrames[page.id] = frame
                orderedFrames.append(frame)
                placeholders[page.id]?.frame = frame
                entries[page.id]?.viewport.content.frame = frame
                y += page.size.height + 16
            }
            totalSize = CGSize(width: width, height: max(0, y - 16))
        }
        let scale = scroll.zoomScale
        stack.bounds = CGRect(origin: .zero, size: totalSize)
        stack.frame = CGRect(origin: .zero, size: CGSize(width: totalSize.width * scale, height: totalSize.height * scale))
        scroll.contentSize = stack.frame.size
        centerContent()
    }
    private func centerContent() {
        let inset: UIEdgeInsets
        if isInfiniteWhiteboard {
            let side = max(0, (bounds.width - scroll.contentSize.width) / 2)
            let vertical = max(0, (bounds.height - scroll.contentSize.height) / 2)
            inset = UIEdgeInsets(top: vertical, left: side, bottom: vertical, right: side)
        } else {
            let side = max(24, (bounds.width - scroll.contentSize.width) / 2)
            // Content smaller than the view sits in the middle.
            let free = (bounds.height - scroll.contentSize.height) / 2
            let top = max(currentSettings.horizontalPaging ? 60 : 64, free)
            let bottom = max(currentSettings.horizontalPaging ? 24 : 44, free)
            inset = UIEdgeInsets(top: top, left: side, bottom: bottom, right: side)
        }
        if scroll.contentInset != inset { scroll.contentInset = inset }
    }
    private func scrollToPage(_ id: String, animated: Bool = false) {
        guard let frame = pageFrames[id] else { return }
        if isInfiniteWhiteboard {
            let targetX = frame.midX * scroll.zoomScale - bounds.width / 2
            let targetY = frame.midY * scroll.zoomScale - bounds.height / 2
            let minX = -scroll.contentInset.left
            let maxX = max(minX, scroll.contentSize.width + scroll.contentInset.right - bounds.width)
            let minY = -scroll.contentInset.top
            let maxY = max(minY, scroll.contentSize.height + scroll.contentInset.bottom - bounds.height)
            scroll.setContentOffset(CGPoint(x: min(max(minX, targetX), maxX), y: min(max(minY, targetY), maxY)), animated: animated)
        } else if currentSettings.horizontalPaging {
            let targetX = frame.midX * scroll.zoomScale - bounds.width / 2
            let minX = -scroll.contentInset.left
            let maxX = max(minX, scroll.contentSize.width + scroll.contentInset.right - bounds.width)
            scroll.setContentOffset(CGPoint(x: min(max(minX, targetX), maxX), y: -scroll.contentInset.top), animated: animated)
        } else {
            let allVisible = scroll.contentSize.height + scroll.contentInset.top + scroll.contentInset.bottom <= bounds.height + 0.5
            let y = allVisible ? -scroll.contentInset.top : frame.minY * scroll.zoomScale - scroll.contentInset.top
            scroll.setContentOffset(CGPoint(x: -scroll.contentInset.left, y: y), animated: animated)
        }
    }
    private func select(_ id: String, notify: Bool) {
        let changed = selectedID != id
        selectedID = id; commands.target = entries[id]?.coordinator
        if changed { attachZoomTargetOverlay() }
        if notify, let index = pages.firstIndex(where: { $0.id == id }) { onVisiblePage?(index) }
    }
    private func updateVisiblePage() {
        guard !changingLayout, fitted else { return }
        let visible = stack.convert(scroll.bounds, from: scroll)
        let indices = visibleIndices(in: visible)
        let bestIndex: Int?
        if currentSettings.horizontalPaging {
            bestIndex = indices.max(by: { orderedFrames[$0].intersection(visible).width < orderedFrames[$1].intersection(visible).width })
        } else {
            bestIndex = indices.max(by: { orderedFrames[$0].intersection(visible).height < orderedFrames[$1].intersection(visible).height })
        }
        if let index = bestIndex {
            let best = pages[index]
            changingLayout = true
            ensureEntries(around: index, includeVisible: true)
            let changed = best.id != selectedID
            select(best.id, notify: changed)
            changingLayout = false
            if !scroll.isZooming { applyRenderZoom() }
        }
    }
    /// Frames are sorted vertically (or horizontally in paging mode). Binary search keeps scrolling O(log N).
    private func visibleIndices(in rect: CGRect) -> Range<Int> {
        var low = 0, high = orderedFrames.count
        if currentSettings.horizontalPaging {
            while low < high {
                let middle = (low + high) / 2
                if orderedFrames[middle].maxX < rect.minX { low = middle + 1 } else { high = middle }
            }
            var end = low
            while end < orderedFrames.count, orderedFrames[end].minX <= rect.maxX { end += 1 }
            return low..<end
        } else {
            while low < high {
                let middle = (low + high) / 2
                if orderedFrames[middle].maxY < rect.minY { low = middle + 1 } else { high = middle }
            }
            var end = low
            while end < orderedFrames.count, orderedFrames[end].minY <= rect.maxY { end += 1 }
            return low..<end
        }
    }

    // MARK: Gestures (Double-tap zoom & 2-/3-finger undo/redo)

    @objc private func handleFingerAction(_ recognizer: UIGestureRecognizer) {
        let holding = recognizer === longPress
        guard recognizer.state == (holding ? .began : .ended), !pages.isEmpty else { return }
        let state = inputPreferences.state
        let action = holding ? state.longPressAction : state.doubleTapAction
        guard action.allowed(readOnly: currentSettings.readOnly) else { return }
        switch action {
        case .undo: commands.undo(); return
        case .redo: commands.redo(); return
        case .disabled: return
        case .zoom: break
        }
        if isInfiniteWhiteboard {
            let tapInStack = recognizer.location(in: stack)
            let targetScale: CGFloat = (scroll.zoomScale > 1.15 || scroll.zoomScale < 0.85) ? Self.whiteboardInitialZoom : 2.0
            let w = bounds.width / targetScale
            let h = bounds.height / targetScale
            let zoomRect = CGRect(x: tapInStack.x - w / 2, y: tapInStack.y - h / 2, width: w, height: h)
            scroll.zoom(to: zoomRect, animated: ChromeMotion.enabled)
            if !ChromeMotion.enabled { scrollViewDidEndZooming(scroll, with: stack, atScale: scroll.zoomScale) }
            return
        }
        if scroll.zoomScale > fittedZoomScale * 1.15 || scroll.zoomScale < fittedZoomScale * 0.87 {
            scroll.setZoomScale(fittedZoomScale, animated: ChromeMotion.enabled)
        } else {
            let targetScale = min(scroll.maximumZoomScale, max(fittedZoomScale * 2.2, 2.0))
            let tapInStack = recognizer.location(in: stack)
            let w = bounds.width / targetScale
            let h = bounds.height / targetScale
            let zoomRect = CGRect(x: tapInStack.x - w / 2, y: tapInStack.y - h / 2, width: w, height: h)
            scroll.zoom(to: zoomRect, animated: ChromeMotion.enabled)
        }
        if !ChromeMotion.enabled { scrollViewDidEndZooming(scroll, with: stack, atScale: scroll.zoomScale) }
    }

    @objc private func handleTwoFingerUndo(_ recognizer: UITapGestureRecognizer) {
        guard recognizer.state == .ended, !currentSettings.readOnly else { return }
        lightHaptic.impactOccurred()
        commands.undo()
    }

    @objc private func handleThreeFingerRedo(_ recognizer: UITapGestureRecognizer) {
        guard recognizer.state == .ended, !currentSettings.readOnly else { return }
        lightHaptic.impactOccurred()
        commands.redo()
    }

    // MARK: Pull-to-add new page

    private func updatePullToAdd() {
        guard !isInfiniteWhiteboard, !currentSettings.readOnly, onPullToAddPage != nil, scroll.isDragging else {
            if pullIndicator.alpha > 0 { UIView.animate(withDuration: 0.16) { self.pullIndicator.alpha = 0; self.pullIndicator.transform = CGAffineTransform(scaleX: 0.94, y: 0.94) } }
            pullStarted = false
            return
        }
        let overscroll: CGFloat
        if currentSettings.horizontalPaging {
            let maxOffsetX = max(-scroll.contentInset.left, scroll.contentSize.width + scroll.contentInset.right - bounds.width)
            overscroll = scroll.contentOffset.x - maxOffsetX
        } else {
            let maxOffsetY = max(-scroll.contentInset.top, scroll.contentSize.height + scroll.contentInset.bottom - bounds.height)
            overscroll = scroll.contentOffset.y - maxOffsetY
        }
        let threshold: CGFloat = currentSettings.horizontalPaging ? 68 : 64
        if overscroll > 12 {
            if !pullStarted {
                pullStarted = true
                lightHaptic.impactOccurred()
                mediumHaptic.prepare()
            }
            let ready = overscroll >= threshold
            if ready != pullReady {
                pullReady = ready
                if ready { mediumHaptic.impactOccurred() }
            }
            let progress = min(1, max(0, (overscroll - 12) / (threshold - 12)))
            pullIndicator.update(progress: progress, armed: ready, horizontal: currentSettings.horizontalPaging)
            let side: CGFloat = PullAddPageIndicator.side
            // Position by bounds and centre: the frame is undefined while the view is scaled.
            pullIndicator.bounds = CGRect(x: 0, y: 0, width: side, height: side)
            if currentSettings.horizontalPaging {
                pullIndicator.center = CGPoint(x: bounds.width - side / 2 - 18, y: bounds.height / 2)
            } else {
                pullIndicator.center = CGPoint(x: bounds.width / 2, y: bounds.height - side / 2 - safeAreaInsets.bottom - 24)
            }
            pullIndicator.alpha = min(1, progress * 1.2)
            let scale = 0.92 + 0.08 * progress
            pullIndicator.transform = CGAffineTransform(scaleX: scale, y: scale)
            bringSubviewToFront(pullIndicator)
        } else {
            pullReady = false
            pullStarted = false
            pullIndicator.alpha = 0
        }
    }

    // MARK: Infinite Whiteboard Expansion & Recenter Pill

    private func handleWhiteboardDrawingChanged() {
        guard isInfiniteWhiteboard, fitted, !changingLayout,
              let board = pages.first, let entry = entries[board.id],
              !entry.coordinator.usingTool else { return }
        let lastStrokeBounds = entry.coordinator.drawing.strokes.last?.renderBounds
        expandWhiteboardIfNeeded(extraRect: lastStrokeBounds)
        updateWhiteboardPill()
    }

    private func expandWhiteboardIfNeeded(extraRect: CGRect? = nil) {
        guard isInfiniteWhiteboard, fitted, !changingLayout, !scroll.isZooming,
              let board = pages.first,
              let entry = entries[board.id],
              !entry.coordinator.usingTool else { return }

        let currentSize = whiteboardLogicalSize.width > 0 && whiteboardLogicalSize.height > 0 ? whiteboardLogicalSize : board.size
        let visible = stack.convert(scroll.bounds, from: scroll)
        let probe: CGRect
        if let extraRect, !extraRect.isNull, !extraRect.isEmpty {
            probe = visible.union(extraRect)
        } else {
            probe = visible
        }

        let threshold = Self.whiteboardEdgeThreshold
        let step = Self.whiteboardExpansionStep
        let maxDim = Self.whiteboardMaxDimension

        var growLeft: CGFloat = 0
        var growRight: CGFloat = 0
        var growTop: CGFloat = 0
        var growBottom: CGFloat = 0

        if probe.minX < threshold && currentSize.width < maxDim {
            growLeft = min(step, maxDim - currentSize.width)
        }
        let widthAfterLeft = currentSize.width + growLeft
        if probe.maxX > currentSize.width - threshold && widthAfterLeft < maxDim {
            growRight = min(step, maxDim - widthAfterLeft)
        }

        if probe.minY < threshold && currentSize.height < maxDim {
            growTop = min(step, maxDim - currentSize.height)
        }
        let heightAfterTop = currentSize.height + growTop
        if probe.maxY > currentSize.height - threshold && heightAfterTop < maxDim {
            growBottom = min(step, maxDim - heightAfterTop)
        }

        guard growLeft > 0 || growRight > 0 || growTop > 0 || growBottom > 0 else { return }

        let newSize = CGSize(
            width: currentSize.width + growLeft + growRight,
            height: currentSize.height + growTop + growBottom
        )
        let scale = scroll.zoomScale
        let oldOffset = scroll.contentOffset

        changingLayout = true
        defer { changingLayout = false }

        CATransaction.begin()
        CATransaction.setDisableActions(true)

        whiteboardLogicalSize = newSize
        whiteboardOrigin = CGPoint(x: whiteboardOrigin.x + growLeft, y: whiteboardOrigin.y + growTop)

        if growLeft > 0 || growTop > 0 {
            let shift = CGAffineTransform(translationX: growLeft, y: growTop)
            if let canvas = entry.coordinator.canvas, !canvas.drawing.strokes.isEmpty {
                canvas.drawing = canvas.drawing.transformed(using: shift)
            }
            if !entry.viewport.pageShapes.isEmpty {
                let shiftedShapes = entry.viewport.pageShapes.map { shape -> PageShape in
                    var copy = shape
                    copy.vertices = copy.vertices.map { PageShapePoint(x: $0.x + Double(growLeft), y: $0.y + Double(growTop)) }
                    return copy
                }
                entry.viewport.replaceShapesDirectly(shiftedShapes)
            }
            let existingTexts = entry.viewport.snapshotTexts()
            if !existingTexts.isEmpty {
                let shiftedTexts = existingTexts.map { box -> TextBox in
                    var copy = box
                    copy.x += Double(growLeft)
                    copy.y += Double(growTop)
                    return copy
                }
                entry.viewport.replaceTextsDirectly(shiftedTexts)
            }
        }

        entry.viewport.updatePage(effectivePage(board))
        configureWhiteboardSurface(for: entry)
        layoutPages()

        let minX = -scroll.contentInset.left
        let maxX = max(minX, scroll.contentSize.width + scroll.contentInset.right - bounds.width)
        let minY = -scroll.contentInset.top
        let maxY = max(minY, scroll.contentSize.height + scroll.contentInset.bottom - bounds.height)
        let preservedOffset = CGPoint(
            x: min(max(minX, oldOffset.x + growLeft * scale), maxX),
            y: min(max(minY, oldOffset.y + growTop * scale), maxY)
        )
        if scroll.contentOffset != preservedOffset {
            scroll.contentOffset = preservedOffset
        }

        CATransaction.commit()
    }

    private func whiteboardRecenterTarget() -> CGPoint {
        let size = whiteboardLogicalSize.width > 0 && whiteboardLogicalSize.height > 0
            ? whiteboardLogicalSize
            : (pages.first?.size ?? PageSize.infiniteWhiteboard)
        let fallback = whiteboardOrigin != .zero
            ? whiteboardOrigin
            : CGPoint(x: size.width / 2, y: size.height / 2)
        if let board = pages.first, let entry = entries[board.id] {
            let strokeBounds = entry.coordinator.drawing.bounds
            if !strokeBounds.isEmpty {
                return CGPoint(x: strokeBounds.midX, y: strokeBounds.midY)
            }
        }
        return fallback
    }

    private func layoutWhiteboardPill() {
        guard isInfiniteWhiteboard, bounds.width > 0, bounds.height > 0 else { return }
        let fitting = whiteboardRecenterPill.sizeThatFits(CGSize(width: 220, height: 32))
        let pillWidth = max(56, ceil(fitting.width))
        let pillHeight: CGFloat = 32
        let x = bounds.width - safeAreaInsets.right - 16 - pillWidth
        let y = bounds.height - safeAreaInsets.bottom - 16 - pillHeight
        whiteboardRecenterPill.frame = CGRect(x: x, y: y, width: pillWidth, height: pillHeight)
        bringSubviewToFront(whiteboardRecenterPill)
    }

    private func updateWhiteboardPill() {
        whiteboardRecenterPill.isHidden = !isInfiniteWhiteboard
        guard isInfiniteWhiteboard else {
            lastPillZoomPercent = -1
            lastPillShowIcon = false
            return
        }
        let percent = max(1, Int((scroll.zoomScale * 100).rounded()))
        let showIcon: Bool
        if fitted, bounds.width > 0, bounds.height > 0 {
            let visible = stack.convert(scroll.bounds, from: scroll)
            let target = whiteboardRecenterTarget()
            let pannedAway = hypot(visible.midX - target.x, visible.midY - target.y) > 40
            let zoomedAway = abs(scroll.zoomScale - Self.whiteboardInitialZoom) > 0.015
            showIcon = pannedAway || zoomedAway
        } else {
            showIcon = false
        }
        if percent != lastPillZoomPercent || showIcon != lastPillShowIcon {
            lastPillZoomPercent = percent
            lastPillShowIcon = showIcon
            var config = whiteboardRecenterPill.configuration ?? UIButton.Configuration.plain()
            config.baseForegroundColor = UIColor.white.withAlphaComponent(0.94)
            config.contentInsets = NSDirectionalEdgeInsets(top: 0, leading: showIcon ? 10 : 12, bottom: 0, trailing: 12)
            config.imagePadding = showIcon ? 5 : 0
            config.image = showIcon
                ? UIImage(systemName: "scope", withConfiguration: UIImage.SymbolConfiguration(pointSize: 12, weight: .semibold))
                : nil
            var titleAttr = AttributedString("\(percent)%")
            titleAttr.uiKit.font = UIFont.monospacedDigitSystemFont(ofSize: 13, weight: .semibold)
            config.attributedTitle = titleAttr
            whiteboardRecenterPill.configuration = config
            layoutWhiteboardPill()
        }
    }

    @objc private func handleRecenterPillTouchDown() {
        UIView.animate(withDuration: 0.1) {
            self.whiteboardRecenterPill.transform = CGAffineTransform(scaleX: 0.94, y: 0.94)
            self.whiteboardRecenterPill.alpha = 0.82
        }
    }

    @objc private func handleRecenterPillTouchUp() {
        UIView.animate(withDuration: 0.16) {
            self.whiteboardRecenterPill.transform = .identity
            self.whiteboardRecenterPill.alpha = 1.0
        }
    }

    @objc private func handleRecenterWhiteboard() {
        guard isInfiniteWhiteboard, fitted, !pages.isEmpty else { return }
        lightHaptic.impactOccurred()
        let targetScale = Self.whiteboardInitialZoom
        let target = whiteboardRecenterTarget()
        UIView.animate(
            withDuration: 0.3,
            delay: 0,
            options: [.curveEaseInOut, .beginFromCurrentState]
        ) {
            self.changingLayout = true
            self.scroll.zoomScale = targetScale
            self.centerContent()
            let rawX = target.x * targetScale - self.bounds.width / 2
            let rawY = target.y * targetScale - self.bounds.height / 2
            let minX = -self.scroll.contentInset.left
            let maxX = max(minX, self.scroll.contentSize.width + self.scroll.contentInset.right - self.bounds.width)
            let minY = -self.scroll.contentInset.top
            let maxY = max(minY, self.scroll.contentSize.height + self.scroll.contentInset.bottom - self.bounds.height)
            self.scroll.contentOffset = CGPoint(
                x: min(max(minX, rawX), maxX),
                y: min(max(minY, rawY), maxY)
            )
            self.changingLayout = false
            self.updateWhiteboardPill()
        } completion: { _ in
            self.userZoomed = false
            self.applyRenderZoom()
            self.updateWhiteboardPill()
        }
    }

    // MARK: UIScrollViewDelegate

    var livePageCount: Int { entries.count }
    var visiblePageIndex: Int? { selectedID.flatMap { pagePositions[$0] } }
    func coordinator(for pageID: String) -> CanvasSurface.Coordinator? { entries[pageID]?.coordinator }
    func flush() {
        saveReadingPosition()
        for entry in entries.values {
            entry.coordinator.finishHeldShape()
            entry.viewport.endEditing(true)
            entry.viewport.inkInput.finishPendingStroke()
            entry.coordinator.persist(force: false)
        }
    }
    func viewForZooming(in scrollView: UIScrollView) -> UIView? { stack }
    func scrollViewWillBeginZooming(_ scrollView: UIScrollView, with view: UIView?) {
        for entry in entries.values { entry.viewport.removeInkCover() }
    }
    func scrollViewDidZoom(_ scrollView: UIScrollView) {
        centerContent()
        updateVisiblePage()
        updateWhiteboardPill()
    }
    func scrollViewDidEndZooming(_ scrollView: UIScrollView, with view: UIView?, atScale scale: CGFloat) {
        userZoomed = !DefaultZoom.isAtFit(scale, fit: fittedZoomScale)
        applyRenderZoom()
        updateWhiteboardPill()
    }
    private func applyRenderZoom() {
        let visible = stack.convert(scroll.bounds, from: scroll)
        for entry in entries.values where !entry.coordinator.usingTool {
            entry.viewport.outerZoom = pageFrames[entry.page.id]?.intersects(visible) == true ? scroll.zoomScale : 1
        }
    }
    func scrollViewDidScroll(_ scrollView: UIScrollView) {
        HangMonitor.shared.lastScroll = CACurrentMediaTime()
        if scrollView.isTracking || scrollView.isDragging || scrollView.isDecelerating { commands.didScroll?() }
        updateVisiblePage()
        updatePullToAdd()
        if isInfiniteWhiteboard {
            expandWhiteboardIfNeeded()
            updateWhiteboardPill()
        }
    }
    func scrollViewWillBeginDragging(_ scrollView: UIScrollView) {
        dragStartOffset = scrollView.contentOffset
        for entry in entries.values { entry.viewport.removeInkCover() }
    }
    func scrollViewWillEndDragging(_ scrollView: UIScrollView, withVelocity velocity: CGPoint, targetContentOffset: UnsafeMutablePointer<CGPoint>) {
        guard !isInfiniteWhiteboard, currentSettings.horizontalPaging, !orderedFrames.isEmpty, !pullReady else { return }
        let minX = -scroll.contentInset.left
        let maxX = max(minX, scroll.contentSize.width + scroll.contentInset.right - bounds.width)
        let current = visiblePageIndex ?? 0
        if scroll.zoomScale <= fittedZoomScale * 1.15 {
            let dragDelta = scroll.contentOffset.x - dragStartOffset.x
            let pageSpan = max(1, orderedFrames[current].width * scroll.zoomScale)
            var bestIdx = current
            if abs(velocity.x) > 0.2 {
                bestIdx = velocity.x > 0 ? min(orderedFrames.count - 1, current + 1) : max(0, current - 1)
            } else if abs(dragDelta) > pageSpan * 0.28 {
                bestIdx = dragDelta > 0 ? min(orderedFrames.count - 1, current + 1) : max(0, current - 1)
            } else {
                let proposedCenterX = (targetContentOffset.pointee.x + bounds.width / 2) / scroll.zoomScale
                var bestDist = CGFloat.greatestFiniteMagnitude
                for (i, frame) in orderedFrames.enumerated() {
                    let d = abs(frame.midX - proposedCenterX)
                    if d < bestDist { bestDist = d; bestIdx = i }
                }
            }
            let targetX = orderedFrames[bestIdx].midX * scroll.zoomScale - bounds.width / 2
            targetContentOffset.pointee.x = min(max(minX, targetX), maxX)
        } else if abs(velocity.x) > 0.65 {
            // Zoomed-in horizontal flick across a page boundary lands cleanly at the adjacent page's edge.
            let currentFrame = orderedFrames[current]
            let visible = stack.convert(scroll.bounds, from: scroll)
            if velocity.x > 0, visible.maxX > currentFrame.maxX - 16, current + 1 < orderedFrames.count {
                let nextFrame = orderedFrames[current + 1]
                let targetX = nextFrame.minX * scroll.zoomScale - 24
                targetContentOffset.pointee.x = min(max(minX, targetX), maxX)
            } else if velocity.x < 0, visible.minX < currentFrame.minX + 16, current > 0 {
                let prevFrame = orderedFrames[current - 1]
                let targetX = prevFrame.maxX * scroll.zoomScale - bounds.width + 24
                targetContentOffset.pointee.x = min(max(minX, targetX), maxX)
            }
        }
    }
    func scrollViewDidEndDragging(_ scrollView: UIScrollView, willDecelerate decelerate: Bool) {
        let triggered = pullReady
        pullReady = false
        pullStarted = false
        UIView.animate(withDuration: 0.18) {
            self.pullIndicator.alpha = 0
            self.pullIndicator.transform = CGAffineTransform(scaleX: 0.94, y: 0.94)
        }
        if triggered {
            animateNextPageJump = true
            onPullToAddPage?()
        }
    }
}
