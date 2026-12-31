import SwiftUI
import PDFKit
import PencilKit

/// Page previews for the library, the page sidebar and popovers. Rendering reads PDFs, ink and
/// sometimes the original archive, so it never runs on the main thread: previews are drawn on a small
/// background queue and kept in memory and on disk until the page or its ink changes.
enum NotebookThumbnail {
    private final class Cancellation: @unchecked Sendable {
        private let lock = NSLock()
        private var cancelled = false
        func cancel() { lock.lock(); cancelled = true; lock.unlock() }
        var isCancelled: Bool { lock.lock(); defer { lock.unlock() }; return cancelled }
    }
    private static let memory: NSCache<NSString, UIImage> = { let c = NSCache<NSString, UIImage>(); c.countLimit = 400; c.totalCostLimit = 64 * 1024 * 1024; return c }()
    /// Presentation renders are large; they live in this tiny cache so they cannot evict library thumbnails or fill the disk cache.
    private static let largeMemory: NSCache<NSString, UIImage> = { let c = NSCache<NSString, UIImage>(); c.countLimit = 3; return c }()
    private static let queue: OperationQueue = { let q = OperationQueue(); q.maxConcurrentOperationCount = 2; q.qualityOfService = .userInitiated; return q }()
    private static let pdfLock = NSLock()
    private static let folder: URL = {
        let url = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0].appendingPathComponent("Thumbnails", isDirectory: true)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }()

    /// Stable key: page metadata plus when its ink and text boxes last changed.
    static func key(page: NotebookPage, directory: URL, width: CGFloat) -> String {
        var hash: UInt64 = 0xcbf29ce484222325
        func mix<S: Sequence>(_ bytes: S) where S.Element == UInt8 { for b in bytes { hash = (hash ^ UInt64(b)) &* 0x100000001b3 } }
        let encoder = JSONEncoder(); encoder.outputFormatting = .sortedKeys
        if let meta = try? encoder.encode(page) { mix(meta) }
        mix(directory.standardizedFileURL.path.utf8)
        // Restoring a notebook swaps the directory. Sidecars may keep their
        // timestamps even though a referenced PDF or image has changed.
        if let number = try? FileManager.default.attributesOfItem(atPath: directory.path)[.systemFileNumber] as? NSNumber {
            mix(number.stringValue.utf8)
        }
        for subpage in page.extraPages {
            for suffix in [".drawing", ".texts.json", ".images.json", ".shapes.json"] {
                if let date = try? directory.appendingPathComponent(subpage.id + suffix).resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate { mix(String(date.timeIntervalSince1970).utf8) }
            }
        }
        for name in [page.id + ".drawing", page.id + ".texts.json", page.id + ".images.json", page.id + ".shapes.json", page.id + ".erased-original.json"] {
            if let date = try? directory.appendingPathComponent(name).resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate { mix(String(date.timeIntervalSince1970).utf8) }
        }
        return "\(page.id)-\(Int(width))-\(String(hash, radix: 16))"
    }

    static func cached(_ key: String) -> UIImage? { memory.object(forKey: key as NSString) }

    /// The picture a library preview showed last, found without reading the disk. A preview that is
    /// rebuilt (folder push, list to grid) starts with it instead of flashing white, and the opening
    /// cover grows from it.
    private static let shown: NSCache<NSString, UIImage> = { let c = NSCache<NSString, UIImage>(); c.countLimit = 300; c.totalCostLimit = 48 * 1024 * 1024; return c }()
    private static func slot(_ page: NotebookPage, _ directory: URL, _ cover: Bool) -> NSString {
        "\(directory.standardizedFileURL.path)/\(page.id)/\(cover)" as NSString
    }
    static func lastShown(page: NotebookPage, directory: URL, cover: Bool) -> UIImage? {
        shown.object(forKey: slot(page, directory, cover))
    }
    static func remember(_ image: UIImage, page: NotebookPage, directory: URL, cover: Bool) {
        let cost: Int = Int(image.size.width * image.size.height * image.scale * image.scale * 4)
        shown.setObject(image, forKey: slot(page, directory, cover), cost: cost)
    }

    static func image(page: NotebookPage, directory: URL, width: CGFloat = 160, shared: Bool = true) async -> UIImage? {
        let cancellation = Cancellation()
        return await withTaskCancellationHandler(operation: {
            await withCheckedContinuation { (continuation: CheckedContinuation<UIImage?, Never>) in
                queue.addOperation {
                    guard !cancellation.isCancelled else { continuation.resume(returning: nil); return }
                    let key = key(page: page, directory: directory, width: width)
                    if !shared {
                        if let hit = largeMemory.object(forKey: key as NSString) { continuation.resume(returning: hit); return }
                        let image = try? render(page: page, directory: directory, width: width)
                        if let image { largeMemory.setObject(image, forKey: key as NSString) }
                        continuation.resume(returning: image); return
                    }
                    if let hit = memory.object(forKey: key as NSString) { continuation.resume(returning: hit); return }
                    let file = folder.appendingPathComponent(key + ".jpg")
                    if let data = try? Data(contentsOf: file), let stored = UIImage(data: data, scale: 2) {
                        memory.setObject(stored, forKey: key as NSString, cost: Int(stored.size.width * stored.size.height * stored.scale * stored.scale * 4)); continuation.resume(returning: stored); return
                    }
                    let image = try? render(page: page, directory: directory, width: width)
                    if let image {
                        memory.setObject(image, forKey: key as NSString, cost: Int(image.size.width * image.size.height * image.scale * image.scale * 4))
                        if let jpeg = image.jpegData(compressionQuality: 0.85) { try? jpeg.write(to: file, options: .atomic) }
                    }
                    continuation.resume(returning: image)
                }
            }
        }, onCancel: { cancellation.cancel() })
    }

    static func render(page: NotebookPage, directory: URL, width: CGFloat = 160, includeEditableInk: Bool = true) throws -> UIImage {
        let bounds = CGRect(origin: .zero, size: page.nativeSize)
        let rawInk = try NotebookArchive.originalInk(page: page, directory: directory)
        let ink = rawInk.applying(mask: ErasedOriginalDisk.load(directory, page.id))
        let layers = try page.layers.map { _ in
            try page.stackLayers.filter(\.visible).map { try LayerContents(directory, page.layerKey($0)) }
        }
        let pageImages = (try? PageImageDisk.load(directory, page.id)) ?? []
        let pageShapes = (try? PageShapeDisk.load(directory, page.id)) ?? []
        let drawing = includeEditableInk && layers == nil ? (try DrawingDisk.load(directory, page.id)) : PKDrawing()
        let textURL = directory.appendingPathComponent(page.id + ".texts.json")
        let texts = FileManager.default.fileExists(atPath: textURL.path) ? try JSONDecoder().decode([TextBox].self, from: Data(contentsOf: textURL)) : []
        let format = UIGraphicsImageRendererFormat(); format.scale = 2; format.opaque = true
        let scale = width / page.size.width
        let hasMarkers = drawing.strokes.contains { $0.ink.inkType == .marker }
        let nonMarkerDrawing = hasMarkers ? PKDrawing(strokes: drawing.strokes.filter { $0.ink.inkType != .marker }) : drawing
        let inkImage = nonMarkerDrawing.strokes.isEmpty ? nil : nonMarkerDrawing.paperImage(from: bounds, scale: min(2, 2 * scale))
        return UIGraphicsImageRenderer(size: CGSize(width: width, height: page.size.height * scale), format: format).image { context in
            let c = context.cgContext; c.scaleBy(x: scale, y: scale); page.applyRotation(to: c)
            UIColor(hex: page.paperColor ?? "#FFFFFF").setFill(); c.fill(bounds)
            if let name = page.pdf, let document = PDFDocument(url: directory.appendingPathComponent(name)), let pdf = document.page(at: page.pdfPage) {
                c.saveGState(); c.translateBy(x: 0, y: bounds.height); c.scaleBy(x: 1, y: -1)
                let box = pdf.bounds(for: .cropBox)
                if box.width > 0, box.height > 0 {
                    c.scaleBy(x: bounds.width / box.width, y: bounds.height / box.height); c.translateBy(x: -box.minX, y: -box.minY)
                    pdfLock.lock(); pdf.draw(with: .cropBox, to: c); pdfLock.unlock()
                }
                c.restoreGState()
            } else { PaperView.paint(c, bounds: bounds, paper: page.paper) }
            ink.draw(in: c)
            if let layers {
                for layer in layers { layer.paint(c, color: page.paperColor, ink: includeEditableInk) }
                return
            }
            PageImageDisk.draw(pageImages, directory: directory, in: c)
            if hasMarkers { VectorInkRenderer.draw(drawing, markersOnly: true, in: c) }
            PageShapeDisk.draw(pageShapes, in: c)
            inkImage?.draw(in: bounds)
            for box in texts {
                box.draw(in: c, paperColor: page.paperColor)
            }
        }
    }
}

@MainActor struct NotebookPreview: View {
    let page: NotebookPage
    let directory: URL
    /// Library cards show the notebook's cover when it has one.
    var cover = false
    var revision = 0
    /// Render width in points; presentation mode asks for much more than the 160 pt used by thumbnails.
    var width: CGFloat = 160
    /// False keeps large renders (presentation) out of the shared thumbnail caches.
    var sharedCache = true
    /// Library cover of a multi-page notebook: square spine, rounded fore edge and a few page edges.
    var stacked = false
    /// The page covers the whole proposed area and is clipped to it (a whiteboard's surface).
    var fill = false
    /// What a `fill` surface shows until the preview exists.
    var placeholder = Color.white
    /// No rim and a square spine, for the small notebook badge on a favourite page.
    var bare = false
    private var outline: UnevenRoundedRectangle {
        let spine: CGFloat = bare ? 0 : (stacked ? 1 : 3)
        let edge: CGFloat = stacked ? 9 : 3
        return UnevenRoundedRectangle(topLeadingRadius: spine, bottomLeadingRadius: spine, bottomTrailingRadius: edge, topTrailingRadius: edge)
    }
    private func pageEdge(_ depth: CGFloat) -> some View {
        outline.fill(Color(white: 0.91))
            .overlay { outline.stroke(Color(white: 0.76), lineWidth: 0.5) }
            .padding(.vertical, depth * 0.75)
            .offset(x: depth * 5 / 3)
    }
    @ViewBuilder private var pageEdges: some View {
        if stacked {
            ZStack {
                pageEdge(3)
                pageEdge(2)
                pageEdge(1)
            }
        }
    }
    @ViewBuilder private var surface: some View {
        if fill {
            placeholder.overlay {
                if let current { Image(uiImage: current).resizable().scaledToFill().transition(.opacity) }
            }.clipped()
        } else {
            Rectangle().fill(Color(white: 0.92))
                .aspectRatio(page.size.width / max(page.size.height, 1), contentMode: .fit)
                .overlay {
                    if let current {
                        Image(uiImage: current).resizable().scaledToFit().transition(.opacity)
                    } else {
                        Image(systemName: "doc.text").foregroundStyle(.gray).accessibilityLabel("Vorschau wird geladen")
                    }
                }
        }
    }
    private struct Request: Equatable { let page: NotebookPage; let directory: URL; let cover: Bool; let revision: Int; let width: CGFloat }
    @State private var image: UIImage?
    @State private var displayedKey: String?
    private var previewKey: String { directory.path + "/" + page.id + (cover ? "/cover" : "/page") }
    private var current: UIImage? {
        (displayedKey == previewKey ? image : nil) ?? (sharedCache ? NotebookThumbnail.lastShown(page: page, directory: directory, cover: cover) : nil)
    }
    var body: some View {
        surface.clipShape(outline)
            .overlay { outline.stroke(.gray.opacity(bare ? 0 : 0.5), lineWidth: 1) }
            .background { pageEdges }
            .padding(.trailing, stacked ? 5 : 0)
            .task(id: Request(page: page, directory: directory, cover: cover, revision: revision, width: width)) {
                if cover, let art = await NotebookCover.image(directory) { if !Task.isCancelled { show(art) }; return }
                let rendered = await NotebookThumbnail.image(page: page, directory: directory, width: width, shared: sharedCache)
                if !Task.isCancelled, let rendered { show(rendered) }
            }
    }
    /// Only the first picture fades in; a refresh swaps without flicker.
    private func show(_ picture: UIImage) {
        let first: Bool = current == nil
        if sharedCache { NotebookThumbnail.remember(picture, page: page, directory: directory, cover: cover) }
        withAnimation(first ? LibraryMotion.animation(.easeOut(duration: 0.15)) : nil) { displayedKey = previewKey; image = picture }
    }
}

/// A notebook's cover, shown in the library instead of its first page like Goodnotes does: the original
/// Goodnotes cover for imported notebooks, or a plain cloth cover chosen when a notebook is created.
enum NotebookCover {
    static func invalidateRestoredFiles() { memory.removeAllObjects() }
    static let fileName = "cover.jpg"
    /// Cover colours offered when creating a notebook (Goodnotes' plain covers).
    static let colors = ["#754000", "#57D9F5", "#2E4A7D", "#C0392B", "#2F7D4A", "#1D1B1B", "#E9B949", "#8E5BB5"]
    private static let memory = NSCache<NSURL, UIImage>()
    static func url(_ directory: URL) -> URL { directory.appendingPathComponent(fileName) }
    static func exists(_ directory: URL) -> Bool { FileManager.default.fileExists(atPath: url(directory).path) }
    static func image(_ directory: URL) async -> UIImage? {
        let file = url(directory)
        if let hit = memory.object(forKey: file as NSURL) { return hit }
        return await Task.detached(priority: .userInitiated) {
            guard let data = try? Data(contentsOf: file), let image = UIImage(data: data)?.preparingForDisplay() else { return nil }
            memory.setObject(image, forKey: file as NSURL); return image
        }.value
    }
    /// Solid cloth with the darker elastic band near the right edge.
    static func make(color: String) -> Data? {
        let size = CGSize(width: 386, height: 500)
        let format = UIGraphicsImageRendererFormat(); format.scale = 2; format.opaque = true
        let image = UIGraphicsImageRenderer(size: size, format: format).image { context in
            let base = UIColor(hex: color)
            base.setFill(); context.fill(CGRect(origin: .zero, size: size))
            var h: CGFloat = 0, sat: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
            base.getHue(&h, saturation: &sat, brightness: &b, alpha: &a)
            UIColor(hue: h, saturation: min(1, sat * 1.1), brightness: b * 0.62, alpha: 1).setFill()
            context.fill(CGRect(x: 328, y: 0, width: 19, height: size.height))
        }
        return image.jpegData(compressionQuality: 0.9)
    }
}

/// Renders a library folder thumbnail with customized tint color and SF Symbol badge
/// sourced from `FolderAppearanceStore` (falling back to the item's stored values).
@MainActor struct FolderThumbnailView: View {
    let folderID: String
    let defaultColor: String
    var defaultSymbol: String? = nil
    var overrideColor: String? = nil
    var overrideSymbol: String?? = nil
    @ObservedObject var appearanceStore: FolderAppearanceStore

    init(
        folderID: String,
        defaultColor: String,
        defaultSymbol: String? = nil,
        overrideColor: String? = nil,
        overrideSymbol: String?? = nil,
        appearanceStore: FolderAppearanceStore = .shared
    ) {
        self.folderID = folderID
        self.defaultColor = defaultColor
        self.defaultSymbol = defaultSymbol
        self.overrideColor = overrideColor
        self.overrideSymbol = overrideSymbol
        self.appearanceStore = appearanceStore
    }

    init(item: LibraryItem, appearanceStore: FolderAppearanceStore = .shared) {
        self.init(
            folderID: item.id,
            defaultColor: item.color,
            defaultSymbol: item.symbol,
            appearanceStore: appearanceStore
        )
    }

    var resolvedColor: String {
        overrideColor ?? appearanceStore.effectiveColor(for: folderID, fallback: defaultColor)
    }

    var resolvedSymbol: String? {
        if let overrideSymbol { return overrideSymbol }
        return appearanceStore.effectiveSymbol(for: folderID, fallback: defaultSymbol)
    }

    var body: some View {
        FolderArtwork(color: resolvedColor, symbol: resolvedSymbol)
    }
}

/// Compact list-row folder icon that reflects `FolderAppearanceStore` tint color and SF Symbol badge.
@MainActor struct FolderListIconView: View {
    let folderID: String
    let defaultColor: String
    var defaultSymbol: String? = nil
    @ObservedObject var appearanceStore: FolderAppearanceStore

    init(
        folderID: String,
        defaultColor: String,
        defaultSymbol: String? = nil,
        appearanceStore: FolderAppearanceStore = .shared
    ) {
        self.folderID = folderID
        self.defaultColor = defaultColor
        self.defaultSymbol = defaultSymbol
        self.appearanceStore = appearanceStore
    }

    init(item: LibraryItem, appearanceStore: FolderAppearanceStore = .shared) {
        self.init(
            folderID: item.id,
            defaultColor: item.color,
            defaultSymbol: item.symbol,
            appearanceStore: appearanceStore
        )
    }

    var body: some View {
        let colorHex = appearanceStore.effectiveColor(for: folderID, fallback: defaultColor)
        let symbol = appearanceStore.effectiveSymbol(for: folderID, fallback: defaultSymbol)
        ZStack(alignment: .bottomTrailing) {
            Image(systemName: "folder.fill")
                .font(.system(size: 26))
                .foregroundStyle(Color(hex: colorHex))
            if let symbol, !symbol.hasPrefix("folder-symbols/") {
                Image(systemName: symbol)
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(.white)
                    .padding(3)
                    .background(Color.black.opacity(0.55), in: Circle())
                    .offset(x: 4, y: 3)
            }
        }
    }
}
