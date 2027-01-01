import UIKit
import PencilKit

/// The Goodnotes stroke engine: builds each pen's stroke from actual and predicted samples and shows
/// the wet ink. Touches arrive through `InkTouchRecognizer` on the page canvas, the same route PencilKit's
/// own recognizer uses, so a plain view's touch delivery is never relied on.
final class InkInputView: UIView {
    private let preview = PKCanvasView()
    private(set) var enabled = false
    /// Off: PencilKit's recognizer takes the touches and finished strokes are rebuilt by the engine.
    static var liveTouches = false
    /// Wet ink renders at the page's on-screen zoom, like the committed ink.
    var renderScale: CGFloat = 1 { didSet { if renderScale != oldValue { setNeedsLayout() } } }
    private var settings = ToolSettings()
    private var strokeSettings = ToolSettings()
    private var samples: [InkSample] = []
    private var activeTouch: UITouch?
    private var date = Date()
    private var seed: UInt32 = 0
    private var generation = 0
    private var pendingPreview: Int?
    private var previewTask: DispatchWorkItem?
    private var previewPredicted: [InkSample] = []
    private var awaitingEnd = false
    private var completion: DispatchWorkItem?
    private var holdTask: DispatchWorkItem?
    private var holdPoint: CGPoint?
    private var recognizedBase: RecognizedShape?
    private var recognized: RecognizedShape?
    private var holdHandle = CGPoint.zero
    private struct ScrollingState {
        weak var scroll: UIScrollView?
        let pan: Bool
        let pinch: Bool
    }
    private var suspendedScrolling: [ScrollingState] = []
    private var backgroundObserver: NSObjectProtocol?
    private(set) var active = false
    var onInteraction: ((Bool) -> Void)?
    var onCommit: (([PKStroke]) -> Void)?
    var snapShape: ((RecognizedShape) -> RecognizedShape)?
    weak var managedUndo: UndoManager?
    override var canBecomeFirstResponder: Bool { true }
    override var undoManager: UndoManager? { managedUndo ?? super.undoManager }

    override init(frame: CGRect) {
        super.init(frame: frame)
        isOpaque = false; backgroundColor = .clear; isMultipleTouchEnabled = true
        preview.isOpaque = false; preview.backgroundColor = .clear; preview.isUserInteractionEnabled = false; preview.isScrollEnabled = false
        preview.maximumSupportedContentVersion = .latest
        preview.overrideUserInterfaceStyle = .light; overrideUserInterfaceStyle = .light
        addSubview(preview)
        updateRetinaScale()
        backgroundObserver = NotificationCenter.default.addObserver(forName: UIApplication.willResignActiveNotification, object: nil, queue: .main) { [weak self] _ in MainActor.assumeIsolated { self?.finishPendingStroke() } }
    }
    deinit { if let backgroundObserver { NotificationCenter.default.removeObserver(backgroundObserver) } }
    required init?(coder: NSCoder) { nil }
    override func didMoveToWindow() { super.didMoveToWindow(); updateRetinaScale() }
    override func layoutSubviews() { super.layoutSubviews(); updateRetinaScale(); preview.layoutSharp(covering: bounds.size, scale: renderScale) }
    private func updateRetinaScale() {
        let scale = max(window?.screen.scale ?? UIScreen.main.scale, 2.0)
        contentScaleFactor = scale
        layer.contentsScale = scale
        layer.allowsEdgeAntialiasing = true
        preview.contentScaleFactor = scale
        preview.layer.contentsScale = scale
        preview.layer.allowsEdgeAntialiasing = true
    }
    func configure(_ value: ToolSettings, writable: Bool) {
        settings = value
        enabled = writable && !value.appleInk && [.pen, .pencil, .marker, .shapes].contains(value.tool)
        if !enabled && active { finishStroke() }
        // Never hit-tested: touches land on the page canvas, whose recognizer feeds this engine.
        isUserInteractionEnabled = false; isHidden = !enabled || !Self.liveTouches
    }
    func beginStroke(_ sample: InkSample, source: UITouch.TouchType = .pencil) {
        guard enabled else { return }
        if active { finishStroke() }
        completion?.cancel(); awaitingEnd = false; samples = [sample]; strokeSettings = settings
        recognized = nil; recognizedBase = nil; holdPoint = nil
        pendingPreview = nil
        date = Date(); seed = UInt32.random(in: 0...UInt32.max); generation += 1; active = true
        if source == .pencil { suspendScrolling() }
        becomeFirstResponder(); onInteraction?(true); updatePreview(predicted: []); scheduleRecognition()
    }
    func addSamples(_ values: [InkSample], predicted: [InkSample] = []) {
        guard active, !awaitingEnd else { return }
        for value in values {
            if let id = value.estimateID, let i = samples.lastIndex(where: { $0.estimateID == id }) { samples[i] = value }
            else if value.time > (samples.last?.time ?? -.infinity) { samples.append(value) }
        }
        if let base = recognizedBase, let point = samples.last?.point { recognized = snap(base.adjusted(from: holdHandle, to: point)) }
        else { scheduleRecognition() }
        schedulePreview(predicted: strokeSettings.reduceLatency ? predicted : [])
    }
    func endStroke() {
        guard active else { return }
        holdTask?.cancel(); holdTask = nil
        activeTouch = nil; awaitingEnd = true
        if samples.contains(where: \.awaitingUpdate) {
            let expected = generation
            let task = DispatchWorkItem { [weak self] in if self?.generation == expected { self?.finishStroke() } }; completion = task
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.05, execute: task)
            refreshPreview(predicted: [])
        } else { finishStroke() }
    }
    func updateEstimate(_ sample: InkSample) {
        guard active, let id = sample.estimateID, let i = samples.firstIndex(where: { $0.estimateID == id }) else { return }
        samples[i] = sample; schedulePreview(predicted: [])
        if awaitingEnd && !samples.contains(where: \.awaitingUpdate) { finishStroke() }
    }
    func cancelStroke() {
        guard active else { return }
        completion?.cancel(); completion = nil; holdTask?.cancel(); holdTask = nil; cancelPreview(); active = false; activeTouch = nil; awaitingEnd = false; samples.removeAll(keepingCapacity: true)
        preview.drawing = PKDrawing(); restoreScrolling(); onInteraction?(false)
    }
    func finishPendingStroke() { if active { finishStroke() } }
    func interruptStroke(source: UITouch.TouchType) { if source == .direct { cancelStroke() } else { finishPendingStroke() } }
    func committedCanvasDidRender() {
        guard !active, pendingPreview == generation else { return }
        pendingPreview = nil; preview.drawing = PKDrawing()
    }
    private func finishStroke() {
        guard active else { return }
        completion?.cancel(); completion = nil; holdTask?.cancel(); holdTask = nil; cancelPreview(); refreshShapeRecognition()
        let strokes = InkBuilder.renderedStrokes(samples, settings: strokeSettings, creationDate: date, seed: seed, recognizedShape: recognized)
        // Lock the live preview to the exact committed strokes so lifting the Pencil never causes a visual jump.
        preview.drawing = PKDrawing(strokes: strokes)
        active = false; activeTouch = nil; awaitingEnd = false; samples.removeAll(keepingCapacity: true)
        pendingPreview = generation
        onCommit?(strokes); restoreScrolling(); onInteraction?(false)
        // Retain wet ink until the authoritative canvas reports its committed content ready for display.
        let expected = generation
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) { [weak self] in if self?.generation == expected { self?.committedCanvasDidRender() } }
    }
    private func updatePreview(predicted: [InkSample]) {
        preview.drawing = PKDrawing(strokes: InkBuilder.renderedStrokes(samples + predicted.filter { $0.time > (samples.last?.time ?? -.infinity) }, settings: strokeSettings, creationDate: date, seed: seed, recognizedShape: recognized))
    }
    /// Input can deliver several coalesced/estimated updates per display frame. Building a complete
    /// PencilKit stroke for every one makes long strokes quadratic, while only the latest frame is visible.
    private func schedulePreview(predicted: [InkSample]) {
        previewPredicted = predicted
        guard previewTask == nil else { return }
        let expected = generation
        let task = DispatchWorkItem { [weak self] in
            guard let self else { return }
            self.previewTask = nil
            guard self.active, self.generation == expected else { return }
            let predicted = self.previewPredicted; self.previewPredicted.removeAll(keepingCapacity: true)
            self.refreshPreview(predicted: predicted)
        }
        previewTask = task
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.0 / 120.0, execute: task)
    }
    private func refreshPreview(predicted: [InkSample]) {
        cancelPreview()
        refreshShapeRecognition()
        updatePreview(predicted: predicted)
    }
    private func refreshShapeRecognition() {
        if recognizedBase == nil, strokeSettings.tool == .shapes, !strokeSettings.holdForShapes {
            recognized = ShapeRecognition.recognize(samples.map(\.point)).map(snap)
        }
    }
    private func cancelPreview() {
        previewTask?.cancel(); previewTask = nil; previewPredicted.removeAll(keepingCapacity: true)
    }
    private func snap(_ shape: RecognizedShape) -> RecognizedShape { strokeSettings.roundedShapes ? (snapShape?(shape) ?? shape) : shape }
    func recognizeHeldShape() {
        guard active, !awaitingEnd, recognizedBase == nil, let shape = ShapeRecognition.recognize(samples.map(\.point)) else { return }
        recognized = snap(shape); recognizedBase = recognized; holdHandle = samples.last?.point ?? .zero
        updatePreview(predicted: [])
    }
    private func scheduleRecognition() {
        guard active, recognizedBase == nil, strokeSettings.drawAndHold || strokeSettings.tool == .shapes, let point = samples.last?.point else { return }
        guard strokeSettings.tool != .shapes || strokeSettings.holdForShapes else { return }
        if let previous = holdPoint, hypot(previous.x - point.x, previous.y - point.y) < 3 { return }
        holdPoint = point; holdTask?.cancel()
        let expected = generation
        let task = DispatchWorkItem { [weak self] in if self?.generation == expected { self?.recognizeHeldShape() } }
        holdTask = task; DispatchQueue.main.asyncAfter(deadline: .now() + 0.6, execute: task)
    }
    private func accepts(_ touch: UITouch) -> Bool {
        StylusInputPolicy.drawingTouches(finger: settings.finger, pencilConnected: settings.pencilConnected).contains(touch.type)
    }
    private func sample(_ touch: UITouch) -> InkSample {
        let p = touch.preciseLocation(in: self)
        let force = StylusInputPolicy.measuredForce(type: touch.type, value: touch.force, maximum: touch.maximumPossibleForce, mode: active ? strokeSettings.pressureMode : settings.pressureMode)
        var roll: CGFloat = 0
        if #available(iOS 17.5, macCatalyst 17.5, *), touch.type == .pencil { roll = touch.rollAngle }
        let altitude = touch.type == .pencil && touch.altitudeAngle > 0 ? touch.altitudeAngle : .pi / 2
        return InkSample(point: p, time: touch.timestamp, force: force ?? 0.5, altitude: altitude, azimuth: touch.type == .pencil ? touch.azimuthAngle(in: self) : 0, roll: roll, estimateID: touch.estimationUpdateIndex?.intValue, awaitingUpdate: !touch.estimatedPropertiesExpectingUpdates.isEmpty, measuredPressure: force != nil)
    }
    /// Returns whether a stroke is now being written with one of these touches.
    @discardableResult func inputBegan(_ touches: Set<UITouch>, with event: UIEvent?) -> Bool {
        guard enabled else { return false }
        if let pencil = touches.first(where: { $0.type == .pencil && accepts($0) }), activeTouch?.type != .pencil {
            if active && activeTouch != nil { cancelStroke() }
            beginStroke(sample(pencil), source: .pencil); activeTouch = pencil; return true
        }
        // A second finger means pinch or two-finger scrolling: drop the finger stroke.
        let candidates = touches.filter { accepts($0) && !CanvasTouchPolicy.rejects($0, event: event) }
        if activeTouch?.type != .pencil, candidates.contains(where: { $0.type == .direct }),
           activeTouch?.type == .direct || candidates.count > 1 { cancelStroke(); return false }
        guard activeTouch == nil, let touch = candidates.first else { return active }
        beginStroke(sample(touch), source: touch.type); activeTouch = touch
        return true
    }
    func inputMoved(_ touches: Set<UITouch>, with event: UIEvent?) {
        guard let touch = activeTouch, touches.contains(touch) else { return }
        addSamples((event?.coalescedTouches(for: touch) ?? [touch]).map(sample), predicted: (event?.predictedTouches(for: touch) ?? []).map(sample))
    }
    func inputEnded(_ touches: Set<UITouch>, with event: UIEvent?) {
        guard let touch = activeTouch, touches.contains(touch) else { return }
        addSamples((event?.coalescedTouches(for: touch) ?? [touch]).map(sample)); endStroke()
    }
    func inputCancelled(_ touches: Set<UITouch>) {
        guard let touch = activeTouch, touches.contains(touch) else { return }; interruptStroke(source: touch.type)
    }
    func inputEstimatesUpdated(_ touches: Set<UITouch>) { for touch in touches { updateEstimate(sample(touch)) } }
    var isTracking: Bool { activeTouch != nil }
    private func suspendScrolling() {
        restoreScrolling()
        var ancestor = superview
        while let view = ancestor {
            if let scroll = view as? UIScrollView {
                suspendedScrolling.append(ScrollingState(scroll: scroll, pan: scroll.panGestureRecognizer.isEnabled, pinch: scroll.pinchGestureRecognizer?.isEnabled ?? false))
                scroll.panGestureRecognizer.isEnabled = false; scroll.pinchGestureRecognizer?.isEnabled = false
            }
            ancestor = view.superview
        }
    }
    private func restoreScrolling() {
        for state in suspendedScrolling { state.scroll?.panGestureRecognizer.isEnabled = state.pan; state.scroll?.pinchGestureRecognizer?.isEnabled = state.pinch }
        suspendedScrolling.removeAll()
    }
}

/// Hands the page canvas's touches to the stroke engine. It sits on the canvas next to PencilKit's
/// drawing recognizer, recognizes alongside everything else and never cancels or delays touches,
/// so the Pencil, passive styluses and fingers reach the engine exactly as they reach PencilKit.
final class InkTouchRecognizer: UIGestureRecognizer, UIGestureRecognizerDelegate {
    weak var ink: InkInputView?
    init(ink: InkInputView) {
        self.ink = ink
        super.init(target: nil, action: nil)
        cancelsTouchesInView = false; delaysTouchesBegan = false; delaysTouchesEnded = false
        delegate = self
    }
    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool { true }
    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent) {
        guard let ink, ink.enabled else { state = .failed; return }
        if ink.inputBegan(touches, with: event) { if state == .possible { state = .began } }
        else if !ink.isTracking { state = state == .possible ? .failed : .cancelled }
    }
    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent) {
        guard let ink else { return }
        ink.inputMoved(touches, with: event)
        if state == .began || state == .changed { state = .changed }
    }
    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent) {
        guard let ink else { return }
        ink.inputEnded(touches, with: event)
        if !ink.isTracking { state = state == .possible ? .failed : .ended }
    }
    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent) {
        ink?.inputCancelled(touches)
        state = state == .possible ? .failed : .cancelled
    }
    override func touchesEstimatedPropertiesUpdated(_ touches: Set<UITouch>) { ink?.inputEstimatesUpdated(touches) }
}

extension PKCanvasView {
    /// Lays the canvas out `scale` times larger, zoomed by the same factor and shrunk back by a transform:
    /// it covers exactly `size` in its superview, but PencilKit renders at the zoomed resolution.
    func layoutSharp(covering size: CGSize, scale z: CGFloat) {
        guard size.width > 0, size.height > 0, z > 0 else { return }
        let retina = max(window?.screen.scale ?? UIScreen.main.scale, 2.0)
        if contentScaleFactor != retina { contentScaleFactor = retina }
        if layer.contentsScale != retina { layer.contentsScale = retina }
        layer.allowsEdgeAntialiasing = true
        // Re-applying the same layout mid-stroke made PencilKit drop its rendered ink; only change what changed.
        let target = CGSize(width: size.width * z, height: size.height * z)
        if abs(zoomScale - z) < 0.0001, abs(bounds.width - target.width) < 0.5, abs(bounds.height - target.height) < 0.5,
           abs(transform.a - 1 / z) < 0.0001, abs(center.x - size.width / 2) < 0.5, abs(center.y - size.height / 2) < 0.5 { return }
        transform = .identity
        maximumZoomScale = max(z, maximumZoomScale)
        minimumZoomScale = z; maximumZoomScale = z
        bounds = CGRect(origin: .zero, size: CGSize(width: size.width * z, height: size.height * z))
        zoomScale = z
        contentSize = CGSize(width: size.width * z, height: size.height * z)
        contentOffset = .zero
        center = CGPoint(x: size.width / 2, y: size.height / 2)
        transform = CGAffineTransform(scaleX: 1 / z, y: 1 / z)
        pinchGestureRecognizer?.isEnabled = false
    }
}
