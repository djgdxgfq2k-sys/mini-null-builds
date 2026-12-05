import SwiftUI
import UIKit

/// Share sheet for one or several exported files.
@MainActor struct ShareItemsView: UIViewControllerRepresentable {
    let urls: [URL]
    var onComplete: (() -> Void)? = nil
    func makeUIViewController(context: Context) -> UIActivityViewController {
        let controller = UIActivityViewController(activityItems: urls, applicationActivities: nil)
        controller.completionWithItemsHandler = { _, _, _, _ in onComplete?() }
        return controller
    }
    func updateUIViewController(_ uiViewController: UIActivityViewController, context: Context) {}
}

/// Export options sheet (Goodnotes 1:1 style): circular header controls, 3 format cards,
/// collapsible options disclosure, clean filename field, compact page range, and green toggles.
/// Used by the notebook share popover, the page sidebar, the library cover menu and library multi-select.
@MainActor struct ExportFlowView: View {
    private enum Palette {
        static let surface = Color(hex: "#1C1C1E")
        static let closeFill = Color(hex: "#2C2C2E")
        static let confirmFill = Color(hex: "#6BB8F7")
        static let cardFill = Color(hex: "#1E2023")
        static let cardBorder = Color(hex: "#383A3E")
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
    @State private var errorText: String?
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

    private var canRun: Bool {
        guard !busy, !notebooks.isEmpty else { return false }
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
                        if notebooks.isEmpty {
                            statusBanner("Keine exportierbaren Seiten.", color: Palette.labelSecondary)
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
        .presentationDetents([.large])
        .presentationBackground(Palette.surface)
        .presentationCornerRadius(28)
        .onChange(of: scope) { _, newScope in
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
            ShareItemsView(urls: shareURLs) {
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
                        .overlay { Circle().stroke(Color.white.opacity(0.10), lineWidth: 1) }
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
                Button { format = candidate } label: {
                    ZStack {
                        VStack(alignment: .leading, spacing: 3) {
                            Text(candidate.title)
                                .font(.system(size: 15, weight: .medium))
                                .foregroundStyle(isSelected ? Palette.selectedAccent : .white)
                                .lineLimit(1)
                            if candidate == .pdf {
                                Text(pdfMode == .editable ? "Bearbeitbar" : "Unveränderlich")
                                    .font(.system(size: 11))
                                    .foregroundStyle(isSelected ? Palette.selectedAccent.opacity(0.85) : Palette.subtitleGray)
                                    .lineLimit(1)
                            }
                        }
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)

                        Image(systemName: formatIcon(for: candidate))
                            .font(.system(size: 24, weight: .regular))
                            .foregroundStyle(isSelected ? Palette.selectedAccent : .white)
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

    private func formatIcon(for candidate: ExportFormat) -> String {
        switch candidate {
        case .pdf: return "doc.richtext"
        case .image: return "photo"
        case .native: return "square.and.pencil"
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

                Text("." + format.fileExtension)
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

    // MARK: - Export Action

    private func run() {
        errorText = nil
        busy = true
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 80_000_000)
            var urls: [URL] = []
            do {
                for item in notebooks {
                    let isSingle = single != nil
                    let options = ExportOptions(
                        format: format,
                        fileName: isSingle ? customName : nil,
                        pageIndices: isSingle ? chosenIndices(item) : nil,
                        includeBackground: includeBackground,
                        includeAnnotations: includeAnnotations,
                        zipImages: zipImages,
                        pdfMode: pdfMode
                    )
                    urls += try ExportRenderer.render(item: item, directory: store.directory(item.id), options: options)
                }
                busy = false
                shareURLs = urls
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
    }
}
