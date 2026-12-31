import CoreText
import PencilKit
import UIKit
import Vision

/// Searchable text for handwritten ink. Vision works on the ink alone so imported
/// PDF text and typed boxes are never duplicated in the search layer.
struct PDFInkText: Sendable {
    let text: String
    let bounds: CGRect

    static func pageRect(_ box: CGRect, in crop: CGRect) -> CGRect {
        CGRect(x: crop.minX + box.minX * crop.width,
               y: crop.minY + (1 - box.maxY) * crop.height,
               width: box.width * crop.width, height: box.height * crop.height)
    }

    static func recognize(pages: [NotebookPage], directory: URL) async throws -> [String: [Self]] {
        var result: [String: [Self]] = [:]
        for page in pages {
            try Task.checkCancellation()
            let lines = autoreleasepool { recognize(page: page, directory: directory) }
            if !lines.isEmpty { result[page.id] = lines }
        }
        try Task.checkCancellation()
        return result
    }

    private static func recognize(page: NotebookPage, directory: URL) -> [Self] {
        guard let ink = try? DrawingDisk.load(directory, page.id), !ink.strokes.isEmpty else { return [] }
        let crop = ink.bounds.insetBy(dx: -10, dy: -10).intersection(CGRect(origin: .zero, size: page.nativeSize))
        guard !crop.isEmpty, crop.width.isFinite, crop.height.isFinite else { return [] }
        let scale = min(3, 2400 / max(crop.width, crop.height))
        guard let image = ink.image(from: crop, scale: scale).cgImage else { return [] }
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.recognitionLanguages = ["de-DE", "en-US"]
        request.usesLanguageCorrection = true
        do { try VNImageRequestHandler(cgImage: image).perform([request]) }
        catch { return [] }
        return (request.results ?? []).compactMap { observation in
            guard let match = observation.topCandidates(1).first, match.confidence >= 0.4 else { return nil }
            return Self(text: match.string, bounds: pageRect(observation.boundingBox, in: crop))
        }
    }

    @MainActor func embed(in context: CGContext) {
        guard !text.isEmpty, !bounds.isEmpty else { return }
        let font = UIFont.systemFont(ofSize: bounds.height)
        let line = CTLineCreateWithAttributedString(NSAttributedString(string: text, attributes: [.font: font]))
        let width = CGFloat(CTLineGetTypographicBounds(line, nil, nil, nil))
        guard width > 0 else { return }
        let previousMatrix = context.textMatrix
        let previousPosition = context.textPosition
        context.saveGState()
        context.translateBy(x: bounds.minX, y: bounds.maxY)
        context.scaleBy(x: bounds.width / width, y: -bounds.height / font.lineHeight)
        context.textMatrix = .identity
        context.textPosition = CGPoint(x: 0, y: -font.descender)
        context.setTextDrawingMode(.invisible)
        CTLineDraw(line, context)
        context.restoreGState()
        context.textMatrix = previousMatrix
        context.textPosition = previousPosition
    }
}
