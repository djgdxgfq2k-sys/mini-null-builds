import CoreGraphics

/// Two identical tracing cards for a fit-width pass and a deep-zoom pass.
/// The guides are paper, so erasing ink leaves a fresh test page.
enum HandwritingTestPage {
    static let paper = "writing-test"

    static func guides(in bounds: CGRect) -> CGPath {
        let path = CGMutablePath()
        guard bounds.width > 0, bounds.height > 0 else { return path }
        let scale = min(bounds.width / 595, bounds.height / 842)
        var transform = CGAffineTransform(translationX: bounds.midX - 297.5 * scale,
                                         y: bounds.midY - 421 * scale).scaledBy(x: scale, y: scale)
        for top in [CGFloat(40), 441] {
            path.addRoundedRect(in: CGRect(x: 32, y: top, width: 531, height: 361), cornerWidth: 12, cornerHeight: 12)
            for row in 0..<2 {
                let y = top + 72 + CGFloat(row) * 65
                path.move(to: CGPoint(x: 64, y: y))
                for i in 0..<16 {
                    let x = 64 + CGFloat(i) * 29
                    path.addCurve(to: CGPoint(x: x + 29, y: y),
                                  control1: CGPoint(x: x + 56, y: y - 53),
                                  control2: CGPoint(x: x - 27, y: y - 53))
                }
            }
            for dy in [CGFloat(188), 236] {
                path.move(to: CGPoint(x: 64, y: top + dy))
                path.addLine(to: CGPoint(x: 528, y: top + dy))
            }
            for row in 0..<2 {
                for i in 0...16 {
                    let x = 64 + CGFloat(i) * 29
                    let y = top + 284 + CGFloat(row) * 36
                    path.addEllipse(in: CGRect(x: x - 3, y: y - 3, width: 6, height: 6))
                }
            }
        }
        return path.copy(using: &transform) ?? path
    }
}
