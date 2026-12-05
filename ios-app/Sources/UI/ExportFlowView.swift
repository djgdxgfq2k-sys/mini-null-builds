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
        static let surface = Color(hex: "#1C1C1E")
        static let closeFill = Color(hex: "#2C2C2E")
        static let confirmFill = Color(hex: "#6BB8F7")
        static let cardFill = Color(hex: "#1E2023")
        static let cardBorder = Color(hex: "#45474B")
        static let selectedCardFill = Color(hex: "#232B38")
        static let selectedAccent = Color(hex: "#8CC4F8")
        static let disclosureBlue = Color(hex: "#3DA6FF")
        static let fieldFill = Color(hex: "#2A2A2D")
        static let activePill = Color(hex: "#5A5A60")
        static let divider = Color(hex: "#3A3A3D")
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

    @Environment(\.dismiss) private var dismiss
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
    @State private var pickingPages = false
    @State private var busy = false
    @State private var savingToPhotos = false
    @State private var errorText: String?
    @State private var successText: String?
    @State private var shareItems: [Any] = []
    @State private var shareURLs: [URL] = []
    @State private var sharing = false

    init(store: LibraryStore, request: ExportRequest) {
        self.store = store
        self.request = request
        _format = State(initialValue: request.format)
        _scope = State(initialValue: request.scope)
        _selection = State(initialValue: request.selectedPages)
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
        switch scope {
        case .currentPage: return "Diese Seite exportieren"
        case .selection: return "Seiten exportieren"
        case .all: return "Alle Seiten exportieren"
        }
    }

    private var pdfEditableBinding: Binding<Bool> {
        Binding(
            get: { pdfMode == .editable },
            set: { pdfMode = $0 ? .editable : .flattened }
        )
    }

    var body: some View {
        ZStack {
            Palette.surface.ignoresSafeArea()
            VStack(spacing: 0) {
                headerBar
                ScrollView(.vertical, showsIndicators: false) {
                    VStack(alignment: .leading, spacing: 20) {
                        formatCards
                        optionsDisclosure
                        if showOptions {
                            if let item = single {
                                fileNameSection(item)
                                if format != .native {
                                    pageRangeSection(item)
                                }
                            }
                            if format != .native {
                                optionsSection
                            }
                        }
                        if format == .image {
                            saveToPhotosButton
                        }
                        if notebooks.isEmpty {
                            statusBanner("Keine exportierbaren Seiten.", color: Palette.labelSecondary)
                        }
                        if let successText {
                            confirmationBanner(successText)
                        }
                        if let errorText {
                            statusBanner(errorText, color: .red)
                        }
                    }
                    .padding(.horizontal, 20)
                    .padding(.top, 12)
                    .padding(.bottom, 28)
                }
            }
        }
        .preferredColorScheme(.dark)
        .presentationBackground(Palette.surface)
        .presentationCornerRadius(28)
        .modifier(ReferenceFormSizing())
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
                dismiss()
            }
        }
    }

    // MARK: - Header

    private var headerBar: some View {
        ZStack {
            Text(sheetTitle)
                .font(.system(size: 17, weight: .semibold))
                .foregroundStyle(.white)
                .lineLimit(1)
                .padding(.horizontal, 64)

            HStack {
                Button { dismiss() } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 17, weight: .medium))
                        .foregroundStyle(.white)
                        .frame(width: 44, height: 44)
                        .background(Palette.closeFill, in: Circle())
                        .overlay { Circle().stroke(Color.white.opacity(0.12), lineWidth: 1) }
                }
                .buttonStyle(.plain)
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
                .buttonStyle(.plain)
                .disabled(!canRun)
                .accessibilityLabel("Fertig")
            }
        }
        .padding(.horizontal, 18)
        .padding(.top, 16)
        .padding(.bottom, 12)
    }

    // MARK: - Format Cards

    private var formatCards: some View {
        HStack(spacing: 12) {
            ForEach(ExportFormat.allCases) { candidate in
                let isSelected = format == candidate
                let tint: Color = isSelected ? Palette.selectedAccent : .white
                Button { format = candidate } label: {
                    ZStack {
                        VStack(alignment: .leading, spacing: 3) {
                            Text(candidate.title)
                                .font(.system(size: 15, weight: .medium))
                                .foregroundStyle(tint)
                                .lineLimit(1)
                            if candidate == .pdf {
                                Text(pdfMode == .editable ? "Bearbeitbar" : "Unveränderlich")
                                    .font(.system(size: 11))
                                    .foregroundStyle(isSelected ? Palette.selectedAccent.opacity(0.85) : Palette.subtitleGray)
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
                        isSelected ? Palette.selectedCardFill : Palette.cardFill,
                        in: RoundedRectangle(cornerRadius: 18, style: .continuous)
                    )
                    .overlay {
                        RoundedRectangle(cornerRadius: 18, style: .continuous)
                            .stroke(
                                isSelected ? Palette.selectedAccent : Palette.cardBorder,
                                lineWidth: isSelected ? 1.5 : 1
                            )
                    }
                    .contentShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
                }
                .buttonStyle(.plain)
                .accessibilityLabel(candidate.title)
            }
        }
    }

    // MARK: - Options Disclosure

    private var optionsDisclosure: some View {
        Button {
            withAnimation(.easeInOut(duration: 0.2)) { showOptions.toggle() }
        } label: {
            HStack(spacing: 6) {
                Image(systemName: showOptions ? "chevron.up" : "chevron.down")
                    .font(.system(size: 12, weight: .semibold))
                Text(showOptions ? "Optionen ausblenden" : "Optionen anzeigen")
                    .font(.system(size: 15, weight: .medium))
            }
            .foregroundStyle(Palette.disclosureBlue)
            .padding(.vertical, 6)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .frame(maxWidth: .infinity)
    }

    // MARK: - File Name

    @ViewBuilder private func fileNameSection(_ item: LibraryItem) -> some View {
        let indices = chosenIndices(item)
        let automatic = ExportNaming.defaultName(title: item.title, pageIndices: indices, totalPages: item.pages.count)
        let displayedExt = (format == .image && zipImages && exportedPageCount(item) > 1) ? "zip" : format.fileExtension
        VStack(alignment: .leading, spacing: 8) {
            Text("Dateiname")
                .font(.system(size: 14, weight: .medium))
                .foregroundStyle(Palette.labelSecondary)
                .padding(.leading, 16)

            HStack(spacing: 8) {
                TextField(
                    "",
                    text: $customName,
                    prompt: Text(automatic).foregroundStyle(Palette.labelSecondary)
                )
                .font(.system(size: 16))
                .foregroundStyle(.white)
                .autocorrectionDisabled()
                .textInputAutocapitalization(.never)

                Text("." + displayedExt)
                    .font(.system(size: 15))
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
                            .font(.system(size: 15))
                            .foregroundStyle(.white)
                        Spacer()
                        Text("\(selection.count) von \(item.pages.count)")
                            .font(.system(size: 14))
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
                .buttonStyle(.plain)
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
        .buttonStyle(.plain)
    }

    // MARK: - Options Card

    private var optionsSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Optionen")
                .font(.system(size: 14, weight: .medium))
                .foregroundStyle(Palette.labelSecondary)
                .padding(.leading, 16)

            VStack(spacing: 0) {
                toggleRow("Seitenhintergrund einschließen", isOn: $includeBackground)
                insetDivider
                toggleRow("Anmerkungen einschließen", isOn: $includeAnnotations)

                if format == .pdf, includeAnnotations {
                    insetDivider
                    Toggle(isOn: pdfEditableBinding) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Bearbeitbares PDF")
                                .font(.system(size: 16))
                                .foregroundStyle(.white)
                            Text(pdfMode == .editable ? "Bearbeitbar" : "Unveränderlich")
                                .font(.system(size: 12))
                                .foregroundStyle(Palette.labelSecondary)
                        }
                    }
                    .tint(Palette.toggleGreen)
                    .padding(.horizontal, 16)
                    .padding(.vertical, 12)
                }

                if format == .image, notebooks.contains(where: { exportedPageCount($0) > 1 }) {
                    insetDivider
                    toggleRow("Bild als Zip-Datei exportieren", isOn: $zipImages)
                }
            }
            .background(Palette.fieldFill, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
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
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(.white)

                Spacer()

                Text(subtitle)
                    .font(.system(size: 13, weight: .medium))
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
        .buttonStyle(.plain)
        .disabled(!canRun)
        .opacity(canRun || savingToPhotos ? 1 : 0.45)
        .accessibilityLabel("In Fotos sichern")
    }

    private func toggleRow(_ title: String, isOn: Binding<Bool>) -> some View {
        Toggle(isOn: isOn) {
            Text(title)
                .font(.system(size: 16))
                .foregroundStyle(.white)
        }
        .tint(Palette.toggleGreen)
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
            .font(.system(size: 14))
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
                .font(.system(size: 14, weight: .medium))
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

    private func renderAllImages() throws -> [UIImage] {
        var images: [UIImage] = []
        for item in notebooks {
            let options = makeOptions(for: item)
            images += try ExportRenderer.renderUIImages(item: item, directory: store.directory(item.id), options: options)
        }
        guard !images.isEmpty else { throw PhotosSaveError.noImages }
        return images
    }

    private func saveDirectlyToPhotos() {
        errorText = nil
        successText = nil
        savingToPhotos = true
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 60_000_000)
            do {
                let images = try renderAllImages()
                try await saveImagesToPhotos(images)
                savingToPhotos = false
                withAnimation(.easeInOut(duration: 0.2)) {
                    successText = images.count == 1
                        ? "Bild in Fotos gesichert"
                        : "\(images.count) Bilder in Fotos gesichert"
                }
            } catch {
                savingToPhotos = false
                withAnimation(.easeInOut(duration: 0.2)) {
                    errorText = error.localizedDescription
                }
            }
        }
    }

    private func saveImagesToPhotos(_ images: [UIImage]) async throws {
        guard !images.isEmpty else { throw PhotosSaveError.noImages }
        let status = await PHPhotoLibrary.requestAuthorization(for: .addOnly)
        guard status == .authorized || status == .limited else {
            throw PhotosSaveError.permissionDenied
        }
        let baseDate = Date()
        try await PHPhotoLibrary.shared().performChanges {
            for (offset, image) in images.enumerated() {
                let request = PHAssetChangeRequest.creationRequestForAsset(from: image)
                // Strictly ascending timestamps preserve exact page order in the Fotos library.
                request.creationDate = baseDate.addingTimeInterval(TimeInterval(offset - images.count))
            }
        }
    }

    private func run() {
        errorText = nil
        successText = nil
        busy = true
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 80_000_000)
            if format == .image && !zipImages {
                do {
                    let images = try renderAllImages()
                    busy = false
                    shareURLs = []
                    shareItems = images
                    sharing = true
                } catch {
                    busy = false
                    errorText = error.localizedDescription
                }
                return
            }

            var urls: [URL] = []
            do {
                for item in notebooks {
                    let options = makeOptions(for: item)
                    urls += try ExportRenderer.render(item: item, directory: store.directory(item.id), options: options)
                }
                busy = false
                shareURLs = urls
                shareItems = urls
                sharing = true
            } catch {
                for url in urls { ExportFiles.remove(url) }
                busy = false
                errorText = error.localizedDescription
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
