import SwiftUI

struct WorksheetReview: Identifiable {
    struct Field: Identifiable {
        var id: String
        var rect: CGRect
        var label: String
        var payload: [String: Any] {
            ["id": id, "label": label, "bbox": [rect.minX, rect.minY, rect.width, rect.height]]
        }
    }

    var id = UUID()
    let image: UIImage
    let page: NotebookPage
    var fields: [Field] = []
    var figures: [CGRect] = []

    mutating func receive(_ frame: [String: Any]) {
        let data = frame["worksheet"] as? [String: Any]
        fields = (data?["cells"] as? [[String: Any]] ?? []).prefix(128).compactMap { cell in
            guard let id = cell["id"] as? String, let x = cell["x"] as? Double, let y = cell["y"] as? Double,
                  let w = cell["width"] as? Double, let h = cell["height"] as? Double else { return nil }
            let rect = CGRect(x: x, y: y, width: w, height: h).intersection(CGRect(origin: .zero, size: page.size))
            guard !rect.isEmpty else { return nil }
            let labels = ["row_header", "column_header"].compactMap { cell[$0] as? String }.filter { !$0.isEmpty }
            return Field(id: id, rect: rect, label: labels.joined(separator: " · "))
        }
        figures = (frame["regions"] as? [[String: Any]] ?? []).compactMap { region in
            guard region["kind"] as? String == "figure", let box = region["bbox"] as? [Double], box.count == 4 else { return nil }
            return CGRect(x: box[0], y: box[1], width: box[2], height: box[3])
        }
    }

    var overlaps: Bool {
        for i in fields.indices {
            for j in fields.indices where j > i {
                let box = fields[i].rect.intersection(fields[j].rect)
                if box.width > 0.1 && box.height > 0.1 { return true }
            }
        }
        return false
    }
}

struct WorksheetReviewView: View {
    @State var review: WorksheetReview
    let submit: (WorksheetReview) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var selected: String?
    @State private var original: CGRect?
    var body: some View {
        NavigationStack {
            VStack {
                Text("Blau markiert Antwortfelder, Orange Abbildungen. Feld verschieben oder unten rechts vergrößern.").font(.caption)
                GeometryReader { geo in
                    let size = review.page.size
                    let zoom = min(geo.size.width / size.width, geo.size.height / size.height)
                    ZStack(alignment: .topLeading) {
                        Image(uiImage: review.image).resizable()
                        ForEach(Array(review.figures.enumerated()), id: \.offset) { _, figure in
                            Rectangle().stroke(.orange, lineWidth: 2)
                                .frame(width: figure.width * zoom, height: figure.height * zoom)
                                .offset(x: figure.minX * zoom, y: figure.minY * zoom).allowsHitTesting(false)
                        }
                        ForEach(review.fields) { field in
                            let box = field.rect
                            Rectangle().fill(.blue.opacity(selected == field.id ? 0.3 : 0.1))
                                .overlay(Rectangle().stroke(.blue, lineWidth: selected == field.id ? 3 : 1))
                                .frame(width: box.width * zoom, height: box.height * zoom)
                                .gesture(edit(field, zoom: zoom, resize: false))
                                .offset(x: box.minX * zoom, y: box.minY * zoom)
                        }
                        if let field = review.fields.first(where: { $0.id == selected }) {
                            Circle().fill(.blue).frame(width: 19, height: 19).padding(7).contentShape(Rectangle())
                                .gesture(edit(field, zoom: zoom, resize: true))
                                .position(x: field.rect.maxX * zoom, y: field.rect.maxY * zoom)
                        }
                    }
                    .frame(width: size.width * zoom, height: size.height * zoom)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
                if let i = review.fields.firstIndex(where: { $0.id == selected }) {
                    HStack {
                        TextField("Aufgabe oder Zelle", text: $review.fields[i].label).textFieldStyle(.roundedBorder)
                        Button("Entfernen", role: .destructive) { review.fields.remove(at: i); selected = nil }
                    }
                }
                if review.overlaps { Text("Überlappende Felder korrigieren.").foregroundStyle(.orange) }
                HStack {
                    Button("Feld hinzufügen") {
                        let size = review.page.size
                        let field = WorksheetReview.Field(id: UUID().uuidString,
                            rect: CGRect(x: 0.3 * size.width, y: size.height / 2, width: size.width * 0.4, height: min(44, size.height / 2)), label: "")
                        review.fields.append(field)
                        selected = field.id
                    }.disabled(review.fields.count >= 128)
                    Spacer()
                    Button("Nur diese Felder lösen") { submit(review); dismiss() }
                        .disabled(review.fields.isEmpty || review.overlaps)
                }
            }
            .padding()
            .navigationTitle("Antwortfelder prüfen")
            .toolbar { Button("Abbrechen") { dismiss() } }
        }
    }

    private func edit(_ field: WorksheetReview.Field, zoom: CGFloat, resize: Bool) -> some Gesture {
        DragGesture(minimumDistance: 0, coordinateSpace: .global).onChanged { value in
            guard zoom > 0, let index = review.fields.firstIndex(where: { $0.id == field.id }) else { return }
            selected = field.id
            let start = original ?? field.rect
            original = start
            let dx = value.translation.width / zoom, dy = value.translation.height / zoom
            let size = review.page.size
            var box = start
            if resize {
                box.size.width = min(size.width - start.minX, max(16, start.width + dx))
                box.size.height = min(size.height - start.minY, max(18, start.height + dy))
            } else {
                box.origin.x = max(0, min(size.width - start.width, start.minX + dx))
                box.origin.y = max(0, min(size.height - start.height, start.minY + dy))
            }
            review.fields[index].rect = box
        }.onEnded { _ in original = nil }
    }
}
