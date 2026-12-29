import CoreImage
import CoreImage.CIFilterBuiltins
import UIKit
import Vision

/// Settings for the scan cleanup that runs on camera/scan imports (stored in UserDefaults).
enum SmartScanSettings {
    enum Mode: String, CaseIterable, Identifiable {
        case auto, document, whiteboard
        var id: String { rawValue }
        var title: String { switch self { case .auto: return "Automatisch"; case .document: return "Arbeitsblatt"; case .whiteboard: return "Tafel → saubere Seite" } }
    }
    enum Background: String, CaseIterable, Identifiable {
        case plain, grid, lines
        var id: String { rawValue }
        var title: String { switch self { case .plain: return "Weiß"; case .grid: return "Kariert"; case .lines: return "Liniert" } }
    }

    static let enabledKey = "nullmini.smartScan.enabled"
    static let modeKey = "nullmini.smartScan.mode"
    static let backgroundKey = "nullmini.smartScan.background"

    static var enabled: Bool { UserDefaults.standard.object(forKey: enabledKey) as? Bool ?? true }
    static var mode: Mode { Mode(rawValue: UserDefaults.standard.string(forKey: modeKey) ?? "") ?? .auto }
    static var background: Background { Background(rawValue: UserDefaults.standard.string(forKey: backgroundKey) ?? "") ?? .plain }
}

/// What the server reports about a cleaned scan (`X-Scan-Meta`).
struct SmartScanMeta: Equatable {
    var width: Int
    var height: Int
    var corners: [CGPoint]          // normalized 0...1 in the original photo (tl, tr, br, bl)
    var mode: String
    var flattened: Bool
    var skewDegrees: Double

    init(width: Int = 0, height: Int = 0, corners: [CGPoint] = [], mode: String = "", flattened: Bool = false, skewDegrees: Double = 0) {
        self.width = width; self.height = height; self.corners = corners; self.mode = mode; self.flattened = flattened; self.skewDegrees = skewDegrees
    }

    init?(header: String) {
        guard let object = try? JSONSerialization.jsonObject(with: Data(header.utf8)) as? [String: Any] else { return nil }
        func int(_ k: String) -> Int { (object[k] as? NSNumber)?.intValue ?? 0 }
        let corners = (object["corners"] as? [[NSNumber]] ?? []).compactMap { pair -> CGPoint? in
            pair.count == 2 ? CGPoint(x: pair[0].doubleValue, y: pair[1].doubleValue) : nil
        }
        self.init(width: int("width"), height: int("height"), corners: corners, mode: object["mode"] as? String ?? "",
                  flattened: object["flattened"] as? Bool ?? false, skewDegrees: (object["skew_deg"] as? NSNumber)?.doubleValue ?? 0)
    }
}

/// Multipart/form-data body (small helper shared by scan and batch uploads).
struct MultipartBody {
    let boundary: String
    private(set) var data = Data()

    init(boundary: String = "NullMini-\(UUID().uuidString)") { self.boundary = boundary }

    var contentType: String { "multipart/form-data; boundary=\(boundary)" }

    mutating func add(field name: String, value: String) {
        data.append(Data("--\(boundary)\r\nContent-Disposition: form-data; name=\"\(name)\"\r\n\r\n\(value)\r\n".utf8))
    }

    mutating func add(file name: String, filename: String, mime: String, content: Data) {
        data.append(Data("--\(boundary)\r\nContent-Disposition: form-data; name=\"\(name)\"; filename=\"\(filename)\"\r\nContent-Type: \(mime)\r\n\r\n".utf8))
        data.append(content)
        data.append(Data("\r\n".utf8))
    }

    func finished() -> Data { data + Data("--\(boundary)--\r\n".utf8) }

    /// POSTs the body to a companion route with the bearer token. Returns body and HTTP response.
    func post(_ path: String, timeout: TimeInterval = 60, config: CompanionConfig? = nil) async throws -> (Data, HTTPURLResponse) {
        let route: CompanionConfig
        if let config { route = config } else { route = try await CompanionHTTP.routed() }
        guard let url = route.httpURL(path: path) else { throw CompanionHTTP.Failure.noAddress }
        var request = URLRequest(url: url, timeoutInterval: timeout)
        request.httpMethod = "POST"
        request.setValue(contentType, forHTTPHeaderField: "Content-Type")
        route.authorize(&request)
        let (body, response) = try await URLSession.shared.upload(for: request, from: finished())
        guard let http = response as? HTTPURLResponse else { throw CompanionHTTP.Failure.badResponse }
        guard (200..<300).contains(http.statusCode) else { throw CompanionHTTP.Failure.status(http.statusCode, String(decoding: body, as: UTF8.self)) }
        return (body, http)
    }
}

/// Cleans classroom photos: server pipeline first (perspective, shadows, whiteboard → clean page), on-device
/// fallback (Vision rectangle + Core Image perspective and illumination) when the server is unreachable.
enum SmartScanService {
    struct Result {
        var image: UIImage
        var meta: SmartScanMeta
        var onDevice: Bool
    }

    static func clean(_ image: UIImage, mode: SmartScanSettings.Mode = SmartScanSettings.mode,
                      background: SmartScanSettings.Background = SmartScanSettings.background) async -> Result {
        if let server = try? await cleanOnServer(image, mode: mode, background: background) { return server }
        let local = await Task.detached(priority: .userInitiated) { OnDeviceScanCleaner.clean(image) }.value
        return Result(image: local ?? image, meta: SmartScanMeta(mode: "on_device", flattened: local != nil), onDevice: true)
    }

    /// Cleans every image, keeping the order; never throws (falls back to the original image).
    static func cleanAll(_ images: [UIImage]) async -> [UIImage] {
        var out: [UIImage] = []
        for image in images { out.append(await clean(image).image) }
        return out
    }

    static func cleanOnServer(_ image: UIImage, mode: SmartScanSettings.Mode, background: SmartScanSettings.Background) async throws -> Result {
        let jpeg = await Task.detached(priority: .userInitiated) { () -> Data? in
            let longest = max(image.size.width, image.size.height) * image.scale
            let scale = longest > 3200 ? 3200 / longest : 1
            let size = CGSize(width: image.size.width * image.scale * scale, height: image.size.height * image.scale * scale)
            let format = UIGraphicsImageRendererFormat(); format.scale = 1; format.opaque = true
            return UIGraphicsImageRenderer(size: size, format: format).image { _ in image.draw(in: CGRect(origin: .zero, size: size)) }
                .jpegData(compressionQuality: 0.88)
        }.value
        guard let jpeg else { throw CompanionHTTP.Failure.badResponse }
        var body = MultipartBody()
        body.add(field: "mode", value: mode.rawValue)
        body.add(field: "background", value: background.rawValue)
        body.add(field: "format", value: "jpeg")
        body.add(file: "image", filename: "scan.jpg", mime: "image/jpeg", content: jpeg)
        let (data, response) = try await body.post("/companion/scan/clean", timeout: 45)
        guard let cleaned = UIImage(data: data) else { throw CompanionHTTP.Failure.badResponse }
        let meta = (response.value(forHTTPHeaderField: "X-Scan-Meta")).flatMap(SmartScanMeta.init(header:)) ?? SmartScanMeta()
        return Result(image: cleaned, meta: meta, onDevice: false)
    }
}

/// Offline fallback: largest rectangle (Vision) → perspective correction, then divide by a blurred copy to flatten
/// shadows and uneven classroom light, then boost contrast.
enum OnDeviceScanCleaner {
    static func clean(_ image: UIImage) -> UIImage? {
        guard let cg = image.cgImage else { return nil }
        var ci = CIImage(cgImage: cg).oriented(cgOrientation(image.imageOrientation))
        if let quad = detectRectangle(ci) {
            let f = CIFilter.perspectiveCorrection()
            f.inputImage = ci
            f.topLeft = quad.topLeft; f.topRight = quad.topRight; f.bottomLeft = quad.bottomLeft; f.bottomRight = quad.bottomRight
            if let out = f.outputImage { ci = out }
        }
        ci = flattenLighting(ci)
        let context = CIContext()
        guard let out = context.createCGImage(ci, from: ci.extent) else { return nil }
        return UIImage(cgImage: out)
    }

    struct Quad { var topLeft, topRight, bottomLeft, bottomRight: CGPoint }

    static func detectRectangle(_ image: CIImage) -> Quad? {
        let request = VNDetectRectanglesRequest()
        request.minimumAspectRatio = 0.3
        request.maximumAspectRatio = 1.0
        request.minimumSize = 0.35
        request.minimumConfidence = 0.6
        request.maximumObservations = 1
        try? VNImageRequestHandler(ciImage: image, options: [:]).perform([request])
        guard let r = request.results?.first else { return nil }
        let w = image.extent.width, h = image.extent.height
        func p(_ n: CGPoint) -> CGPoint { CGPoint(x: image.extent.minX + n.x * w, y: image.extent.minY + n.y * h) }
        return Quad(topLeft: p(r.topLeft), topRight: p(r.topRight), bottomLeft: p(r.bottomLeft), bottomRight: p(r.bottomRight))
    }

    static func flattenLighting(_ image: CIImage) -> CIImage {
        let radius = max(image.extent.width, image.extent.height) / 40
        let blur = CIFilter.gaussianBlur()
        blur.inputImage = image.clampedToExtent(); blur.radius = Float(radius)
        guard let background = blur.outputImage?.cropped(to: image.extent) else { return image }
        // Divide blend = background / input (Photoshop "Divide"): photo / blurred light = flat page.
        let divide = CIFilter.divideBlendMode()
        divide.inputImage = background; divide.backgroundImage = image
        guard let flat = divide.outputImage else { return image }
        let controls = CIFilter.colorControls()
        controls.inputImage = flat; controls.contrast = 1.35; controls.brightness = 0.02; controls.saturation = 1.05
        return controls.outputImage ?? flat
    }
}

private func cgOrientation(_ orientation: UIImage.Orientation) -> CGImagePropertyOrientation {
    switch orientation {
    case .up: return .up
    case .upMirrored: return .upMirrored
    case .down: return .down
    case .downMirrored: return .downMirrored
    case .left: return .left
    case .leftMirrored: return .leftMirrored
    case .right: return .right
    case .rightMirrored: return .rightMirrored
    @unknown default: return .up
    }
}
