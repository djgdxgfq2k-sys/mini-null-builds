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
    /// Fresh-install default (photo 0893): every filter is on.
    static let goodnotesDefault = EraserFilters()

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
        for (strokeIndex, stroke) in drawing.strokes.enumerated() {
            guard filters.includes(stroke), stroke.renderBounds.intersects(reach) else { result.append(stroke); continue }
            switch style {
            case .stroke:
                if touches(stroke, path: path, radius: radius) { changed = true } else { result.append(stroke) }
            case .standard:
                // Goodnotes' segment eraser removes the stretch of the stroke up to the next crossing line.
                let sampled = samples(stroke, path: path, radius: radius)
                guard sampled.hit.contains(true) else { result.append(stroke); continue }
                let crossers = drawing.strokes.enumerated().filter { $0.offset != strokeIndex && $0.element.renderBounds.intersects(stroke.renderBounds) }.map { worldPolyline($0.element) }
                guard let pieces = cut(stroke, sampled: sampled, radius: radius, crossers: crossers) else { result.append(stroke); continue }
                changed = true; result.append(contentsOf: pieces)
            case .precision:
                guard let masked = mask(stroke, path: path, radius: radius) else { result.append(stroke); continue }
                changed = true; if let masked = masked { result.append(masked) }
            }
        }
        return changed ? PKDrawing(strokes: result) : nil
    }

    static func hitsRect(_ rect: CGRect, points: [CGPoint], diameter: CGFloat) -> Bool {
        guard !points.isEmpty, diameter > 0, !rect.isEmpty else { return false }
        let radius = diameter / 2
        let box = rect.insetBy(dx: -radius, dy: -radius)
        let reach = points.reduce(CGRect.null) { $0.union(CGRect(origin: $1, size: .zero)) }
        guard reach.maxX >= box.minX, reach.minX <= box.maxX,
              reach.maxY >= box.minY, reach.minY <= box.maxY else { return false }
        let sweep = ShapeCut(points: points.map(PageShapePoint.init), diameter: diameter).path
        return !sweep.intersection(CGPath(rect: rect, transform: nil), using: .winding).isEmpty
    }

    /// Keep surviving outline fragments as editable page objects. Sample the sweep
    /// between events as well, so a quick eraser pass cannot skip a thin line.
    static func eraseShapes(_ shapes: [PageShape], points: [CGPoint], diameter: CGFloat,
                            style: EraserStyle) -> [PageShape] {
        guard let first = points.first, diameter > 0 else { return shapes }
        let path = points.count == 1 ? [first, first] : points
        let radius = diameter / 2
        let reach = path.reduce(CGRect.null) { $0.union(CGRect(origin: $1, size: .zero)) }
            .insetBy(dx: -radius, dy: -radius)
        return shapes.flatMap { shape -> [PageShape] in
            let box = shape.bounds
            guard box.intersects(reach) else { return [shape] }
            let width = CGFloat(shape.strokeWidth)
            let limit = radius + width / 2
            let contour = shape.renderPoints
            guard contour.count > 1 else { return [shape] }
            let whole = style == .stroke
            if shape.hasArrowhead || shape.arrowTips != nil || shape.erasedAreas != nil ||
                (shape.closed && shape.fillColor != nil && shape.fillOpacity > 0) {
                let cut = ShapeCut(points: points.map(PageShapePoint.init), diameter: diameter)
                return shape.erasing(cut, whole: whole)
            }

            var samples = [contour[0]]
            var original: IndexSet = [0]
            for (a, b) in zip(contour, contour.dropFirst()) {
                let length = hypot(b.x - a.x, b.y - a.y)
                guard length.isFinite else { return [shape] }
                let count = Int(min(16384, max(1, ceil(length / min(1.5, max(0.25, limit))))))
                for step in 1..<count {
                    let t = CGFloat(step) / CGFloat(count)
                    samples.append(CGPoint(x: a.x + t * (b.x - a.x), y: a.y + t * (b.y - a.y)))
                }
                original.insert(samples.count)
                samples.append(b)
            }
            var hit = samples.map { distance($0, toPath: path) <= limit }
            guard hit.contains(true) else { return [shape] }
            if whole { return [] }
            if style == .standard {
                let others = shapes.filter { $0.id != shape.id && box.intersects($0.bounds) }.map(\.renderPoints)
                hit = segmentExtent(hit: hit, world: samples, widest: width, crossers: others, radius: radius)
            }
            var runs: [[CGPoint]] = []
            var run: [CGPoint] = []
            for i in samples.indices {
                if hit[i] {
                    if !run.isEmpty { runs.append(run); run = [] }
                } else if run.isEmpty || original.contains(i) || i == samples.count - 1 || hit[i + 1] {
                    run.append(samples[i])
                }
            }
            if !run.isEmpty { runs.append(run) }
            if shape.closed, runs.count > 1, hit.first == false, hit.last == false {
                var tail = runs.removeLast()
                tail.append(contentsOf: runs[0].dropFirst())
                runs[0] = tail
            }
            return runs.filter { $0.count > 1 }.enumerated().map { index, vertices in
                var piece = shape
                if index > 0 { piece.id = UUID().uuidString }
                piece.kind = .freehand
                piece.connectorAnchors = nil
                piece.detachedVertices = nil
                piece.junctionPolyline = nil
                piece.closed = false
                piece.vertices = vertices.map(PageShapePoint.init)
                return piece
            }
        }
    }

    static func hitOriginalElements(in ink: OriginalInk, existingMask: ErasedOriginalMask, points: [CGPoint], diameter: CGFloat) -> ErasedOriginalMask {
        var next = existingMask
        guard !points.isEmpty, diameter > 0 else { return next }
        let radius = diameter / 2
        let path = points.count == 1 ? [points[0], points[0]] : points
        let reach = path.reduce(CGRect.null) { $0.union(CGRect(origin: $1, size: .zero)) }.insetBy(dx: -radius, dy: -radius)
        let sweep = ShapeCut(points: points.map(PageShapePoint.init), diameter: diameter).path
        for (i, stroke) in ink.strokes.enumerated() where !next.strokeIndices.contains(i) {
            let box = stroke.path.boundingBoxOfPath.insetBy(dx: -stroke.width / 2 - radius, dy: -stroke.width / 2 - radius)
            guard box.intersects(reach) else { continue }
            let stroked = stroke.filled ? stroke.path : stroke.path.copy(strokingWithWidth: max(0.1, stroke.width), lineCap: .round, lineJoin: .round, miterLimit: 2)
            if !stroked.intersection(sweep, using: .winding).isEmpty {
                next.strokeIndices.insert(i)
            }
        }
        for (i, img) in ink.images.enumerated() where !next.imageIndices.contains(i) {
            let rect = CGRect(x: img.center.x - img.size.width / 2, y: img.center.y - img.size.height / 2, width: img.size.width, height: img.size.height)
            let local = img.rotation == 0 ? points : points.map { point -> CGPoint in
                let delta = CGPoint(x: point.x - img.center.x, y: point.y - img.center.y)
                let rotated = delta.applying(CGAffineTransform(rotationAngle: -img.rotation))
                return CGPoint(x: img.center.x + rotated.x, y: img.center.y + rotated.y)
            }
            if hitsRect(rect, points: local, diameter: diameter) {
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
        var points = Array(stroke.path.interpolatedPoints(by: .distance(1.5)))
        if let end = stroke.path.last, points.last?.location != end.location { points.append(end) }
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
    static func cut(_ stroke: PKStroke, path: [CGPoint], radius: CGFloat, crossers: [[CGPoint]]? = nil) -> [PKStroke]? {
        cut(stroke, sampled: samples(stroke, path: path, radius: radius), radius: radius, crossers: crossers)
    }

    private static func cut(_ stroke: PKStroke, sampled: (points: [PKStrokePoint], hit: [Bool]),
                            radius: CGFloat, crossers: [[CGPoint]]?) -> [PKStroke]? {
        let points = sampled.points
        var hit = sampled.hit
        guard hit.contains(true) else { return nil }
        if let crossers { hit = segmentExtent(hit: hit, points: points, stroke: stroke, crossers: crossers, radius: radius) }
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
        let sweep = ShapeCut(points: path.map(PageShapePoint.init), diameter: radius * 2).path
        var inverse = stroke.transform.inverted()
        guard let localSweep = sweep.copy(using: &inverse) else { return nil }
        let base = stroke.mask?.cgPath ?? CGPath(rect: stroke.renderBounds.applying(inverse).insetBy(dx: -2, dy: -2), transform: nil)
        if stroke.mask != nil, base.intersection(localSweep, using: .winding).isEmpty { return nil }
        let remaining = base.subtracting(localSweep, using: .winding)
        guard !remaining.isEmpty else { return .some(nil) }
        return .some(PKStroke(ink: stroke.ink, path: stroke.path, transform: stroke.transform, mask: UIBezierPath(cgPath: remaining), randomSeed: stroke.randomSeed))
    }

    // MARK: Segment extent (standard eraser)

    /// The stroke as a page-space polyline, about 4 pt between points.
    static func worldPolyline(_ stroke: PKStroke) -> [CGPoint] {
        stroke.path.interpolatedPoints(by: .distance(4)).map { $0.location.applying(stroke.transform) }
    }
    private static func cross(_ a: CGPoint, _ b: CGPoint, _ c: CGPoint) -> CGFloat { (b.x - a.x) * (c.y - a.y) - (b.y - a.y) * (c.x - a.x) }
    static func segmentsCross(_ p1: CGPoint, _ p2: CGPoint, _ p3: CGPoint, _ p4: CGPoint) -> Bool {
        let d1 = cross(p3, p4, p1), d2 = cross(p3, p4, p2), d3 = cross(p1, p2, p3), d4 = cross(p1, p2, p4)
        // Half-open sign test: a crossing exactly on a vertex is counted for one of the two segments only.
        return (d1 > 0) != (d2 > 0) && (d3 > 0) != (d4 > 0)
    }
    /// Sample indices `i` where the segment `i - 1 -> i` crosses another stroke or the stroke itself.
    static func crossingIndices(of world: [CGPoint], crossers: [[CGPoint]]) -> Set<Int> {
        var result = Set<Int>()
        guard world.count > 1 else { return result }
        for other in crossers where other.count > 1 {
            let box = other.reduce(CGRect.null) { $0.union(CGRect(origin: $1, size: .zero)) }
            for i in 1 ..< world.count {
                let a = world[i - 1], b = world[i]
                if max(a.x, b.x) < box.minX || min(a.x, b.x) > box.maxX || max(a.y, b.y) < box.minY || min(a.y, b.y) > box.maxY { continue }
                for k in 1 ..< other.count where segmentsCross(a, b, other[k - 1], other[k]) { result.insert(i); break }
            }
        }
        // Self crossings: segments more than about 18 pt of path apart (12 samples of 1.5 pt).
        let gap = 12
        if world.count > gap + 1 {
            // Sweep along the longer axis. Only overlapping intervals can cross.
            let bounds = world.reduce(CGRect.null) { $0.union(CGRect(origin: $1, size: .zero)) }
            let horizontal = bounds.width >= bounds.height
            func axis(_ i: Int) -> CGFloat { horizontal ? world[i].x : world[i].y }
            func lower(_ i: Int) -> CGFloat { min(axis(i - 1), axis(i)) }
            let sorted = (1..<world.count).sorted { lower($0) < lower($1) }
            for (offset, i) in sorted.enumerated() {
                let upper = max(axis(i - 1), axis(i))
                for k in sorted[(offset + 1)...] {
                    if lower(k) > upper { break }
                    if abs(k - i) >= gap && segmentsCross(world[i - 1], world[i], world[k - 1], world[k]) {
                        result.insert(i); result.insert(k)
                    }
                }
            }
        }
        return result
    }
    /// Grows each touched run to the neighbouring crossings. Without a crossing it grows by a limited reach on each
    /// side (about 80-110 pt in total for a pen line, like Goodnotes), so a lone line is never wiped completely.
    static func segmentExtent(hit: [Bool], points: [PKStrokePoint], stroke: PKStroke, crossers: [[CGPoint]], radius: CGFloat) -> [Bool] {
        let world = points.map { $0.location.applying(stroke.transform) }
        let widest = points.map { max($0.size.width, $0.size.height) }.max() ?? 1
        return segmentExtent(hit: hit, world: world, widest: widest, crossers: crossers, radius: radius)
    }
    private static func segmentExtent(hit: [Bool], world: [CGPoint], widest: CGFloat, crossers: [[CGPoint]], radius: CGFloat) -> [Bool] {
        let boundaries = crossingIndices(of: world, crossers: crossers)
        let reach = max(8, Int((28 + 2 * widest + radius) / 1.5))
        var erased = hit
        var i = 0
        while i < hit.count {
            guard hit[i] else { i += 1; continue }
            var j = i
            while j + 1 < hit.count && hit[j + 1] { j += 1 }
            var left = i, steps = 0
            while left > 0 && !boundaries.contains(left) && steps < reach { left -= 1; steps += 1 }
            var right = j; steps = 0
            while right + 1 < hit.count && !boundaries.contains(right + 1) && steps < reach { right += 1; steps += 1 }
            for k in left ... right { erased[k] = true }
            i = right + 1
        }
        return erased
    }
}
