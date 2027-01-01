import PencilKit
import SwiftUI

/// Reuse the writing engine for the nib, simulated pressure, pattern and stabilization.
enum PenPreviewInk {
    static func strokes(_ settings: ToolSettings) -> [PKStroke] {
        var sample = settings
        sample.width = min(10, max(5.5, 5 + settings.width * 1.15))
        if UIColor(hex: sample.color).isVeryDark { sample.color = "#FFFFFF" }
        var points: [InkSample] = []
        for i in 0...96 {
            let t = CGFloat(i) / 96
            let x = 7 + 186 * t
            let y = 31 + 23 * sin(2 * CGFloat.pi * pow(t, 0.83))
            let force = 0.48 + 0.38 * sin(2 * CGFloat.pi * t + 0.55)
            points.append(InkSample(point: CGPoint(x: x, y: y), time: Double(i) / 160,
                                    force: force, azimuth: 0.55, roll: t * .pi))
        }
        return InkBuilder.renderedStrokes(points, settings: sample, creationDate: Date(timeIntervalSince1970: 0), seed: 8)
    }
}

struct PenTipPreview: View {
    let settings: ToolSettings
    @Environment(\.displayScale) private var scale

    var body: some View {
        let drawing = PKDrawing(strokes: PenPreviewInk.strokes(settings))
        let region = CGRect(x: 0, y: 0, width: 200, height: 63)
        // The menu already substitutes white ink for black. Avoid a second
        // dynamic color inversion when the app is in dark mode.
        var preview = UIImage()
        UITraitCollection(userInterfaceStyle: .light).performAsCurrent {
            preview = drawing.image(from: region, scale: scale)
        }
        return Image(uiImage: preview)
            .resizable().accessibilityLabel("Strichvorschau, \(settings.penStyle.rawValue)")
    }
}
