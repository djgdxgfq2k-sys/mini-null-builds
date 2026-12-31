import Foundation

struct WritingRuling {
    let pitch: Double?
    let origin: Double
    let height: Double
    let advance: Double

    init(paper: String, requested: Double, spacing: Double) {
        let grid = ConstructionGuides.spacing(paper)
        let gap: Double? = grid.map { Double($0) } ?? (paper == "wide" ? 25 : (paper == "lined" ? 16 : nil))
        pitch = gap
        origin = grid == nil ? 50 : Double(ConstructionGuides.origin)
        if let gap {
            let rows = max(1, (requested / gap).rounded())
            height = min(gap * rows * 0.86, requested)
            advance = max(rows, ((requested + spacing) / gap).rounded()) * gap
        } else {
            height = requested
            advance = requested + spacing
        }
    }

    func top(margin: Double) -> Double {
        guard let pitch else { return margin }
        return origin + max(0, ceil((margin + height - origin) / pitch)) * pitch - height
    }
}
