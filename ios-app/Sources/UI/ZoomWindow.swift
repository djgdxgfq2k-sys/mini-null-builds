import SwiftUI
import PencilKit
import UIKit

/// Zoom-Ansicht: a magnified strip at the bottom of the screen that writes (and erases) into a target box on the page.
/// The box is shown directly on the page canvas and can be dragged there or moved via the toolbar arrows.
@MainActor final class ZoomState: ObservableObject {
    @Published var visible = false
    /// Top-left of the source box in page coordinates.
    @Published var origin = CGPoint(x: 40, y: 80)
    /// Size of the source box in page coordinates (synced from `ZoomPanel` geometry / magnification).
    @Published var boxSize = CGSize(width: 260, height: 85)
    @Published var magnification: CGFloat = 3
    @Published var revision = 0
    let margin: CGFloat = 40

    var sourceRect: CGRect { CGRect(origin: origin, size: boxSize) }
}

/// Draggable target rectangle rendered directly on the active page canvas when `ZoomPanel` is visible.
final class ZoomTargetBoxOverlayView: UIView {
    private static let tint = UIColor(red: 0.25, green: 0.56, blue: 0.97, alpha: 1)
    var onMoveOrigin: ((CGPoint) -> Void)?
    private var currentRect = CGRect.zero
    private let boxView = UIView()
    private let handleView = UIView()
    private var dragStart = CGPoint.zero
    private var initialOrigin = CGPoint.zero

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .clear
        isOpaque = false

        boxView.backgroundColor = Self.tint.withAlphaComponent(0.10)
        boxView.layer.borderColor = Self.tint.cgColor
        boxView.layer.borderWidth = 2
        boxView.layer.cornerRadius = 4
        addSubview(boxView)

        handleView.backgroundColor = Self.tint
        handleView.layer.cornerRadius = 8
        let icon = UIImageView(image: UIImage(systemName: "arrow.up.and.down.and.arrow.left.and.right", withConfiguration: UIImage.SymbolConfiguration(pointSize: 10, weight: .bold)))
        icon.tintColor = .white
        icon.translatesAutoresizingMaskIntoConstraints = false
        handleView.addSubview(icon)
        NSLayoutConstraint.activate([
            icon.centerXAnchor.constraint(equalTo: handleView.centerXAnchor),
            icon.centerYAnchor.constraint(equalTo: handleView.centerYAnchor),
        ])
        addSubview(handleView)

        let pan = UIPanGestureRecognizer(target: self, action: #selector(handlePan(_:)))
        pan.maximumNumberOfTouches = 1
        handleView.addGestureRecognizer(pan)

        let boxPan = UIPanGestureRecognizer(target: self, action: #selector(handlePan(_:)))
        boxPan.maximumNumberOfTouches = 1
        boxView.addGestureRecognizer(boxPan)
    }
    required init?(coder: NSCoder) { nil }

    func update(rect: CGRect, visible: Bool) {
        isHidden = !visible
        guard visible else { return }
        let clamped = CGRect(
            x: max(0, min(max(0, bounds.width - rect.width), rect.minX)),
            y: max(0, min(max(0, bounds.height - rect.height), rect.minY)),
            width: min(bounds.width, max(24, rect.width)),
            height: min(bounds.height, max(20, rect.height))
        )
        currentRect = clamped
        boxView.frame = clamped
        let handleW: CGFloat = 28, handleH: CGFloat = 18
        handleView.frame = CGRect(
            x: max(0, min(bounds.width - handleW, clamped.maxX - handleW)),
            y: max(0, clamped.minY - handleH - 2),
            width: handleW,
            height: handleH
        )
    }

    override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? {
        guard !isHidden, isUserInteractionEnabled else { return nil }
        if handleView.frame.insetBy(dx: -10, dy: -10).contains(point) { return handleView }
        // Only capture drags on the border band of the target box so writing directly inside the page still works.
        let outer = boxView.frame.insetBy(dx: -8, dy: -8)
        let inner = boxView.frame.insetBy(dx: 12, dy: 12)
        if outer.contains(point) && !inner.contains(point) { return boxView }
        return nil
    }

    @objc private func handlePan(_ recognizer: UIPanGestureRecognizer) {
        let p = recognizer.location(in: self)
        switch recognizer.state {
        case .began:
            dragStart = p
            initialOrigin = currentRect.origin
        case .changed, .ended:
            let nx = max(0, min(max(0, bounds.width - currentRect.width), initialOrigin.x + (p.x - dragStart.x)))
            let ny = max(0, min(max(0, bounds.height - currentRect.height), initialOrigin.y + (p.y - dragStart.y)))
            let nextOrigin = CGPoint(x: nx, y: ny)
            update(rect: CGRect(origin: nextOrigin, size: currentRect.size), visible: true)
            onMoveOrigin?(nextOrigin)
        default: break
        }
    }
}

struct ZoomPanel: View {
    @ObservedObject var state: ZoomState
    @ObservedObject var commands: CanvasCommands
    let settings: ToolSettings
    let page: NotebookPage
    let directory: URL
    @State private var backgroundImage: UIImage?
    @State private var inkImage: UIImage?

    var body: some View {
        GeometryReader { geo in
            let height = max(44, geo.size.height - 44)
            let sourceSize = CGSize(width: geo.size.width / state.magnification, height: height / state.magnification)
            let clampedOrigin = CGPoint(
                x: max(0, min(max(0, page.size.width - sourceSize.width), state.origin.x)),
                y: max(0, min(max(0, page.size.height - sourceSize.height), state.origin.y))
            )
            let source = CGRect(origin: clampedOrigin, size: sourceSize)

            VStack(spacing: 0) {
                HStack(spacing: 18) {
                    Image(systemName: settings.tool == .eraser ? "eraser" : "plus.magnifyingglass").foregroundStyle(Theme.accent)
                    Menu {
                        ForEach([2.0, 3.0, 4.0, 5.0], id: \.self) { m in Button("\(Int(m))×") { state.magnification = m } }
                    } label: {
                        Text("\(Int(state.magnification))×").contentTransition(.numericText()).editorAnimation(EditorMotion.selection, value: state.magnification).font(.reference(15, .semibold))
                    }
                    Spacer()
                    Button { move(&state.origin, dx: -source.width * 0.8, source: source) } label: { Image(systemName: "arrow.left") }.accessibilityLabel("Nach links")
                    Button { move(&state.origin, dx: source.width * 0.8, source: source) } label: { Image(systemName: "arrow.right") }.accessibilityLabel("Nach rechts")
                    Button { state.origin = CGPoint(x: state.margin, y: min(max(0, page.size.height - source.height), state.origin.y + source.height)) } label: { Image(systemName: "return") }.accessibilityLabel("Nächste Zeile")
                    Button { state.origin.y = max(0, state.origin.y - source.height) } label: { Image(systemName: "arrow.up") }.accessibilityLabel("Nach oben")
                    Button { withAnimation(.easeInOut(duration: 0.2)) { state.visible = false } } label: { Image(systemName: "xmark") }.accessibilityLabel("Zoom-Ansicht schließen")
                }
                .font(.reference(17)).foregroundStyle(.white).padding(.horizontal, 18).frame(height: 44)
                .background(Theme.toolbar).buttonStyle(.solidPlain)

                ZStack(alignment: .topLeading) {
                    Color(hex: page.paperColor ?? "#FFFFFF")
                    if let backgroundImage {
                        Image(uiImage: backgroundImage).resizable()
                            .frame(width: page.size.width * state.magnification, height: page.size.height * state.magnification)
                            .offset(x: -source.minX * state.magnification, y: -source.minY * state.magnification)
                    }
                    if let inkImage {
                        Image(uiImage: inkImage).resizable().frame(width: geo.size.width, height: height)
                    }
                    ZoomInput(
                        source: source,
                        scale: state.magnification,
                        settings: settings,
                        renderedInk: inkImage,
                        commit: { strokes in
                            commands.append(strokes)
                            // Writing near the right edge slides the box on, like the original.
                            if let last = strokes.last?.path.last?.location, last.x > source.maxX - source.width * 0.2 {
                                move(&state.origin, dx: source.width * 0.6, source: source)
                            }
                            DispatchQueue.main.async { state.revision += 1 }
                        },
                        onErase: { points in
                            commands.erase(points: points, diameter: settings.eraserDiameter, style: settings.eraserStyle, filters: settings.eraserFilters)
                            DispatchQueue.main.async { state.revision += 1 }
                        }
                    )
                }
                .frame(width: geo.size.width, height: height).clipped()
            }
            .onAppear { syncBoxSize(sourceSize) }
            .onChange(of: sourceSize) { _, next in syncBoxSize(next) }
            // Render ONLY background layers (paper/PDF/images/shapes/text) without editable PKDrawing ink so erased/undone ink never ghosts.
            .task(id: "\(page.id)-\(page.paper)-\(page.paperColor ?? "")-\(page.pdf ?? "")-\(page.rotation ?? 0)-\(commands.drawingRevision)") {
                backgroundImage = await Task.detached(priority: .userInitiated) {
                    try? NotebookThumbnail.render(page: page, directory: directory, width: min(4000, page.size.width * 3), includeEditableInk: false)
                }.value
            }
            .task(id: "\(state.revision)-\(commands.drawingRevision)-\(source.debugDescription)") {
                let drawing = commands.snapshot()
                let scale = state.magnification * UIScreen.main.scale
                inkImage = drawing.paperImage(from: source, scale: scale)
            }
        }
        .background(Color.white)
        .overlay(alignment: .top) { Rectangle().fill(Theme.border).frame(height: 0.5) }
    }

    private func syncBoxSize(_ size: CGSize) {
        if abs(state.boxSize.width - size.width) > 0.5 || abs(state.boxSize.height - size.height) > 0.5 {
            DispatchQueue.main.async { state.boxSize = size }
        }
    }

    private func move(_ origin: inout CGPoint, dx: CGFloat, source: CGRect) {
        var x = origin.x + dx, y = origin.y
        if x + source.width > page.size.width { x = state.margin; y = min(max(0, page.size.height - source.height), y + source.height) }
        origin = CGPoint(x: max(0, min(max(0, page.size.width - source.width), x)), y: max(0, y))
    }
}

/// Collects Pencil (and finger, when finger drawing is on) input for both writing and erasing in page coordinates.
struct ZoomInput: UIViewRepresentable {
    let source: CGRect
    let scale: CGFloat
    let settings: ToolSettings
    var renderedInk: UIImage? = nil
    let commit: ([PKStroke]) -> Void
    var onErase: (([CGPoint]) -> Void)? = nil

    func makeUIView(context: Context) -> ZoomInputView {
        let v = ZoomInputView(); v.backgroundColor = .clear; v.isMultipleTouchEnabled = false; return v
    }
    func updateUIView(_ view: ZoomInputView, context: Context) {
        if view.renderedInk !== renderedInk {
            view.renderedInk = renderedInk
            view.snapshotUpdated()
        }
        view.source = source; view.scale = scale; view.settings = settings; view.commit = commit; view.onErase = onErase
    }
}

final class ZoomInputView: UIView {
    weak var renderedInk: UIImage?
    func snapshotUpdated() { preview.canvasDidRender() }
    var source = CGRect.zero, scale: CGFloat = 3, settings = ToolSettings()
    var commit: ([PKStroke]) -> Void = { _ in }
    var onErase: (([CGPoint]) -> Void)?
    private var samples: [InkSample] = []
    private var erasePoints: [CGPoint] = []
    private let preview = LiveStrokePreviewView(frame: .zero)
    private var displayed: [PKStroke] = []
    private var strokeDate = Date()
    private var strokeSeed: UInt32 = 0
    private let eraserCursor = CAShapeLayer()

    override init(frame: CGRect) {
        super.init(frame: frame)
        addSubview(preview)
        eraserCursor.strokeColor = UIColor(white: 0.45, alpha: 0.65).cgColor
        eraserCursor.fillColor = UIColor.white.withAlphaComponent(0.2).cgColor
        eraserCursor.lineWidth = 1.5
        layer.addSublayer(eraserCursor)
    }
    required init?(coder: NSCoder) { nil }

    private func accepts(_ touch: UITouch) -> Bool { touch.type == .pencil || settings.finger || !settings.pencilConnected }
    private func pagePoint(_ touch: UITouch) -> CGPoint {
        let p = touch.preciseLocation(in: self)
        return CGPoint(x: source.minX + p.x / scale, y: source.minY + p.y / scale)
    }
    private func sample(_ touch: UITouch) -> InkSample {
        let force = StylusInputPolicy.measuredForce(type: touch.type, value: touch.force, maximum: touch.maximumPossibleForce, mode: settings.pressureMode)
        var roll: CGFloat = 0
        if #available(iOS 17.5, macCatalyst 17.5, *), touch.type == .pencil { roll = touch.rollAngle }
        return InkSample(
            point: pagePoint(touch),
            time: touch.timestamp,
            force: force ?? 0.5,
            altitude: touch.type == .pencil && touch.altitudeAngle > 0 ? touch.altitudeAngle : .pi / 2,
            azimuth: touch.type == .pencil ? touch.azimuthAngle(in: self) : 0,
            roll: roll, measuredPressure: force != nil
        )
    }
    private func redraw() {
        displayed = InkBuilder.liveStrokes(samples, settings: settings, creationDate: strokeDate, seed: strokeSeed)
        preview.bounds = source
        preview.center = CGPoint(x: source.width * scale / 2, y: source.height * scale / 2)
        preview.transform = CGAffineTransform(scaleX: scale, y: scale)
        preview.renderScale = scale * (window?.screen.scale ?? 2)
        preview.show(displayed)
    }
    private func updateEraserCursor(at viewPoint: CGPoint?) {
        CATransaction.begin(); CATransaction.setDisableActions(true)
        if let p = viewPoint {
            let d = max(12, settings.eraserDiameter * scale)
            eraserCursor.path = UIBezierPath(ovalIn: CGRect(x: p.x - d / 2, y: p.y - d / 2, width: d, height: d)).cgPath
        } else {
            eraserCursor.path = nil
        }
        CATransaction.commit()
    }

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
        guard let t = touches.first(where: { $0.type == .pencil }) ?? touches.first,
              accepts(t), !CanvasTouchPolicy.rejects(t, event: event) else { return }
        if settings.tool == .eraser {
            let pt = pagePoint(t)
            erasePoints = [pt]
            updateEraserCursor(at: t.preciseLocation(in: self))
            onErase?([pt])
            return
        }
        guard [.pen, .pencil, .marker, .shapes].contains(settings.tool) else { return }
        strokeDate = Date()
        strokeSeed = UInt32.random(in: 0 ... .max)
        samples = [sample(t)]; redraw()
    }
    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent?) {
        guard let t = touches.first else { return }
        if settings.tool == .eraser, !erasePoints.isEmpty {
            let pts = (event?.coalescedTouches(for: t) ?? [t]).map(pagePoint)
            erasePoints.append(contentsOf: pts)
            updateEraserCursor(at: t.preciseLocation(in: self))
            onErase?(Array(erasePoints.suffix(max(2, pts.count + 1))))
            return
        }
        guard !samples.isEmpty else { return }
        samples += (event?.coalescedTouches(for: t) ?? [t]).map(sample); redraw()
    }
    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent?) {
        if settings.tool == .eraser, !erasePoints.isEmpty {
            if let t = touches.first {
                let pt = pagePoint(t)
                erasePoints.append(pt)
                onErase?(Array(erasePoints.suffix(2)))
            }
            erasePoints.removeAll()
            updateEraserCursor(at: nil)
            return
        }
        guard !samples.isEmpty else { return }
        if let t = touches.first {
            let count = samples.count
            for value in (event?.coalescedTouches(for: t) ?? [t]).map(sample)
                where value.time > (samples.last?.time ?? -.infinity) && value.point != samples.last?.point {
                samples.append(value)
            }
            if count != samples.count { redraw() }
        }
        let strokes = displayed
        displayed = []
        samples = []
        preview.retire()
        if !strokes.isEmpty { commit(strokes) }
    }
    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent?) {
        samples = []; erasePoints = []; displayed = []; preview.clear(); updateEraserCursor(at: nil)
    }
}
