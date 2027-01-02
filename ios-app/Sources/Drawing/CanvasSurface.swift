import SwiftUI
import PencilKit
import PDFKit
import Combine

enum EditorTool: String, CaseIterable, Codable {
    case pen, pencil, eraser, marker, shapes, geometry, lasso, elements, text, laser, hand
    var symbol: String {
        switch self {
        case .pen: return "pencil.tip"
        case .pencil: return "pencil"
        case .eraser: return "eraser"
        case .marker: return "highlighter"
        case .shapes: return "square.on.circle"
        case .geometry: return "square.triangle.circle"
        case .lasso: return "lasso"
        case .elements: return "star.square"
        case .text: return "textformat"
        case .laser: return "laser.burst"
        case .hand: return "hand.point.up"
        }
    }
    var label: String {
        switch self {
        case .pen: return "Stift"
        case .pencil: return "Bleistift"
        case .eraser: return "Radierer"
        case .marker: return "Textmarker"
        case .shapes: return "Formen"
        case .geometry: return "Formen"
        case .lasso: return "Lasso"
        case .elements: return "Elemente"
        case .text: return "Textfeld"
        case .laser: return "Laserpointer"
        case .hand: return "Hand"
        }
    }
}
struct ToolStrokeStyle: Equatable, Codable {
    var color: String
    var width: CGFloat
    var widthPresets: [CGFloat]
}
struct ToolSettings: Equatable, Codable {
    static let defaultToolStyles: [String: ToolStrokeStyle] = [
        EditorTool.pen.rawValue: ToolStrokeStyle(color: "#000000", width: PenWidthModel.penPresets[0], widthPresets: PenWidthModel.penPresets),
        EditorTool.pencil.rawValue: ToolStrokeStyle(color: "#000001", width: PenWidthModel.pencilPresets[1], widthPresets: PenWidthModel.pencilPresets),
        EditorTool.marker.rawValue: ToolStrokeStyle(color: "#FF0000", width: PenWidthModel.markerPresets[0], widthPresets: PenWidthModel.markerPresets),
        EditorTool.shapes.rawValue: ToolStrokeStyle(color: "#000000", width: PenWidthModel.penPresets[0], widthPresets: PenWidthModel.penPresets),
        EditorTool.geometry.rawValue: ToolStrokeStyle(color: "#FFFFFF", width: PenWidthModel.penPresets[1], widthPresets: PenWidthModel.penPresets),
        EditorTool.laser.rawValue: ToolStrokeStyle(color: "#FF2D20", width: PenWidthModel.penPresets[1], widthPresets: PenWidthModel.penPresets),
    ]
    static func styleKey(for tool: EditorTool) -> String? {
        switch tool {
        case .pen, .pencil, .marker, .shapes, .geometry, .laser: return tool.rawValue
        default: return nil
        }
    }
    /// The pointer is always this red, whatever the ink colour is.
    static let laserInk = "#FF2D20"
    /// Tools behind the single writing button of the toolbar; `tape` tells highlighter and tape apart.
    static let writingTools: Set<EditorTool> = [.pen, .pencil, .marker, .shapes]
    /// The writing tool used last: what the writing button selects again.
    var writingTool = EditorTool.pen
    var tool = EditorTool.pen {
        didSet {
            guard tool != oldValue else { return }
            if Self.writingTools.contains(tool) { writingTool = tool }
            if let oldKey = Self.styleKey(for: oldValue) {
                toolStyles[oldKey] = ToolStrokeStyle(color: color, width: width, widthPresets: widthPresets)
            }
            if let newKey = Self.styleKey(for: tool),
               let saved = toolStyles[newKey] ?? Self.defaultToolStyles[newKey] {
                if color != saved.color { color = saved.color }
                if width != saved.width { width = saved.width }
                if widthPresets != saved.widthPresets { widthPresets = saved.widthPresets }
            }
        }
    }
    var color = "#000000" { didSet { syncCurrentToolStyle() } }
    var width: CGFloat = PenWidthModel.penPresets[0] { didSet { syncCurrentToolStyle() } }
    var widthPresets: [CGFloat] = PenWidthModel.penPresets { didSet { syncCurrentToolStyle() } }
    var toolStyles: [String: ToolStrokeStyle] = ToolSettings.defaultToolStyles
    mutating func syncCurrentToolStyle() {
        guard let key = Self.styleKey(for: tool) else { return }
        let current = ToolStrokeStyle(color: color, width: width, widthPresets: widthPresets)
        if toolStyles[key] != current { toolStyles[key] = current }
    }
    func color(for target: EditorTool) -> String {
        if target == tool { return color }
        if let key = Self.styleKey(for: target), let style = toolStyles[key] ?? Self.defaultToolStyles[key] { return style.color }
        return color
    }
    var strokePattern = StrokePattern.solid
    var geometricShape = GeometricShape.ellipse
    var fillOpacity = 1.0
    var finger = false
    var readOnly = false
    var pencilConnected = true
    var pressureMode = StylusPressureMode.automatic
    var toolbarTools: Set<EditorTool> = [.lasso, .pen, .eraser, .geometry, .laser]
    /// Toolbar buttons the user switched off: "text", "elements", "image", "sticky", "audio", "accessories".
    var hiddenToolbarItems: Set<String> = []
    var stabilization = PenWidthModel.defaultStabilization
    var highlighterStabilization = 1.0
    var reduceLatency = true
    var holdForShapes = true
    var drawAndHold = true
    var rectangularLasso = true
    var selectShapes = true
    var selectArrows = true
    var selectEquations = false
    var selectTape = false
    var selectNotes = false
    var laserTrail = true
    var penStyle = PenStyle.ballpoint
    var eraserStyle = EraserStyle.stroke
    var eraserSize = 0
    /// Photo 0893 defaults: every filter on, the eraser stays selected after a stroke.
    var eraserFilters = EraserFilters.goodnotesDefault
    var eraserAutoDeselect = false
    /// Emergency fallback: write with Apple's plain PencilKit pens instead of the Goodnotes stroke engine.
    var appleInk = false
    var eraserDiameter: CGFloat { [8, 16, 64][min(2, max(0, eraserSize))] }
    var pressureExponent = 1.0
    var textureAmount = 0.0
    var customNib: Bool { tool == .pen && (textureAmount > 0 || pressureExponent != 1) }
    var pressure = 0.5
    var sharpness = 0.5
    var tipRoundness = 0.66
    var reactToSpeed = false
    var barrelRoll = false
    var highlighterOnly = false
    var straightHighlighter = true
    /// The highlighter slot is shared with tape: with `tape` set it lays opaque strips instead of ink.
    var tape = false
    var tapeColor = "#E9B949"
    /// Width of newly laid tape strips in points (Goodnotes presets 3.5 / 6.9 / 10.4 mm).
    var tapeWidth: CGFloat = PenWidthModel.tapePresets[1]
    var fillShapes = true
    /// "Farbig ausfüllen" belongs to Draw Shape and the shapes bar; a shape held with a pen or highlighter stays an outline.
    var fillsShapes: Bool { fillShapes && (tool == .shapes || tool == .geometry) }
    var roundedShapes = true
    var selectHandwriting = true
    var selectImages = true
    var selectText = true
    /// Horizontal swipe/paging page flow when true, continuous vertical scroll when false.
    var horizontalPaging = false
}
enum PenStyle: String, Codable, CaseIterable { case fountain = "Füllfederhalter", ballpoint = "Kugelschreiber", brush = "Pinselstift" }
enum EraserStyle: String, CaseIterable, Codable { case precision = "Präzisionsradierer", standard = "Standardradierer", stroke = "Strichradierer" }

@MainActor final class CanvasCommands: ObservableObject {
    let ruler = RulerState()
    struct NotebookUndoStep {
        let undo: () -> Void
        let redo: () -> Void
    }
    private enum UndoSource {
        case canvas(ObjectIdentifier)
        case notebook(NotebookUndoStep)
    }

    var onWritablePage: (() -> Void)?
    var writablePageID: String? { editable?.canvas == nil ? nil : editable?.notebookPageID }
    weak var target: CanvasSurface.Coordinator? {
        didSet {
            if oldValue !== target {
                refreshUndo()
                notifyWritablePage()
            }
        }
    }

    func notifyWritablePage() {
        guard onWritablePage != nil else { return }
        DispatchQueue.main.async { [weak self] in
            guard let self, self.writablePageID != nil else { return }
            self.onWritablePage?()
        }
    }
    @Published private(set) var canUndo = false
    @Published private(set) var canRedo = false
    @Published private(set) var drawingRevision = 0
    // Transient shape editing must not overwrite the user's saved writing tool.
    let shapeEditingChanged = PassthroughSubject<Bool, Never>()
    private weak var editingOverlay: PageShapeOverlayView?

    func updateShapeEditing(_ overlay: PageShapeOverlayView) {
        if overlay.selectedID != nil {
            if editingOverlay !== overlay { editingOverlay?.clearSelection() }
            editingOverlay = overlay
        } else if editingOverlay === overlay {
            editingOverlay = nil
        } else { return }
        shapeEditingChanged.send(editingOverlay != nil)
    }

    func finishShapeEditing() { editingOverlay?.clearSelection() }
    var reportError: (String) -> Void = { _ in }
    var didFinishErasing: (() -> Void)?
    var rememberClip: ((LassoClipboardBundle) -> Void)?
    var createLink: ((String, CGRect) -> Void)?
    var followLink: ((String, NoteAddress) -> Void)?
    var onNavigateToPDFPage: ((Int) -> Void)?
    var onDrawingChanged: (() -> Void)?
    /// The person is scrolling the notebook (not a programmatic jump).
    var didScroll: (() -> Void)?

    private var undoTimeline: [UndoSource] = []
    private var redoTimeline: [UndoSource] = []
    private var applyingTimeline = false

    func recordNotebookUndo(undo: @escaping () -> Void, redo: @escaping () -> Void) {
        undoTimeline.append(.notebook(NotebookUndoStep(undo: undo, redo: redo)))
        redoTimeline.removeAll()
        refreshUndo()
    }

    func recordCanvasUndo(for coordinator: CanvasSurface.Coordinator) {
        guard !applyingTimeline else { return }
        undoTimeline.append(.canvas(ObjectIdentifier(coordinator)))
        redoTimeline.removeAll()
        refreshUndo()
    }

    var canvasUndoDepth: Int { undoTimeline.count }
    /// Keeps one timeline entry for a stroke that was written and then rebuilt since `depth`.
    func collapseCanvasUndo(to depth: Int, for coordinator: CanvasSurface.Coordinator, keepStroke: Bool = true) {
        let id = ObjectIdentifier(coordinator)
        let limit = depth + (keepStroke ? 1 : 0)
        while undoTimeline.count > limit, case .canvas(let other)? = undoTimeline.last, other == id { undoTimeline.removeLast() }
    }

    func notifyDrawingChanged() {
        drawingRevision &+= 1
        onDrawingChanged?()
    }

    func undo() {
        target?.viewport?.removeInkCover()
        while let latest = undoTimeline.last {
            switch latest {
            case .notebook(let step):
                undoTimeline.removeLast()
                applyingTimeline = true
                step.undo()
                applyingTimeline = false
                redoTimeline.append(.notebook(step))
                refreshUndo()
                return
            case .canvas(let id):
                if let target, ObjectIdentifier(target) == id, target.canvas?.undoManager?.canUndo == true {
                    undoTimeline.removeLast()
                    target.perform { [weak target, weak self] in
                        guard let self else { return }
                        self.applyingTimeline = true
                        target?.viewport?.commitActiveTextEdit()
                        target?.holdingInk { target?.canvas?.undoManager?.undo() }
                        self.applyingTimeline = false
                        self.redoTimeline.append(.canvas(id))
                        self.notifyDrawingChanged()
                        self.refreshUndo()
                    }
                    return
                }
                undoTimeline.removeLast()
            }
        }
        guard let target else { return }
        target.perform { [weak target, weak self] in
            target?.viewport?.commitActiveTextEdit()
            target?.holdingInk { target?.canvas?.undoManager?.undo() }
            self?.notifyDrawingChanged()
            self?.refreshUndo()
        }
    }

    func redo() {
        target?.viewport?.removeInkCover()
        while let latest = redoTimeline.last {
            switch latest {
            case .notebook(let step):
                redoTimeline.removeLast()
                applyingTimeline = true
                step.redo()
                applyingTimeline = false
                undoTimeline.append(.notebook(step))
                refreshUndo()
                return
            case .canvas(let id):
                if let target, ObjectIdentifier(target) == id, target.canvas?.undoManager?.canRedo == true {
                    redoTimeline.removeLast()
                    target.perform { [weak target, weak self] in
                        guard let self else { return }
                        self.applyingTimeline = true
                        target?.viewport?.commitActiveTextEdit()
                        target?.holdingInk { target?.canvas?.undoManager?.redo() }
                        self.applyingTimeline = false
                        self.undoTimeline.append(.canvas(id))
                        self.notifyDrawingChanged()
                        self.refreshUndo()
                    }
                    return
                }
                redoTimeline.removeLast()
            }
        }
        guard let target else { return }
        target.perform { [weak target, weak self] in
            target?.viewport?.commitActiveTextEdit()
            target?.holdingInk { target?.canvas?.undoManager?.redo() }
            self?.notifyDrawingChanged()
            self?.refreshUndo()
        }
    }

    private var editable: CanvasSurface.Coordinator? { target?.layerWritable == true ? target : nil }
    func pasteSelection() { editable?.viewport?.lasso.pasteFromClipboard() }
    func snapshot() -> PKDrawing { target?.drawing ?? PKDrawing() }
    func append(_ strokes: [PKStroke]) { editable?.append(strokes) }
    func appendStreaming(_ strokes: [PKStroke], startsUndoGroup: Bool) { editable?.appendStreaming(strokes, startsUndoGroup: startsUndoGroup) }
    func erase(points: [CGPoint], diameter: CGFloat, style: EraserStyle, filters: EraserFilters) { editable?.eraseFromZoom(points: points, diameter: diameter, style: style, filters: filters) }
    func flush() { target?.finishHeldShape(); target?.viewport?.endEditing(true); target?.viewport?.inkInput.finishPendingStroke(); target?.persist(force: false) }
    func addStickyNote() { editable?.viewport?.addStickyNote() }
    func insertImage(_ image: UIImage) { editable?.viewport?.insertImage(image) }
    func clear(_ kind: ClearKind) { editable?.clear(kind) }
    func clearCurrentPage() { editable?.clearAllOnPage() }
    private var undoRefreshPending = false
    func refreshUndo() {
        guard !undoRefreshPending else { return }; undoRefreshPending = true
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.undoRefreshPending = false
            let hasNotebookUndo = self.undoTimeline.contains { if case .notebook = $0 { return true }; return false }
            let hasNotebookRedo = self.redoTimeline.contains { if case .notebook = $0 { return true }; return false }
            let undo = hasNotebookUndo || (self.target?.canvas?.undoManager?.canUndo ?? false)
            let redo = hasNotebookRedo || (self.target?.canvas?.undoManager?.canRedo ?? false)
            if self.canUndo != undo { self.canUndo = undo }; if self.canRedo != redo { self.canRedo = redo }
        }
    }
    func afterInput(onFailure: (() -> Void)? = nil, _ action: @escaping () -> Void) {
        if let target { target.perform { target.viewport?.endEditing(true); if target.persist() { action() } else { onFailure?() } } }
        else { action() }
    }
}

@MainActor struct CanvasSurface: UIViewRepresentable {
    let page: NotebookPage
    let directory: URL
    let settings: ToolSettings
    let commands: CanvasCommands

    func makeCoordinator() -> Coordinator { Coordinator(page: page, directory: directory, commands: commands) }
    func makeUIView(context: Context) -> PageViewport {
        let view = PageViewport(page: page, directory: directory)
        context.coordinator.attach(view)
        context.coordinator.configure(settings)
        return view
    }
    func updateUIView(_ view: PageViewport, context: Context) {
        // Page orientation/layout and input configuration never reload the authoritative drawing.
        view.updatePage(page)
        context.coordinator.configure(settings)
    }
    static func dismantleUIView(_ view: PageViewport, coordinator: Coordinator) {
        _ = coordinator.checkpoint(); view.textChrome.activeBox = nil; view.canvas.delegate = nil
    }

    @MainActor final class Coordinator: NSObject, PKCanvasViewDelegate, UIScrollViewDelegate {
        private static let originalQueue: OperationQueue = {
            let queue = OperationQueue(); queue.maxConcurrentOperationCount = 2; queue.qualityOfService = .userInitiated; return queue
        }()
        private(set) var drawing = PKDrawing() { didSet { needsSave = true; drawingGeneration += 1 } }
        private var needsSave = false
        private var drawingGeneration = 0
        private var strokeEndsKey = (generation: -1, strokes: -1)
        private var strokeEnds: [CGPoint] = []
        private static let sessions = NSHashTable<Coordinator>.weakObjects()
        private let inkWriter: PageFileWriter
        static func flushAll(in directory: URL?, root: URL? = nil) throws {
            var failed = false
            for session in sessions.allObjects where directory == nil || session.directory.standardizedFileURL == directory?.standardizedFileURL {
                if let root, session.directory.deletingLastPathComponent().standardizedFileURL.path != root.standardizedFileURL.path { continue }
                if !session.checkpoint() { failed = true }
            }
            if failed { throw NotebookError.invalid("Nicht alle Änderungen konnten gesichert werden. Prüfe den Versionsverlauf.") }
        }
        private var saveGeneration = 0
        private var autosaveInFlight = false
        private let persistenceQueue = DispatchQueue(label: "studio.nullmini.page-save", qos: .utility)
        private(set) var usingTool = false
        private var queued: [() -> Void] = []
        private var inputGeneration = 0
        private var filteredEraseBefore: PKDrawing?
        private var filteredEraseTextsBefore: [TextBox]?
        private var filteredEraseShapesBefore: [PageShape]?
        private var filteredEraseOriginalBefore: ErasedOriginalMask?
        private var filteredEraseChanged = false
        private var cancelledInput = false
        func plot(_ graph: GraphDefinition) {
            guard writable, currentSettings?.readOnly == false, let viewport else { return }
            viewport.addShape(graph.shape(page: page.nativeSize, paper: page.pdf == nil ? page.paper : "blank"))
        }

        func construct(_ arc: CompassArc) {
            guard writable, let settings = currentSettings, !settings.readOnly,
                  let viewport, viewport.document.bounds.contains(arc.pivot) else { return }
            finishHeldShape()
            viewport.addShape(arc.shape(settings: settings))
        }

        private var currentSettings: ToolSettings?
        private var pendingSettings: ToolSettings?
        var layerWritable: Bool { writable && currentSettings?.readOnly != true }
        private var writable = true
        private let page: NotebookPage
        var notebookPageID: String { page.id }
        private let directory: URL
        private weak var commands: CanvasCommands?
        weak var canvas: PKCanvasView?
        weak var viewport: PageViewport?
        var onActivate: (() -> Void)?
        init(page: NotebookPage, directory: URL, commands: CanvasCommands) {
            self.page = page; self.directory = directory; self.commands = commands
            let file = DrawingDisk.url(directory, page.drawingKey)
            // Use one read for both the optimistic revision and the displayed ink.
            let opening: Result<Data?, Error> = Result { try SaveRecovery.read(file) }
            inkWriter = PageFileWriter(file, opening: opening)
            super.init()
            Self.sessions.add(self)
            writable = page.canDraw
            // Smoothed once before the canvas and any undo history see it; not a change that needs saving.
            do {
                if let data = try opening.get() { drawing = InkSmoothing.smoothed(try PKDrawing(data: data)) }
            }
            catch { writable = false; DispatchQueue.main.async { commands.reportError("Gespeicherte Zeichnung konnte nicht geladen werden. Sie wird nicht überschrieben: \(error.localizedDescription)") } }
            needsSave = false
            // Debounced saves must not be lost if the app is suspended or killed from the app switcher.
            NotificationCenter.default.addObserver(self, selector: #selector(resignActive), name: UIApplication.willResignActiveNotification, object: nil)
        }
        deinit {
            pendingPersist?.cancel()
            NotificationCenter.default.removeObserver(self)
        }
        @objc private func resignActive() { _ = checkpoint() }
        func checkpoint() -> Bool {
            finishHeldShape()
            viewport?.endEditing(true)
            viewport?.inkInput.finishPendingStroke()
            if !usingTool { restyleIfReady() }
            let ready = viewport?.flushSidecars() ?? true
            let saved = persist(force: false)
            return (saved || !needsSave) && ready
        }
        func attach(_ view: PageViewport) {
            viewport = view; canvas = view.canvas
            // Only initialization assigns persisted state; the delegate is installed afterwards.
            view.canvas.drawing = drawing
            syncVisualLayers(for: drawing, view: view)
            view.canvas.delegate = self
            view.canvas.isUserInteractionEnabled = writable
            commands?.target = self
            view.onError = { [weak self] in self?.commands?.reportError($0) }
            view.onRenderScale = { [weak self] in self?.applyTool() }
            view.shapeOverlay.onEditingChanged = { [weak self] overlay in
                self?.commands?.updateShapeEditing(overlay)
            }
            view.onUndoChanged = { [weak self] in
                guard let self else { return }
                self.commands?.recordCanvasUndo(for: self)
                self.commands?.notifyDrawingChanged()
                self.commands?.refreshUndo()
            }
            view.onGestureUndo = { [weak self] in self?.commands?.undo() }
            view.onGestureRedo = { [weak self] in self?.commands?.redo() }
            view.onNavigateToPDFPage = { [weak self] pdfPageIndex in self?.commands?.onNavigateToPDFPage?(pdfPageIndex) }
            view.onHighlightPDFRects = { [weak self] rects in
                guard let self, let canvas = self.canvas, self.writable else { return }
                let color = UIColor(hex: self.currentSettings?.color(for: .marker) ?? "display-p3:#EFCB4A").withAlphaComponent(0.35)
                let strokes: [PKStroke] = rects.compactMap { rect in
                    guard rect.width > 1, rect.height > 1 else { return nil }
                    let y = rect.midY
                    let w = max(8, rect.height * 0.95)
                    let pts = [
                        PKStrokePoint(location: CGPoint(x: rect.minX, y: y), timeOffset: 0, size: CGSize(width: w, height: w), opacity: 1, force: 1, azimuth: 0, altitude: .pi / 2),
                        PKStrokePoint(location: CGPoint(x: rect.maxX, y: y), timeOffset: 0.05, size: CGSize(width: w, height: w), opacity: 1, force: 1, azimuth: 0, altitude: .pi / 2),
                    ]
                    return PKStroke(ink: PKInk(.marker, color: color), path: PKStrokePath(controlPoints: pts, creationDate: Date()))
                }
                if !strokes.isEmpty {
                    self.replaceByUserCommand(PKDrawing(strokes: self.drawing.strokes + strokes), canvas: canvas)
                }
            }
            if let error = view.textReadError { commands?.reportError(error) }
            if let error = view.imageReadError { commands?.reportError(error) }
            if let error = view.shapeReadError { commands?.reportError(error) }
            view.onShape = { [weak self] points, closed in
                guard let self, let settings = self.currentSettings else { return }
                self.append(GeometricInk.strokes(points: points, settings: settings, closed: closed))
            }
            view.onGeometricShape = { [weak self] kind, start, end, samples in
                if kind == .freehand, let self, let settings = self.currentSettings,
                   let recognized = ShapeRecognition.recognize(samples), recognized.kind == .line {
                    let line = settings.roundedShapes ? self.aligned(recognized, among: self.drawing) : recognized
                    if let editable = PageShape.fromRecognized(line, settings: settings) {
                        self.viewport?.addShape(editable, select: false)
                        return
                    }
                }
                guard let self, let settings = self.currentSettings,
                      let shape = PageShape.fromGeometric(kind: kind, start: start, end: end, samples: samples, settings: settings) else { return }
                self.viewport?.addShape(shape, select: true)
            }
            view.onInteraction = { [weak self] active in
                guard let self else { return }
                if active {
                    self.viewport?.removeInkCover()
                    self.inputGeneration += 1; self.usingTool = true; self.cancelledInput = false; self.commands?.target = self; self.onActivate?()
                    if let settings = self.currentSettings, settings.tool == .eraser, self.viewport?.usesEraseOverlay(settings) == true {
                        self.filteredEraseBefore = self.drawing
                        self.filteredEraseTextsBefore = self.viewport?.snapshotTexts()
                        self.filteredEraseShapesBefore = self.viewport?.pageShapes
                        self.filteredEraseOriginalBefore = self.viewport?.originalMask
                        self.filteredEraseChanged = false
                    }
                } else { self.finishFilteredErase(); self.finishToolUse() }
            }
            view.inkInput.onInteraction = view.onInteraction
            view.imageOverlay.onInteraction = view.onInteraction
            view.shapeOverlay.onInteraction = view.onInteraction
            view.textChrome.onInteraction = view.onInteraction
            view.lasso.rememberClip = { [weak self] bundle in self?.commands?.rememberClip?(bundle) }
            view.lasso.clipError = { [weak self] message in self?.commands?.reportError(message) }
            view.lasso.linkSelection = { [weak self] rect in
                guard let self, self.layerWritable else { return }
                self.commands?.createLink?(self.page.id, rect)
            }
            view.followLink = { [weak self] address in
                guard let self else { return }
                self.commands?.followLink?(self.page.id, address)
            }
            view.lasso.onInteraction = view.onInteraction
            view.lasso.drawing = { [weak self] in self?.drawing ?? PKDrawing() }
            view.lasso.convertGeometry = { [weak self, weak view] proposal in
                guard let self, let view, self.viewport === view, self.writable, view.shapeReadError == nil,
                      !view.lasso.isHidden, view.shapeOverlay.isUserInteractionEnabled,
                      let canvas = self.canvas, let manager = canvas.undoManager,
                      let remaining = proposal.removingSource(from: self.drawing) else { return false }
                let nextShapes = view.pageShapes + proposal.shapes
                do { try view.preflightShapes(nextShapes) }
                catch {
                    self.commands?.reportError("Formen konnten nicht gespeichert werden: \(error.localizedDescription)")
                    return false
                }
                let depth = self.commands?.canvasUndoDepth ?? 0
                manager.beginUndoGrouping()
                view.lasso.clearSelection(animated: false)
                view.lasso.commitShapes?(nextShapes)
                self.replaceByUserCommand(remaining, canvas: canvas)
                manager.setActionName("In Formen umwandeln")
                manager.endUndoGrouping()
                self.commands?.collapseCanvasUndo(to: depth, for: self)
                view.shapeOverlay.select(proposal.shapes.first?.id)
                return true
            }
            view.lasso.commit = { [weak self] next in
                guard let self, self.writable, let canvas = self.canvas else { return }
                self.replaceByUserCommand(next, canvas: canvas)
            }
            view.inkInput.onCommit = { [weak self] strokes in
                guard let self, self.writable, let canvas = self.canvas, !strokes.isEmpty else { return }
                if strokes.count == 1, let probe = strokes.first, TapeInk.isProbe(probe) {
                    if let location = probe.path.first?.location, let next = TapeInk.toggled(self.drawing, at: location) { self.replaceByUserCommand(next, canvas: canvas) }
                    return
                }
                let next = PKDrawing(strokes: self.drawing.strokes + self.rulerAligned(strokes))
                self.viewport?.coverInk(self.drawing)
                self.replaceByUserCommand(next, canvas: canvas)
            }
            view.holdPreview.onSnap = { [weak self] in self?.takeOverStrokeForHeldShape() ?? false }
            view.holdPreview.onCommit = { [weak self] shape in self?.commitHeldShape(shape) }
            view.holdPreview.onCancel = { [weak self] in self?.cancelHeldShape() }
            view.holdPreview.onLiveTakeover = { [weak self] in self?.takeOverStrokeForLiveLook() ?? false }
            view.holdPreview.onLiveCommit = { [weak self] strokes in self?.commitLiveStrokes(strokes) }
            view.holdPreview.rulerVisible = { [weak self] in self?.commands?.ruler.visible == true }
            view.holdPreview.finishLive = { [weak self] strokes in self?.rulerAligned(strokes) ?? strokes }
            // The stroke being written or held never counts: its own ends would pull the shape off its place.
            let snapHandler: (RecognizedShape) -> RecognizedShape = { [weak self] shape in
                guard let self else { return shape }
                return self.aligned(shape, among: self.heldStart ?? self.toolStart ?? self.drawing)
            }
            view.inkInput.snapShape = snapHandler
            view.holdPreview.snapShape = { [weak self] shape in
                self?.currentSettings?.roundedShapes == true ? snapHandler(shape) : shape
            }
            view.onErase = { [weak self] points in
                guard let self, let settings = self.currentSettings, settings.tool == .eraser, !settings.readOnly else { return }
                guard let canvas = self.canvas, self.writable else { return }
                var anyChanged = false
                if let next = FilteredEraser.erase(self.drawing, points: points, diameter: settings.eraserDiameter, style: settings.eraserStyle, filters: settings.eraserFilters) {
                    anyChanged = true
                    if self.filteredEraseBefore != nil {
                        self.filteredEraseChanged = true; self.drawing = next; canvas.drawing = next; self.syncVisualLayers(for: next, view: self.viewport)
                    } else { self.replaceByUserCommand(next, canvas: canvas) }
                }
                if let viewport = self.viewport, viewport.eraseNonInk(points: points, diameter: settings.eraserDiameter, style: settings.eraserStyle, filters: settings.eraserFilters, liveBatch: self.filteredEraseBefore != nil) {
                    anyChanged = true
                    if self.filteredEraseBefore != nil { self.filteredEraseChanged = true }
                }
                if anyChanged { self.commands?.notifyDrawingChanged() }
            }
            view.onEraseCancelled = { [weak self] in
                guard let self else { return }
                if let before = self.filteredEraseBefore, let canvas = self.canvas {
                    self.drawing = before; canvas.drawing = before; self.syncVisualLayers(for: before, view: self.viewport); self.persist()
                }
                if let textsBefore = self.filteredEraseTextsBefore { self.viewport?.replaceTextsDirectly(textsBefore) }
                if let shapesBefore = self.filteredEraseShapesBefore { self.viewport?.replaceShapesDirectly(shapesBefore) }
                if let origBefore = self.filteredEraseOriginalBefore { self.viewport?.replaceOriginalMaskDirectly(origBefore) }
                self.filteredEraseBefore = nil; self.filteredEraseTextsBefore = nil; self.filteredEraseShapesBefore = nil; self.filteredEraseOriginalBefore = nil
                self.filteredEraseChanged = false; self.cancelledInput = true
            }
            // Imported Goodnotes strokes load off the main thread so scrolling never waits on unzipping.
            if page.sourceNotes != nil {
                let source = page, folder = directory
                Self.originalQueue.addOperation { [weak view, weak self] in
                    guard view != nil, self != nil else { return }
                    let result = Result { try NotebookArchive.originalInk(page: source, directory: folder) }
                    DispatchQueue.main.async { [weak view, weak self] in
                        guard let view, let self else { return }
                        switch result {
                        case .success(let ink):
                            view.setRawOriginalInk(ink)
                            if let settings = self.currentSettings { view.setTool(settings, writable: self.writable && !settings.readOnly) }
                        case .failure(let error): self.commands?.reportError("Originalebene nicht lesbar: \(error.localizedDescription)")
                        }
                    }
                }
            }
        }
        /// `shape` aligned with the page's shapes and, for lines, with the stroke ends of `source`.
        private let alignmentPreview = AlignmentPreview()
        private func aligned(_ shape: RecognizedShape, among source: PKDrawing) -> RecognizedShape {
            let key = (generation: drawingGeneration, strokes: source.strokes.count)
            if key != strokeEndsKey {
                strokeEnds = source.strokes.flatMap { stroke -> [CGPoint] in
                    [stroke.path.first, stroke.path.last].compactMap { $0?.location.applying(stroke.transform) }
                }
                strokeEndsKey = key
            }
            let shapes: [PageShape] = viewport?.pageShapes ?? []
            let radius = viewport?.shapeOverlay.snapRadius ?? 8
            var targets = shapes.flatMap(\PageShape.visibleSnapCorners)
            if shape.kind == .line {
                for end in [shape.points.first, shape.points.last].compactMap({ $0 }) {
                    if targets.contains(where: { hypot($0.x - end.x, $0.y - end.y) <= radius }) { continue }
                    if let p = ShapeJunctions.nearest(end, in: shapes, tolerance: radius) { targets.append(p) }
                }
            }
            var result = shape.snapped(to: targets, centres: shapes.compactMap(\PageShape.snapCentre),
                                       strokeEnds: strokeEnds, tolerance: radius)
            guard let view = viewport else { return result }
            let scale = view.shapeOverlay.screenScale
            var guides: [[CGPoint]] = []
            let defaults = UserDefaults.standard
            if defaults.bool(forKey: ConstructionGuides.gridKey), view.paperView.page.pdf == nil {
                let contacts = result.kind == .line ? [result.points.first, result.points.last].compactMap { $0 } : result.snapPoints
                let grid = contacts.compactMap { point -> CGPoint? in
                    guard !targets.contains(point), !strokeEnds.contains(point),
                          let hit = ConstructionGuides.intersection(point, paper: view.paperView.page.paper, tolerance: radius),
                          view.document.bounds.contains(hit) else { return nil }
                    return hit
                }
                if !grid.isEmpty {
                    if result.kind == .line, result.points.count > 1 {
                        for i in [0, result.points.count - 1] {
                            let p = result.points[i]
                            if !targets.contains(p), !strokeEnds.contains(p),
                               let hit = ConstructionGuides.intersection(p, paper: view.paperView.page.paper, tolerance: radius),
                               grid.contains(hit), hit != result.points[result.points.count - 1 - i] { result.points[i] = hit }
                        }
                    } else if result.points == shape.points {
                        result = result.snapped(to: grid, tolerance: radius)
                    }
                    for p in grid {
                        let d = 14 / scale
                        guides += [[CGPoint(x: p.x-d, y: p.y), CGPoint(x: p.x+d, y: p.y)],
                                   [CGPoint(x: p.x, y: p.y-d), CGPoint(x: p.x, y: p.y+d)]]
                    }
                }
            }
            if result.kind == .line, let a = result.points.first, let b = result.points.last,
               b == shape.points.last, !targets.contains(b), !strokeEnds.contains(b), guides.isEmpty,
               let match = ConstructionGuides.direction(from: a, to: b, among: shapes,
                   degrees: defaults.integer(forKey: ConstructionGuides.angleKey), tolerance: radius) {
                result.points = [a, match.end]
                guides = [match.reference, result.points]
                if match.rightAngle {
                    let t = atan2(match.end.y - a.y, match.end.x - a.x)
                    let d = 10 / scale
                    let u = CGPoint(x: d * cos(t), y: d * sin(t))
                    guides.append([CGPoint(x: a.x + u.x, y: a.y + u.y),
                                   CGPoint(x: a.x + u.x - u.y, y: a.y + u.y + u.x),
                                   CGPoint(x: a.x - u.y, y: a.y + u.x)])
                }
            }
            if !guides.isEmpty { alignmentPreview.show(guides, in: view.document, scale: scale) }
            return result
        }
        /// Strokes laid along the ruler's edge come out straight.
        private func rulerAligned(_ strokes: [PKStroke]) -> [PKStroke] {
            guard let ruler = commands?.ruler, ruler.visible, let page = viewport?.document else { return strokes }
            return strokes.map { ruler.snapped($0, toWindow: { page.convert($0, to: nil) }, fromWindow: { page.convert($0, from: nil) }) ?? $0 }
        }
        private func rulerWouldMove(_ strokes: [PKStroke]) -> Bool {
            guard let ruler = commands?.ruler, ruler.visible, let page = viewport?.document else { return false }
            return strokes.contains { ruler.snapped($0, toWindow: { page.convert($0, to: nil) }, fromWindow: { page.convert($0, from: nil) }) != nil }
        }

        /// The drawing as it was when a held shape took over the live stroke.
        private var heldStart: PKDrawing?
        private var heldDepth = 0
        private var heldDate = Date.distantPast
        var isHoldingShape: Bool { heldStart != nil }
        /// Ends a hold that will not get its lift here (page leaving, app going away, tool change, a new
        /// stroke): the snapped shape is kept, and the tool is released.
        func finishHeldShape() {
            guard heldStart != nil else { return }
            if let strokes = viewport?.holdPreview.releaseLive() { commitLiveStrokes(strokes) }
            else if let shape = viewport?.holdPreview.releaseHold() { commitHeldShape(shape) }
            else { cancelHeldShape() }
        }
        /// Straight highlighter, variable nibs, patterned pens and tape show their finished look while writing. PencilKit must
        /// have begun its stroke, otherwise its callbacks could arrive after the takeover.
        func takeOverStrokeForLiveLook() -> Bool {
            guard toolStart != nil else { return false }
            return takeOverStrokeForHeldShape()
        }
        /// Adds the strokes exactly as the live preview showed them, as one undo step.
        func commitLiveStrokes(_ strokes: [PKStroke]) {
            guard let held = heldStart else { return }
            heldStart = nil
            var covered = false
            if writable, let canvas, !strokes.isEmpty {
                // Taken before anything changes; it already contains the live preview.
                let probing = strokes.count == 1 && TapeInk.isProbe(strokes[0])
                covered = viewport?.coverInk(drawing, fading: probing) ?? false
                // The preview goes as the picture of it arrives: two multiplied highlighters would look darker.
                if covered { viewport?.liveInk.clear() }
                // PencilKit committed the cancelled stroke after all: take it back first.
                if canvas.drawing.strokes.count > max(held.strokes.count, drawing.strokes.count) {
                    rebuilding = true
                    removeNativeStroke(since: drawing, canvas: canvas)
                    rebuilding = false
                }
                if strokes.count == 1, let probe = strokes.first, TapeInk.isProbe(probe) {
                    if let location = probe.path.first?.location, let next = TapeInk.toggled(drawing, at: location) {
                        replaceByUserCommand(next, canvas: canvas)
                        commands?.collapseCanvasUndo(to: heldDepth, for: self)
                    }
                } else {
                    let ink = currentSettings.map { InkBuilder.forCanvas(strokes, settings: $0) } ?? strokes
                    replaceByUserCommand(PKDrawing(strokes: drawing.strokes + ink), canvas: canvas)
                    commands?.collapseCanvasUndo(to: heldDepth, for: self)
                }
            }
            // Without a cover the preview stays until PencilKit has drawn the committed strokes.
            if !covered { viewport?.liveInk.retire() }
            finishToolUse()
        }
        /// Draw and hold snapped: cancel PencilKit's stroke so its wobbly wet ink disappears. The touch is
        /// still followed by the hold recognizer, which commits the ideal shape when the Pencil lifts.
        func takeOverStrokeForHeldShape() -> Bool {
            guard writable, let canvas, canvas.drawingGestureRecognizer.isEnabled else { return false }
            heldStart = toolStart ?? drawing
            heldDate = Date()
            heldDepth = toolStart == nil ? (commands?.canvasUndoDepth ?? 0) : toolStartDepth
            toolStart = nil; pendingRestyle = nil
            inputGeneration += 1; usingTool = true; commands?.target = self
            canvas.drawingGestureRecognizer.isEnabled = false
            canvas.drawingGestureRecognizer.isEnabled = true
            return true
        }
        func commitHeldShape(_ shape: RecognizedShape) {
            guard heldStart != nil else { return }
            heldStart = nil
            if let settings = currentSettings, let editable = PageShape.fromRecognized(shape, settings: settings) {
                // Goodnotes leaves a snapped shape unselected so writing continues at once.
                viewport?.addShape(editable, select: false)
                commands?.collapseCanvasUndo(to: heldDepth, for: self)
            }
            finishToolUse()
        }
        func cancelHeldShape() {
            guard heldStart != nil else { return }
            heldStart = nil
            finishToolUse()
        }

        /// Highlighter ink stays in the PencilKit canvas like every other ink; only the deep-zoom tiles follow.
        private func syncVisualLayers(for drawing: PKDrawing, view: PageViewport?) {
            view?.showCommittedInk(drawing)
        }
        func configure(_ requested: ToolSettings) {
            var settings = requested
            if !page.canDraw { settings.readOnly = true; settings.tool = .hand }
            if page.selectedLayer.id != nil { settings.eraserFilters.original = false }
            guard let canvas else { return }
            // A held shape is committed with the tool it was drawn with, then the change applies.
            if heldStart != nil && settings != currentSettings { finishHeldShape() }
            // Do not swap a live Pencil tool during a stroke.
            if usingTool { pendingSettings = settings; return }
            guard settings != currentSettings else { return }
            let becameWritable = currentSettings?.readOnly != false && !settings.readOnly
            currentSettings = settings
            if becameWritable && commands?.target === self { commands?.notifyWritablePage() }
            applyTool()
            canvas.drawingPolicy = settings.finger || !settings.pencilConnected ? .anyInput : .pencilOnly
            let drawingTouches = StylusInputPolicy.drawingTouches(finger: settings.finger, pencilConnected: settings.pencilConnected)
            canvas.drawingGestureRecognizer.allowedTouchTypes = drawingTouches.map { NSNumber(value: $0.rawValue) }
            viewport?.setTool(settings, writable: writable && !settings.readOnly)
            viewport?.scroll.panGestureRecognizer.minimumNumberOfTouches = CanvasTouchPolicy.panMinimum(
                settings, singleFinger: GoodnotesSettingsStore.shared.state.singleFingerPanning)
        }
        /// PencilKit sizes ink relative to the canvas's own zoom. The canvas zooms only to render sharply,
        /// so widths are multiplied by that zoom to keep strokes as thick on the page as the user chose.
        func applyTool() {
            guard let canvas, let settings = currentSettings else { return }
            if usingTool { queued.append { [weak self] in self?.applyTool() }; return }
            // PencilKit's live ink must be exactly as wide as the finished stroke at every zoom.
            let scale = PencilKitZoom.widthFactor(renderScale: viewport?.renderScale ?? 1)
            switch settings.tool {
            case .eraser:
                // Precision erases exactly the circle at its set size, whatever the pressure.
                canvas.tool = settings.eraserStyle == .precision ? PKEraserTool(.fixedWidthBitmap, width: settings.eraserDiameter * scale) : PKEraserTool(.vector)
            case .lasso: canvas.tool = PKLassoTool()
            case .marker:
                let markerW = max(InkBuilder.minimumWidth(.marker), min(100, PenWidthModel.markerWidth(settings.width)))
                canvas.tool = PKInkingTool(.marker, color: UIColor(hex: settings.color).withAlphaComponent(0.35), width: markerW * scale)
            case .pencil:
                let pencilW = max(InkBuilder.minimumWidth(.pencil), min(100, PenWidthModel.pencilWidth(settings.width)))
                canvas.tool = PKInkingTool(.pencil, color: UIColor(hex: settings.color), width: pencilW * scale)
            default:
                let ink: PKInkingTool.InkType
                switch settings.penStyle {
                case .fountain: ink = .fountainPen
                case .brush: ink = .pen
                case .ballpoint:
                    if #available(iOS 17.0, *) { ink = .monoline } else { ink = .pen }
                }
                let penW = max(InkBuilder.minimumWidth(ink), min(100, settings.width))
                canvas.tool = PKInkingTool(ink, color: UIColor(hex: settings.color), width: penW * scale)
            }
        }
        func canvasViewDidBeginUsingTool(_ canvasView: PKCanvasView) {
            finishHeldShape()
            inputGeneration += 1; usingTool = true; restyleIfReady(); pendingRestyle = nil
            viewport?.removeInkCover()
            toolStart = canvasView.drawing; toolStartDepth = commands?.canvasUndoDepth ?? 0
            viewport?.showLiveInk(true); commands?.target = self; onActivate?()
        }
        private var toolStart: PKDrawing?
        private var toolStartDepth = 0
        /// Set while PencilKit's stroke is swapped for its rebuilt form: the steps in between are never
        /// taken over as the page's drawing.
        private var rebuilding = false
        /// Replaces the strokes PencilKit just wrote with the Goodnotes-style pens built from the same
        /// samples (fountain pen width by speed, pencil grain, tape strips, held shapes, ruler edges).
        /// The stroke PencilKit is finishing: its start drawing and when the Pencil lifted. PencilKit adds
        /// the stroke to the drawing around the end-of-tool callback, in either order, so both paths try.
        private var pendingRestyle: (start: PKDrawing, lifted: Date, depth: Int)?
        private func restyleIfReady() {
            guard let pending = pendingRestyle, let canvas, canvas.drawing.strokes.count > pending.start.strokes.count else { return }
            pendingRestyle = nil
            restyleNewStrokes(since: pending.start, lifted: pending.lifted, undoDepth: pending.depth)
        }
        func restyleNewStrokes(since start: PKDrawing, lifted: Date = Date(), undoDepth: Int? = nil) {
            InkDiagnostics.log("restyle start canvas=\(canvas?.drawing.strokes.count ?? -1) start=\(start.strokes.count) writable=\(writable) tool=\(currentSettings?.tool.rawValue ?? "-") appleInk=\(currentSettings?.appleInk ?? false)")
            guard let canvas, writable, let settings = currentSettings, !settings.appleInk || settings.tape,
                  [.pen, .pencil, .marker, .shapes].contains(settings.tool) else { return }
            let now = canvas.drawing
            guard now.strokes.count > start.strokes.count else { return }
            let added = Array(now.strokes.dropFirst(start.strokes.count))
            if let first = added.first {
                let base = settings.tool == .marker ? PenWidthModel.markerWidth(settings.width) : (settings.tool == .pencil ? PenWidthModel.pencilWidth(settings.width) : settings.width)
                // Only a constant-width ink says how PencilKit stores widths; pressure would look like zoom.
                if first.ink.inkType == .monoline { PencilKitZoom.learn(from: first, toolWidth: base * PencilKitZoom.widthFactor(renderScale: viewport?.renderScale ?? 1), renderScale: viewport?.renderScale ?? 1) }
                if PencilKitZoom.needsReapply { PencilKitZoom.needsReapply = false; applyTool() }
            }
            let liveHeldShape = viewport?.holdPreview.consumeSnappedShape()
            // Wait for lift so a new line can still start on a previous endpoint.
            if !settings.tape, added.count == 1, liveHeldShape == nil, let stroke = added.first,
               let view = viewport, !view.pageShapes.isEmpty, view.shapeOverlay.selectPenTap(stroke, lifted: lifted) {
                rebuilding = true
                removeNativeStroke(since: start, canvas: canvas)
                if canvas.drawing.strokes.count != start.strokes.count { canvas.drawing = start }
                drawing = start
                rebuilding = false
                syncVisualLayers(for: start, view: viewport)
                if let undoDepth { commands?.collapseCanvasUndo(to: undoDepth, for: self, keepStroke: false) }
                schedulePersist()
                return
            }
            var recognizedEditableShape: PageShape?
            var rebuilt: [PKStroke] = []
            for stroke in added {
                let points = Array(stroke.path)
                guard !points.isEmpty else { continue }
                // Passive and USB-C styluses can leave force, tilt or angle undefined; any value that is not a
                // number would make the engine drop every sample, so it falls back to a neutral one.
                func finite(_ v: CGFloat, _ fallback: CGFloat) -> CGFloat { v.isFinite ? v : fallback }
                let forces = points.map { finite($0.force, 0) }
                let maxForce = forces.max() ?? 0
                let flat = forces.allSatisfy { abs($0 - forces[0]) < 0.0001 }
                var samples = points.enumerated().map { i, p in
                    let normalizedForce: CGFloat
                    switch settings.pressureMode {
                    case .unavailable: normalizedForce = 0.5
                    case .available: normalizedForce = maxForce > 0.0001 ? min(1, max(0, maxForce > 1 ? forces[i] / 4.1667 : forces[i])) : 0.5
                    case .automatic: normalizedForce = flat ? 0.5 : min(1, max(0, maxForce > 1 ? forces[i] / 4.1667 : forces[i]))
                    }
                    return InkSample(point: p.location.applying(stroke.transform), time: finite(p.timeOffset, TimeInterval(i) / 120),
                              force: normalizedForce,
                              altitude: finite(p.altitude, .pi / 2) > 0 ? finite(p.altitude, .pi / 2) : .pi / 2, azimuth: finite(p.azimuth, 0))
                }
                samples = samples.filter { $0.point.x.isFinite && $0.point.y.isFinite }
                guard !samples.isEmpty else { continue }
                if samples.count == 1 { samples.append(samples[0]) }
                // Draw-and-hold: prefer the shape already previewed live while holding, otherwise check post-lift hold.
                var shape: RecognizedShape? = liveHeldShape
                if shape == nil, (settings.drawAndHold || (settings.tool == .shapes && settings.holdForShapes)) || (settings.tool == .shapes && !settings.holdForShapes),
                   let end = samples.last {
                    let rest = samples.reversed().prefix { hypot($0.point.x - end.point.x, $0.point.y - end.point.y) < 3 }
                    let still = lifted.timeIntervalSince(stroke.path.creationDate.addingTimeInterval(end.time))
                    let held = still >= 0.45 || (rest.first?.time ?? 0) - (rest.last?.time ?? 0) >= 0.5
                    if held || (settings.tool == .shapes && !settings.holdForShapes) {
                        shape = ShapeRecognition.recognize(samples.map(\InkSample.point)).map { settings.roundedShapes ? aligned($0, among: start) : $0 }
                    }
                }
                if let shape, added.count == 1,
                   let editable = PageShape.fromRecognized(shape, settings: settings) {
                    recognizedEditableShape = editable
                    continue
                }
                let needsEngineRebuild = shape != nil || settings.customNib
                    || (settings.tool == .marker && (settings.tape || settings.straightHighlighter))
                    || settings.strokePattern != .solid
                if !needsEngineRebuild {
                    // What PencilKit showed stays. Only tip sliders moved off their defaults (and values that
                    // are not numbers) change anything.
                    rebuilt.append(InkBuilder.adjustedNative(stroke, settings: settings))
                    continue
                }
                // Do not shift already-drawn PencilKit strokes sideways after lift with post-hoc stabilization.
                let restyleSettings = InkBuilder.finalLookSettings(settings)
                var made = InkBuilder.renderedStrokes(samples, settings: restyleSettings, creationDate: stroke.path.creationDate, seed: stroke.randomSeed, recognizedShape: shape)
                // Keep rebuilt wet ink aligned with PencilKit's live width while preserving
                // variable-width modulation (pressure, sharpness, speed, tilt) from InkBuilder.
                func median(_ values: [CGFloat]) -> CGFloat { let v = values.sorted(); return v.isEmpty ? 0 : v[v.count / 2] }
                let constantWidth = (settings.tool == .pen && settings.penStyle == .ballpoint) || (settings.tool == .marker && !settings.tape)
                let drawn = median(points.map { finite($0.size.width, 0) })
                let built = median(made.flatMap { $0.path.map(\PKStrokePoint.size.width) })
                if !settings.tape, drawn > 0, built > 0, abs(drawn / built - 1) > 0.02 {
                    let rawRatio = drawn / built
                    let ratio = constantWidth ? rawRatio : min(1.38, max(0.72, rawRatio))
                    made = made.map { s in
                        let controls = s.path.map { p in PKStrokePoint(location: p.location, timeOffset: p.timeOffset, size: CGSize(width: p.size.width * ratio, height: p.size.height * ratio), opacity: p.opacity, force: p.force, azimuth: p.azimuth, altitude: p.altitude) }
                        return PKStroke(ink: s.ink, path: PKStrokePath(controlPoints: controls, creationDate: s.path.creationDate), transform: s.transform, mask: s.mask, randomSeed: s.randomSeed)
                    }
                }
                // Densify rebuilt engine strokes so curves stay smooth at deep zoom without discarding InkBuilder effects.
                made = made.map { $0.densified() }
                rebuilt += made
            }
            func strokesMatch(_ a: PKStroke, _ b: PKStroke) -> Bool {
                guard a.path.creationDate == b.path.creationDate,
                      a.path.count == b.path.count,
                      a.ink.inkType == b.ink.inkType else { return false }
                for (p, q) in zip(a.path, b.path) {
                    let lp = p.location.applying(a.transform), lq = q.location.applying(b.transform)
                    if !(p.size.width.isFinite && p.size.height.isFinite && lp.x.isFinite && lp.y.isFinite) { return false }
                    if hypot(lp.x - lq.x, lp.y - lq.y) > 0.05
                        || abs(p.size.width - q.size.width) > 0.01
                        || abs(p.size.height - q.size.height) > 0.01
                        || abs(p.opacity - q.opacity) > 0.01 { return false }
                }
                return true
            }
            let depth = undoDepth ?? commands?.canvasUndoDepth ?? 0
            if let editable = recognizedEditableShape {
                viewport?.coverInk(now, fading: true)
                rebuilding = true
                removeNativeStroke(since: start, canvas: canvas)
                if canvas.drawing.strokes.count != start.strokes.count { canvas.drawing = start }
                drawing = start
                rebuilding = false
                syncVisualLayers(for: start, view: viewport)
                schedulePersist()
                // Goodnotes leaves a snapped shape unselected so writing continues at once.
                viewport?.addShape(editable, select: false)
                commands?.collapseCanvasUndo(to: depth, for: self)
                return
            }
            let unchanged = rebuilt.count == added.count && zip(rebuilt, added).allSatisfy(strokesMatch)
            // A stroke that looks the same is never rewritten, so lifting the Pencil changes nothing on screen.
            if unchanged && !rulerWouldMove(rebuilt) { InkDiagnostics.log("kept as drawn"); return }
            InkDiagnostics.log("restyle added=\(added.count) nativeW=\(added.first.map { InkDiagnostics.widths($0) } ?? "-") nativeBox=\(added.first.map { InkDiagnostics.box($0.renderBounds) } ?? "-") pts=\(added.first?.path.count ?? 0) t=\(added.first.map { InkDiagnostics.times($0) } ?? "-") rebuilt=\(rebuilt.count) rebuiltW=\(rebuilt.first.map { InkDiagnostics.widths($0) } ?? "-") rebuiltBox=\(rebuilt.first.map { InkDiagnostics.box($0.renderBounds) } ?? "-") ink=\(rebuilt.first.map { "\($0.ink.inkType.rawValue) a=\($0.ink.color.cgColor.alpha)" } ?? "-") width=\(settings.width) tool=\(settings.tool.rawValue) style=\(settings.penStyle.rawValue) scale=\(viewport?.renderScale ?? 0) alpha=\(canvas.alpha) overlay=\(viewport?.inkDetail.isHidden == false)")
            // Nothing to show instead: keep what PencilKit wrote rather than lose the stroke.
            guard !rebuilt.isEmpty else { return }
            let probe = rebuilt.count == 1 && TapeInk.isProbe(rebuilt[0])
            // The final drawing is worked out first and assigned once.
            var next: PKDrawing?
            if probe { next = rebuilt[0].path.first.flatMap { TapeInk.toggled(start, at: $0.location) } }
            else { next = PKDrawing(strokes: start.strokes + rulerAligned(rebuilt)) }
            viewport?.coverInk(now, fading: true)
            rebuilding = true
            // Take PencilKit's own undo step back so one undo removes the whole stroke.
            removeNativeStroke(since: start, canvas: canvas)
            if let next {
                replaceByUserCommand(next, canvas: canvas, before: start)
                commands?.collapseCanvasUndo(to: depth, for: self)
            } else {
                // A tap of the tape tool that hit no tape leaves nothing behind.
                if canvas.drawing.strokes.count != start.strokes.count { canvas.drawing = start }
                drawing = start
                syncVisualLayers(for: start, view: viewport)
                schedulePersist()
            }
            rebuilding = false
            InkDiagnostics.log("after commit strokes=\(drawing.strokes.count) canvas=\(canvas.drawing.strokes.count) start=\(start.strokes.count) undo=\(canvas.undoManager?.canUndo ?? false)")
        }
        private func removeNativeStroke(since start: PKDrawing, canvas: PKCanvasView) {
            guard canvas.undoManager?.canUndo == true else { return }
            canvas.undoManager?.undo()
            // Something else was on top of the undo stack: put it back.
            if canvas.drawing.strokes.count != start.strokes.count, canvas.undoManager?.canRedo == true { canvas.undoManager?.redo() }
        }
        func canvasViewDrawingDidChange(_ canvasView: PKCanvasView) {
            if rebuilding { return }
            // PencilKit committed a stroke that a held shape had already replaced.
            if let held = heldStart, canvasView.drawing.strokes.count > held.strokes.count {
                // A stroke begun after the takeover is new writing, never the cancelled one.
                if canvasView.drawing.strokes.dropFirst(held.strokes.count).contains(where: { $0.path.creationDate > heldDate }) {
                    finishHeldShape()
                    drawing = canvasView.drawing
                    syncVisualLayers(for: drawing, view: viewport)
                    schedulePersist()
                    commands?.notifyDrawingChanged()
                    return
                }
                rebuilding = true
                removeNativeStroke(since: held, canvas: canvasView)
                if canvasView.drawing.strokes.count > held.strokes.count { canvasView.drawing = held }
                rebuilding = false
                return
            }
            // Sole authoritative drawing lives here. Never publish it through SwiftUI state.
            drawing = canvasView.drawing
            syncVisualLayers(for: drawing, view: viewport)
            if !usingTool, pendingRestyle != nil { DispatchQueue.main.async { [weak self] in self?.restyleIfReady() } }
            // While a tool is in use PencilKit reports every small change; writing the whole page to disk
            // each time made erasing stutter. Save once the tool lifts, or shortly after a burst of changes.
            if filteredEraseBefore == nil, !usingTool { schedulePersist() }
            if canvasView.undoManager?.canUndo == true { commands?.recordCanvasUndo(for: self) }
            commands?.notifyDrawingChanged()
            commands?.refreshUndo()
        }
        private var pendingPersist: DispatchWorkItem?
        private func schedulePersist() {
            pendingPersist?.cancel()
            let task = DispatchWorkItem { [weak self] in
                guard let self else { return }
                if self.usingTool { self.schedulePersist() } else { self.autosave() }
            }
            // Coalesce delegate callbacks in one run loop, never postpone a completed stroke until a pause in writing.
            pendingPersist = task
            if usingTool { DispatchQueue.main.asyncAfter(deadline: .now() + 0.1, execute: task) }
            else { DispatchQueue.main.async(execute: task) }
        }
        func canvasViewDidEndUsingTool(_ canvasView: PKCanvasView) {
            InkDiagnostics.log("end tool=\(currentSettings?.tool.rawValue ?? "-") strokes=\(canvasView.drawing.strokes.count) start=\(toolStart?.strokes.count ?? -1)")
            // The end of the cancelled stroke: the Pencil is still down, holding the shape.
            if heldStart != nil { return }
            if let start = toolStart { toolStart = nil; pendingRestyle = (start, Date(), toolStartDepth) }
            drawing = canvasView.drawing; schedulePersist()
            finishToolUse()
        }
        func canvasViewDidFinishRendering(_ canvasView: PKCanvasView) { viewport?.inkInput.committedCanvasDidRender(); viewport?.inkCanvasDidRender(); viewport?.liveInk.canvasDidRender() }
        private func finishToolUse() {
            let erasing = currentSettings?.tool == .eraser && !cancelledInput
            let generation = inputGeneration
            DispatchQueue.main.async { [weak self] in
                guard let self, self.inputGeneration == generation else { return }
                self.usingTool = false
                self.restyleIfReady()
                self.schedulePersist()
                self.viewport?.showLiveInk(false)
                if let settings = self.pendingSettings { self.pendingSettings = nil; self.configure(settings) }
                let pending = self.queued; self.queued.removeAll()
                for action in pending { action() }
                if erasing { self.commands?.didFinishErasing?() }
                self.commands?.refreshUndo()
            }
        }
        @discardableResult func persist(force: Bool = true) -> Bool {
            pendingPersist?.cancel(); pendingPersist = nil
            guard writable else { return true }
            guard force || needsSave else { return true }
            saveGeneration += 1
            autosaveInFlight = false
            let snapshot = drawing, writer = inkWriter
            do { try persistenceQueue.sync { try writer.write(snapshot.dataRepresentation()) }; needsSave = false; return true }
            catch let conflict as PreservedEdit {
                needsSave = false
                commands?.reportError(conflict.localizedDescription)
                return false
            }
            catch { needsSave = true; commands?.reportError("Striche sind noch im Speicher, konnten aber nicht gesichert werden: \(error.localizedDescription)"); return false }
        }
        private func autosave() {
            pendingPersist = nil
            // At most one background snapshot per page. Completion picks up
            // the newest revision, even if several strokes arrived during I/O.
            guard writable, needsSave, !autosaveInFlight else { return }
            autosaveInFlight = true
            saveGeneration += 1
            let save = saveGeneration, revision = drawingGeneration
            let snapshot = drawing, writer = inkWriter
            persistenceQueue.async { [weak self] in
                let result = Result { try writer.write(snapshot.dataRepresentation()) }
                DispatchQueue.main.async { [weak self] in
                    guard let self, self.saveGeneration == save else { return }
                    self.autosaveInFlight = false
                    if self.drawingGeneration != revision {
                        self.schedulePersist()
                        return
                    }
                    switch result {
                    case .success: self.needsSave = false
                    case .failure(let error):
                        if error is PreservedEdit {
                            self.needsSave = false
                            self.commands?.reportError(error.localizedDescription)
                            return
                        }
                        self.commands?.reportError("Striche sind noch im Speicher, konnten aber nicht gesichert werden: \(error.localizedDescription)")
                    }
                }
            }
        }
        func perform(_ action: @escaping () -> Void) { if usingTool { queued.append(action) } else { action() } }
        func clear(_ kind: ClearKind) {
            perform { [weak self] in
                guard let self, self.writable, let canvas = self.canvas else { return }
                if kind == .text { self.viewport?.removeAllText(); return }
                if kind == .images { self.viewport?.removeAllImages(); return }
                if kind == .shapes { self.viewport?.removeAllShapes(); return }
                let next = PKDrawing(strokes: self.drawing.strokes.filter { !kind.removes($0) })
                if next.strokes.count != self.drawing.strokes.count { self.replaceByUserCommand(next, canvas: canvas) }
            }
        }
        func clearAllOnPage() {
            perform { [weak self] in
                guard let self, self.writable, let canvas = self.canvas else { return }
                let undo = canvas.undoManager
                undo?.beginUndoGrouping()
                if !self.drawing.strokes.isEmpty { self.replaceByUserCommand(PKDrawing(), canvas: canvas) }
                self.viewport?.clearAllNonInk()
                undo?.endUndoGrouping()
                self.commands?.recordCanvasUndo(for: self)
                self.commands?.notifyDrawingChanged()
                self.commands?.refreshUndo()
            }
        }
        func eraseFromZoom(points: [CGPoint], diameter: CGFloat, style: EraserStyle, filters: EraserFilters) {
            perform { [weak self] in
                guard let self, self.writable, let canvas = self.canvas else { return }
                let undo = canvas.undoManager
                undo?.beginUndoGrouping()
                if let next = FilteredEraser.erase(self.drawing, points: points, diameter: diameter, style: style, filters: filters) {
                    self.replaceByUserCommand(next, canvas: canvas)
                }
                _ = self.viewport?.eraseNonInk(points: points, diameter: diameter, style: style, filters: filters, liveBatch: false)
                undo?.endUndoGrouping()
                self.commands?.notifyDrawingChanged()
                self.commands?.refreshUndo()
            }
        }
        func append(_ strokes: [PKStroke]) {
            perform { [weak self] in
                guard let self, let canvas = self.canvas, self.writable else { return }
                self.replaceByUserCommand(PKDrawing(strokes: self.drawing.strokes + strokes), canvas: canvas)
            }
        }
        /// Appends strokes that arrive in pieces (the note agent writing word by word) as ONE undo step:
        /// only the first piece registers undo, which then removes the whole answer.
        func appendStreaming(_ strokes: [PKStroke], startsUndoGroup: Bool) {
            perform { [weak self] in
                guard let self, let canvas = self.canvas, self.writable, !strokes.isEmpty else { return }
                let next = PKDrawing(strokes: self.drawing.strokes + strokes)
                if startsUndoGroup { self.replaceByUserCommand(next, canvas: canvas); return }
                self.drawing = next; canvas.drawing = next; self.syncVisualLayers(for: next, view: self.viewport)
                self.schedulePersist(); self.commands?.notifyDrawingChanged(); self.commands?.refreshUndo()
            }
        }
        private func replaceByUserCommand(_ next: PKDrawing, canvas: PKCanvasView, before previous: PKDrawing? = nil) {
            let before = previous ?? drawing
            registerUndo(before, canvas: canvas)
            drawing = next; canvas.drawing = next; syncVisualLayers(for: next, view: viewport); schedulePersist()
            commands?.recordCanvasUndo(for: self)
            commands?.notifyDrawingChanged()
            commands?.refreshUndo()
        }
        /// Undo and redo render all ink again; the picture on screen is held until PencilKit has drawn it.
        /// A step that leaves the ink alone (shapes, texts, images) is shown at once.
        func holdingInk(_ change: () -> Void) {
            guard let canvas else { change(); return }
            let before = canvas.drawing
            let covered = viewport?.coverInk(before) ?? false
            change()
            if covered && canvas.drawing.dataRepresentation() == before.dataRepresentation() { viewport?.removeInkCover() }
        }
        private func registerUndo(_ before: PKDrawing, canvas: PKCanvasView) {
            canvas.undoManager?.registerUndo(withTarget: self) { target in
                guard let c = target.canvas else { return }; target.viewport?.liveInk.clear(); target.viewport?.lasso.clearSelection(animated: false); target.replaceByUserCommand(before, canvas: c)
            }
        }
        private func finishFilteredErase() {
            if filteredEraseChanged, let canvas {
                let undo = canvas.undoManager
                undo?.beginUndoGrouping()
                if let before = filteredEraseBefore, before.dataRepresentation() != drawing.dataRepresentation() {
                    registerUndo(before, canvas: canvas)
                }
                if let textsBefore = filteredEraseTextsBefore, let textsAfter = viewport?.snapshotTexts(), textsBefore != textsAfter {
                    viewport?.commitErasedTextsUndo(from: textsBefore, to: textsAfter)
                }
                if let shapesBefore = filteredEraseShapesBefore, let shapesAfter = viewport?.pageShapes, shapesBefore != shapesAfter {
                    viewport?.commitErasedShapesUndo(from: shapesBefore, to: shapesAfter)
                }
                if let origBefore = filteredEraseOriginalBefore, let origAfter = viewport?.originalMask, origBefore != origAfter {
                    viewport?.commitErasedOriginalUndo(from: origBefore, to: origAfter)
                }
                undo?.endUndoGrouping()
                commands?.recordCanvasUndo(for: self)
                commands?.notifyDrawingChanged()
                schedulePersist()
            }
            filteredEraseBefore = nil; filteredEraseTextsBefore = nil; filteredEraseShapesBefore = nil; filteredEraseOriginalBefore = nil
            filteredEraseChanged = false
        }
    }
}

/// Tiled layer that redraws only the visible part of a page at the zoom it is shown at,
/// so paper, PDFs and imported ink stay pixel-sharp instead of being scaled up.
final class SharpTiledLayer: CATiledLayer {
    override class func fadeDuration() -> CFTimeInterval { 0 }
}

/// Whether a tiled layer has drawn what was last asked of it. Tiles draw on background threads.
final class TileProgress: @unchecked Sendable {
    private let lock = NSLock()
    private var waiting = true
    private var lastDraw: CFTimeInterval = 0
    func request() { lock.lock(); waiting = true; lock.unlock() }
    func drew(at time: CFTimeInterval = CACurrentMediaTime()) { lock.lock(); waiting = false; lastDraw = time; lock.unlock() }
    /// Drawn, and no further tile has arrived for a few frames.
    func isSettled(at time: CFTimeInterval = CACurrentMediaTime()) -> Bool {
        lock.lock(); defer { lock.unlock() }
        return !waiting && time - lastDraw >= 0.05
    }
}

/// Sharp overlay for a page layer. The owner keeps drawing a normal, always-ready base image
/// underneath, so a tile that is still rendering never shows as an empty area, only as briefly softer.
final class SharpDetailView: UIView {
    override class var layerClass: AnyClass { SharpTiledLayer.self }
    let progress = TileProgress()
    override func setNeedsDisplay() { progress.request(); super.setNeedsDisplay() }
    private let paint: (CGContext, CGRect) -> Void
    init(paint: @escaping (CGContext, CGRect) -> Void) {
        self.paint = paint
        super.init(frame: .zero)
        backgroundColor = .clear; isOpaque = false; isUserInteractionEnabled = false
        autoresizingMask = [.flexibleWidth, .flexibleHeight]
        if let tiled = layer as? CATiledLayer {
            // Detail up to 32x the page size: the 2x iPad screen at the deepest 10x zoom needs 20x.
            tiled.levelsOfDetail = 7; tiled.levelsOfDetailBias = 5
            tiled.tileSize = CGSize(width: 512, height: 512)
        }
        let scale = max(UIScreen.main.scale, 2.0)
        contentScaleFactor = scale
        layer.contentsScale = scale
    }
    override func didMoveToWindow() {
        super.didMoveToWindow()
        let scale = max(window?.screen.scale ?? UIScreen.main.scale, 2.0)
        contentScaleFactor = scale
        layer.contentsScale = scale
    }
    required init?(coder: NSCoder) { nil }
    /// Tiles render on background threads. Owners change what `paint` reads only inside `locked`,
    /// and every draw runs inside it too, so PDF pages are never drawn from two threads at once.
    private let lock = NSLock()
    func locked<T>(_ body: () -> T) -> T { lock.lock(); defer { lock.unlock() }; return body() }
    override func draw(_ rect: CGRect) {
        guard let c = UIGraphicsGetCurrentContext() else { return }
        let size = bounds
        locked { paint(c, size) }
        progress.drew()
    }
}

final class PaperView: UIView {
    var page: NotebookPage {
        didSet {
            guard page.paper != oldValue.paper || page.paperColor != oldValue.paperColor || page.nativeSize != oldValue.nativeSize || page.pdf != oldValue.pdf || page.pdfPage != oldValue.pdfPage else { return }
            if page.pdf != oldValue.pdf {
                pdf = page.pdf.flatMap { Self.document(directory.appendingPathComponent($0)) }
            }
            let page = page; let currentPDF = pdf
            detail.locked { tilePage = page; tilePDF = currentPDF }
            setNeedsDisplay(); refreshBase()
        }
    }
    private let directory: URL
    private var tilePage: NotebookPage
    private var tilePDF: PDFDocument?
    private(set) var pdf: PDFDocument?
    private lazy var detail = SharpDetailView { [weak self] c, bounds in
        guard let self else { return }
        self.render(c, bounds: bounds, page: self.tilePage, pdf: self.tilePDF)
    }
    init(page: NotebookPage, directory: URL) {
        self.page = page; self.directory = directory; tilePage = page
        let loadedPDF = page.pdf.flatMap { Self.document(directory.appendingPathComponent($0)) }
        pdf = loadedPDF; tilePDF = loadedPDF
        super.init(frame: CGRect(origin: .zero, size: page.nativeSize)); backgroundColor = .white
        contentMode = .scaleToFill
        detail.frame = bounds; addSubview(detail)
        backgroundColor = UIColor(hex: page.paperColor ?? "#FFFFFF")
        refreshBase()
    }
    override func setNeedsDisplay() { detail.setNeedsDisplay() }
    required init?(coder: NSCoder) { nil }
    /// The page used to draw itself in full on the main thread whenever it appeared, which made scrolling
    /// through zoomed-out notebooks stutter (~100 ms per page, logged on the device). A small preview is
    /// now rendered in the background as the layer's contents; the sharp tiles draw over it.
    private static let baseQueue: OperationQueue = { let q = OperationQueue(); q.maxConcurrentOperationCount = 2; q.qualityOfService = .userInitiated; return q }()
    private var baseGeneration = 0
    private func refreshBase() {
        baseGeneration += 1
        let generation = baseGeneration, page = page, size = page.nativeSize
        backgroundColor = UIColor(hex: page.paperColor ?? "#FFFFFF")
        guard size.width > 0, size.height > 0 else { return }
        // Pages look the same every time they scroll back in: reuse the picture.
        let key = Self.baseKey(page, directory: directory)
        if let cached = Self.baseImages.object(forKey: key)?.cgImage {
            layer.contents = cached; layer.contentsGravity = .resize
            return
        }
        Self.baseQueue.addOperation { [weak self] in
            guard let self else { return }
            let scale = min(1.5, 900 / max(size.width, size.height))
            let format = UIGraphicsImageRendererFormat(); format.scale = scale; format.opaque = true
            let image = UIGraphicsImageRenderer(size: size, format: format).image { context in
                self.detail.locked { self.render(context.cgContext, bounds: CGRect(origin: .zero, size: size), page: page, pdf: self.tilePDF) }
            }
            DispatchQueue.main.async { [weak self] in
                guard let self, self.baseGeneration == generation else { return }
                Self.baseImages.setObject(image, forKey: key, cost: Int(size.width * scale * size.height * scale) * 4)
                self.layer.contents = image.cgImage; self.layer.contentsGravity = .resize
            }
        }
    }
    /// Rendered backgrounds shared by every page view (about 40 A4 pages). iOS empties it under memory pressure.
    private static let baseImages: NSCache<NSString, UIImage> = { let c = NSCache<NSString, UIImage>(); c.totalCostLimit = 96 << 20; return c }()
    static func invalidateRestoredFiles() {
        documents.removeAllObjects()
        baseImages.removeAllObjects()
    }
    static func baseKey(_ page: NotebookPage, directory: URL) -> NSString {
        // Plain templates are the same in every notebook, imported PDFs belong to one.
        let source = page.pdf.map { "\(directory.lastPathComponent)/\($0)#\(page.pdfPage)" } ?? page.paper
        return "\(source)|\(page.paperColor ?? "#FFFFFF")|\(Int(page.nativeSize.width))x\(Int(page.nativeSize.height))" as NSString
    }
    /// Opens the background PDFs of a notebook off the main thread, so scrolling to one never waits for the file.
    static func prewarm(_ pages: [NotebookPage], directory: URL) {
        let names = Set(pages.compactMap(\.pdf))
        guard !names.isEmpty else { return }
        baseQueue.addOperation { for name in names.prefix(12) { _ = document(directory.appendingPathComponent(name)) } }
    }
    /// Imported notebooks share one background PDF across many pages; open each file only once.
    private static let documents: NSCache<NSURL, PDFDocument> = {
        let cache = NSCache<NSURL, PDFDocument>()
        cache.countLimit = 12
        return cache
    }()
    private static let pdfLock = NSLock()
    private static func document(_ url: URL) -> PDFDocument? {
        if let cached = documents.object(forKey: url as NSURL) { return cached }
        guard let document = PDFDocument(url: url) else { return nil }
        documents.setObject(document, forKey: url as NSURL); return document
    }
    private func render(_ c: CGContext, bounds: CGRect, page: NotebookPage, pdf: PDFDocument?) {
        let bucket = Int(hypot(c.ctm.a, c.ctm.b).rounded())
        InkDiagnostics.logOnce(scale: 1000 + bucket, "paper tile scale=\(hypot(c.ctm.a, c.ctm.b))")
        c.setFillColor(UIColor(hex: page.paperColor ?? "#FFFFFF").cgColor); c.fill(bounds)
        Self.pdfLock.lock()
        defer { Self.pdfLock.unlock() }
        if let p = pdf?.page(at: page.pdfPage) {
            c.saveGState(); c.translateBy(x: 0, y: bounds.height); c.scaleBy(x: 1, y: -1)
            let box = p.bounds(for: .cropBox)
            guard box.width > 0, box.height > 0 else { c.restoreGState(); return }
            c.scaleBy(x: bounds.width / box.width, y: bounds.height / box.height)
            // Pages share PDF documents and tiles render on several threads; PDFKit draws one at a time.
            c.translateBy(x: -box.minX, y: -box.minY)
            p.draw(with: .cropBox, to: c)
            c.restoreGState()
        } else { Self.paint(c, bounds: bounds, paper: page.paper) }
    }
    nonisolated static func paint(_ c: CGContext, bounds: CGRect, paper: String) {
        guard paper != "blank" else { return }
        if paper == HandwritingTestPage.paper {
            c.saveGState()
            c.setStrokeColor(UIColor(hex: "#95AABC").cgColor)
            c.setLineWidth(0.65)
            c.addPath(HandwritingTestPage.guides(in: bounds))
            c.strokePath()
            c.restoreGState()
            return
        }
        // Tiles only show a part of the page; draw just the lines that fall into it.
        let clip = c.boundingBoxOfClipPath.intersection(bounds)
        guard !clip.isNull, !clip.isEmpty else { return }
        func steps(_ start: CGFloat, _ end: CGFloat, _ gap: CGFloat, _ low: CGFloat, _ high: CGFloat) -> StrideTo<CGFloat> {
            let skipped = max(0, ((low - 2 - start) / gap).rounded(.down))
            return stride(from: start + skipped * gap, to: min(end, high + 2), by: gap)
        }
        // Pattern geometry from the supplied GNDynamicTemplates bundle.
        c.setStrokeColor(UIColor(hex: "#D0D2D3").cgColor); c.setLineWidth(0.5)
        if paper == "dotted" {
            c.setFillColor(UIColor(hex: "#D0D2D3").cgColor)
            for y in steps(15, bounds.height, 16, clip.minY, clip.maxY) { for x in steps(10, bounds.width, 16, clip.minX, clip.maxX) { c.fillEllipse(in: CGRect(x: x, y: y, width: 1, height: 1)) } }
            return
        }
        // Generated calculation pages use physical 5 mm squares. Keep the existing 16 pt template intact.
        let grid = ConstructionGuides.spacing(paper) != nil
        let gap: CGFloat = ConstructionGuides.spacing(paper) ?? (paper == "wide" ? 25 : 16)
        let top: CGFloat = grid ? ConstructionGuides.origin : 50
        let bottom = grid ? bounds.height : min(bounds.height, top + bounds.height * 0.8)
        for y in steps(top, bottom, gap, clip.minY, clip.maxY) { c.move(to: CGPoint(x:0,y:y)); c.addLine(to: CGPoint(x:bounds.width,y:y)) }
        if grid { for x in steps(ConstructionGuides.origin, bounds.width, gap, clip.minX, clip.maxX) { c.move(to: CGPoint(x:x,y:0)); c.addLine(to: CGPoint(x:x,y:bounds.height)) } }
        c.strokePath()
    }
}

extension PKDrawing {
    /// Paper is always light. PencilKit adapts ink to the current appearance, which would turn black ink white in the dark app UI.
    func paperImage(from rect: CGRect, scale: CGFloat) -> UIImage {
        var image = UIImage()
        UITraitCollection(userInterfaceStyle: .light).performAsCurrent { image = self.image(from: rect, scale: scale) }
        return image
    }
}

final class PageInkCanvas: PKCanvasView {
    private let pageUndo = UndoManager()
    override var undoManager: UndoManager? { pageUndo }
}

final class PageViewport: UIView, UITextViewDelegate, UIScrollViewDelegate {
    let scroll = UIScrollView()
    let content: UIView
    let document: UIView
    let paperView: PaperView
    let canvas = PageInkCanvas()
    let inkInput = InkInputView(frame: .zero)
    let original = OriginalInkView()
    let imageUnderlay = PageImageLayerView()
    let shapeLayer = PageShapeLayerView()
    let pdfOverlay = PDFInteractionOverlayView()
    let interaction = UIView()
    let imageOverlay: PageImageOverlayView
    let shapeOverlay = PageShapeOverlayView()
    private let fingerShapeTap = UITapGestureRecognizer()
    let textChrome = PageTextChromeView(frame: .zero)
    let lasso = LassoSelectionView(frame: .zero)
    lazy var holdPreview = HoldShapePreviewRecognizer(coordinateView: document)
    /// The snapped shape while the Pencil still rests, drawn exactly as it will be committed.
    private let holdShapeView = PageShapeLayerView()
    /// Straight highlighter, dashed strokes and tape in their finished look while the Pencil is down.
    let liveInk = LiveStrokePreviewView()
    private var shapeSettings = ToolSettings()
    private let pageID: String
    private let directory: URL
    private(set) var pageImages: [PageImage] = []
    private var imagesWritable = true
    private(set) var imageReadError: String?
    private(set) var pageShapes: [PageShape] = []
    private var shapesWritable = true
    private(set) var shapeReadError: String?
    private var rawOriginalInk = OriginalInk()
    private(set) var originalMask = ErasedOriginalMask()
    var onUndoChanged: (() -> Void)?
    var onGestureUndo: (() -> Void)?
    var onGestureRedo: (() -> Void)?
    var onNavigateToPDFPage: ((Int) -> Void)?
    var onHighlightPDFRects: (([CGRect]) -> Void)?
    private let laser = CAShapeLayer()
    private let laserCore = CAShapeLayer()
    private let laserDot = CAShapeLayer()
    private let laserDotCore = CAShapeLayer()
    private var laserColor: UIColor = UIColor(hex: "#FF2D20")
    private var laserFadeGeneration = 0
    private var completedLaserTrail: CGPath?
    private var laserTapCandidate: (point: CGPoint, time: CFTimeInterval)?
    private var tool = EditorTool.pen
    private var shape = GeometricShape.ellipse
    private var panInput: UIPanGestureRecognizer?
    private var eraseInput: UILongPressGestureRecognizer?
    private var laserInput: UILongPressGestureRecognizer?
    private lazy var inkTouches = InkTouchRecognizer(ink: inkInput)
    private var tapInput: UITapGestureRecognizer?
    private var twoFingerUndo: UITapGestureRecognizer?
    private var threeFingerRedo: UITapGestureRecognizer?
    private var points: [CGPoint] = []
    var laserTrail = true
    private var start = CGPoint.zero
    private var boxes: [PageTextView] = []
    private var textEditBaseline: [TextBox]?
    private var textGeometryBaseline: [TextBox]?
    private var textWritable = true
    private(set) var textReadError:String?
    var onError:((String)->Void)?
    private let textURL: URL
    private let textWriter: PageFileWriter
    private let imageWriter: PageFileWriter
    private let shapeWriter: PageFileWriter
    private let maskWriter: PageFileWriter
    private var unsavedFiles: Set<ObjectIdentifier> = []
    private func writeSidecar<Value: Encodable>(_ value: Value, using writer: PageFileWriter) throws {
        let key = ObjectIdentifier(writer)
        unsavedFiles.insert(key)
        do { try writer.write(JSONEncoder().encode(value)) }
        catch let conflict as PreservedEdit {
            unsavedFiles.remove(key)
            throw conflict
        }
        unsavedFiles.remove(key)
    }
    func preflightShapes(_ next: [PageShape]) throws {
        try shapeWriter.write(JSONEncoder().encode(next))
    }
    func flushSidecars() -> Bool {
        if pendingTextSave != nil || unsavedFiles.contains(ObjectIdentifier(textWriter)) { saveTexts() }
        if unsavedFiles.contains(ObjectIdentifier(imageWriter)) { try? writeSidecar(pageImages, using: imageWriter) }
        if unsavedFiles.contains(ObjectIdentifier(shapeWriter)) { try? writeSidecar(pageShapes, using: shapeWriter) }
        if unsavedFiles.contains(ObjectIdentifier(maskWriter)) { try? writeSidecar(originalMask, using: maskWriter) }
        return unsavedFiles.isEmpty
    }
    private var lastBounds = CGSize.zero
    private var pageMetadata: NotebookPage?
    var onShape: (([CGPoint], Bool) -> Void)?
    var onGeometricShape: ((GeometricShape, CGPoint, CGPoint, [CGPoint]) -> Void)?
    var onInteraction: ((Bool) -> Void)?
    var onErase: (([CGPoint]) -> Void)?
    var onEraseCancelled: (() -> Void)?
    private var eraserDiameter: CGFloat = 8
    init(page: NotebookPage, directory: URL) {
        content = UIView(frame: CGRect(origin: .zero, size: page.size))
        document = UIView(frame: CGRect(origin: .zero, size: page.nativeSize))
        paperView = PaperView(page: page, directory: directory)
        pageID = page.drawingKey
        self.directory = directory
        imageOverlay = PageImageOverlayView(directory: directory)
        textURL = directory.appendingPathComponent(page.drawingKey + ".texts.json")
        textWriter = PageFileWriter(directory.appendingPathComponent(page.drawingKey + ".texts.json"))
        imageWriter = PageFileWriter(PageImageDisk.url(directory, page.drawingKey))
        shapeWriter = PageFileWriter(PageShapeDisk.url(directory, page.drawingKey))
        maskWriter = PageFileWriter(ErasedOriginalDisk.url(directory, page.id))
        originalMask = ErasedOriginalDisk.load(directory, page.id)
        super.init(frame: .zero); backgroundColor = UIColor(hex: "#1B1C1C")
        // Page surfaces stay light so PencilKit renders ink in its true colors inside the dark app chrome.
        document.overrideUserInterfaceStyle = .light
        addSubview(scroll); scroll.addSubview(content); content.addSubview(document); document.addSubview(paperView)
        original.frame = document.bounds; original.backgroundColor = .clear; original.isUserInteractionEnabled = false; document.addSubview(original)
        var topLayer: PassiveLayerView?
        if page.layers != nil {
            let below = PassiveLayerView(frame: document.bounds)
            let above = PassiveLayerView(frame: document.bounds)
            var stack = below
            for layer in page.stackLayers {
                if layer.id == page.selectedLayer.id { stack = above; continue }
                guard layer.visible else { continue }
                do { stack.contentsToDraw.append(try LayerContents(directory, page.layerKey(layer))) }
                catch { DispatchQueue.main.async { [weak self] in self?.onError?(error.localizedDescription) } }
            }
            for view in [below, above] where !view.contentsToDraw.isEmpty {
                view.isUserInteractionEnabled = false
                view.backgroundColor = .clear
                view.isOpaque = false
                view.color = page.paperColor
                document.addSubview(view)
                if view === above { topLayer = above }
            }
        }
        imageUnderlay.frame = document.bounds; document.addSubview(imageUnderlay)
        shapeLayer.frame = document.bounds; document.addSubview(shapeLayer)
        canvas.backgroundColor = .clear; canvas.isOpaque = false
        canvas.maximumSupportedContentVersion = .latest
        canvas.overrideUserInterfaceStyle = .light
        canvas.isScrollEnabled = false; canvas.minimumZoomScale = 1; canvas.maximumZoomScale = 1
        document.addSubview(canvas)
        inkDetail.frame = document.bounds; inkDetail.isHidden = true; document.addSubview(inkDetail)
        inkInput.frame = document.bounds; inkInput.managedUndo = canvas.undoManager; document.addSubview(inkInput)
        pdfOverlay.frame = document.bounds; pdfOverlay.isHidden = true; document.addSubview(pdfOverlay)
        pdfOverlay.pdfDocument = paperView.pdf
        pdfOverlay.pdfPageIndex = page.pdfPage
        pdfOverlay.onNavigateToPDFPage = { [weak self] idx in self?.onNavigateToPDFPage?(idx) }
        pdfOverlay.onHighlightRects = { [weak self] rects in self?.onHighlightPDFRects?(rects) }
        interaction.frame = document.bounds; interaction.backgroundColor = .clear; interaction.isHidden = true; document.addSubview(interaction)
        holdShapeView.frame = document.bounds; document.addSubview(holdShapeView)
        liveInk.frame = document.bounds; document.addSubview(liveInk)
        imageOverlay.frame = document.bounds; document.addSubview(imageOverlay)
        textChrome.frame = document.bounds; document.addSubview(textChrome)
        lasso.frame = document.bounds; lasso.isHidden = true; lasso.assetDirectory = directory; document.addSubview(lasso)
        shapeOverlay.frame = document.bounds; document.addSubview(shapeOverlay)
        if let topLayer { document.bringSubviewToFront(topLayer) }
        lasso.onShapeTap = { [weak self] point in
            guard let self else { return false }
            return self.shapeOverlay.selectShape(at: point, allowArrows: self.lasso.filter.arrows,
                                                 allowShapes: self.lasso.filter.shapes)
        }
        lasso.textsProvider = { [weak self] in self?.snapshotTexts() ?? [] }
        lasso.commitTexts = { [weak self] next in
            guard let self else { return }
            let before = self.snapshotTexts()
            if before != next { self.restoreTexts(next, undoFrom: before) }
        }
        lasso.imagesProvider = { [weak self] in self?.pageImages ?? [] }
        lasso.commitImages = { [weak self] next in
            guard let self else { return }
            let before = self.pageImages
            if before != next { self.applyImages(next, undoFrom: before) }
        }
        lasso.shapesProvider = { [weak self] in self?.pageShapes ?? [] }
        lasso.commitShapes = { [weak self] next in
            guard let self else { return }
            let before = self.pageShapes
            if before != next { self.applyShapes(next, undoFrom: before) }
        }
        lasso.beginUndoGroup = { [weak self] in self?.canvas.undoManager?.beginUndoGrouping() }
        lasso.endUndoGroup = { [weak self] in self?.canvas.undoManager?.endUndoGrouping(); self?.onUndoChanged?() }
        shapeOverlay.itemsProvider = { [weak self] in self?.pageShapes ?? [] }
        shapeOverlay.onSelectionChange = { [weak self] ids in
            guard let self else { return }
            self.shapeLayer.sync(self.pageShapes.filter { !ids.contains($0.id) })
        }
        shapeOverlay.onCommit = { [weak self] before, after in
            self?.applyShapes(after, undoFrom: before)
        }
        do {
            pageShapes = try PageShapeDisk.load(directory, page.drawingKey)
            shapeLayer.sync(pageShapes)
        } catch {
            shapesWritable = false
            shapeReadError = "Formen konnten nicht geladen werden und werden nicht überschrieben: \(error.localizedDescription)"
        }
        holdPreview.onPreviewChanged = { [weak self] shape in
            guard let self else { return }
            let preview = shape.flatMap { PageShape.fromRecognized($0, settings: self.shapeSettings) }
            self.holdShapeView.sync(preview.map { [$0] } ?? [])
        }
        holdPreview.onLiveSection = { [weak self] stroke, freeze in self?.liveInk.showSection(stroke, freeze: freeze) }
        holdPreview.onLiveChanged = { [weak self] strokes in self?.liveInk.show(strokes) }
        holdPreview.onSnapMotion = { [weak self] wet, wasLive in self?.animateSnap(from: wet, wasLive: wasLive) }
        textChrome.paperColorProvider = { [weak self] in self?.pageMetadata?.paperColor }
        textChrome.onBeginGeometryChange = { [weak self] in
            guard let self else { return }
            self.commitActiveTextEdit()
            self.textGeometryBaseline = self.snapshotTexts()
        }
        textChrome.onEndGeometryChange = { [weak self] in
            guard let self else { return }
            let after = self.snapshotTexts()
            if let before = self.textGeometryBaseline, before != after {
                self.registerTextUndo(from: before, to: after)
            }
            self.textGeometryBaseline = nil
            if self.textChrome.activeBox?.isFirstResponder == true { self.textEditBaseline = after }
            self.saveTexts()
        }
        textChrome.onStyleMutated = { [weak self] in
            guard let self else { return }
            let after = self.snapshotTexts()
            if let before = self.textGeometryBaseline, before != after {
                self.registerTextUndo(from: before, to: after)
            }
            self.textGeometryBaseline = nil
            if self.textChrome.activeBox?.isFirstResponder == true { self.textEditBaseline = after }
            self.saveTexts()
        }
        textChrome.onDeleteActive = { [weak self] in
            guard let self, let active = self.textChrome.activeBox else { return }
            self.deleteTextBox(active)
        }
        imageOverlay.itemsProvider = { [weak self] in self?.pageImages ?? [] }
        imageOverlay.onSelectionChange = { [weak self] selectedID in
            guard let self else { return }
            self.imageUnderlay.sync(self.pageImages, directory: self.directory, hiddenID: selectedID)
        }
        imageOverlay.onCommit = { [weak self] before, after in
            self?.applyImages(after, undoFrom: before)
        }
        do {
            pageImages = try PageImageDisk.load(directory, page.drawingKey)
            imageUnderlay.sync(pageImages, directory: directory)
        } catch {
            imagesWritable = false
            imageReadError = "Bilder konnten nicht geladen werden und werden nicht überschrieben: \(error.localizedDescription)"
        }
        scroll.minimumZoomScale = 0.1; scroll.maximumZoomScale = PageViewport.maximumZoom; scroll.contentSize = content.bounds.size
        canvas.addGestureRecognizer(inkTouches)
        canvas.addGestureRecognizer(holdPreview)
        fingerShapeTap.allowedTouchTypes = [UITouch.TouchType.direct, .indirectPointer].map { NSNumber(value: $0.rawValue) }
        fingerShapeTap.cancelsTouchesInView = false
        fingerShapeTap.addTarget(self, action: #selector(selectShapeWithFinger(_:)))
        canvas.addGestureRecognizer(fingerShapeTap)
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
        document.addGestureRecognizer(undoTap)
        document.addGestureRecognizer(redoTap)
        let eraseTouch = UILongPressGestureRecognizer(target: self, action: #selector(erase(_:)))
        // Starts on first contact, unlike a pan, so erasing reacts without a movement threshold.
        eraseTouch.minimumPressDuration = 0; eraseTouch.allowableMovement = .greatestFiniteMagnitude
        eraseInput = eraseTouch; interaction.addGestureRecognizer(eraseTouch)
        let laserTouch = UILongPressGestureRecognizer(target: self, action: #selector(handleLaser(_:)))
        // Zero-lag first-contact tracking for both laser trail and dot modes.
        laserTouch.minimumPressDuration = 0; laserTouch.allowableMovement = .greatestFiniteMagnitude
        laserTouch.isEnabled = false
        laserInput = laserTouch; interaction.addGestureRecognizer(laserTouch)
        scroll.delegate = self
        scroll.panGestureRecognizer.minimumNumberOfTouches = 2
        scroll.panGestureRecognizer.allowedTouchTypes = [NSNumber(value: UITouch.TouchType.direct.rawValue), NSNumber(value: UITouch.TouchType.indirectPointer.rawValue)]
        content.layer.shadowColor = UIColor.black.cgColor; content.layer.shadowOpacity = 0.13; content.layer.shadowRadius = 12; content.layer.shadowOffset = CGSize(width: 0,height: 4)
        let tap = UITapGestureRecognizer(target: self, action: #selector(tap(_:))); tapInput = tap; interaction.addGestureRecognizer(tap)
        let pan = UIPanGestureRecognizer(target: self, action: #selector(pan(_:))); panInput = pan; interaction.addGestureRecognizer(pan)
        // Dual-layer neon laserpointer: outer glowing beam + pure white inner core + glowing circular head dot.
        laser.strokeColor = laserColor.cgColor; laser.lineWidth = 6; laser.fillColor = nil
        laser.lineCap = .round; laser.lineJoin = .round
        laser.shadowColor = laserColor.cgColor; laser.shadowOpacity = 0.95; laser.shadowRadius = 10; laser.shadowOffset = .zero
        laser.allowsEdgeAntialiasing = true
        laserCore.strokeColor = UIColor.white.cgColor; laserCore.lineWidth = 2.2; laserCore.fillColor = nil
        laserCore.lineCap = .round; laserCore.lineJoin = .round
        laserCore.allowsEdgeAntialiasing = true
        laserDot.fillColor = laserColor.cgColor; laserDot.strokeColor = nil
        laserDot.shadowColor = laserColor.cgColor; laserDot.shadowOpacity = 0.95; laserDot.shadowRadius = 10; laserDot.shadowOffset = .zero
        laserDot.allowsEdgeAntialiasing = true
        laserDotCore.fillColor = UIColor.white.cgColor; laserDotCore.strokeColor = nil
        laserDotCore.allowsEdgeAntialiasing = true
        interaction.layer.addSublayer(laser)
        interaction.layer.addSublayer(laserCore)
        interaction.layer.addSublayer(laserDot)
        interaction.layer.addSublayer(laserDotCore)
        if FileManager.default.fileExists(atPath:textURL.path) {
            do { let saved = try JSONDecoder().decode([TextBox].self,from:Data(contentsOf:textURL)); for box in saved { addText(box) } }
            catch { textWritable = false; textReadError = "Textfelder konnten nicht geladen werden und werden nicht überschrieben: \(error.localizedDescription)" }
        }
        updateRetinaScales()
        updatePage(page)
    }
    required init?(coder: NSCoder) { nil }
    override func didMoveToWindow() {
        super.didMoveToWindow()
        updateRetinaScales()
    }
    private func updateRetinaScales() {
        let scale = max(window?.screen.scale ?? UIScreen.main.scale, 2.0)
        contentScaleFactor = scale
        layer.contentsScale = scale
        document.contentScaleFactor = scale
        document.layer.contentsScale = scale
        canvas.contentScaleFactor = scale
        canvas.layer.contentsScale = scale
        canvas.layer.allowsEdgeAntialiasing = true
        inkInput.contentScaleFactor = scale
        inkInput.layer.contentsScale = scale
        inkDetail.contentScaleFactor = scale
        inkDetail.layer.contentsScale = scale
        paperView.contentScaleFactor = scale
        paperView.layer.contentsScale = scale
        interaction.contentScaleFactor = scale
        interaction.layer.contentsScale = scale
        laser.contentsScale = scale
        laserCore.contentsScale = scale
        laserDot.contentsScale = scale
        laserDotCore.contentsScale = scale
    }
    var followLink: ((NoteAddress) -> Void)?
    private var linkButtons: [UIButton] = []
    private func showLinks(_ page: NotebookPage) {
        for button in linkButtons { button.removeFromSuperview() }
        linkButtons.removeAll()
        for link in page.links ?? [] {
            guard let area = link.area, page.stackLayers.contains(where: { $0.id == link.layer && $0.visible }) else { continue }
            let button = UIButton(type: .system)
            button.frame = CGRect(x: max(0, min(area.maxX - 10, page.nativeSize.width - 30)), y: max(0, min(area.minY - 16, page.nativeSize.height - 30)), width: 30, height: 30)
            button.setImage(UIImage(systemName: "link.circle.fill"), for: .normal)
            button.accessibilityLabel = "Verknüpfung öffnen"
            button.addAction(UIAction { [weak self] _ in self?.followLink?(link.to) }, for: .touchUpInside)
            button.isHidden = tool != .hand
            document.addSubview(button)
            linkButtons.append(button)
        }
    }
    func updatePage(_ page: NotebookPage) {
        let previous = pageMetadata; pageMetadata = page
        if previous?.links != page.links { showLinks(page) }
        guard previous?.nativeSize != page.nativeSize || previous?.quarterTurns != page.quarterTurns || previous?.paper != page.paper || previous?.paperColor != page.paperColor || previous?.pdf != page.pdf || previous?.pdfPage != page.pdfPage else { return }
        removeInkCover()
        content.bounds.size = page.size
        document.transform = .identity; document.bounds = CGRect(origin: .zero, size: page.nativeSize)
        document.center = CGPoint(x: content.bounds.midX, y: content.bounds.midY)
        document.transform = CGAffineTransform(rotationAngle: CGFloat(page.quarterTurns) * .pi / 2)
        original.frame = document.bounds; imageUnderlay.frame = document.bounds; shapeLayer.frame = document.bounds; inkInput.frame = document.bounds; pdfOverlay.frame = document.bounds; interaction.frame = document.bounds; imageOverlay.frame = document.bounds; shapeOverlay.frame = document.bounds; holdShapeView.frame = document.bounds; liveInk.frame = document.bounds; liveInk.clear(); textChrome.frame = document.bounds; lasso.frame = document.bounds
        inkDetail.frame = document.bounds
        layoutCanvas()
        paperView.page = page; paperView.frame = document.bounds
        pdfOverlay.pdfDocument = paperView.pdf; pdfOverlay.pdfPageIndex = page.pdfPage
        for box in boxes { box.applyStyle(paperColor: page.paperColor) }
        textChrome.refresh()
        content.layer.shadowPath = UIBezierPath(rect: content.bounds).cgPath
        scroll.contentSize = CGSize(width: page.size.width * scroll.zoomScale, height: page.size.height * scroll.zoomScale)
    }
    func viewForZooming(in scrollView: UIScrollView) -> UIView? { scrollView === scroll ? content : nil }
    func scrollViewWillBeginZooming(_ scrollView: UIScrollView, with view: UIView?) { removeInkCover() }
    func scrollViewWillBeginDragging(_ scrollView: UIScrollView) { removeInkCover() }
    func scrollViewDidZoom(_ scrollView: UIScrollView) { centerPage() }
    func scrollViewDidEndZooming(_ scrollView: UIScrollView, with view: UIView?, atScale scale: CGFloat) { updateRenderScale() }
    /// Deepest zoom, relative to the page's own size; pages also render sharp up to here.
    static let maximumZoom: CGFloat = 10
    /// Zoom of the notebook scroll view that holds this page (1 when the page zooms by itself).
    var outerZoom: CGFloat = 1 { didSet { if outerZoom != oldValue { updateRenderScale() } } }
    /// Scale PencilKit renders the ink at, matching the on-screen zoom so strokes stay pixel-sharp.
    private(set) var renderScale: CGFloat = 1
    func updateRenderScale() {
        // Render at the exact on-screen zoom (this only runs when a zoom ends): rounding up to quarter steps
        // made the canvas shrink its bitmap by up to 20%, which left stroke edges grainy.
        // While a stroke is live PencilKit redraws the whole canvas in one layer; past this size the
        // existing ink could vanish until the Pencil lifted, so the sharp canvas stays within 8192 pixels (sharp up to about 4.8x on A4).
        // Below 1 the tool width would fall under PencilKit's minimum and strokes would come out thicker than drawn.
        let longest = max(1, max(document.bounds.width, document.bounds.height) * (window?.screen.scale ?? max(UIScreen.main.scale, 2.0)))
        let budget = max(1, (8192 / longest * 4).rounded(.down) / 4)
        wantedScale = min(PageViewport.maximumZoom, max(1, outerZoom * scroll.zoomScale))
        let target = min(budget, wantedScale)
        // Vector layers cost no page-sized bitmap, so shapes follow the full zoom beyond the canvas budget.
        let vectorScale = max(window?.screen.scale ?? UIScreen.main.scale, 2.0) * wantedScale
        if vectorScale != shapeLayer.renderScale {
            removeInkCover()
            shapeLayer.renderScale = vectorScale; shapeOverlay.renderScale = vectorScale; holdShapeView.renderScale = vectorScale; liveInk.renderScale = vectorScale
            shapeOverlay.updateZoom()
        }
        InkDiagnostics.log("zoom outer=\(outerZoom) inner=\(scroll.zoomScale) wanted=\(wantedScale) budget=\(budget) target=\(target) render=\(renderScale) overlay=\(wantedScale > target + 0.01)")
        guard target != renderScale else { updateInkDetail(); return }
        renderScale = target; layoutCanvas(); updateInkDetail(); onRenderScale?()
    }
    /// Beyond PencilKit's pixel budget the committed ink is shown by tiles rendered at the full zoom;
    /// the canvas underneath stays (nearly invisible) to take the Pencil and shows live ink while writing.
    let inkDetail = InkDetailView()
    private var wantedScale: CGFloat = 1
    private var writing = false
    private var overlayGeneration = 0
    private func updateInkDetail() {
        let sharpOverlay = wantedScale > renderScale + 0.01 && !writing
        overlayGeneration += 1
        guard sharpOverlay else { inkDetail.isHidden = true; canvas.alpha = 1; return }
        inkDetail.isHidden = false
        if canvas.alpha == 1 { dimCanvasWhenDrawn(generation: overlayGeneration, attempt: 0) }
    }
    /// The canvas stays visible until the tiles replacing it are on screen, so no stroke blinks in between.
    /// The attempt limit covers tiles that are never asked to draw (off screen).
    private func dimCanvasWhenDrawn(generation: Int, attempt: Int) {
        guard generation == overlayGeneration else { return }
        if attempt >= 20 || (attempt >= 2 && inkDetail.progress.isSettled()) {
            canvas.alpha = 0.02
            return
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.03) { [weak self] in self?.dimCanvasWhenDrawn(generation: generation, attempt: attempt + 1) }
    }
    /// New committed ink for the sharp tiles. While they cover the canvas (undo, redo, paste) the canvas
    /// shows through again until they have redrawn, so nothing blinks.
    func showCommittedInk(_ drawing: PKDrawing) {
        inkDetail.update(drawing)
        guard !inkDetail.isHidden, canvas.alpha < 1 else { return }
        canvas.alpha = 1
        updateInkDetail()
    }
    /// A picture of the page's visible part as it is on screen, held over it while PencilKit renders a changed
    /// drawing: assigning a drawing re-renders all ink, not only the new stroke.
    private(set) var inkCover: UIView?
    private var inkCoverFades = false
    static let inkCoverLimit: TimeInterval = 0.3
    /// The part of the page on screen, in page coordinates.
    var visiblePageRect: CGRect {
        guard let window else { return .null }
        return document.convert(window.bounds, from: window).intersection(document.bounds)
    }
    /// Call before the drawing changes. `ink` is what could blink: without any of it in sight nothing is done.
    /// `fading` only when the new drawing looks different; an identical one is uncovered at once.
    @discardableResult func coverInk(_ ink: PKDrawing, fading: Bool = false) -> Bool {
        let area = visiblePageRect
        guard !area.isNull, area.width >= 1, area.height >= 1,
              ink.strokes.contains(where: { $0.renderBounds.intersects(area) }),
              let cover = document.resizableSnapshotView(from: area, afterScreenUpdates: false, withCapInsets: .zero) else {
            removeInkCover()
            return false
        }
        // The old cover goes only now, so the picture was taken with it still in place.
        removeInkCover()
        cover.frame = area; cover.isUserInteractionEnabled = false
        // On top of everything the picture already contains, so nothing see-through is drawn twice.
        document.addSubview(cover)
        inkCover = cover; inkCoverFades = fading
        uncover(cover, after: Self.inkCoverLimit)
        return true
    }
    /// Two frames after PencilKit reports the drawing, so it is on screen.
    func inkCanvasDidRender() { if let inkCover { uncover(inkCover, after: 2.0 / 60) } }
    private func uncover(_ cover: UIView, after delay: TimeInterval) {
        DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self, weak cover] in
            guard let self, let cover, self.inkCover === cover else { return }
            guard self.inkCoverFades else { self.removeInkCover(); return }
            UIView.animate(withDuration: 0.1, animations: { cover.alpha = 0 }, completion: { [weak self] _ in
                cover.removeFromSuperview()
                if self?.inkCover === cover { self?.inkCover = nil }
            })
        }
    }
    func removeInkCover() {
        inkCover?.removeFromSuperview()
        inkCover = nil
    }
    func usesEraseOverlay(_ settings: ToolSettings) -> Bool {
        let hasNonInk = (settings.eraserFilters.text && !boxes.isEmpty)
            || (settings.eraserFilters.shapes && !pageShapes.isEmpty)
            || (settings.eraserFilters.original && (!original.ink.strokes.isEmpty || !original.ink.images.isEmpty))
        return FilteredEraser.needsOverlay(settings, hasNonInkContent: hasNonInk)
    }
    /// Deep zoom only: the canvas stays in front for the whole writing session, so the change to the sharp
    /// tiles and back never happens per stroke.
    static let writingSessionPause: TimeInterval = 2
    private var liveGeneration = 0
    func showLiveInk(_ live: Bool) {
        liveGeneration += 1
        if live {
            guard !writing else { return }
            writing = true; updateInkDetail(); return
        }
        guard writing else { return }
        let generation = liveGeneration
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.writingSessionPause) { [weak self] in
            guard let self, self.liveGeneration == generation else { return }
            self.writing = false; self.updateInkDetail()
        }
    }
    var onRenderScale: (() -> Void)?
    /// The canvas is laid out `renderScale` times larger, zoomed by the same factor and shrunk back
    /// by a transform: it covers exactly the page, but PencilKit draws at the zoomed resolution.
    private func layoutCanvas() {
        updateRetinaScales()
        canvas.layoutSharp(covering: document.bounds.size, scale: renderScale)
        inkInput.renderScale = renderScale
    }
    override func layoutSubviews() {
        super.layoutSubviews(); scroll.frame = bounds
        if bounds.size != lastBounds && bounds.width > 0 {
            let initial = lastBounds == .zero
            lastBounds = bounds.size
            if initial { scroll.zoomScale = max(0.1,min(4,min((bounds.width - 88) / content.bounds.width, (bounds.height - 88) / content.bounds.height))) }
            centerPage(); updateRenderScale()
        }
    }
    func centerPage() {
        let size = scroll.contentSize
        let inset = UIEdgeInsets(top: max(64,(bounds.height-size.height)/2), left: max(24,(bounds.width-size.width)/2), bottom: 32, right: max(24,(bounds.width-size.width)/2))
        if scroll.contentInset != inset { scroll.contentInset = inset }
    }
    func setTool(_ settings: ToolSettings, writable: Bool) {
        let previousTool = self.tool
        let tool = settings.tool; self.tool = tool; shape = settings.geometricShape
        for button in linkButtons { button.isHidden = tool != .hand && !settings.readOnly }
        shapeSettings = settings
        if laserTrail != settings.laserTrail { clearLaserLayers() }
        laserTrail = settings.laserTrail
        // PencilKit has no Goodnotes-style standard eraser, so it, filtered erasing, and non-ink erasing run on the overlay.
        let overlay = [.geometry,.elements,.text,.laser].contains(tool) || (tool == .eraser && usesEraseOverlay(settings))
        eraserDiameter = settings.eraserDiameter
        canvas.isUserInteractionEnabled = writable && !overlay && tool != .lasso && tool != .hand
        inkInput.configure(settings, writable: writable)
        // PencilKit starts the stroke. The hold recognizer can take over during
        // movement to show variable nibs, patterns or snapped geometry.
        let engine = inkInput.enabled && InkInputView.liveTouches
        inkTouches.isEnabled = engine
        inkInput.isHidden = !engine
        canvas.drawingGestureRecognizer.isEnabled = !engine
        let allowHold = writable && !settings.appleInk && !settings.tape && (
            (settings.drawAndHold && [.pen, .pencil, .marker].contains(tool))
            || (tool == .shapes && settings.holdForShapes)
        )
        holdPreview.isHoldEnabled = allowHold
        holdPreview.liveSettings = writable && InkBuilder.showsFinalLookLive(settings) ? settings : nil
        if !allowHold && holdPreview.liveSettings == nil { holdPreview.resetPreview() }
        interaction.isHidden = !overlay || !writable
        let touches = StylusInputPolicy.drawingTouches(finger: settings.finger, pencilConnected: settings.pencilConnected)
        let allowedTypes = touches.map { NSNumber(value: $0.rawValue) }
        holdPreview.allowedTouchTypes = allowedTypes
        panInput?.allowedTouchTypes = allowedTypes
        panInput?.isEnabled = tool == .geometry
        eraseInput?.allowedTouchTypes = allowedTypes
        eraseInput?.isEnabled = tool == .eraser
        laserInput?.allowedTouchTypes = allowedTypes
        laserInput?.isEnabled = tool == .laser
        let lassoActive = tool == .lasso && writable
        if !lassoActive && !lasso.isHidden { lasso.clearSelection(animated: false) }
        lasso.isHidden = !lassoActive; lasso.rectangular = settings.rectangularLasso; lasso.filter = LassoFilter(settings: settings); lasso.setAllowedTouches(touches)
        imageOverlay.isUserInteractionEnabled = writable
        imageOverlay.tapSelectEnabled = writable && (tool == .hand || tool == .elements)
        if !writable || tool == .lasso || previousTool != tool { imageOverlay.clearSelection() }
        shapeOverlay.isUserInteractionEnabled = writable && shapesWritable && !settings.readOnly
        shapeOverlay.gridPaper = paperView.page.pdf == nil ? paperView.page.paper : nil
        shapeOverlay.snapEnabled = settings.roundedShapes
        shapeOverlay.tapSelectEnabled = tool == .hand
        fingerShapeTap.isEnabled = shapeOverlay.isUserInteractionEnabled && !touches.contains(.direct)
            && [.pen, .pencil, .marker, .shapes].contains(tool) && !settings.tape
        if !shapeOverlay.isUserInteractionEnabled || previousTool != tool { shapeOverlay.clearSelection() }
        let pdfInteractive = paperView.pdf != nil && (tool == .hand || settings.readOnly)
        pdfOverlay.isHidden = !pdfInteractive
        pdfOverlay.isUserInteractionEnabled = pdfInteractive
        if !pdfInteractive { pdfOverlay.clearSelection() }
        // When the page is reparented into NotebookViewport its parent owns undo/redo.
        twoFingerUndo?.isEnabled = content.superview === scroll && writable && !settings.readOnly
        threeFingerRedo?.isEnabled = content.superview === scroll && writable && !settings.readOnly
        tapInput?.allowedTouchTypes = (tool == .eraser ? touches : [.direct, .pencil, .indirectPointer]).map { NSNumber(value: $0.rawValue) }
        laserColor = UIColor(hex: ToolSettings.laserInk)
        if tool == .laser {
            configureLaserLayers()
        } else {
            clearLaserLayers()
            laser.strokeColor = UIColor(hex: settings.color).cgColor
            laser.lineWidth = settings.width
            laser.fillColor = tool == .geometry && shape.isClosed && settings.fillShapes ? UIColor(hex: settings.color).withAlphaComponent(CGFloat(settings.fillOpacity)).cgColor : nil
            laser.shadowOpacity = 0; laser.shadowRadius = 0
        }
        for box in boxes { box.isUserInteractionEnabled = tool == .text && writable }
        textChrome.isUserInteractionEnabled = tool == .text && writable
        if tool != .text || !writable { endEditing(true); textChrome.activeBox = nil; StickyPlacement.armed = false }
    }
    @objc private func handleTwoFingerUndo(_ recognizer: UITapGestureRecognizer) {
        guard recognizer.state == .ended else { return }
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        onGestureUndo?()
    }
    @objc private func handleThreeFingerRedo(_ recognizer: UITapGestureRecognizer) {
        guard recognizer.state == .ended else { return }
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        onGestureRedo?()
    }
    @objc private func selectShapeWithFinger(_ recognizer: UITapGestureRecognizer) {
        shapeOverlay.selectShape(at: recognizer.location(in: document))
    }

    @objc private func tap(_ recognizer: UITapGestureRecognizer) {
        let p = recognizer.location(in: document)
        if LectureReplay.isActive, LectureReplay.handleTap(at: p, drawing: canvas.drawing) { return } // tap note = lecture audio
        if tool == .geometry || tool == .laser, shapeOverlay.selectShape(at: p) { return }
        if tool == .eraser || tool == .laser { return } // Dedicated zero-lag recognizers handle eraser and laser contact.
        if tool == .text && textWritable {
            if let existing = boxes.last(where: { $0.frame.insetBy(dx: -4, dy: -4).contains(p) }) {
                textChrome.activeBox = existing
                document.bringSubviewToFront(existing)
                document.bringSubviewToFront(textChrome)
                existing.becomeFirstResponder()
                return
            }
            if textChrome.activeBox != nil {
                endEditing(true)
                textChrome.activeBox = nil
                if !StickyPlacement.armed { return }
            }
            if StickyPlacement.armed { StickyPlacement.armed = false; addStickyNote(at: p); return }
            let before = snapshotTexts()
            let boxWidth = max(120, min(240, document.bounds.width - p.x - 8))
            let x = min(max(8, p.x), max(8, document.bounds.width - boxWidth - 8))
            let y = min(max(8, p.y), max(8, document.bounds.height - 90))
            var fresh = TextBox(text: "", x: x, y: y, width: boxWidth, height: 90)
            TextFormatting.applyDefaults(TextFormatCenter.shared.defaults, to: &fresh)
            addText(fresh)
            saveTexts()
            registerTextUndo(from: before, to: snapshotTexts())
            if let created = boxes.last {
                textChrome.activeBox = created
                document.bringSubviewToFront(created)
                document.bringSubviewToFront(textChrome)
                created.becomeFirstResponder()
            }
        }
        if tool == .elements {
            let points = (0...10).map { i -> CGPoint in let a = CGFloat(i) * .pi / 5 - .pi / 2; let r: CGFloat = i % 2 == 0 ? 35 : 15; return CGPoint(x:p.x+cos(a)*r,y:p.y+sin(a)*r) }; onShape?(points, true)
        }
    }
    @objc private func erase(_ recognizer: UILongPressGestureRecognizer) {
        guard tool == .eraser else { return }
        let location = recognizer.location(in: document)
        let p = CGPoint(x: min(max(0, location.x), document.bounds.width), y: min(max(0, location.y), document.bounds.height))
        switch recognizer.state {
        case .began:
            points = [p]; onInteraction?(true)
            CATransaction.begin(); CATransaction.setDisableActions(true); laser.removeAllAnimations(); laser.opacity = 1; CATransaction.commit()
        case .changed, .ended:
            // Skip sub-point jitter; each call erases along the segment since the last point.
            if let last = points.last, hypot(last.x - p.x, last.y - p.y) < 0.75, recognizer.state == .changed { return }
            points.append(p)
        default: break
        }
        laser.strokeColor = UIColor(white: 0.55, alpha: 0.48).cgColor; laser.lineWidth = 1 / max(0.1, outerZoom * scroll.zoomScale)
        laser.fillColor = UIColor(white: 1, alpha: 0.12).cgColor
        laser.path = UIBezierPath(ovalIn: CGRect(x: p.x - eraserDiameter / 2, y: p.y - eraserDiameter / 2, width: eraserDiameter, height: eraserDiameter)).cgPath
        if [.began, .changed, .ended].contains(recognizer.state) { onErase?(Array(points.suffix(2))) }
        // Like the original, the eraser circle fades out after the lift instead of vanishing.
        if recognizer.state == .ended { onInteraction?(false); fadeLayer(laser, duration: 0.15); points.removeAll() }
        if recognizer.state == .cancelled || recognizer.state == .failed { onEraseCancelled?(); onInteraction?(false); laser.path = nil; points.removeAll() }
    }
    /// The wet stroke fades into the snapped shape instead of being swapped in one frame.
    private func animateSnap(from wet: [CGPoint], wasLive: Bool) {
        if wasLive { liveInk.dissolve() }
        guard ChromeMotion.enabled else { return }
        ChromeMotion.appear(holdShapeView.shapeLayers)
        guard !wasLive, wet.count > 1 else { return }
        let ghost = CAShapeLayer()
        let path = CGMutablePath(); path.addLines(between: wet)
        let marker = shapeSettings.tool == .marker
        ghost.path = path; ghost.fillColor = nil; ghost.lineCap = .round; ghost.lineJoin = .round
        ghost.lineWidth = marker ? PenWidthModel.markerWidth(shapeSettings.width) : max(0.5, shapeSettings.width)
        ghost.strokeColor = UIColor(hex: shapeSettings.color).withAlphaComponent(marker ? 0.35 : 1).cgColor
        ghost.contentsScale = holdShapeView.renderScale
        ChromeMotion.fadeAway(ghost, in: holdShapeView.layer)
    }
    private func configureLaserLayers() {
        let glow = laserColor.cgColor
        laser.strokeColor = glow
        laser.fillColor = nil
        laser.lineWidth = 6
        laser.lineCap = .round
        laser.lineJoin = .round
        laser.shadowColor = glow
        laser.shadowOpacity = 0.95
        laser.shadowRadius = 10
        laser.shadowOffset = .zero
        laserCore.strokeColor = UIColor.white.cgColor
        laserCore.fillColor = nil
        laserCore.lineWidth = 2.2
        laserCore.lineCap = .round
        laserCore.lineJoin = .round
        laserDot.fillColor = glow
        laserDot.strokeColor = nil
        laserDot.shadowColor = glow
        laserDot.shadowOpacity = 0.95
        laserDot.shadowRadius = 10
        laserDot.shadowOffset = .zero
        laserDotCore.fillColor = UIColor.white.cgColor
        laserDotCore.strokeColor = nil
    }
    private func clearLaserLayers() {
        laserFadeGeneration &+= 1
        completedLaserTrail = nil
        laserTapCandidate = nil
        CATransaction.begin(); CATransaction.setDisableActions(true)
        for layer in [laser, laserCore, laserDot, laserDotCore] {
            layer.removeAllAnimations()
            layer.path = nil
        }
        laserCore.opacity = 0; laserDot.opacity = 0; laserDotCore.opacity = 0
        CATransaction.commit()
    }
    private func updateLaserHeadDot(at p: CGPoint) {
        // 12pt colored glowing halo + 6pt bright white center.
        laserDot.path = UIBezierPath(ovalIn: CGRect(x: p.x - 6, y: p.y - 6, width: 12, height: 12)).cgPath
        laserDotCore.path = UIBezierPath(ovalIn: CGRect(x: p.x - 3, y: p.y - 3, width: 6, height: 6)).cgPath
    }
    private func fadeLayer(_ target: CAShapeLayer, duration: CFTimeInterval) {
        let anim = CABasicAnimation(keyPath: "opacity")
        anim.fromValue = target.presentation()?.opacity ?? target.opacity
        anim.toValue = 0
        anim.duration = duration
        anim.timingFunction = CAMediaTimingFunction(name: .easeOut)
        target.opacity = 0
        target.add(anim, forKey: "fade")
    }
    @objc private func handleLaser(_ recognizer: UILongPressGestureRecognizer) {
        guard tool == .laser else { return }
        let location = recognizer.location(in: document)
        let p = CGPoint(x: min(max(0, location.x), document.bounds.width), y: min(max(0, location.y), document.bounds.height))
        switch recognizer.state {
        case .began:
            laserFadeGeneration &+= 1
            laserTapCandidate = (p, CACurrentMediaTime())
            points = [p]
            onInteraction?(true)
            CATransaction.begin(); CATransaction.setDisableActions(true)
            configureLaserLayers()
            for layer in [laser, laserCore, laserDot, laserDotCore] { layer.removeAllAnimations() }
            laser.path = completedLaserTrail; laserCore.path = completedLaserTrail
            laser.opacity = laserTrail ? 1 : 0
            laserCore.opacity = laserTrail ? 1 : 0
            laserDot.opacity = 1
            laserDotCore.opacity = 1
            updateLaserHeadDot(at: p)
            CATransaction.commit()
        case .changed:
            if let down = laserTapCandidate, hypot(p.x - down.point.x, p.y - down.point.y) * shapeOverlay.screenScale > 4 {
                laserTapCandidate = nil
            }
            if laserTrail {
                if let last = points.last, hypot(last.x - p.x, last.y - p.y) < 0.5 { return }
                points.append(p)
                // Preserve separate strokes without drawing a bridge across pen lifts.
                let smooth = CGMutablePath()
                if let completedLaserTrail { smooth.addPath(completedLaserTrail) }
                smooth.addPath(InkBuilder.smoothPath(points: points).cgPath)
                CATransaction.begin(); CATransaction.setDisableActions(true)
                laser.path = smooth
                laserCore.path = smooth
                updateLaserHeadDot(at: p)
                CATransaction.commit()
            } else {
                CATransaction.begin(); CATransaction.setDisableActions(true)
                updateLaserHeadDot(at: p)
                CATransaction.commit()
            }
        case .ended:
            onInteraction?(false)
            if let down = laserTapCandidate, CACurrentMediaTime() - down.time < 0.35,
               hypot(p.x - down.point.x, p.y - down.point.y) * shapeOverlay.screenScale <= 4,
               shapeOverlay.selectShape(at: down.point) {
                clearLaserLayers()
                points.removeAll()
                return
            }
            laserTapCandidate = nil
            let gen = laserFadeGeneration
            if laserTrail {
                completedLaserTrail = laser.path
                fadeLayer(laserDot, duration: 0.35)
                fadeLayer(laserDotCore, duration: 0.35)
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.9) { [weak self] in
                    guard let self, self.laserFadeGeneration == gen else { return }
                    self.fadeLayer(self.laser, duration: 0.65)
                    self.fadeLayer(self.laserCore, duration: 0.65)
                }
                DispatchQueue.main.asyncAfter(deadline: .now() + 1.6) { [weak self] in
                    guard let self, self.laserFadeGeneration == gen else { return }
                    self.clearLaserLayers()
                }
            } else {
                fadeLayer(laserDot, duration: 0.45)
                fadeLayer(laserDotCore, duration: 0.45)
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { [weak self] in
                    guard let self, self.laserFadeGeneration == gen else { return }
                    self.clearLaserLayers()
                }
            }
            points.removeAll()
        case .cancelled, .failed:
            clearLaserLayers()
            points.removeAll()
            onInteraction?(false)
        default: break
        }
    }
    @objc private func pan(_ recognizer: UIPanGestureRecognizer) {
        guard tool == .geometry else { return }
        let location = recognizer.location(in: document)
        let p = CGPoint(x: min(max(0, location.x), document.bounds.width), y: min(max(0, location.y), document.bounds.height))
        if recognizer.state == .began {
            let down = LassoSelection.touchDown(location: location, translation: recognizer.translation(in: document))
            start = CGPoint(x: min(max(0, down.x), document.bounds.width), y: min(max(0, down.y), document.bounds.height))
            points = [start, p]
            onInteraction?(true)
            laser.removeAllAnimations()
            laser.opacity = 1
        }
        else { points.append(p) }
        let path = UIBezierPath(); path.move(to:start)
        let outline = shape.points(from: start, to: p, samples: points)
        path.append(GeometricInk.path(outline)); if shape.isClosed { path.close() }
        if [.elbow, .curve].contains(shape) { path.append(GeometricInk.path(GeometricInk.arrowhead(outline, width: laser.lineWidth))) }
        laser.path = path.cgPath
        if recognizer.state == .ended {
            if let onGeometricShape { onGeometricShape(shape, start, p, points) }
            else { onShape?(shape.points(from: start, to: p, samples: points), shape.isClosed) }
            onInteraction?(false)
            let animation = CABasicAnimation(keyPath: "opacity"); animation.fromValue = 1; animation.toValue = 0; animation.duration = 0.6; laser.opacity = 0; laser.add(animation,forKey:"fade")
        }
        if recognizer.state == .cancelled || recognizer.state == .failed { laser.path = nil; onInteraction?(false) }
    }
    private func addText(_ box: TextBox) {
        let view = PageTextView(frame: CGRect(x: box.x, y: box.y, width: max(40, box.width), height: max(32, box.height)))
        view.delegate = self
        view.isScrollEnabled = false
        view.isUserInteractionEnabled = tool == .text
        view.configure(from: box, paperColor: pageMetadata?.paperColor)
        boxes.append(view)
        document.insertSubview(view, belowSubview: textChrome)
    }
    func snapshotTexts() -> [TextBox] { boxes.map { $0.snapshot() } }
    func textViewDidBeginEditing(_ textView: UITextView) {
        guard let box = textView as? PageTextView else { return }
        textEditBaseline = snapshotTexts()
        textChrome.activeBox = box
        document.bringSubviewToFront(box)
        document.bringSubviewToFront(textChrome)
    }
    func textViewDidChange(_ textView: UITextView) {
        guard textWritable else { return }
        if let box = textView as? PageTextView, box.noteColor == nil {
            let currentWidth = max(60, box.frame.width)
            let fitting = box.sizeThatFits(CGSize(width: currentWidth, height: .greatestFiniteMagnitude))
            box.frame.size = CGSize(width: currentWidth, height: max(36, fitting.height))
        }
        textChrome.refresh()
        pendingTextSave?.cancel()
        let work = DispatchWorkItem { [weak self] in self?.saveTexts() }
        pendingTextSave = work; DispatchQueue.main.asyncAfter(deadline: .now() + 0.3, execute: work)
    }
    private var pendingTextSave: DispatchWorkItem?
    func textViewDidEndEditing(_ textView: UITextView) {
        commitActiveTextEdit()
    }
    func commitActiveTextEdit() {
        guard textWritable else { return }
        if let before = textEditBaseline {
            textEditBaseline = nil
            let after = snapshotTexts()
            if before != after { registerTextUndo(from: before, to: after) }
        }
        saveTexts()
    }
    private func saveTexts() {
        pendingTextSave?.cancel(); pendingTextSave = nil
        let saved = snapshotTexts()
        do { try writeSidecar(saved, using: textWriter) }
        catch { onError?("Text konnte nicht gespeichert werden: \(error.localizedDescription)") }
    }
    private func registerTextUndo(from before: [TextBox], to after: [TextBox]) {
        guard before != after else { return }
        canvas.undoManager?.registerUndo(withTarget: self) { target in
            target.restoreTexts(before, undoFrom: after)
        }
        onUndoChanged?()
    }
    private func restoreTexts(_ snapshot: [TextBox], undoFrom previous: [TextBox]) {
        guard textWritable else { return }
        textEditBaseline = nil
        endEditing(true)
        textChrome.activeBox = nil
        for view in boxes { view.removeFromSuperview() }
        boxes.removeAll()
        for box in snapshot { addText(box) }
        document.bringSubviewToFront(textChrome)
        saveTexts()
        registerTextUndo(from: previous, to: snapshot)
    }
    func deleteTextBox(_ box: PageTextView) {
        guard textWritable, let index = boxes.firstIndex(where: { $0 === box }) else { return }
        let before = snapshotTexts()
        textEditBaseline = nil
        box.resignFirstResponder()
        if textChrome.activeBox === box { textChrome.activeBox = nil }
        boxes.remove(at: index)
        box.removeFromSuperview()
        saveTexts()
        registerTextUndo(from: before, to: snapshotTexts())
    }
    /// Places a square sticky note in the middle of what is on screen and starts typing on it.
    func addStickyNote(color: String = "#FFE36E", at anchor: CGPoint? = nil) {
        guard textWritable else { return }
        let before = snapshotTexts()
        var center = CGPoint(x: document.bounds.midX, y: document.bounds.midY)
        if let anchor { center = anchor }
        else if let window { center = document.convert(CGPoint(x: window.bounds.midX, y: window.bounds.midY), from: window) }
        let side = min(200, document.bounds.width * 0.45)
        let x = min(max(0, center.x - side / 2), max(0, document.bounds.width - side))
        let y = min(max(0, center.y - side / 2), max(0, document.bounds.height - side))
        addText(TextBox(text: "", x: x, y: y, width: side, height: side, color: color))
        saveTexts()
        registerTextUndo(from: before, to: snapshotTexts())
        guard let view = boxes.last else { return }
        view.isUserInteractionEnabled = true
        textChrome.isUserInteractionEnabled = true
        textChrome.activeBox = view
        document.bringSubviewToFront(view)
        document.bringSubviewToFront(textChrome)
        view.alpha = 0; view.transform = CGAffineTransform(scaleX: 0.6, y: 0.6)
        UIView.animate(withDuration: 0.32, delay: 0, usingSpringWithDamping: 0.78, initialSpringVelocity: 0) { view.alpha = 1; view.transform = .identity }
        view.becomeFirstResponder()
    }
    func removeAllText() {
        guard textWritable, !boxes.isEmpty else { return }
        let before = snapshotTexts()
        textEditBaseline = nil
        endEditing(true)
        textChrome.activeBox = nil
        let removed = boxes; boxes.removeAll(); saveTexts()
        registerTextUndo(from: before, to: [])
        UIView.animate(withDuration: 0.2, animations: { removed.forEach { $0.alpha = 0 } }) { _ in removed.forEach { $0.removeFromSuperview() } }
    }
    /// Places an editable image in the visible area of the current page and selects it for move/resize/crop.
    func insertImage(_ image: UIImage) {
        guard imagesWritable else { return }
        do {
            let id = UUID().uuidString
            let filename = try PageImageDisk.writeAsset(image, directory: directory, id: id)
            let natural = PageImageDisk.loadAsset(filename, directory: directory)?.size ?? image.size
            let aspect = natural.height > 0 ? natural.width / natural.height : 1
            let maxW = min(document.bounds.width * 0.65, max(120, document.bounds.width - 40))
            let maxH = min(document.bounds.height * 0.55, max(120, document.bounds.height - 40))
            var w = maxW, h = w / max(0.05, aspect)
            if h > maxH { h = maxH; w = h * max(0.05, aspect) }
            var center = CGPoint(x: document.bounds.midX, y: document.bounds.midY)
            if let window {
                let converted = document.convert(CGPoint(x: window.bounds.midX, y: window.bounds.midY), from: window)
                if document.bounds.insetBy(dx: -w, dy: -h).contains(converted) { center = converted }
            }
            let x = min(max(12, center.x - w / 2), max(12, document.bounds.width - w - 12))
            let y = min(max(12, center.y - h / 2), max(12, document.bounds.height - h - 12))
            let placed = PageImage(id: id, file: filename, x: Double(x), y: Double(y), width: Double(w), height: Double(h))
            let before = pageImages
            applyImages(before + [placed], undoFrom: before)
            imageOverlay.select(placed.id)
        } catch {
            onError?("Bild konnte nicht eingefügt werden: \(error.localizedDescription)")
        }
    }
    func removeAllImages() {
        guard imagesWritable, !pageImages.isEmpty else { return }
        let before = pageImages
        imageOverlay.clearSelection()
        applyImages([], undoFrom: before)
    }
    private func applyImages(_ next: [PageImage], undoFrom before: [PageImage]) {
        guard imagesWritable else { return }
        canvas.undoManager?.registerUndo(withTarget: self) { target in
            target.applyImages(before, undoFrom: next)
        }
        pageImages = next
        imageUnderlay.sync(pageImages, directory: directory, hiddenID: imageOverlay.selectedID)
        imageOverlay.refreshIfSelected()
        do { try writeSidecar(pageImages, using: imageWriter) }
        catch { onError?("Bilder konnten nicht gespeichert werden: \(error.localizedDescription)") }
        onUndoChanged?()
    }
    func addShape(_ shape: PageShape, select shouldSelect: Bool = true) {
        guard shapesWritable else { return }
        let before = pageShapes
        applyShapes(ShapeJunctions.insertingBranches(in: before + [shape]), undoFrom: before)
        if shouldSelect { shapeOverlay.select(shape.id) }
    }
    func removeAllShapes() {
        guard shapesWritable, !pageShapes.isEmpty else { return }
        let before = pageShapes
        shapeOverlay.clearSelection()
        applyShapes([], undoFrom: before)
    }
    private func applyShapes(_ next: [PageShape], undoFrom before: [PageShape]) {
        guard shapesWritable else { return }
        canvas.undoManager?.registerUndo(withTarget: self) { target in
            target.applyShapes(before, undoFrom: next)
        }
        replaceShapesDirectly(next)
        onUndoChanged?()
    }
    func replaceShapesDirectly(_ next: [PageShape]) {
        pageShapes = ShapeConnectorAnchor.resolving(next)
        shapeOverlay.refreshIfSelected()
        let hidden = shapeOverlay.previewIDs
        shapeLayer.sync(pageShapes.filter { !hidden.contains($0.id) })
        do { try writeSidecar(pageShapes, using: shapeWriter) }
        catch { onError?("Formen konnten nicht gespeichert werden: \(error.localizedDescription)") }
    }
    func commitErasedShapesUndo(from before: [PageShape], to after: [PageShape]) {
        guard before != after else { return }
        canvas.undoManager?.registerUndo(withTarget: self) { target in
            target.applyShapes(before, undoFrom: after)
        }
        onUndoChanged?()
    }
    func replaceTextsDirectly(_ snapshot: [TextBox]) {
        guard textWritable else { return }
        textEditBaseline = nil
        endEditing(true)
        textChrome.activeBox = nil
        for view in boxes { view.removeFromSuperview() }
        boxes.removeAll()
        for box in snapshot { addText(box) }
        document.bringSubviewToFront(textChrome)
        saveTexts()
    }
    func commitErasedTextsUndo(from before: [TextBox], to after: [TextBox]) {
        registerTextUndo(from: before, to: after)
    }
    func setRawOriginalInk(_ ink: OriginalInk) {
        rawOriginalInk = ink
        original.ink = rawOriginalInk.applying(mask: originalMask)
    }
    func replaceOriginalMaskDirectly(_ next: ErasedOriginalMask) {
        originalMask = next
        original.ink = rawOriginalInk.applying(mask: originalMask)
        do { try writeSidecar(originalMask, using: maskWriter) } catch { onError?(error.localizedDescription) }
    }
    private func applyOriginalMask(_ next: ErasedOriginalMask, undoFrom before: ErasedOriginalMask) {
        canvas.undoManager?.registerUndo(withTarget: self) { target in
            target.applyOriginalMask(before, undoFrom: next)
        }
        replaceOriginalMaskDirectly(next)
        onUndoChanged?()
    }
    func commitErasedOriginalUndo(from before: ErasedOriginalMask, to after: ErasedOriginalMask) {
        guard before != after else { return }
        canvas.undoManager?.registerUndo(withTarget: self) { target in
            target.applyOriginalMask(before, undoFrom: after)
        }
        onUndoChanged?()
    }
    func eraseNonInk(points: [CGPoint], diameter: CGFloat, style: EraserStyle, filters: EraserFilters, liveBatch: Bool) -> Bool {
        var changed = false
        if filters.text, textWritable, !boxes.isEmpty {
            let before = snapshotTexts()
            let remaining = before.filter { box in
                let rect = CGRect(x: box.x, y: box.y, width: max(20, box.width), height: max(20, box.height))
                return !FilteredEraser.hitsRect(rect, points: points, diameter: diameter)
            }
            if remaining.count != before.count {
                changed = true
                if liveBatch { replaceTextsDirectly(remaining) } else { restoreTexts(remaining, undoFrom: before) }
            }
        }
        if filters.shapes, shapesWritable, !pageShapes.isEmpty {
            let before = pageShapes
            let remaining = FilteredEraser.eraseShapes(before, points: points, diameter: diameter, style: style)
            if remaining != before {
                changed = true
                if liveBatch { replaceShapesDirectly(remaining) } else { applyShapes(remaining, undoFrom: before) }
            }
        }
        if filters.original, (!rawOriginalInk.strokes.isEmpty || !rawOriginalInk.images.isEmpty) {
            let before = originalMask
            let after = FilteredEraser.hitOriginalElements(in: rawOriginalInk, existingMask: before, points: points, diameter: diameter)
            if after != before {
                changed = true
                if liveBatch { replaceOriginalMaskDirectly(after) } else { applyOriginalMask(after, undoFrom: before) }
            }
        }
        return changed
    }
    func clearAllNonInk() {
        if !boxes.isEmpty { removeAllText() }
        if !pageImages.isEmpty { removeAllImages() }
        if !pageShapes.isEmpty { removeAllShapes() }
        if !rawOriginalInk.strokes.isEmpty || !rawOriginalInk.images.isEmpty {
            let fullMask = ErasedOriginalMask(
                strokeIndices: Set(rawOriginalInk.strokes.indices),
                imageIndices: Set(rawOriginalInk.images.indices)
            )
            if fullMask != originalMask { applyOriginalMask(fullMask, undoFrom: originalMask) }
        }
    }
}

enum StrokeFactory {
    static func stroke(points: [CGPoint], color: UIColor, width: CGFloat) -> PKStroke {
        let controls = points.enumerated().map { i,p in PKStrokePoint(location:p,timeOffset:Double(i)/120,size:CGSize(width:width,height:width),opacity:1,force:1,azimuth:0,altitude:.pi/2) }
        return PKStroke(ink: PKInk(.pen,color:color), path:PKStrokePath(controlPoints:controls,creationDate:Date()))
    }
}

/// Whether PencilKit divides a tool's width by the canvas zoom. The sharp canvas is zoomed to its render
/// scale, so the tool width is multiplied back when it does; the answer is measured from real strokes.
enum PencilKitZoom {
    // v3 resets the old zoom-multiplied default; PencilKit stores tool widths in page coordinates.
    private static let key = "nullmini.pencilKitDividesByZoom.v3"
    static var needsReapply = false
    static var dividesByZoom: Bool {
        get { UserDefaults.standard.object(forKey: key) as? Bool ?? false }
        set { if newValue != dividesByZoom { UserDefaults.standard.set(newValue, forKey: key); needsReapply = true } }
    }
    static func widthFactor(renderScale: CGFloat) -> CGFloat { dividesByZoom ? renderScale : 1 }
    /// Compares the width PencilKit stored with the width it was given, at a zoom where the two answers differ.
    static func learn(from stroke: PKStroke, toolWidth: CGFloat, renderScale: CGFloat) {
        // Only widths PencilKit keeps as given tell anything; clamped ones look like "does not divide".
        let valid = stroke.ink.inkType.validWidthRange
        guard renderScale >= 1.5, toolWidth >= valid.lowerBound * 2, toolWidth <= valid.upperBound / 2 else { return }
        let widths = stroke.path.map(\.size.width).filter { $0.isFinite && $0 > 0 }.sorted()
        guard widths.count >= 5 else { return }
        let ratio = widths[widths.count / 2] / toolWidth
        // A clipped or unusually thin stroke must not change the calibration of
        // every subsequent pen. Learn only when one model clearly fits.
        if let result = inferredDivision(ratio: ratio, renderScale: renderScale) { dividesByZoom = result }
    }
    static func inferredDivision(ratio: CGFloat, renderScale: CGFloat) -> Bool? {
        guard renderScale.isFinite, renderScale >= 1.5, ratio.isFinite else { return nil }
        if abs(ratio * renderScale - 1) <= 0.15 { return true }
        if abs(ratio - 1) <= 0.15 { return false }
        return nil
    }
}

extension PKStroke {
    /// PencilKit keeps few points for a quick stroke, so it showed straight corners when zoomed in (seen on the
    /// device). Re-sampling along PencilKit's own curve keeps the line, its widths and timing, just smoother.
    func densified(spacing: CGFloat = 0.5) -> PKStroke {
        guard path.count >= 3 else { return self }
        var points = Array(path.interpolatedPoints(by: .distance(spacing)))
        guard points.count > path.count else { return self }
        // The distance iterator can stop just short of a non-integral final step.
        if let end = path.last, points.last?.location != end.location { points.append(end) }
        return PKStroke(ink: ink, path: PKStrokePath(controlPoints: points, creationDate: path.creationDate), transform: transform, mask: mask, randomSeed: randomSeed)
    }
}

/// PencilKit keeps few points for a quick stroke, which shows straight corners when zoomed in. Lifting the
/// Pencil must not rewrite the stroke, so the smoothing happens where nothing can blink: when a page is
/// loaded, and in the copy the sharp tiles draw.
enum InkSmoothing {
    /// Average control-point distance above which a stroke counts as sparse.
    static let sparseSpacing: CGFloat = 2.5
    /// Points one page may gain at the fine spacing; busier pages are sampled coarser.
    static let pointBudget: CGFloat = 40_000

    /// Length of a stroke that needs more points, nil when it stays as it is.
    static func sparseLength(_ stroke: PKStroke) -> CGFloat? {
        let count = stroke.path.count
        // Tape is found by its shape, and lasso knows arrowheads by their three points.
        guard count >= 3, !TapeInk.isTape(stroke), !TapeInk.isProbe(stroke) else { return nil }
        var length: CGFloat = 0
        var previous = stroke.path[stroke.path.startIndex].location
        for point in stroke.path {
            length += hypot(point.location.x - previous.x, point.location.y - previous.y)
            previous = point.location
        }
        guard length / CGFloat(count - 1) > sparseSpacing else { return nil }
        if count == 3, LassoFilter.isArrowhead(stroke.path.map(\.location)) { return nil }
        return length
    }
    static func spacing(totalLength: CGFloat) -> CGFloat {
        if totalLength / 0.5 <= pointBudget { return 0.5 }
        return totalLength / 1 <= pointBudget ? 1 : 2
    }
    /// The same ink with sparse strokes resampled along their own spline. Dense drawings come back untouched.
    static func smoothed(_ drawing: PKDrawing) -> PKDrawing {
        var strokes = drawing.strokes
        var sparse: [Int] = []
        var total: CGFloat = 0
        for (index, stroke) in strokes.enumerated() {
            if let length = sparseLength(stroke) { sparse.append(index); total += length }
        }
        guard !sparse.isEmpty else { return drawing }
        let step = spacing(totalLength: total)
        for index in sparse { strokes[index] = strokes[index].densified(spacing: step) }
        return PKDrawing(strokes: strokes)
    }
}

/// Committed ink drawn in tiles at the exact on-screen zoom, for zooms beyond what the PencilKit canvas renders.
final class InkDetailView: UIView {
    override class var layerClass: AnyClass { SharpTiledLayer.self }
    private let lock = NSLock()
    private var drawing = PKDrawing()
    private var dirty = false
    private var revision = 0
    /// The smoothed copy of `drawing`, made by the first tile that needs it, off the main thread.
    private let smoothingLock = NSLock()
    private var smoothedInk = PKDrawing()
    private var smoothedRevision = 0
    let progress = TileProgress()
    override func setNeedsDisplay() { progress.request(); super.setNeedsDisplay() }
    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .clear; isOpaque = false; isUserInteractionEnabled = false; overrideUserInterfaceStyle = .light
        if let tiled = layer as? CATiledLayer { tiled.levelsOfDetail = 7; tiled.levelsOfDetailBias = 5; tiled.tileSize = CGSize(width: 512, height: 512) }
        let scale = max(UIScreen.main.scale, 2.0)
        contentScaleFactor = scale
        layer.contentsScale = scale
    }
    required init?(coder: NSCoder) { nil }
    override func didMoveToWindow() {
        super.didMoveToWindow()
        let scale = max(window?.screen.scale ?? UIScreen.main.scale, 2.0)
        contentScaleFactor = scale
        layer.contentsScale = scale
    }
    func update(_ next: PKDrawing) {
        lock.lock(); drawing = next; revision += 1; lock.unlock()
        if isHidden { dirty = true } else { setNeedsDisplay() }
    }
    override var isHidden: Bool { didSet { if !isHidden && dirty { dirty = false; setNeedsDisplay() } } }
    override func draw(_ rect: CGRect) {
        guard let c = UIGraphicsGetCurrentContext() else { return }
        defer { progress.drew() }
        lock.lock(); let raw = drawing, current = revision; lock.unlock()
        smoothingLock.lock()
        if smoothedRevision != current { smoothedInk = InkSmoothing.smoothed(raw); smoothedRevision = current }
        let ink = smoothedInk
        smoothingLock.unlock()
        guard !ink.strokes.isEmpty, ink.bounds.intersects(rect) else { return }
        c.setShouldAntialias(true)
        c.setAllowsAntialiasing(true)
        c.interpolationQuality = .high
        let scale = max(1, min(40, hypot(c.ctm.a, c.ctm.b)))
        let bucket = Int(scale.rounded())
        InkDiagnostics.logOnce(scale: bucket, "ink tile scale=\(scale) rect=\(InkDiagnostics.box(rect))")
        ink.paperImage(from: rect, scale: scale).draw(in: rect)
    }
}

/// Temporary on-device log (Documents/ink-diagnostics.log) to find where strokes get lost.
enum InkDiagnostics {
    /// The temporary diagnostics file is disabled: formatting stroke statistics and opening a file from the
    /// render/input paths is itself enough to distort latency on large pages.
    private static let enabled = false
    private static let queue = DispatchQueue(label: "studio.nullmini.ink-diagnostics", qos: .utility)
    private static let scaleLock = NSLock()
    private static var loggedScales = Set<Int>()
    static func logOnce(scale: Int, _ line: @autoclosure () -> String) {
        guard enabled else { return }
        scaleLock.lock(); let inserted = loggedScales.insert(scale).inserted; scaleLock.unlock()
        if inserted { log(line()) }
    }
    private static let url = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0].appendingPathComponent("ink-diagnostics.log")
    static func log(_ line: @autoclosure () -> String) {
        guard enabled else { return }
        let date = Date()
        let text = line()
        queue.async { write(text, at: date) }
    }
    private static func write(_ line: String, at date: Date) {
        let text = ISO8601DateFormatter().string(from: date) + " " + line + String(UnicodeScalar(10))
        guard let data = text.data(using: .utf8) else { return }
        if let handle = try? FileHandle(forWritingTo: url) {
            defer { try? handle.close() }
            if (try? handle.seekToEnd()) ?? 0 > 2_000_000 { return }
            try? handle.write(contentsOf: data)
        } else { try? data.write(to: url) }
    }
    static func widths(_ s: PKStroke) -> String {
        let w = s.path.map(\.size.width)
        return String(format: "%.2f-%.2f", w.min() ?? 0, w.max() ?? 0)
    }
    static func times(_ s: PKStroke) -> String { String(format: "%.3f-%.3f", s.path.first?.timeOffset ?? -1, s.path.last?.timeOffset ?? -1) }
    static func box(_ r: CGRect) -> String { String(format: "%.0f,%.0f %.0fx%.0f", r.minX, r.minY, r.width, r.height) }
}

/// Temporary: logs every frame that takes longer than 80 ms, with what the app was doing, to find stutters on the device.
@MainActor final class HangMonitor: NSObject {
    static let shared = HangMonitor()
    private var link: CADisplayLink?
    private var last: CFTimeInterval = 0
    /// Short description of the current screen and activity.
    var context = "start"
    var lastScroll: CFTimeInterval = 0
    func start() {
        #if DEBUG
        guard link == nil else { return }
        let l = CADisplayLink(target: self, selector: #selector(tick(_:))); l.add(to: .main, forMode: .common); link = l
        #endif
    }
    @objc private func tick(_ l: CADisplayLink) {
        defer { last = l.timestamp }
        guard last > 0 else { return }
        let gap = l.timestamp - last
        guard gap > 0.08, UIApplication.shared.applicationState == .active else { return }
        let scrolling = l.timestamp - lastScroll < 0.3 ? " scrolling" : ""
        InkDiagnostics.log(String(format: "hang %.0f ms in %@%@", gap * 1000, context, scrolling))
    }
    /// Times a block on the main thread and logs it when it is slow (Debug builds only).
    static func measure<T>(_ label: String, _ body: () -> T) -> T {
        #if DEBUG
        let start = CACurrentMediaTime(); let result = body()
        let ms = (CACurrentMediaTime() - start) * 1000
        if ms > 16 { InkDiagnostics.log(String(format: "slow %@ %.0f ms", label, ms)) }
        return result
        #else
        return body()
        #endif
    }
}
