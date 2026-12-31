import Photos
import SwiftUI
import UIKit

/// Share sheet for exported files (`[URL]`) or images (`[UIImage]`).
/// Passing `[UIImage]` directly ensures iOS's native Share Sheet offers "Bild sichern" / "X Bilder sichern".
@MainActor struct ShareItemsView: UIViewControllerRepresentable {
    let items: [Any]
    var onComplete: (() -> Void)? = nil

    init(items: [Any], onComplete: (() -> Void)? = nil) {
        self.items = items
        self.onComplete = onComplete
    }

    init(urls: [URL], onComplete: (() -> Void)? = nil) {
        self.items = urls
        self.onComplete = onComplete
    }

    func makeUIViewController(context: Context) -> UIActivityViewController {
        let controller = UIActivityViewController(activityItems: items, applicationActivities: nil)
        controller.completionWithItemsHandler = { _, _, _, _ in onComplete?() }
        return controller
    }

    func updateUIViewController(_ uiViewController: UIActivityViewController, context: Context) {}
}

/// Export options sheet (Goodnotes 1:1 style): circular header controls, 3 format cards
/// with custom vector icons, collapsible options disclosure, clean filename field,
/// compact page range, green toggles, and direct saving to the iOS Fotos app.
/// Used by the notebook share popover, the page sidebar, the library cover menu and library multi-select.
@MainActor struct ExportFlowView: View {
    private enum Palette {
        static let surface = Theme.surface
        static let closeFill = Color(hex: "#2C2C2E")
        static let confirmFill = Color(hex: "#6BB8F7")
        static let cardFill = Color(hex: "#1E2023")
        static let cardBorder = Color(hex: "#45474B")
        static let selectedCardFill = Color(hex: "#232B38")
        static let selectedAccent = Color(hex: "#8CC4F8")
        static let disclosureBlue = Color(hex: "#3DA6FF")
        static let fieldFill = Theme.card
        static let activePill = Color(hex: "#5A5A60")
        static let divider = Theme.divider
        static let labelSecondary = Color(hex: "#8E8E93")
        static let subtitleGray = Color(hex: "#AEAEB2")
        static let toggleGreen = Color(hex: "#30D158")
    }

    private enum PhotosSaveError: LocalizedError {
        case permissionDenied
        case noImages

        var errorDescription: String? {
            switch self {
            case .permissionDenied:
                return "Zugriff auf Fotos verweigert. Bitte in den Einstellungen unter Datenschutz > Fotos erlauben."
            case .noImages:
                return "Bilder konnten nicht erstellt werden."
            }
        }
    }

    private struct NotebookDiskMetrics: Sendable {
        var totalDirectoryBytes: Int64 = 0
        var pageAnnotationBytes: [String: Int64] = [:]
        var pdfFileBytes: [String: Int64] = [:]
        var sharedAssetBytes: Int64 = 0

        nonisolated static func measure(item: LibraryItem, directory: URL) -> NotebookDiskMetrics {
            var metrics = NotebookDiskMetrics()
            let fm = FileManager.default
            guard let urls = try? fm.contentsOfDirectory(
                at: directory,
                includingPropertiesForKeys: [.fileSizeKey, .isRegularFileKey],
                options: [.skipsHiddenFiles]
            ) else {
                return metrics
            }

            let pdfNames = Set(item.pages.compactMap(\.pdf))
            let pageIDs = Set(item.pages.map(\.id))
            let pageSuffixes = [".drawing", ".texts.json", ".shapes.json", ".images.json"]

            for url in urls {
                let name = url.lastPathComponent
                guard name != "library.json",
                      let values = try? url.resourceValues(forKeys: [.fileSizeKey, .isRegularFileKey]),
                      values.isRegularFile == true,
                      let size = values.fileSize else { continue }
                let bytes = Int64(size)
                metrics.totalDirectoryBytes += bytes

                if pdfNames.contains(name) {
                    metrics.pdfFileBytes[name] = bytes
                    continue
                }

                var matchedPage = false
                for suffix in pageSuffixes where name.hasSuffix(suffix) {
                    let prefix = String(name.dropLast(suffix.count))
                    if pageIDs.contains(prefix) {
                        metrics.pageAnnotationBytes[prefix, default: 0] += bytes
                        matchedPage = true
                        break
                    }
                }
                if !matchedPage {
                    metrics.sharedAssetBytes += bytes
                }
            }
            return metrics
        }
    }

    @Environment(\.dismiss) private var dismiss
    @ObservedObject private var privacy = GoodnotesSettingsStore.shared
    @ObservedObject var store: LibraryStore
    let request: ExportRequest
    @State private var format: ExportFormat
    @State private var scope: ExportScope
    @State private var selection: Set<Int>
    @State private var customName = ""
    @State private var includeBackground = true
    @State private var includeAnnotations = true
    @State private var zipImages = false
    @State private var pdfMode: PDFExportMode = .flattened
    @State private var showOptions = true
    @State private var recognizeInk = true
    @State private var renderTask: Task<Void, Never>?
    @State private var pickingPages = false
    @State private var busy = false
    @State private var progress = 0.0
    @State private var committingPhotos = false
    @State private var savingToPhotos = false
    @State private var errorText: String?
    @State private var successText: String?
    @State private var shareItems: [Any] = []
    @State private var shareURLs: [URL] = []
    @State private var sharing = false
    @State private var diskMetrics: [String: NotebookDiskMetrics] = [:]

    /// Set by the presenter of `exportWindow`, which `dismiss` does not reach.
    private let close: (() -> Void)?

    init(store: LibraryStore, request: ExportRequest, close: (() -> Void)? = nil) {
        self.close = close
        self.store = store
        self.request = request
        _format = State(initialValue: request.format == .native && GoodnotesSettingsStore.shared.state.stripMetadataOnExport ? .pdf : request.format)
        _scope = State(initialValue: request.scope)
        _selection = State(initialValue: request.selectedPages)
    }

    private func leave() {
        renderTask?.cancel()
        if let close { close() } else { dismiss() }
    }

    private var notebooks: [LibraryItem] { ExportTargets.notebooks(ids: request.bookIDs, items: store.items) }
    private var single: LibraryItem? { notebooks.count == 1 ? notebooks.first : nil }

    /// Page indices of the single notebook for the chosen scope; `nil` means every page (or not applicable).
    private func chosenIndices(_ item: LibraryItem) -> [Int]? {
        guard format != .native, scope != .all else { return nil }
        return ExportScope.pageIndices(scope: scope, pageCount: item.pages.count, currentIndex: request.currentIndex, selection: selection)
    }

    private func exportedPageCount(_ item: LibraryItem) -> Int {
        if format == .native { return item.pages.count }
        return chosenIndices(item)?.count ?? item.pages.count
    }

    private var totalExportedPages: Int {
        notebooks.reduce(0) { $0 + exportedPageCount($1) }
    }

    private var canRun: Bool {
        guard !busy, !savingToPhotos, !notebooks.isEmpty else { return false }
        if let item = single, let indices = chosenIndices(item) { return !indices.isEmpty }
        return true
    }

    private var sheetTitle: String {
        guard single != nil else {
            return notebooks.count > 1 ? "\(notebooks.count) Dokumente exportieren" : "Dokumente exportieren"
        }
        if format == .native { return "Notizbuch exportieren" }
        if request.fromThumbnail { return "Ausgewählte Seite exportieren" }
        switch scope {
        case .currentPage: return "Diese Seite exportieren"
        case .selection: return "Seiten exportieren"
        case .all: return "Alle Seiten exportieren"
        }
    }

    var body: some View {
        ZStack {
            Palette.surface.ignoresSafeArea()
            VStack(spacing: 0) {
                headerBar
                ScrollView(.vertical, showsIndicators: false) {
                    VStack(alignment: .leading, spacing: 20) {
                        // The chosen card recolours at once; only what is below it glides.
                        formatCards.animation(nil, value: format)
                        if !notebooks.isEmpty {
                            sizeEstimatePill
                        }
                        optionsDisclosure
                        if showOptions {
                            if let item = single {
                                fileNameSection(item).transition(.opacity)
                            }
                            if format != .native {
                                optionsSection.transition(.opacity)
                                if let item = single, !request.fromThumbnail {
                                    pageRangeSection(item).transition(.opacity)
                                }
                            } else if request.fromThumbnail {
                                Text("Das NullMini-Archiv enthält das gesamte Notizbuch.")
                                    .font(.reference(14))
                                    .foregroundStyle(Palette.subtitleGray)
                            }
                        }
                        if format == .image {
                            saveToPhotosButton.transition(.opacity)
                        }
                        if notebooks.isEmpty {
                            statusBanner("Keine exportierbaren Seiten.", color: Palette.labelSecondary)
                        }
                        if let successText {
                            confirmationBanner(successText)
                                .transition(LibraryMotion.transition(AnyTransition.opacity.combined(with: .move(edge: .bottom))))
                        }
                        if let errorText {
                            statusBanner(errorText, color: .red).transition(.opacity)
                        }
                    }
                    .disabled(busy || savingToPhotos)
                    .padding(.horizontal, 16)
                    .padding(.top, 12)
                    .padding(.bottom, 28)
                    .animation(LibraryMotion.animation(LibraryMotion.expand), value: format)
                    .animation(LibraryMotion.animation(LibraryMotion.expand), value: scope)
                    .animation(LibraryMotion.animation(LibraryMotion.expand), value: showOptions)
                    .animation(LibraryMotion.animation(LibraryMotion.expand), value: includeAnnotations)
                    .animation(LibraryMotion.animation(LibraryMotion.expand), value: errorText)
                }
            }
        }
        .safeAreaInset(edge: .bottom) {
            if busy || savingToPhotos {
                HStack {
                    ProgressView(value: progress).accessibilityLabel("Export")
                    Text(progress, format: .percent.precision(.fractionLength(0))).monospacedDigit()
                    Button("Abbrechen") { renderTask?.cancel() }.disabled(committingPhotos)
                }
                .padding().background(.regularMaterial)
            }
        }
        .preferredColorScheme(.dark)
        .presentationBackground(Palette.surface)
        .presentationCornerRadius(PopoverMetrics.radius)
        .background(ExportWindowSize(expanded: showOptions || format == .image || errorText != nil))
        .onDisappear { renderTask?.cancel() }
        .onChange(of: format) { _, _ in
            successText = nil
            errorText = nil
        }
        .onChange(of: scope) { _, newScope in
            successText = nil
            errorText = nil
            if newScope == .selection, selection.isEmpty { pickingPages = true }
        }
        .onAppear {
            loadDiskMetrics()
            // "Seiten auswählen …" opens straight into the page picker once the sheet has settled.
            guard request.scope == .selection, selection.isEmpty, single != nil else { return }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { pickingPages = true }
        }
        .sheet(isPresented: $pickingPages) {
            if let item = single {
                PDFExportRangeSheet(
                    pages: item.pages,
                    currentIndex: min(max(0, request.currentIndex), max(0, item.pages.count - 1)),
                    confirmTitle: "Übernehmen"
                ) { indices in
                    selection = Set(indices)
                    scope = .selection
                    pickingPages = false
                }
            }
        }
        .sheet(isPresented: $sharing, onDismiss: cleanup) {
            ShareItemsView(items: shareItems) {
                sharing = false
                cleanup()
                leave()
            }
        }
    }

    // MARK: - Header

    private var headerBar: some View {
        ZStack {
            Text(sheetTitle)
                .font(.reference(17, .semibold))
                .foregroundStyle(.white)
                .lineLimit(1)
                .padding(.horizontal, 64)

            HStack {
                Button { leave() } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 17, weight: .medium))
                        .foregroundStyle(.white)
                        .frame(width: 44, height: 44)
                        .background(Palette.closeFill, in: Circle())
                        .overlay { Circle().stroke(Color.white.opacity(0.12), lineWidth: 1) }
                }
                .buttonStyle(.solidPlain)
                .accessibilityLabel("Abbrechen")

                Spacer()

                Button { run() } label: {
                    ZStack {
                        if busy {
                            ProgressView()
                                .tint(.white)
                        } else {
                            Image(systemName: "checkmark")
                                .font(.system(size: 17, weight: .semibold))
                                .foregroundStyle(.white)
                        }
                    }
                    .frame(width: 44, height: 44)
                    .background(Palette.confirmFill.opacity(canRun || busy ? 1 : 0.4), in: Circle())
                }
                .buttonStyle(.solidPlain)
                .disabled(!canRun)
                .accessibilityLabel("Fertig")
            }
        }
        .padding(.horizontal, 18)
        .padding(.top, 16)
        .padding(.bottom, 12)
    }

    // MARK: - Format Cards

    private func cardAccent(_ format: ExportFormat) -> Color {
        switch format {
        case .pdf: return Color(hex: "#FF615B")
        case .image: return Color(hex: "#00B6BF")
        case .native: return Palette.selectedAccent
        }
    }

    private var formatCards: some View {
        HStack(spacing: 12) {
            ForEach(ExportFormat.allCases) { candidate in
                let isSelected = format == candidate
                let accent = cardAccent(candidate)
                let tint: Color = isSelected ? accent : .white
                Button { format = candidate } label: {
                    ZStack {
                        VStack(alignment: .leading, spacing: 3) {
                            Text(candidate.title)
                                .font(.reference(15, .medium))
                                .foregroundStyle(tint)
                                .lineLimit(1)
                            if candidate == .pdf {
                                Text(pdfMode == .editable ? "Bearbeitbar" : "Unveränderlich")
                                    .font(.reference(11))
                                    .foregroundStyle(isSelected ? accent.opacity(0.85) : Palette.subtitleGray)
                                    .lineLimit(1)
                            }
                        }
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)

                        ExportFormatIconView(format: candidate, tint: tint)
                            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomTrailing)
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 12)
                    .frame(maxWidth: .infinity)
                    .frame(height: 92)
                    .background(
                        isSelected ? accent.opacity(0.14) : Palette.cardFill,
                        in: RoundedRectangle(cornerRadius: 18, style: .continuous)
                    )
                    .overlay {
                        RoundedRectangle(cornerRadius: 18, style: .continuous)
                            .stroke(
                                isSelected ? accent : Palette.cardBorder,
                                lineWidth: isSelected ? 1.5 : 1
                            )
                    }
                    .contentShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
                }
                .buttonStyle(.solidPlain)
                .disabled(candidate == .native && privacy.state.stripMetadataOnExport)
                .opacity(candidate == .native && privacy.state.stripMetadataOnExport ? 0.4 : 1)
                .accessibilityLabel(candidate.title)
                .accessibilityAddTraits(isSelected ? .isSelected : [])
            }
        }
    }

    // MARK: - Live Size Estimate

    private static let germanDecimalFormatter: NumberFormatter = {
        let formatter = NumberFormatter()
        formatter.locale = Locale(identifier: "de_DE")
        formatter.numberStyle = .decimal
        formatter.minimumFractionDigits = 1
        formatter.maximumFractionDigits = 1
        return formatter
    }()

    private var estimatedOutputBytes: Int64 {
        guard !notebooks.isEmpty else { return 0 }
        var total: Int64 = 0

        for item in notebooks {
            let metrics = diskMetrics[item.id] ?? NotebookDiskMetrics()
            let totalPages = max(1, item.pages.count)
            let selectedIndices: [Int]
            if format == .native {
                selectedIndices = Array(0..<item.pages.count)
            } else if let chosen = chosenIndices(item) {
                selectedIndices = chosen
            } else {
                selectedIndices = Array(0..<item.pages.count)
            }
            guard !selectedIndices.isEmpty else { continue }

            switch format {
            case .native:
                // ZIP of the full notebook directory + manifest.json.
                let estimated = Int64(Double(metrics.totalDirectoryBytes) * 0.85) + 4_096
                total += max(16_384, estimated)

            case .pdf:
                var pdfUsageCount: [String: Int] = [:]
                for page in item.pages {
                    if let pdf = page.pdf { pdfUsageCount[pdf, default: 0] += 1 }
                }
                let sharedImageShare = metrics.sharedAssetBytes / Int64(totalPages)
                var docBytes: Int64 = 8_192 // PDF header + xref overhead
                for idx in selectedIndices where item.pages.indices.contains(idx) {
                    let page = item.pages[idx]
                    let annotationBytes = metrics.pageAnnotationBytes[page.id] ?? 0
                    if let pdfName = page.pdf, let pdfSize = metrics.pdfFileBytes[pdfName] {
                        docBytes += pdfSize / Int64(max(1, pdfUsageCount[pdfName] ?? 1))
                    } else {
                        docBytes += includeBackground ? 18_432 : 6_144
                    }
                    if includeAnnotations {
                        if pdfMode == .flattened {
                            // Flattened PDF rasterizes ink/drawings into the page bitmap.
                            let rasterBase: Int64 = annotationBytes > 0 ? 98_304 : 12_288
                            docBytes += rasterBase + Int64(Double(annotationBytes) * 1.8) + sharedImageShare
                        } else {
                            // Editable PDF keeps ink as compact vector PDF annotations.
                            let vectorBase: Int64 = annotationBytes > 0 ? 16_384 : 4_096
                            docBytes += vectorBase + Int64(Double(annotationBytes) * 1.15) + sharedImageShare
                        }
                    }
                }
                total += max(12_288, docBytes)

            case .image:
                let sharedImageShare = metrics.sharedAssetBytes / Int64(totalPages)
                var imagesBytes: Int64 = 0
                for idx in selectedIndices where item.pages.indices.contains(idx) {
                    let page = item.pages[idx]
                    let annotationBytes = metrics.pageAnnotationBytes[page.id] ?? 0
                    // Scale relative to A4 (595 x 842 pt) rendered at 3x PNG.
                    let areaRatio = min(6.0, max(0.35, Double(page.size.width * page.size.height) / (595.0 * 842.0)))
                    let basePerPage = Int64(420_000.0 * areaRatio)
                    let bgFactor = includeBackground ? 1.0 : 0.55
                    let inkContribution = includeAnnotations ? Int64(Double(annotationBytes) * 1.5) + sharedImageShare : 0
                    imagesBytes += Int64(Double(basePerPage) * bgFactor) + inkContribution
                }
                if zipImages {
                    imagesBytes = Int64(Double(imagesBytes) * 0.97) + 2_048
                }
                total += max(24_576, imagesBytes)
            }
        }
        return total
    }

    private func formattedByteEstimate(_ bytes: Int64) -> String {
        guard bytes > 0 else { return "–" }
        let kb = Double(bytes) / 1024.0
        if kb < 1024.0 {
            return "~\(max(1, Int(kb.rounded()))) KB"
        }
        let mb = kb / 1024.0
        if mb < 1024.0 {
            let formatted = Self.germanDecimalFormatter.string(from: NSNumber(value: mb)) ?? String(format: "%.1f", mb)
            return "~\(formatted) MB"
        }
        let gb = mb / 1024.0
        let formatted = Self.germanDecimalFormatter.string(from: NSNumber(value: gb)) ?? String(format: "%.1f", gb)
        return "~\(formatted) GB"
    }

    private var sizeEstimatePill: some View {
        let pages = totalExportedPages
        let pageLabel = pages == 1 ? "1 Seite" : "\(pages) Seiten"
        let sizeText = pages > 0 ? formattedByteEstimate(estimatedOutputBytes) : "–"
        return HStack(spacing: 6) {
            Image(systemName: "internaldrive")
                .font(.system(size: 11.5, weight: .medium))
                .foregroundStyle(Palette.selectedAccent.opacity(0.9))
            Text("Geschätzte Größe: \(sizeText) · \(pageLabel)")
                .font(.reference(12.5, .medium))
                .foregroundStyle(Palette.subtitleGray)
                .monospacedDigit()
                .lineLimit(1)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
        .background(Palette.fieldFill.opacity(0.85), in: Capsule())
        .frame(maxWidth: .infinity, alignment: .center)
        .animation(.easeInOut(duration: 0.15), value: estimatedOutputBytes)
    }

    private func loadDiskMetrics() {
        let pairs = notebooks.map { ($0, store.directory($0.id)) }
        guard !pairs.isEmpty else { return }
        Task {
            let measured = await Task.detached(priority: .userInitiated) { () -> [String: NotebookDiskMetrics] in
                var result: [String: NotebookDiskMetrics] = [:]
                for (item, dir) in pairs {
                    result[item.id] = NotebookDiskMetrics.measure(item: item, directory: dir)
                }
                return result
            }.value
            diskMetrics = measured
        }
    }

    // MARK: - Options Disclosure

    private var optionsDisclosure: some View {
        Button {
            showOptions.toggle()
        } label: {
            HStack(spacing: 6) {
                Image(systemName: showOptions ? "chevron.up" : "chevron.down")
                    .font(.system(size: 12, weight: .semibold))
                Text(showOptions ? "Optionen ausblenden" : "Optionen einblenden")
                    .font(.reference(15, .medium))
            }
            .foregroundStyle(Palette.disclosureBlue)
            .padding(.vertical, 6)
            .contentShape(Rectangle())
        }
        .buttonStyle(.solidPlain)
        .frame(maxWidth: .infinity)
    }

    // MARK: - File Name

    @ViewBuilder private func fileNameSection(_ item: LibraryItem) -> some View {
        let indices = chosenIndices(item)
        let automatic = ExportNaming.defaultName(title: privacy.state.stripMetadataOnExport ? "Dokument" : item.title, pageIndices: indices, totalPages: item.pages.count)
        let displayedExt = (format == .image && zipImages) ? "zip" : format.fileExtension
        VStack(alignment: .leading, spacing: 8) {
            Text("Dateiname")
                .font(.reference(14, .medium))
                .foregroundStyle(Palette.labelSecondary)
                .padding(.leading, 16)

            HStack(spacing: 8) {
                TextField(
                    "",
                    text: $customName,
                    prompt: Text(automatic).foregroundStyle(Palette.labelSecondary)
                )
                .font(.reference(16))
                .foregroundStyle(.white)
                .autocorrectionDisabled()
                .textInputAutocapitalization(.never)

                Text("." + displayedExt)
                    .font(.reference(15))
                    .foregroundStyle(Palette.labelSecondary)
            }
            .padding(.horizontal, 16)
            .frame(maxWidth: .infinity)
            .frame(height: 46)
            .background(Palette.fieldFill, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        }
    }

    // MARK: - Page Range

    @ViewBuilder private func pageRangeSection(_ item: LibraryItem) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 4) {
                scopePill(title: "Diese Seite", value: .currentPage)
                scopePill(title: "Alle", value: .all)
                scopePill(title: "Auswahl", value: .selection)
            }
            .padding(3)
            .background(Palette.fieldFill, in: RoundedRectangle(cornerRadius: 12, style: .continuous))

            if scope == .selection {
                Button { pickingPages = true } label: {
                    HStack {
                        Text("Seiten auswählen …")
                            .font(.reference(15))
                            .foregroundStyle(.white)
                        Spacer()
                        Text("\(selection.count) von \(item.pages.count)")
                            .font(.reference(14))
                            .foregroundStyle(Palette.labelSecondary)
                        Image(systemName: "chevron.right")
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(Palette.labelSecondary)
                    }
                    .padding(.horizontal, 16)
                    .frame(maxWidth: .infinity)
                    .frame(height: 44)
                    .background(Palette.fieldFill, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                    .contentShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                }
                .buttonStyle(.solidPlain)
                .transition(.opacity)
            }
        }
    }

    private func scopePill(title: String, value: ExportScope) -> some View {
        let isActive = scope == value
        return Button {
            withAnimation(.easeInOut(duration: 0.15)) { scope = value }
        } label: {
            Text(title)
                .font(.system(size: 13, weight: isActive ? .semibold : .medium))
                .foregroundStyle(isActive ? .white : Palette.subtitleGray)
                .frame(maxWidth: .infinity)
                .frame(height: 32)
                .background(
                    isActive ? Palette.activePill : Color.clear,
                    in: RoundedRectangle(cornerRadius: 9, style: .continuous)
                )
                .contentShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
        }
        .buttonStyle(.solidPlain)
    }

    // MARK: - Options Card

    private var optionsSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Optionen")
                .font(.reference(14, .medium))
                .foregroundStyle(Palette.labelSecondary)
                .padding(.leading, 16)

            VStack(spacing: 0) {
                toggleRow("Seitenhintergrund einschließen", isOn: $includeBackground)
                insetDivider
                toggleRow("Anmerkungen einschließen", isOn: $includeAnnotations)

                if format == .pdf, includeAnnotations {
                    insetDivider
                    Menu {
                        Picker("PDF-Dateiformat", selection: $pdfMode) {
                            Text("Unveränderlich").tag(PDFExportMode.flattened)
                            Text("Bearbeitbar").tag(PDFExportMode.editable)
                        }
                    } label: {
                        HStack(spacing: 8) {
                            Text("PDF-Dateiformat").foregroundStyle(.white)
                            Spacer()
                            Text(pdfMode == .editable ? "Bearbeitbar" : "Unveränderlich")
                            Image(systemName: "chevron.right").font(.caption)
                        }
                        .font(.reference(15))
                        .foregroundStyle(Palette.labelSecondary)
                        .padding(.horizontal, 16)
                        .frame(height: 44)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.solidPlain)
                    insetDivider
                    toggleRow("Handschrifterkennung aktivieren", isOn: $recognizeInk)
                }

                if format == .image {
                    insetDivider
                    toggleRow("Bild als Zip-Datei exportieren", isOn: $zipImages).transition(.opacity)
                }
            }
            .background(Palette.fieldFill, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
            .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
        }
    }

    // MARK: - Direct Save to Fotos Button

    private var saveToPhotosButton: some View {
        let count = totalExportedPages
        let subtitle = count > 1 ? "\(count) Bilder" : "1 Bild"
        return Button { saveDirectlyToPhotos() } label: {
            HStack(spacing: 10) {
                if savingToPhotos {
                    ProgressView()
                        .tint(Palette.selectedAccent)
                } else {
                    Image(systemName: "photo.on.rectangle.angled")
                        .font(.system(size: 17, weight: .medium))
                        .foregroundStyle(Palette.selectedAccent)
                }

                Text("In Fotos sichern")
                    .font(.reference(16, .semibold))
                    .foregroundStyle(.white)

                Spacer()

                Text(subtitle)
                    .font(.reference(13, .medium))
                    .foregroundStyle(Palette.selectedAccent)
            }
            .padding(.horizontal, 16)
            .frame(maxWidth: .infinity)
            .frame(height: 48)
            .background(
                Palette.selectedCardFill,
                in: RoundedRectangle(cornerRadius: 14, style: .continuous)
            )
            .overlay {
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .stroke(Palette.selectedAccent.opacity(0.65), lineWidth: 1)
            }
            .contentShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        }
        .buttonStyle(.solidPlain)
        .disabled(!canRun)
        .opacity(canRun || savingToPhotos ? 1 : 0.45)
        .accessibilityLabel("In Fotos sichern")
    }

    private func toggleRow(_ title: String, isOn: Binding<Bool>) -> some View {
        Toggle(isOn: isOn) {
            Text(title)
                .font(.reference(16))
                .foregroundStyle(.white)
        }
        .toggleStyle(.reference)
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
    }

    private var insetDivider: some View {
        Rectangle()
            .fill(Palette.divider)
            .frame(height: 0.5)
            .padding(.leading, 16)
    }

    private func statusBanner(_ message: String, color: Color) -> some View {
        Text(message)
            .font(.reference(14))
            .foregroundStyle(color)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
            .background(Palette.fieldFill, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
    }

    private func confirmationBanner(_ message: String) -> some View {
        HStack(spacing: 10) {
            Image(systemName: "checkmark.circle.fill")
                .font(.system(size: 18, weight: .semibold))
                .foregroundStyle(Palette.toggleGreen)
            Text(message)
                .font(.reference(14, .medium))
                .foregroundStyle(.white)
            Spacer()
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
        .background(
            Palette.toggleGreen.opacity(0.16),
            in: RoundedRectangle(cornerRadius: 14, style: .continuous)
        )
        .overlay {
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .stroke(Palette.toggleGreen.opacity(0.45), lineWidth: 1)
        }
    }

    // MARK: - Export Actions

    private func makeOptions(for item: LibraryItem) -> ExportOptions {
        let isSingle = single != nil
        return ExportOptions(
            format: format,
            fileName: isSingle ? customName : nil,
            pageIndices: isSingle ? chosenIndices(item) : nil,
            includeBackground: includeBackground,
            includeAnnotations: includeAnnotations,
            zipImages: zipImages,
            pdfMode: pdfMode
        )
    }

    private func saveDirectlyToPhotos() { run(toPhotos: true) }

    private func saveImagesToPhotos(_ files: [URL]) async throws {
        guard !files.isEmpty else { throw PhotosSaveError.noImages }
        let status = await PHPhotoLibrary.requestAuthorization(for: .addOnly)
        try Task.checkCancellation()
        guard status == .authorized || status == .limited else { throw PhotosSaveError.permissionDenied }
        let baseDate = Date()
        committingPhotos = true
        defer { committingPhotos = false }
        try await PHPhotoLibrary.shared().performChanges {
            for (offset, file) in files.enumerated() {
                let request = PHAssetCreationRequest.forAsset()
                request.addResource(with: .photo, fileURL: file, options: nil)
                request.creationDate = baseDate.addingTimeInterval(TimeInterval(offset - files.count))
            }
        }
    }

    private func run() { run(toPhotos: false) }

    private func run(toPhotos: Bool) {
        guard canRun else { return }
        errorText = nil
        successText = nil
        progress = 0
        busy = !toPhotos
        savingToPhotos = toPhotos
        let jobs = notebooks.map { ($0, makeOptions(for: $0)) }
        let stripMetadata = privacy.state.stripMetadataOnExport
        renderTask = Task { @MainActor in
            var urls: [URL] = []
            defer {
                urls.forEach(ExportFiles.remove)
                busy = false
                savingToPhotos = false
                renderTask = nil
            }
            do {
                for (index, job) in jobs.enumerated() {
                    let item = job.0
                    var options = job.1
                    if toPhotos { options.zipImages = false }
                    let directory = store.directory(item.id)
                    if options.format == .pdf, options.includeAnnotations, recognizeInk {
                        let pages = options.pageIndices?.compactMap { item.pages.indices.contains($0) ? item.pages[$0] : nil } ?? item.pages
                        options.searchableInk = try await PDFInkText.recognize(pages: pages, directory: directory)
                    }
                    try Task.checkCancellation()
                    if stripMetadata && jobs.count > 1 { options.fileName = "Dokument \(index + 1)" }
                    urls += try await ExportRenderer.renderInSteps(item: item, directory: directory, options: options,
                        stripMetadata: stripMetadata) { fraction in
                        progress = (Double(index) + fraction) / Double(jobs.count)
                    }
                    try Task.checkCancellation()
                    guard privacy.state.stripMetadataOnExport == stripMetadata else {
                        throw NotebookError.invalid("Datenschutz geändert. Bitte Export erneut starten.")
                    }
                }
                if toPhotos {
                    try await saveImagesToPhotos(urls)
                    successText = urls.count == 1 ? "Bild in Fotos gesichert" : "\(urls.count) Bilder in Fotos gesichert"
                } else {
                    shareURLs = urls
                    shareItems = urls
                    urls = []
                    sharing = true
                }
            } catch {
                if !Task.isCancelled { errorText = error.localizedDescription }
            }
        }
    }

    private func cleanup() {
        for url in shareURLs { ExportFiles.remove(url) }
        shareURLs = []
        shareItems = []
    }
}

// MARK: - Custom Vector Format Icons (1:1 Goodnotes Export Cards)

private struct ExportFormatIconView: View {
    let format: ExportFormat
    let tint: Color

    var body: some View {
        switch format {
        case .pdf:
            PDFFormatIconShape()
                .stroke(tint, style: StrokeStyle(lineWidth: 1.85, lineCap: .round, lineJoin: .round))
                .frame(width: 26, height: 26)
        case .image:
            ImageFormatIconView(tint: tint)
                .frame(width: 26, height: 22)
        case .native:
            NativeFormatIconView(tint: tint)
                .frame(width: 24, height: 24)
        }
    }
}

/// Adobe-style PDF trefoil ribbon icon.
private struct PDFFormatIconShape: Shape {
    func path(in rect: CGRect) -> Path {
        let w = rect.width
        let h = rect.height
        let x0 = rect.minX
        let y0 = rect.minY
        func p(_ x: CGFloat, _ y: CGFloat) -> CGPoint {
            CGPoint(x: x0 + x * w, y: y0 + y * h)
        }

        var path = Path()
        path.move(to: p(0.46, 0.14))
        // Top loop
        path.addCurve(to: p(0.54, 0.18), control1: p(0.46, 0.04), control2: p(0.56, 0.04))
        // Left spine down to bottom-left loop
        path.addCurve(to: p(0.14, 0.86), control1: p(0.50, 0.44), control2: p(0.34, 0.72))
        // Bottom-left loop
        path.addCurve(to: p(0.18, 0.72), control1: p(0.04, 0.92), control2: p(0.06, 0.78))
        // Horizontal crossbar to right loop
        path.addCurve(to: p(0.86, 0.64), control1: p(0.38, 0.62), control2: p(0.68, 0.60))
        // Right loop
        path.addCurve(to: p(0.80, 0.76), control1: p(0.98, 0.67), control2: p(0.94, 0.79))
        // Right spine back to top loop
        path.addCurve(to: p(0.46, 0.14), control1: p(0.62, 0.70), control2: p(0.46, 0.44))
        return path
    }
}

/// Rounded frame with sun circle and crisp mountain peaks.
private struct ImageFormatIconView: View {
    let tint: Color

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 4.5, style: .continuous)
                .stroke(tint, lineWidth: 1.75)

            GeometryReader { geo in
                let w = geo.size.width
                let h = geo.size.height

                // Sun circle
                Circle()
                    .stroke(tint, lineWidth: 1.55)
                    .frame(width: h * 0.22, height: h * 0.22)
                    .position(x: w * 0.30, y: h * 0.34)

                // Mountain peaks
                Path { path in
                    path.move(to: CGPoint(x: w * 0.08, y: h * 0.84))
                    path.addLine(to: CGPoint(x: w * 0.34, y: h * 0.56))
                    path.addLine(to: CGPoint(x: w * 0.49, y: h * 0.70))
                    path.addLine(to: CGPoint(x: w * 0.70, y: h * 0.40))
                    path.addLine(to: CGPoint(x: w * 0.92, y: h * 0.84))
                }
                .stroke(tint, style: StrokeStyle(lineWidth: 1.75, lineCap: .round, lineJoin: .round))
            }
        }
    }
}

/// Notebook-pen rounded square icon matching the native format card.
private struct NativeFormatIconView: View {
    let tint: Color

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 6, style: .continuous)
                .stroke(tint, lineWidth: 1.7)

            GeometryReader { geo in
                let w = geo.size.width
                let h = geo.size.height

                Path { path in
                    // Note lines inside the rounded square
                    path.move(to: CGPoint(x: w * 0.24, y: h * 0.35))
                    path.addLine(to: CGPoint(x: w * 0.54, y: h * 0.35))

                    path.move(to: CGPoint(x: w * 0.24, y: h * 0.54))
                    path.addLine(to: CGPoint(x: w * 0.46, y: h * 0.54))

                    path.move(to: CGPoint(x: w * 0.24, y: h * 0.72))
                    path.addLine(to: CGPoint(x: w * 0.58, y: h * 0.72))

                    // Diagonal stylus / pen nib from top-right
                    path.move(to: CGPoint(x: w * 0.82, y: h * 0.24))
                    path.addLine(to: CGPoint(x: w * 0.60, y: h * 0.62))
                    path.addLine(to: CGPoint(x: w * 0.57, y: h * 0.68))
                    path.addLine(to: CGPoint(x: w * 0.64, y: h * 0.65))
                    path.addLine(to: CGPoint(x: w * 0.86, y: h * 0.27))
                    path.closeSubpath()
                }
                .stroke(tint, style: StrokeStyle(lineWidth: 1.6, lineCap: .round, lineJoin: .round))
            }
        }
    }
}
