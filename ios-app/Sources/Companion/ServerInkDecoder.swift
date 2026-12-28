import Foundation
import PencilKit
import UIKit

/// One point of a server stroke: `[x, y, t, force, width]` in page points (y down); `t` is seconds since stroke start.
struct ServerInkPoint: Equatable {
    var x: Double, y: Double, t: Double, force: Double, width: Double
}

struct ServerInkStroke: Equatable {
    var id: Int
    /// "pen" or "marker".
    var ink: String
    var colorHex: String?
    var opacity: Double
    var points: [ServerInkPoint]
}

/// One `ink_strokes` frame (a word, a formula part, an annotation) as sent by `/ws/ink`.
struct ServerInkFrame: Equatable {
    var seq: Int
    var jobID: String
    var groupID: String
    var pageIndex: Int
    var pageSize: CGSize
    var colorHex: String
    var startsUndoGroup: Bool
    var unit: String
    var delayMs: Int
    var replay: Bool
    var strokes: [ServerInkStroke]
}

/// JSON stroke frames -> `[PKStroke]` in page coordinates, ready for `CanvasCommands.appendStreaming`.
/// The strokes are ordinary pen strokes: selectable, movable and erasable like Apple Pencil ink.
enum ServerInkDecoder {
    static let defaultColorHex = "#1A1A1A"
    static let markerAlpha: CGFloat = 0.35

    /// Parses one `ink_strokes` frame. Returns nil for any other frame type or when nothing usable is inside.
    static func parse(_ json: [String: Any]) -> ServerInkFrame? {
        guard json["type"] as? String == "ink_strokes", let raw = json["strokes"] as? [[String: Any]] else { return nil }
        func double(_ any: Any?) -> Double? { (any as? NSNumber)?.doubleValue }
        let size = (json["page_size"] as? [Any]).flatMap { a -> CGSize? in
            guard a.count == 2, let w = double(a[0]), let h = double(a[1]), w > 0, h > 0 else { return nil }
            return CGSize(width: w, height: h)
        } ?? .zero
        var strokes: [ServerInkStroke] = []
        for (index, item) in raw.enumerated() {
            guard let pts = item["pts"] as? [[Any]] else { continue }
            let points: [ServerInkPoint] = pts.compactMap { p in
                guard p.count >= 5, let x = double(p[0]), let y = double(p[1]), let t = double(p[2]),
                      let f = double(p[3]), let w = double(p[4]), x.isFinite, y.isFinite, t.isFinite, f.isFinite, w.isFinite else { return nil }
                return ServerInkPoint(x: x, y: y, t: t, force: f, width: w)
            }
            guard points.count >= 2 else { continue }
            strokes.append(ServerInkStroke(id: (item["id"] as? NSNumber)?.intValue ?? index,
                                           ink: item["ink"] as? String ?? "pen",
                                           colorHex: item["color"] as? String,
                                           opacity: double(item["opacity"]) ?? 1,
                                           points: points))
        }
        guard !strokes.isEmpty else { return nil }
        return ServerInkFrame(seq: (json["seq"] as? NSNumber)?.intValue ?? 0,
                              jobID: json["job_id"] as? String ?? "",
                              groupID: json["group_id"] as? String ?? "",
                              pageIndex: (json["page_index"] as? NSNumber)?.intValue ?? 0,
                              pageSize: size,
                              colorHex: json["color"] as? String ?? defaultColorHex,
                              startsUndoGroup: json["starts_undo_group"] as? Bool ?? false,
                              unit: json["unit"] as? String ?? "",
                              delayMs: (json["delay_ms"] as? NSNumber)?.intValue ?? 0,
                              replay: json["replay"] as? Bool ?? false,
                              strokes: strokes)
    }

    /// The server works in the page as displayed (`NotebookPage.size`, the rendered image is rotated), but a
    /// rotated page's `PKDrawing` lives in the unrotated `nativeSize` space (`CanvasSurface.updatePage` rotates
    /// the whole document view). This maps displayed page points back to drawing points (inverse of
    /// `NotebookPage.applyRotation`).
    static func displayToNative(quarterTurns: Int, nativeSize: CGSize) -> CGAffineTransform {
        let w = nativeSize.width, h = nativeSize.height
        switch ((quarterTurns % 4) + 4) % 4 {
        case 1: return CGAffineTransform(a: 0, b: -1, c: 1, d: 0, tx: 0, ty: h)
        case 2: return CGAffineTransform(a: -1, b: 0, c: 0, d: -1, tx: w, ty: h)
        case 3: return CGAffineTransform(a: 0, b: 1, c: -1, d: 0, tx: w, ty: 0)
        default: return .identity
        }
    }

    /// Builds PencilKit strokes. `targetPageSize` (the displayed `NotebookPage.size`) rescales when the page has a
    /// different size than the one the server was told about; pass nil to keep coordinates as sent. `pageTransform`
    /// then maps displayed points into the drawing's space (see `displayToNative`).
    static func strokes(from frame: ServerInkFrame, targetPageSize: CGSize? = nil, pageTransform: CGAffineTransform = .identity,
                        creationDate: Date = Date()) -> [PKStroke] {
        var sx: CGFloat = 1, sy: CGFloat = 1
        if let target = targetPageSize, target.width > 0, target.height > 0, frame.pageSize.width > 0, frame.pageSize.height > 0 {
            let rx = target.width / frame.pageSize.width, ry = target.height / frame.pageSize.height
            if abs(rx - 1) > 0.01 || abs(ry - 1) > 0.01 { sx = rx; sy = ry }
        }
        return frame.strokes.compactMap { stroke -> PKStroke? in
            guard stroke.points.count >= 2 else { return nil }
            let isMarker = stroke.ink == "marker"
            let base = UIColor(hex: stroke.colorHex ?? frame.colorHex)
            let color = isMarker ? base.withAlphaComponent(stroke.opacity < 1 ? CGFloat(stroke.opacity) : markerAlpha) : base
            let ink = PKInk(isMarker ? .marker : .pen, color: color)
            var lastTime = 0.0
            let controls = stroke.points.map { p -> PKStrokePoint in
                lastTime = max(lastTime, p.t)             // PencilKit needs non-decreasing time offsets
                let width = max(InkBuilder.minimumWidth(ink.inkType), CGFloat(p.width) * (sx + sy) / 2)
                return PKStrokePoint(location: CGPoint(x: CGFloat(p.x) * sx, y: CGFloat(p.y) * sy).applying(pageTransform), timeOffset: lastTime,
                                     size: CGSize(width: width, height: width), opacity: 1,
                                     force: CGFloat(min(max(p.force, 0), 1)), azimuth: 0, altitude: .pi / 2)
            }
            return PKStroke(ink: ink, path: PKStrokePath(controlPoints: controls, creationDate: creationDate),
                            randomSeed: UInt32(truncatingIfNeeded: stroke.id))
        }
    }
}
