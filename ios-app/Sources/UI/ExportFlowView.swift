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

/// Export options sheet (Goodnotes style): format, file name, pages, background / annotations, preview.
/// Used by the notebook share popover, the page sidebar, the library cover menu and library multi-select.
@MainActor struct ExportFlowView: View {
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
        guard single != nil else { return "\(notebooks.count) Dokumente exportieren" }
        switch scope {
        case .currentPage: return "Ausgewählte Seite exportieren"
        case .selection: return "Seiten exportieren"
        case .all: return "Alle Seiten exportieren"
        }
    }

    var body: some View {
        NavigationStack {
            Form {
                Section { formatTiles.listRowBackground(Color.clear).listRowInsets(EdgeInsets(top: 6, leading: 0, bottom: 6, trailing: 0)) }
                if let item = single { detailsSection(item) }
                if format != .native { optionsSection }
                if notebooks.isEmpty {
                    Section { Text("Keine exportierbaren Seiten.").foregroundStyle(Theme.secondary).listRowBackground(Theme.pill) }
                }
                if let errorText {
                    Section { Text(errorText).foregroundStyle(.red).listRowBackground(Theme.pill) }
                }
            }
            .goodnotesSheet()
            .navigationTitle(sheetTitle)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Abbrechen") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    if busy { ProgressView() } else { Button("Fertig") { run() }.disabled(!canRun) }
                }
            }
            .onChange(of: scope) { _, newScope in
                if newScope == .selection, selection.isEmpty { pickingPages = true }
            }
            .onAppear {
                // "Seiten auswählen …" opens straight into the page picker once the sheet has settled.
                guard request.scope == .selection, selection.isEmpty, single != nil else { return }
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { pickingPages = true }
            }
        }
        .presentationDetents([.large])
        .sheet(isPresented: $pickingPages) {
            if let item = single {
                PDFExportRangeSheet(pages: item.pages, currentIndex: min(max(0, request.currentIndex), max(0, item.pages.count - 1)), confirmTitle: "Übernehmen") { indices in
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

    private var formatTiles: some View {
        HStack(spacing: 12) {
            ForEach(ExportFormat.allCases) { candidate in
                Button { format = candidate } label: {
                    VStack(spacing: 6) {
                        Image(systemName: candidate.symbol).font(.system(size: 26))
                        Text(candidate.title).font(.system(size: 15, weight: .semibold))
                        Text(candidate.subtitle).font(.system(size: 11)).foregroundStyle(Theme.secondary)
                    }
                    .frame(maxWidth: .infinity).padding(.vertical, 14)
                    .background(format == candidate ? Theme.libraryAccent.opacity(0.35) : Theme.pill, in: RoundedRectangle(cornerRadius: 12))
                    .overlay { RoundedRectangle(cornerRadius: 12).stroke(format == candidate ? Theme.accent : Theme.border, lineWidth: format == candidate ? 2 : 1) }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(candidate.title)
            }
        }
    }

    @ViewBuilder private func detailsSection(_ item: LibraryItem) -> some View {
        let indices = chosenIndices(item)
        let automatic = ExportNaming.defaultName(title: item.title, pageIndices: indices, totalPages: item.pages.count)
        Section {
            HStack(spacing: 14) {
                let previewIndex = min(max(0, indices?.first ?? request.currentIndex), max(0, item.pages.count - 1))
                if item.pages.indices.contains(previewIndex) {
                    NotebookPreview(page: item.pages[previewIndex], directory: store.directory(item.id))
                        .frame(width: 72, height: 100)
                }
                VStack(alignment: .leading, spacing: 4) {
                    Text(item.title).font(.system(size: 15, weight: .semibold)).lineLimit(2)
                    Text("\(exportedPageCount(item)) von \(item.pages.count) Seiten").font(.system(size: 13)).foregroundStyle(Theme.secondary)
                }
                Spacer()
            }
            .listRowBackground(Theme.pill)
            HStack {
                Text("Dateiname")
                TextField(automatic, text: $customName)
                    .multilineTextAlignment(.trailing)
                    .autocorrectionDisabled()
                    .textInputAutocapitalization(.never)
                Text("." + format.fileExtension).foregroundStyle(Theme.secondary)
            }
            .listRowBackground(Theme.pill)
            if format != .native {
                Picker("Seiten", selection: $scope) {
                    Text("Diese Seite").tag(ExportScope.currentPage)
                    Text("Alle").tag(ExportScope.all)
                    Text("Auswahl").tag(ExportScope.selection)
                }
                .pickerStyle(.segmented)
                .listRowBackground(Theme.pill)
                if scope == .selection {
                    Button { pickingPages = true } label: {
                        HStack { Text("Seiten auswählen …"); Spacer(); Text("\(selection.count)").foregroundStyle(Theme.secondary); Image(systemName: "chevron.right").font(.system(size: 12)).foregroundStyle(Theme.secondary) }
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .listRowBackground(Theme.pill)
                }
            }
        }
    }

    private var optionsSection: some View {
        Section {
            Toggle("Seitenhintergrund einschließen", isOn: $includeBackground).listRowBackground(Theme.pill)
            Toggle("Anmerkungen einschließen", isOn: $includeAnnotations).listRowBackground(Theme.pill)
            if format == .pdf, includeAnnotations {
                Picker("PDF-Datenformat", selection: $pdfMode) {
                    ForEach(PDFExportMode.allCases) { Text($0.title).tag($0) }
                }.pickerStyle(.segmented).listRowBackground(Theme.pill)
                Text(pdfMode.detail).font(.system(size: 12)).foregroundStyle(Theme.secondary).listRowBackground(Theme.pill)
            }
            if format == .image, notebooks.contains(where: { exportedPageCount($0) > 1 }) {
                Toggle("Bild als Zip-Datei exportieren", isOn: $zipImages).listRowBackground(Theme.pill)
            }
        }
    }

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
