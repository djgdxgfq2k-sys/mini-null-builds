import PencilKit
import UIKit

struct EraserFilters: Equatable, Codable {
    var pen = true
    var pencil = true
    var marker = true
    var tape = true
    var text = true
    var shapes = true
    var original = true

    enum CodingKeys: String, CodingKey { case pen, pencil, marker, tape, text, shapes, original }
    init(pen: Bool = true, pencil: Bool = true, marker: Bool = true, tape: Bool = true, text: Bool = true, shapes: Bool = true, original: Bool = true) {
        self.pen = pen; self.pencil = pencil; self.marker = marker; self.tape = tape
        self.text = text; self.shapes = shapes; self.original = original
    }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        pen = try c.decodeIfPresent(Bool.self, forKey: .pen) ?? true
        pencil = try c.decodeIfPresent(Bool.self, forKey: .pencil) ?? true
        marker = try c.decodeIfPresent(Bool.self, forKey: .marker) ?? true
        tape = try c.decodeIfPresent(Bool.self, forKey: .tape) ?? true
        text = try c.decodeIfPresent(Bool.self, forKey: .text) ?? true
        shapes = try c.decodeIfPresent(Bool.self, forKey: .shapes) ?? true
        original = try c.decodeIfPresent(Bool.self, forKey: .original) ?? true
    }

    var allEnabled: Bool { pen && pencil && marker && tape && text && shapes && original }

    func includes(_ ink: PKInk) -> Bool {
        switch ink.inkType { case .pencil: return pencil; case .marker: return marker; default: return pen }
    }
    func includes(_ stroke: PKStroke) -> Bool {
        if TapeInk.isTape(stroke) { return tape }
        return includes(stroke.ink)
    }
}

/// Persisted indices of erased elements from an imported `.goodnotes` original layer.
struct ErasedOriginalMask: Codable, Equatable {
    var strokeIndices: Set<Int> = []
    var imageIndices: Set<Int> = []
    var isEmpty: Bool { strokeIndices.isEmpty && imageIndices.isEmpty }
}

enum ErasedOriginalDisk {
    static func url(_ directory: URL, _ pageID: String) -> URL {
        directory.appendingPathComponent(pageID + ".erased-original.json")
    }
    static func load(_ directory: URL, _ pageID: String) -> ErasedOriginalMask {
        let file = url(directory, pageID)
        guard FileManager.default.fileExists(atPath: file.path),
              let data = try? Data(contentsOf: file),
              let mask = try? JSONDecoder().decode(ErasedOriginalMask.self, from: data) else { return ErasedOriginalMask() }
        return mask
    }
    static func save(_ mask: ErasedOriginalMask, directory: URL, pageID: String) throws {
        let file = url(directory, pageID)
        if mask.isEmpty {
            if FileManager.default.fileExists(atPath: file.path) { try FileManager.default.removeItem(at: file) }
            return
        }
        try JSONEncoder().encode(mask).write(to: file, options: .atomic)
    }
}

extension OriginalInk {
    func applying(mask: ErasedOriginalMask) -> OriginalInk {
        guard !mask.isEmpty else { return self }
        var copy = self
        copy.strokes = strokes.enumerated().compactMap { mask.strokeIndices.contains($0.offset) ? nil : $0.element }
        copy.images = images.enumerated().compactMap { mask.imageIndices.contains($0.offset) ? nil : $0.element }
        return copy
    }
}

/// Goodnotes' three erasers on the editable PencilKit layer plus non-ink elements (text boxes, sticky notes,
/// editable shapes, and imported original-layer elements).
/// - Precision: removes exactly what lies under the eraser circle (masks the stroke).
/// - Standard: cuts the touched piece out of the stroke across its full width and drops leftover crumbs,
///   so no thin slivers or traces stay behind ("Effizientes Löschen ohne Spuren zu hinterlassen").
/// - Stroke: removes every stroke the eraser touches.
enum FilteredEraser {
    /// PencilKit erases natively (and fastest) for unfiltered precision and stroke erasing only when no non-ink erase targets exist.
    static func needsOverlay(_ settings: ToolSettings, hasNonInkContent: Bool = false) -> Bool {
        settings.eraserStyle == .standard || !settings.eraserFilters.allEnabled || hasNonInkContent
    }

    static func erase(_ drawing: PKDrawing, points: [CGPoint], diameter: CGFloat, style: EraserStyle, filters: EraserFilters) -> PKDrawing? {
        guard let first = points.first, diameter > 0 else { return nil }
        let radius = diameter / 2
        let path = points.count == 1 ? [first, first] : points
        let reach = path.reduce(CGRect.null) { $0.union(CGRect(origin: $1, size: .zero)) }.insetBy(dx: -radius, dy: -radius)
        var changed = false
        var result: [PKStroke] = []
        result.reserveCapacity(drawing.strokes.count)
        for stroke in drawing.strokes {
            guard filters.includes(stroke), stroke.renderBounds.intersects(reach) else { result.append(stroke); continue }
            switch style {
            case .stroke:
                if touches(stroke, path: path, radius: radius) { changed = true } else { result.append(stroke) }
            case .standard:
                guard let pieces = cut(stroke, path: path, radius: radius) else { result.append(stroke); continue }
                changed = true; result.append(contentsOf: pieces)
            case .precision:
                guard let masked = mask(stroke, path: path, radius: radius) else { result.append(stroke); continue }
                changed = true; if let masked = masked { result.append(masked) }
            }
        }
        return changed ? PKDrawing(strokes: result) : nil
    }

    static func hitsRect(_ rect: CGRect, points: [CGPoint], diameter: CGFloat) -> Bool {
        guard !points.isEmpty, diameter > 0 else { return false }
        let radius = diameter / 2
        let expanded = rect.insetBy(dx: -radius, dy: -radius)
        for p in points { if expanded.contains(p) { return true } }
        if points.count >= 2 {
            for i in 1..<points.count {
                let mid = CGPoint(x: (points[i - 1].x + points[i].x) / 2, y: (points[i - 1].y + points[i].y) / 2)
                if expanded.contains(mid) { return true }
            }
        }
        return false
    }

    static func hitsShape(_ shape: PageShape, points: [CGPoint], diameter: CGFloat) -> Bool {
        guard !points.isEmpty, diameter > 0 else { return false }
        let radius = diameter / 2
        for p in points { if shape.contains(point: p, tolerance: radius + 2) { return true } }
        return false
    }

    static func hitOriginalElements(in ink: OriginalInk, existingMask: ErasedOriginalMask, points: [CGPoint], diameter: CGFloat) -> ErasedOriginalMask {
        var next = existingMask
        guard !points.isEmpty, diameter > 0 else { return next }
        let radius = diameter / 2
        let path = points.count == 1 ? [points[0], points[0]] : points
        let reach = path.reduce(CGRect.null) { $0.union(CGRect(origin: $1, size: .zero)) }.insetBy(dx: -radius, dy: -radius)
        for (i, stroke) in ink.strokes.enumerated() where !next.strokeIndices.contains(i) {
            let box = stroke.path.boundingBoxOfPath.insetBy(dx: -stroke.width / 2 - radius, dy: -stroke.width / 2 - radius)
            guard box.intersects(reach) else { continue }
            let stroked = stroke.filled ? stroke.path : stroke.path.copy(strokingWithWidth: max(2, stroke.width + diameter), lineCap: .round, lineJoin: .round, miterLimit: 2)
            if points.contains(where: { stroked.contains($0, using: .winding) }) {
                next.strokeIndices.insert(i)
            }
        }
        for (i, img) in ink.images.enumerated() where !next.imageIndices.contains(i) {
            let rect = CGRect(x: img.center.x - img.size.width / 2, y: img.center.y - img.size.height / 2, width: img.size.width, height: img.size.height)
            if hitsRect(rect, points: points, diameter: diameter) {
                next.imageIndices.insert(i)
            }
        }
        return next
    }

    // MARK: Geometry

    private static func distance(_ p: CGPoint, toSegment a: CGPoint, _ b: CGPoint) -> CGFloat {
        let dx = b.x - a.x, dy = b.y - a.y, length = dx * dx + dy * dy
        guard length > 0 else { return hypot(p.x - a.x, p.y - a.y) }
        let t = max(0, min(1, ((p.x - a.x) * dx + (p.y - a.y) * dy) / length))
        return hypot(p.x - (a.x + t * dx), p.y - (a.y + t * dy))
    }
    private static func distance(_ p: CGPoint, toPath path: [CGPoint]) -> CGFloat {
        var best = CGFloat.greatestFiniteMagnitude
        for i in 1 ..< path.count { best = min(best, distance(p, toSegment: path[i - 1], path[i])) }
        return best
    }
    /// Dense samples in stroke space plus whether each lies under the eraser (in page space).
    private static func samples(_ stroke: PKStroke, path: [CGPoint], radius: CGFloat) -> (points: [PKStrokePoint], hit: [Bool]) {
        let points = Array(stroke.path.interpolatedPoints(by: .distance(1.5)))
        let hit = points.map { point -> Bool in
            let world = point.location.applying(stroke.transform)
            let half = max(point.size.width, point.size.height) / 2
            return distance(world, toPath: path) <= radius + half * 0.8
        }
        return (points, hit)
    }
    private static func touches(_ stroke: PKStroke, path: [CGPoint], radius: CGFloat) -> Bool {
        samples(stroke, path: path, radius: radius).hit.contains(true)
    }

    /// Remaining pieces of a stroke after cutting out the touched samples, or nil when untouched.
    static func cut(_ stroke: PKStroke, path: [CGPoint], radius: CGFloat) -> [PKStroke]? {
        let (points, hit) = samples(stroke, path: path, radius: radius)
        guard hit.contains(true) else { return nil }
        var pieces: [PKStroke] = []
        var run: [PKStrokePoint] = []
        func flush() {
            defer { run.removeAll(keepingCapacity: true) }
            guard run.count >= 2 else { return }
            var length: CGFloat = 0
            for i in 1 ..< run.count { length += hypot(run[i].location.x - run[i - 1].location.x, run[i].location.y - run[i - 1].location.y) }
            let width = run.map { $0.size.width }.max() ?? 1
            // Crumbs shorter than the line is thick would read as specks: drop them, leave no traces.
            guard length >= max(2, width * 0.9) else { return }
            let start = run[0].timeOffset
            let shifted = run.map { PKStrokePoint(location: $0.location, timeOffset: $0.timeOffset - start, size: $0.size, opacity: $0.opacity, force: $0.force, azimuth: $0.azimuth, altitude: $0.altitude) }
            let piece = PKStrokePath(controlPoints: shifted, creationDate: stroke.path.creationDate.addingTimeInterval(start))
            pieces.append(PKStroke(ink: stroke.ink, path: piece, transform: stroke.transform, mask: stroke.mask, randomSeed: stroke.randomSeed))
        }
        for (point, erased) in zip(points, hit) { if erased { flush() } else { run.append(point) } }
        flush()
        return pieces
    }

    /// Precision erasing: subtract the swept circle from the stroke's mask. Outer nil = untouched, inner nil = fully erased.
    private static func mask(_ stroke: PKStroke, path: [CGPoint], radius: CGFloat) -> PKStroke?? {
        guard touches(stroke, path: path, radius: radius) else { return nil }
        let line = CGMutablePath(); line.move(to: path[0]); for point in path.dropFirst() { line.addLine(to: point) }
        let sweep = line.copy(strokingWithWidth: radius * 2, lineCap: .round, lineJoin: .round, miterLimit: 1)
        var inverse = stroke.transform.inverted()
        guard let localSweep = sweep.copy(using: &inverse) else { return nil }
        let base = stroke.mask?.cgPath ?? CGPath(rect: stroke.renderBounds.applying(inverse).insetBy(dx: -2, dy: -2), transform: nil)
        let remaining = base.subtracting(localSweep, using: .winding)
        guard !remaining.isEmpty else { return .some(nil) }
        return .some(PKStroke(ink: stroke.ink, path: stroke.path, transform: stroke.transform, mask: UIBezierPath(cgPath: remaining), randomSeed: stroke.randomSeed))
    }
}
