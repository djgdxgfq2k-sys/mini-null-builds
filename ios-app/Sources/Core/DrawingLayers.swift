import SwiftUI
import PencilKit

struct DrawingLayer: Identifiable, Codable, Hashable {
    var id: UUID? = nil
    var name = "Grundebene"
    var visible = true
    var locked = false
}

extension NotebookPage {
    var stackLayers: [DrawingLayer] {
        var seen = Set<UUID?>()
        var list = (layers ?? []).filter { seen.insert($0.id).inserted }
        if !seen.contains(nil) { list.insert(DrawingLayer(), at: 0) }
        return list
    }
    var selectedLayer: DrawingLayer { stackLayers.first { $0.id == activeLayer } ?? stackLayers[0] }
    var canDraw: Bool { selectedLayer.visible && !selectedLayer.locked }
    func layerKey(_ layer: DrawingLayer) -> String {
        layer.id.map { id + "-layer-" + $0.uuidString } ?? id
    }
    var drawingKey: String { selectedLayer.visible ? layerKey(selectedLayer) : id + "-hidden" }
    var extraPages: [NotebookPage] {
        stackLayers.compactMap { layer in
            guard layer.id != nil else { return nil }
            return NotebookPage(id: layerKey(layer), width: width, height: height)
        }
    }
}

struct LayerContents {
    let drawing: PKDrawing
    let shapes: [PageShape]
    let images: [PageImage]
    let texts: [TextBox]
    let directory: URL
    init(_ directory: URL, _ key: String) throws {
        self.directory = directory
        drawing = try DrawingDisk.load(directory, key)
        shapes = try PageShapeDisk.load(directory, key)
        images = try PageImageDisk.load(directory, key)
        let data = try SaveRecovery.read(directory.appendingPathComponent(key + ".texts.json"))
        texts = try data.map { try JSONDecoder().decode([TextBox].self, from: $0) } ?? []
    }
    func paint(_ c: CGContext, color: String?, ink: Bool = true) {
        c.saveGState()
        defer { c.restoreGState() }
        PageImageDisk.draw(images, directory: directory, in: c)
        if ink { VectorInkRenderer.draw(drawing, markersOnly: true, in: c) }
        PageShapeDisk.draw(shapes, in: c)
        if ink { VectorInkRenderer.draw(drawing, markersOnly: false, in: c) }
        for box in texts { box.draw(in: c, paperColor: color) }
    }
}

final class PassiveLayerView: UIView {
    override class var layerClass: AnyClass { SharpTiledLayer.self }
    var contentsToDraw: [LayerContents] = []
    var color: String?
    override func draw(_ rect: CGRect) {
        guard let c = UIGraphicsGetCurrentContext() else { return }
        for layer in contentsToDraw { layer.paint(c, color: color) }
    }
}

struct LayerEditor: View {
    @State var list: [DrawingLayer]
    @State var selected: UUID?
    let save: ([DrawingLayer], UUID?) -> Void
    @Environment(\.dismiss) private var dismiss
    var body: some View {
        NavigationStack {
            List {
                ForEach($list) { $layer in
                    HStack {
                        Button { selected = layer.id } label: {
                            Image(systemName: selected == layer.id ? "checkmark.circle.fill" : "circle")
                        }.accessibilityLabel("Auswählen")
                        TextField("Name", text: $layer.name)
                        Button { layer.visible.toggle() } label: {
                            Image(systemName: layer.visible ? "eye" : "eye.slash")
                        }.accessibilityLabel("Sichtbarkeit")
                        Button { layer.locked.toggle() } label: {
                            Image(systemName: layer.locked ? "lock.fill" : "lock.open")
                        }.accessibilityLabel("Sperre")
                    }.buttonStyle(.borderless)
                }.onMove { list.move(fromOffsets: $0, toOffset: $1) }
                Button("Ebene hinzufügen") {
                    let id = UUID()
                    list.append(DrawingLayer(id: id, name: "Ebene \(list.count + 1)"))
                    selected = id
                }
                Text("Die letzte Ebene liegt oben. Nur die aktive, sichtbare und entsperrte Ebene kann bearbeitet werden.").font(.footnote)
            }
            .environment(\.editMode, .constant(.active))
            .navigationTitle("Ebenen")
            .toolbar { Button("Sichern") { save(list, selected); dismiss() } }
        }
    }
}
