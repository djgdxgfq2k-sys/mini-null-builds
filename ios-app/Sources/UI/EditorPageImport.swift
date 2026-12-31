import SwiftUI
import PhotosUI
import UniformTypeIdentifiers

enum PageMediaKind: Equatable { case templates, pdf, photos, pageImage, scan, camera }
struct PageMediaRequest: Identifiable, Equatable {
    let id = UUID()
    let kind: PageMediaKind
    let anchorID: String
    let position: Int
}

@MainActor struct EditorPageImport: ViewModifier {
    @EnvironmentObject private var store: LibraryStore
    let bookID: String
    let commands: CanvasCommands
    @Binding var pageIndex: Int
    @Binding var request: PageMediaRequest?
    /// Called after a scan or camera import created a page: the scanned images and the new page's index (companion solve offer).
    var onScanImported: (([UIImage], Int) -> Void)? = nil
    @State private var activeRequest: PageMediaRequest?
    @State private var photo: PhotosPickerItem?
    @State private var busy = false
    func body(content: Content) -> some View {
        content
            .onChange(of: request, initial: true) { _, target in if let target { activeRequest = target; if target.kind == .photos || target.kind == .pageImage { photo = nil } } }
            .fileImporter(isPresented: presented(.pdf), allowedContentTypes: [.pdf]) { result in
                guard let target = activeRequest else { return }; request = nil
                switch result { case .success(let url): insert(url, target: target); case .failure(let error): if (error as NSError).code != NSUserCancelledError { store.error = error.localizedDescription } }
            }
            .photosPicker(isPresented: Binding(get: { request?.kind == .photos || request?.kind == .pageImage }, set: { if !$0 { request = nil } }), selection: $photo, matching: .images)
            .onChange(of: photo) { _, selected in
                guard let selected, let target = activeRequest else { return }; busy = target.kind != .pageImage
                Task {
                    do {
                        guard let data = try await selected.loadTransferable(type: Data.self), let image = UIImage(data: data) else { throw NotebookError.invalid("Das Bild konnte nicht geladen werden.") }
                        if target.kind == .pageImage {
                            request = nil
                            commands.insertImage(image)
                        } else {
                            insert([image], target: target)
                        }
                    } catch { busy = false; request = nil; store.error = error.localizedDescription }
                }
            }
            .fullScreenCover(isPresented: presented(.scan)) {
                DocumentScanner { result in
                    guard let target = activeRequest else { return }; request = nil
                    switch result { case .success(let images): insert(images, target: target); case .failure(let error): store.error = error.localizedDescription }
                }.ignoresSafeArea()
            }
            .fullScreenCover(isPresented: presented(.camera)) { DocumentCamera { images in guard let target = activeRequest else { return }; request = nil; insert(images, target: target) }.ignoresSafeArea() }
            .sheet(isPresented: presented(.templates)) {
                PageTemplateChooser(
                    insert: { paper, color in
                        guard let target = activeRequest else { return }; request = nil
                        commands.afterInput {
                            do { pageIndex = try PageEditing.insert(relativeTo: target.anchorID, after: target.position != 0, bookID: bookID, store: store, paper: paper, paperColor: color, atEnd: target.position == 2) }
                            catch { store.error = error.localizedDescription }
                        }
                    },
                    insertCustomPDF: { url in
                        guard let target = activeRequest else { return }; request = nil
                        insert(url, target: target)
                    }
                )
            }
            .overlay {
                ZStack {
                    if busy { ZStack { Color.black.opacity(0.2).ignoresSafeArea(); ProgressView("Seiten werden hinzugefügt …").padding(24).background(Theme.pill, in: RoundedRectangle(cornerRadius: 18)) }.transition(.opacity) }
                }
                .editorAnimation(EditorMotion.subbar, value: busy)
            }
    }
    private func presented(_ kind: PageMediaKind) -> Binding<Bool> { Binding(get: { request?.kind == kind }, set: { if !$0 { request = nil } }) }
    private func insert(_ images: [UIImage], target: PageMediaRequest) {
        guard !images.isEmpty else { busy = false; return }
        // Smart-Scan: flatten angled shots, remove shadows/glare (whiteboard -> clean page) before the PDF is made.
        if SmartScanSettings.enabled, [.scan, .camera, .photos].contains(target.kind) {
            busy = true
            Task { insertPrepared(await SmartScanService.cleanAll(images), target: target) }
            return
        }
        insertPrepared(images, target: target)
    }
    private func insertPrepared(_ images: [UIImage], target: PageMediaRequest) {
        do { let url = try DocumentMediaPDF.write(images); insert(url, target: target, temporary: true, scanned: (target.kind == .scan || target.kind == .camera) ? images : nil) }
        catch { busy = false; store.error = error.localizedDescription }
    }
    private func insert(_ url: URL, target: PageMediaRequest, temporary: Bool = false, scanned: [UIImage]? = nil) {
        busy = true
        commands.afterInput(onFailure: { busy = false; request = nil; if temporary { try? FileManager.default.removeItem(at: url) } }) {
            defer { busy = false; request = nil; if temporary { try? FileManager.default.removeItem(at: url) } }
            do {
                pageIndex = try PageEditing.insertPDF(url, relativeTo: target.anchorID, position: target.position, bookID: bookID, store: store)
                if let scanned { onScanImported?(scanned, pageIndex) }
            }
            catch { store.error = error.localizedDescription }
        }
    }
}

@MainActor private struct PageTemplateChooser: View {
    @Environment(\.dismiss) private var dismiss
    @ObservedObject private var customStore = CustomTemplateStore.shared
    let insert: (String, String) -> Void
    let insertCustomPDF: (URL) -> Void
    @State private var color = "#FFFFFF"
    private let papers = [("blank", "Leer"), ("dotted", "Gepunktet"), ("grid", "Kariert"), ("lined", "Liniert schmal"), ("wide", "Liniert breit"), (HandwritingTestPage.paper, "Schreibtest")]
    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 24) {
                    Picker("Papierfarbe", selection: $color) { Text("Weiß").tag("#FFFFFF"); Text("Gelb").tag("#F7F6E9"); Text("Dunkel").tag("#3F3B3B") }.pickerStyle(.segmented)
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 120))], spacing: 24) {
                        ForEach(papers, id: \.0) { paper, title in Button { insert(paper, color); dismiss() } label: { VStack(spacing: 12) { PaperTemplatePreview(paper: paper, color: color).frame(width: 95, height: 135); Text(title).font(.reference(13)) } } }
                    }
                    if !customStore.templates.isEmpty {
                        VStack(alignment: .leading, spacing: 14) {
                            Text("EIGENE VORLAGEN").font(.reference(11, .semibold)).foregroundStyle(Theme.secondary).frame(maxWidth: .infinity, alignment: .leading)
                            LazyVGrid(columns: [GridItem(.adaptive(minimum: 120))], spacing: 20) {
                                ForEach(customStore.templates) { tpl in
                                    Button {
                                        insertCustomPDF(customStore.fileURL(for: tpl))
                                        dismiss()
                                    } label: {
                                        VStack(spacing: 8) {
                                            CustomTemplateThumbnail(url: customStore.fileURL(for: tpl)).frame(width: 95, height: 135)
                                                .clipShape(RoundedRectangle(cornerRadius: 4))
                                                .overlay { RoundedRectangle(cornerRadius: 4).stroke(Theme.border, lineWidth: 1) }
                                            Text(tpl.title).font(.reference(13)).lineLimit(1)
                                        }
                                    }
                                }
                            }
                        }
                    }
                }.padding(24)
            }.goodnotesSheet().navigationTitle("Vorlagen").navigationBarTitleDisplayMode(.inline)
                .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Abbrechen") { dismiss() } } }
        }.presentationDetents([.medium, .large])
    }
}
