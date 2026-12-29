import PDFKit
import PencilKit
import UIKit

/// Builds the request for the server's editable .goodnotes export: every PKStroke (the user's and the AI's) goes out
/// as a vector (points with the stroke transform applied, colour, mean width, ink type), so Goodnotes gets real pen
/// strokes that stay selectable, movable and erasable. Goodnotes strokes have one width: pressure variation is
/// flattened to the mean point width.
enum GoodnotesInkExport {
    enum Failure: LocalizedError {
        case empty
        var errorDescription: String? { "Keine Seiten zum Exportieren." }
    }

    /// Server page template for a notebook paper name.
    static func template(for paper: String) -> String {
        let p = paper.lowercased()
        if p.contains("grid") || p.contains("kar") { return "grid" }
        if p.contains("dot") || p.contains("punkt") { return "dotted" }
        if p.contains("line") || p.contains("lin") { return "lined" }
        return "blank"
    }

    /// `#RRGGBB` plus alpha (0…1), sRGB, clamped (wide-gamut colours are clipped).
    static func hex(_ color: UIColor) -> (hex: String, alpha: Double) {
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 1
        if !color.getRed(&r, green: &g, blue: &b, alpha: &a) {
            var white: CGFloat = 0
            if color.getWhite(&white, alpha: &a) { r = white; g = white; b = white }
        }
        func byte(_ v: CGFloat) -> Int { Int((min(max(v, 0), 1) * 255).rounded()) }
        return (String(format: "#%02X%02X%02X", byte(r), byte(g), byte(b)), Double(min(max(a, 0), 1)))
    }

    /// One stroke as the server expects it, or nil for an empty path.
    static func stroke(_ stroke: PKStroke) -> [String: Any]? {
        // PKStrokePath elements are spline control points; sample the rendered curve instead.
        let samples = Array(stroke.path.interpolatedPoints(by: .distance(1.5)))
        let points = samples.map { $0.location.applying(stroke.transform) }
        guard !points.isEmpty else { return nil }
        let widths = samples.map { Double($0.size.width) }
        let scale = Double(hypot(stroke.transform.a, stroke.transform.c))
        let width = (widths.reduce(0, +) / Double(max(widths.count, 1))) * (scale > 0 ? scale : 1)
        let color = hex(stroke.ink.color)
        return ["ink": stroke.ink.inkType.rawValue, "color": color.hex, "opacity": color.alpha,
                "width": max(width, 0.3),
                "points": points.map { [Double($0.x), Double($0.y)] }]
    }

    /// A single PDF page as its own small document (keeps the upload small for long PDFs).
    static func singlePagePDF(url: URL, index: Int) -> Data? {
        guard let document = PDFDocument(url: url), let page = document.page(at: index) else { return nil }
        let out = PDFDocument()
        out.insert((page.copy() as? PDFPage) ?? page, at: 0)
        return out.dataRepresentation()
    }

    static func payload(pages: [NotebookPage], directory: URL, title: String) throws -> [String: Any] {
        guard !pages.isEmpty else { throw Failure.empty }
        var out: [[String: Any]] = []
        for page in pages {
            let drawing = try DrawingDisk.load(directory, page.id)
            var entry: [String: Any] = ["width": page.width, "height": page.height, "template": template(for: page.paper),
                                        "strokes": drawing.strokes.compactMap(stroke)]
            if let name = page.pdf, let data = singlePagePDF(url: directory.appendingPathComponent(name), index: page.pdfPage) {
                entry["template"] = "pdf"; entry["pdf_base64"] = data.base64EncodedString(); entry["pdf_page_index"] = 0
            }
            out.append(entry)
        }
        return ["title": title, "pages": out]
    }

    static func fileName(_ title: String) -> String {
        let clean = title.components(separatedBy: CharacterSet(charactersIn: "/\\:*?\"<>|")).joined(separator: "_")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return (clean.isEmpty ? "Notizbuch" : String(clean.prefix(80))) + ".goodnotes"
    }
}

extension CompanionHTTP {
    /// Like `request`, but returns the raw body (file downloads such as the .goodnotes export).
    static func download(_ path: String, method: String = "POST", json: Any? = nil, timeout: TimeInterval = 60,
                         config: CompanionConfig? = nil) async throws -> Data {
        let route: CompanionConfig
        if let config { route = config } else { route = try await routed() }
        guard let url = route.httpURL(path: path) else { throw Failure.noAddress }
        var request = URLRequest(url: url, timeoutInterval: timeout)
        request.httpMethod = method
        route.authorize(&request)
        if let json {
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.httpBody = try JSONSerialization.data(withJSONObject: json)
        }
        let (data, response) = try await URLSession.shared.data(for: request)
        guard let http = response as? HTTPURLResponse else { throw Failure.badResponse }
        guard (200..<300).contains(http.statusCode) else {
            let detail = ((try? JSONSerialization.jsonObject(with: data)) as? [String: Any])?["detail"] as? String
            throw Failure.status(http.statusCode, detail ?? String(decoding: data.prefix(300), as: UTF8.self))
        }
        return data
    }
}
