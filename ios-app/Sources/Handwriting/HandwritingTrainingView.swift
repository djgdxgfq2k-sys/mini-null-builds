import PencilKit
import SwiftUI
import UIKit

/// "Handschrift-Training" from the "Mehr" menu: feed your own writing to the server and follow the retraining.
@MainActor struct HandwritingTrainingView: View {
    static let title = "Handschrift-Training"
    let pageStrokes: () -> [HandwritingStroke]
    let notebook: String
    let onDone: () -> Void
    @State private var model = HandwritingTrainingModel()
    @State private var writingSheet = false

    init(pageStrokes: @escaping () -> [HandwritingStroke], notebook: String, onDone: @escaping () -> Void) {
        self.pageStrokes = pageStrokes; self.notebook = notebook; self.onDone = onDone
    }

    private var busy: Bool { if case .working = model.phase { return true }; return false }

    var body: some View {
        GoodnotesModalContainer(title: Self.title, showBack: model.phase == .review, onBack: { model.discardLines() }, onDone: onDone) {
            ScrollView {
                VStack(alignment: .leading, spacing: 26) {
                    if model.phase == .review { review } else { sources }
                    if case .working(let label) = model.phase {
                        HStack(spacing: 10) { ProgressView().tint(.white); Text(label) }
                            .font(.system(size: 15)).foregroundStyle(.white).padding(.horizontal, 18)
                    }
                    if let failure = model.failure {
                        Label(failure, systemImage: "exclamationmark.triangle")
                            .font(.system(size: 14)).foregroundStyle(GoodnotesModalTheme.destructiveRed)
                            .fixedSize(horizontal: false, vertical: true).padding(.horizontal, 18)
                    }
                    if model.phase != .review { statusSection }
                }
                .padding(.horizontal, 20).padding(.top, 12).padding(.bottom, 32)
            }
        }
        .task { await model.refresh() }
        .onDisappear { model.stop() }
        .fullScreenCover(isPresented: $writingSheet) {
            HandwritingSheetEditor(model: model) { writingSheet = false }
        }
    }

    private var sources: some View {
        GoodnotesModalSection(footer: "Je mehr eigene Zeilen gespeichert sind, desto näher kommt die geschriebene Antwort deiner Schrift.") {
            row(icon: "doc.text", title: "Kalibrierungsbogen öffnen (2 Seiten)", detail: "Vorgegebene Zeilen nachschreiben") { writingSheet = true }
            GoodnotesCardDivider()
            row(icon: "signature", title: "Aktuelle Seite als meine Handschrift einspeisen", detail: "Erkannte Zeilen prüfen, dann übertragen") {
                let strokes = pageStrokes()
                Task { await model.ingestPage(strokes, notebook: notebook) }
            }
        }
        .disabled(busy || model.status.active)
        .opacity(busy || model.status.active ? 0.5 : 1)
    }

    private func row(icon: String, title: String, detail: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 14) {
                Image(systemName: icon).font(.system(size: 18, weight: .light)).frame(width: 24)
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).font(.system(size: 16)).multilineTextAlignment(.leading)
                    Text(detail).font(.system(size: 13)).foregroundStyle(GoodnotesModalTheme.secondaryText)
                }
                Spacer(minLength: 8)
                Image(systemName: "chevron.right").font(.system(size: 13, weight: .semibold)).foregroundStyle(GoodnotesModalTheme.chevron)
            }
            .foregroundStyle(.white).padding(.horizontal, 18).padding(.vertical, 12).contentShape(Rectangle())
        }
        .buttonStyle(.solidPlain)
    }

    private var statusLines: [String] {
        var lines: [String] = []
        if let note = model.note { lines.append(note) }
        if model.status.active || model.status.state == .failed, !model.status.message.isEmpty { lines.append(model.status.message) }
        if let comparison = model.status.comparison { lines.append(comparison) }
        if !model.status.checkpoint.isEmpty { lines.append("Aktives Modell: \(model.status.checkpoint)") }
        return lines
    }

    private var statusSection: some View {
        GoodnotesModalSection(header: "Training") {
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Text(model.status.title).font(.system(size: 16)).fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 8)
                    if model.status.active {
                        Text("\(Int(model.status.progress * 100)) %").font(.system(size: 15)).monospacedDigit().foregroundStyle(GoodnotesModalTheme.secondaryText)
                    }
                }
                if model.status.active { ProgressView(value: model.status.progress).tint(GoodnotesModalTheme.doneBlue) }
                ForEach(statusLines, id: \.self) { line in
                    Text(line).font(.system(size: 13)).foregroundStyle(GoodnotesModalTheme.secondaryText).fixedSize(horizontal: false, vertical: true)
                }
            }
            .foregroundStyle(.white).frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 18).padding(.vertical, 14)
        }
    }

    private var review: some View {
        VStack(alignment: .leading, spacing: 18) {
            GoodnotesModalSection(header: "Erkannte Zeilen", footer: reviewFooter) {
                ForEach(model.lines) { line in
                    if line.id != model.lines.first?.id { GoodnotesCardDivider() }
                    Button { toggle(line.id) } label: {
                        HStack(spacing: 14) {
                            Image(systemName: line.accepted ? "checkmark.circle.fill" : "circle").font(.system(size: 21))
                                .foregroundStyle(line.accepted ? GoodnotesModalTheme.doneBlue : GoodnotesModalTheme.chevron)
                            lineText(line)
                            Spacer(minLength: 0)
                        }
                        .padding(.horizontal, 18).padding(.vertical, 12).contentShape(Rectangle())
                    }
                    .buttonStyle(.solidPlain)
                    .disabled(line.text.isEmpty)
                    .accessibilityAddTraits(line.accepted ? .isSelected : [])
                }
            }
            Button { Task { await model.confirmLines() } } label: {
                Text(model.acceptedCount == 1 ? "1 Zeile einspeisen & nachtrainieren" : "\(model.acceptedCount) Zeilen einspeisen & nachtrainieren")
                    .font(.system(size: 16, weight: .semibold)).foregroundStyle(.white)
                    .frame(maxWidth: .infinity).frame(height: 50)
                    .background(Theme.libraryAccent, in: Capsule())
            }
            .buttonStyle(.solidPlain)
            .disabled(model.acceptedCount == 0).opacity(model.acceptedCount == 0 ? 0.45 : 1)
        }
    }

    private var reviewFooter: String {
        if model.lines.contains(where: \.assistant) {
            return "Zeilen, die der Assistent geschrieben hat, sind bereits abgewählt. Entferne den Haken auch bei Gekritzel und falsch erkannten Zeilen."
        }
        return "Entferne den Haken bei Gekritzel, falsch erkannten Zeilen und bei Text, den der Assistent geschrieben hat."
    }

    private func lineText(_ line: HandwritingLine) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(line.text.isEmpty ? "Nicht lesbar" : line.text).font(.system(size: 16)).multilineTextAlignment(.leading)
                .foregroundStyle(line.accepted ? .white : GoodnotesModalTheme.secondaryText)
            if line.assistant {
                Text("Vom Assistenten geschrieben").font(.system(size: 13)).foregroundStyle(GoodnotesModalTheme.secondaryText)
            }
        }
    }

    private func toggle(_ id: String) {
        guard let index = model.lines.firstIndex(where: { $0.id == id }) else { return }
        model.lines[index].accepted.toggle()
    }
}

/// Unsent calibration pages, so closing the sheet or the app loses nothing.
enum HandwritingDraftStore {
    private static func file(_ page: Int) -> URL {
        URL.applicationSupportDirectory.appendingPathComponent("handwriting-calibration-\(page).drawing")
    }
    static func load(_ page: Int) -> PKDrawing { (try? Data(contentsOf: file(page))).flatMap { try? PKDrawing(data: $0) } ?? PKDrawing() }
    static func save(_ drawings: [Int: PKDrawing]) {
        try? FileManager.default.createDirectory(at: .applicationSupportDirectory, withIntermediateDirectories: true)
        for (page, drawing) in drawings { try? drawing.dataRepresentation().write(to: file(page), options: .atomic) }
    }
    static func clear(_ pages: [Int]) { for page in pages { try? FileManager.default.removeItem(at: file(page)) } }
}

/// The two guided pages, written with the Pencil at reading size.
@MainActor struct HandwritingSheetEditor: View {
    let model: HandwritingTrainingModel
    let close: () -> Void
    @Environment(\.scenePhase) private var scenePhase
    @State private var template = HandwritingTemplate.offline
    @State private var page = 0
    @State private var drawings: [Int: PKDrawing] = [:]
    @State private var loaded = false

    init(model: HandwritingTrainingModel, close: @escaping () -> Void) { self.model = model; self.close = close }

    private var written: Int { template.pages.reduce(0) { $0 + template.written(in: drawings[$1.id] ?? PKDrawing(), page: $1.id) } }
    private var total: Int { template.pages.reduce(0) { $0 + $1.boxes.count } }

    var body: some View {
        VStack(spacing: 0) {
            header
            GeometryReader { geometry in
                let scale = min(1.5, max(0.5, (geometry.size.width - 32) / template.size.width))
                let size = CGSize(width: template.size.width * scale, height: template.size.height * scale)
                ScrollView(.vertical) {
                    if loaded, let current = template.pages.first(where: { $0.id == page }) {
                        ZStack(alignment: .topLeading) {
                            HandwritingGuides(page: current, scale: scale)
                            HandwritingCanvas(drawing: drawing(for: current.id), pageSize: template.size, scale: scale)
                                .id(current.id)
                        }
                        .frame(width: size.width, height: size.height)
                        .background(.white)
                        .clipShape(RoundedRectangle(cornerRadius: 4))
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 16)
                    }
                }
            }
            footer
        }
        .background(Theme.canvas.ignoresSafeArea())
        .foregroundStyle(.white)
        .task {
            template = await model.template()
            for entry in template.pages where drawings[entry.id] == nil { drawings[entry.id] = HandwritingDraftStore.load(entry.id) }
            page = template.pages.first?.id ?? 0
            loaded = true
        }
        .onChange(of: scenePhase) { _, phase in if phase != .active, loaded { HandwritingDraftStore.save(drawings) } }
    }

    private func drawing(for page: Int) -> Binding<PKDrawing> {
        Binding(get: { drawings[page] ?? PKDrawing() }, set: { drawings[page] = $0 })
    }

    private var header: some View {
        HStack(spacing: 16) {
            Button("Schließen") { if loaded { HandwritingDraftStore.save(drawings) }; close() }
            Spacer()
            Picker("Seite", selection: $page) {
                ForEach(template.pages) { Text("Seite \($0.id + 1)").tag($0.id) }
            }
            .pickerStyle(.segmented).frame(width: 220)
            Spacer()
            Button("Seite leeren") { drawings[page] = PKDrawing() }
                .disabled((drawings[page]?.strokes.isEmpty) ?? true)
        }
        .font(.system(size: 16)).tint(.white)
        .padding(.horizontal, 20).frame(height: 52).background(Color(hex: "#255799").ignoresSafeArea(edges: .top))
    }

    private var footer: some View {
        HStack(spacing: 16) {
            VStack(alignment: .leading, spacing: 2) {
                Text("Schreib jede graue Zeile darunter ab, so wie du sonst schreibst.").font(.system(size: 14))
                Text("\(written) von \(total) Zeilen beschrieben").font(.system(size: 13)).foregroundStyle(GoodnotesModalTheme.secondaryText)
            }
            Spacer(minLength: 8)
            Button(action: send) {
                Text("Einspeisen & Nachtrainieren").font(.system(size: 16, weight: .semibold))
                    .padding(.horizontal, 22).frame(height: 44).background(Theme.libraryAccent, in: Capsule())
            }
            .disabled(written == 0).opacity(written == 0 ? 0.45 : 1)
        }
        .buttonStyle(.solidPlain)
        .padding(.horizontal, 20).padding(.vertical, 12).background(GoodnotesModalTheme.background.ignoresSafeArea(edges: .bottom))
    }

    /// The draft stays on disk until the server has it.
    private func send() {
        HandwritingDraftStore.save(drawings)
        let pages = drawings.mapValues { HandwritingStroke.collect(from: $0) }, ids = Array(drawings.keys), model = model
        close()
        Task { if await model.ingestCalibration(pages) { HandwritingDraftStore.clear(ids) } }
    }
}

/// Baseline, dashed ascender line and the light prompt of every box.
private struct HandwritingGuides: View {
    let page: HandwritingTemplate.Page
    let scale: CGFloat
    var body: some View {
        Canvas { context, _ in
            context.scaleBy(x: scale, y: scale)
            context.draw(Text(page.title).font(.system(size: 13, weight: .semibold)).foregroundColor(Color(hex: "#5B6470")), at: CGPoint(x: 42, y: 48), anchor: .topLeading)
            for box in page.boxes {
                func line(_ y: CGFloat) -> Path { Path { $0.move(to: CGPoint(x: box.rect.minX, y: y)); $0.addLine(to: CGPoint(x: box.rect.maxX, y: y)) } }
                context.stroke(line(box.baseline), with: .color(Color(hex: "#8FB4DE")), lineWidth: 0.8)
                context.stroke(line(box.baseline - box.em), with: .color(Color(hex: "#D5DCE4")), style: StrokeStyle(lineWidth: 0.6, dash: [3, 3]))
                context.draw(Text(box.prompt).font(.system(size: 11)).foregroundColor(Color(hex: "#8A929C")), at: CGPoint(x: box.rect.minX, y: box.rect.minY + 2), anchor: .topLeading)
            }
        }
        .accessibilityElement()
        .accessibilityLabel(page.boxes.map(\.prompt).joined(separator: "\n"))
    }
}

/// A PencilKit canvas that keeps its strokes in page points and is zoomed to the size on screen, so ink stays sharp.
private struct HandwritingCanvas: UIViewRepresentable {
    @Binding var drawing: PKDrawing
    let pageSize: CGSize
    let scale: CGFloat

    func makeCoordinator() -> Coordinator { Coordinator() }
    func makeUIView(context: Context) -> PKCanvasView {
        let view = PKCanvasView()
        view.overrideUserInterfaceStyle = .light
        view.backgroundColor = .clear; view.isOpaque = false
        view.isScrollEnabled = false
        view.contentInsetAdjustmentBehavior = .never
        view.tool = PKInkingTool(.pen, color: .black, width: 1.6)
        view.drawing = drawing
        context.coordinator.changed = { drawing = $0 }
        view.delegate = context.coordinator
        fit(view)
        return view
    }
    func updateUIView(_ view: PKCanvasView, context: Context) {
        context.coordinator.changed = { drawing = $0 }
        if view.drawing.strokes.count != drawing.strokes.count {
            context.coordinator.updating = true
            view.drawing = drawing
            context.coordinator.updating = false
        }
        fit(view)
    }
    private func fit(_ view: PKCanvasView) {
        guard abs(view.zoomScale - scale) > 0.001 || view.contentSize == .zero else { return }
        view.minimumZoomScale = min(scale, 1); view.maximumZoomScale = max(scale, 1)
        view.zoomScale = scale
        view.contentSize = CGSize(width: pageSize.width * scale, height: pageSize.height * scale)
        view.contentOffset = .zero
    }
    final class Coordinator: NSObject, PKCanvasViewDelegate {
        var changed: (PKDrawing) -> Void = { _ in }
        var updating = false
        func canvasViewDrawingDidChange(_ canvasView: PKCanvasView) { if !updating { changed(canvasView.drawing) } }
    }
}
