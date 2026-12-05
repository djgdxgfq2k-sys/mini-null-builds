import SwiftUI
import PhotosUI
import UniformTypeIdentifiers

/// Built-in school paper presets offered in the library Templates ("Marketplace") tab.
struct BuiltinPaperPreset: Identifiable, Equatable {
    let id: String
    let title: String
    let subtitle: String
    let paper: String
    let paperColor: String
    let width: Double
    let height: Double
    let coverColor: String?

    static let all: [BuiltinPaperPreset] = [
        BuiltinPaperPreset(id: "grid-a4", title: "Kariert (A4)", subtitle: "Mathe & Naturwissenschaften", paper: "grid", paperColor: "#FFFFFF", width: 595, height: 842, coverColor: "#2E4A7D"),
        BuiltinPaperPreset(id: "lined-a4", title: "Liniert schmal (A4)", subtitle: "Deutsch & Sprachen", paper: "lined", paperColor: "#FFFFFF", width: 595, height: 842, coverColor: "#C0392B"),
        BuiltinPaperPreset(id: "wide-a4", title: "Liniert breit (A4)", subtitle: "Mitschriften & Aufsätze", paper: "wide", paperColor: "#FFFFFF", width: 595, height: 842, coverColor: "#2F7D4A"),
        BuiltinPaperPreset(id: "dotted-a4", title: "Gepunktet (A4)", subtitle: "Skizzen & Zusammenfassungen", paper: "dotted", paperColor: "#FFFFFF", width: 595, height: 842, coverColor: "#8E5BB5"),
        BuiltinPaperPreset(id: "blank-a4", title: "Leer (A4)", subtitle: "Freies Zeichnen & Diagramme", paper: "blank", paperColor: "#FFFFFF", width: 595, height: 842, coverColor: "#754000"),
        BuiltinPaperPreset(id: "grid-dark", title: "Dunkel Kariert", subtitle: "Augenschonend im Dunkelmodus", paper: "grid", paperColor: "display-p3:#3F3B3B", width: 595, height: 842, coverColor: "#1D1B1B"),
        BuiltinPaperPreset(id: "lined-yellow", title: "Gelbes Schreibpapier", subtitle: "Klassischer Notizblock", paper: "lined", paperColor: "display-p3:#EEEEC5", width: 595, height: 842, coverColor: "#E9B949"),
        BuiltinPaperPreset(id: "grid-a4-landscape", title: "Kariert Querformat", subtitle: "Tabellen & Mindmaps", paper: "grid", paperColor: "#FFFFFF", width: 842, height: 595, coverColor: "#57D9F5")
    ]
}

/// Interactive template library shown in the "Marketplace" sidebar tab:
/// manages user PDF/image templates (`CustomTemplateStore`) and offers 1-tap creation from school paper presets.
@MainActor struct LibraryTemplatesView: View {
    @ObservedObject var store: LibraryStore
    @ObservedObject private var customStore = CustomTemplateStore.shared
    let openWhiteboardCreator: () -> Void
    @State private var importingPDF = false
    @State private var importingPhoto = false
    @State private var photoItem: PhotosPickerItem?
    @State private var localError: String?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 28) {
                VStack(alignment: .leading, spacing: 14) {
                    HStack(spacing: 12) {
                        VStack(alignment: .leading, spacing: 3) {
                            Text("Eigene Vorlagen").font(.system(size: 20, weight: .semibold))
                            Text("Importiere PDF- oder Bildvorlagen (z. B. Millimeterpapier, Vokabeltabellen) und erstelle direkt neue Notizbücher daraus.")
                                .font(.system(size: 13)).foregroundStyle(Theme.secondary)
                        }
                        Spacer()
                        Button { importingPDF = true } label: {
                            Label("PDF-Vorlage", systemImage: "doc.badge.plus").font(.system(size: 14, weight: .medium))
                                .padding(.horizontal, 14).frame(height: 36).background(Theme.libraryAccent, in: Capsule())
                        }
                        Button { importingPhoto = true } label: {
                            Label("Bild-Vorlage", systemImage: "photo.badge.plus").font(.system(size: 14, weight: .medium))
                                .padding(.horizontal, 14).frame(height: 36).background(Theme.pill, in: Capsule())
                        }
                    }
                    if let localError {
                        Text(localError).font(.system(size: 12)).foregroundStyle(.red)
                    }
                    if customStore.templates.isEmpty {
                        HStack(spacing: 14) {
                            Image(systemName: "doc.richtext").font(.system(size: 28)).foregroundStyle(Theme.accent)
                            VStack(alignment: .leading, spacing: 4) {
                                Text("Noch keine eigenen Vorlagen").font(.system(size: 14, weight: .semibold))
                                Text("Importierte Vorlagen stehen hier sowie im Editor unter „Vorlage wechseln“ bereit.").font(.system(size: 12)).foregroundStyle(Theme.secondary)
                            }
                            Spacer()
                        }.padding(16).background(Theme.pill, in: RoundedRectangle(cornerRadius: 16))
                    } else {
                        LazyVGrid(columns: [GridItem(.adaptive(minimum: 150, maximum: 190), spacing: 18)], alignment: .leading, spacing: 22) {
                            ForEach(customStore.templates) { tpl in
                                VStack(spacing: 8) {
                                    Button { createNotebook(from: tpl) } label: {
                                        CustomTemplateThumbnail(url: customStore.fileURL(for: tpl))
                                            .frame(width: 118, height: 154)
                                            .clipShape(RoundedRectangle(cornerRadius: 6))
                                            .overlay { RoundedRectangle(cornerRadius: 6).stroke(Theme.border, lineWidth: 1) }
                                    }
                                    HStack(spacing: 6) {
                                        Text(tpl.title).font(.system(size: 13, weight: .medium)).lineLimit(1)
                                        Spacer(minLength: 0)
                                        Button(role: .destructive) { customStore.delete(tpl.id) } label: {
                                            Image(systemName: "trash").font(.system(size: 12)).foregroundStyle(.red)
                                        }.accessibilityLabel("Vorlage \(tpl.title) löschen")
                                    }.frame(width: 118)
                                }.padding(12).background(Theme.pill, in: RoundedRectangle(cornerRadius: 14))
                            }
                        }
                    }
                }

                Divider().overlay(Theme.border)

                VStack(alignment: .leading, spacing: 14) {
                    Text("Schul- & Papiervorlagen").font(.system(size: 20, weight: .semibold))
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 168, maximum: 210), spacing: 18)], alignment: .leading, spacing: 20) {
                        ForEach(BuiltinPaperPreset.all) { preset in
                            Button { createNotebook(from: preset) } label: {
                                VStack(spacing: 10) {
                                    PaperTemplatePreview(paper: preset.paper, color: preset.paperColor, notebookCorners: true)
                                        .frame(width: preset.width > preset.height ? 128 : 96, height: preset.width > preset.height ? 92 : 132)
                                        .frame(height: 134)
                                    Text(preset.title).font(.system(size: 14, weight: .semibold)).lineLimit(1)
                                    Text(preset.subtitle).font(.system(size: 11)).foregroundStyle(Theme.secondary).lineLimit(2).multilineTextAlignment(.center)
                                }
                                .padding(14).frame(maxWidth: .infinity)
                                .background(Theme.pill, in: RoundedRectangle(cornerRadius: 16))
                            }
                        }
                    }
                }

                Divider().overlay(Theme.border)

                VStack(alignment: .leading, spacing: 14) {
                    Text("Lern- & Sonderformate").font(.system(size: 20, weight: .semibold))
                    HStack(spacing: 14) {
                        quickFormatCard(title: "Lernset (Karteikarten)", subtitle: "10 Vorder-/Rückseiten im A5-Querformat", symbol: "rectangle.on.rectangle.angled", color: Color(hex: "#3F8EF7")) {
                            if let item = StudyDocuments.createFlashcards(store: store, parent: nil) { store.open(item.id) }
                        }
                        quickFormatCard(title: "Textdokument", subtitle: "Leere Seite mit editierbarem Textfeld", symbol: "doc.plaintext", color: Color(hex: "#6FC35D")) {
                            if let item = StudyDocuments.createTextDocument(store: store, parent: nil) { store.open(item.id) }
                        }
                        quickFormatCard(title: "Whiteboard-Vorlagen", subtitle: "Diagramme, Brainstorming & Planung", symbol: "rectangle.3.group", color: Color(hex: "#E9B949")) {
                            openWhiteboardCreator()
                        }
                    }
                }
            }.padding(.horizontal, 20).padding(.top, 20).padding(.bottom, 40)
        }
        .scrollIndicators(.hidden)
        .fileImporter(isPresented: $importingPDF, allowedContentTypes: [.pdf]) { result in
            switch result {
            case .success(let url):
                do { _ = try customStore.importPDF(from: url); localError = nil }
                catch { localError = error.localizedDescription }
            case .failure(let error):
                if (error as NSError).code != NSUserCancelledError { localError = error.localizedDescription }
            }
        }
        .photosPicker(isPresented: $importingPhoto, selection: $photoItem, matching: .images)
        .onChange(of: photoItem) { _, selected in
            guard let selected else { return }
            Task {
                do {
                    guard let data = try await selected.loadTransferable(type: Data.self),
                          let image = UIImage(data: data) else { throw NotebookError.invalid("Bild konnte nicht geladen werden.") }
                    _ = try customStore.importImage(image)
                    localError = nil
                } catch { localError = error.localizedDescription }
                photoItem = nil
            }
        }
    }

    private func quickFormatCard(title: String, subtitle: String, symbol: String, color: Color, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 12) {
                Image(systemName: symbol).font(.system(size: 22)).foregroundStyle(color).frame(width: 40, height: 40).background(color.opacity(0.16), in: RoundedRectangle(cornerRadius: 10))
                VStack(alignment: .leading, spacing: 3) {
                    Text(title).font(.system(size: 14, weight: .semibold)).lineLimit(1)
                    Text(subtitle).font(.system(size: 11)).foregroundStyle(Theme.secondary).lineLimit(2)
                }
                Spacer(minLength: 0)
            }.padding(14).frame(maxWidth: .infinity, alignment: .leading).background(Theme.pill, in: RoundedRectangle(cornerRadius: 16))
        }
    }

    private func createNotebook(from preset: BuiltinPaperPreset) {
        guard var item = store.add(title: preset.title, parent: nil, color: "#FFFFFF") else { return }
        item.pages[0].paper = preset.paper
        item.pages[0].paperColor = preset.paperColor
        item.pages[0].width = preset.width
        item.pages[0].height = preset.height
        if let cover = preset.coverColor, let data = NotebookCover.make(color: cover) {
            try? data.write(to: NotebookCover.url(store.directory(item.id)), options: .atomic)
        }
        store.update(item, deferred: true)
        store.open(item.id)
    }

    private func createNotebook(from template: CustomTemplate) {
        let sourceURL = customStore.fileURL(for: template)
        do {
            let data = try Data(contentsOf: sourceURL)
            guard var item = store.add(title: template.title, parent: nil, color: "#FFFFFF") else { return }
            let pdfName = UUID().uuidString + ".pdf"
            try data.write(to: store.directory(item.id).appendingPathComponent(pdfName), options: .atomic)
            item.pages[0].paper = "blank"
            item.pages[0].pdf = pdfName
            item.pages[0].pdfPage = 0
            item.pages[0].width = template.width
            item.pages[0].height = template.height
            store.update(item)
            store.open(item.id)
        } catch {
            localError = error.localizedDescription
        }
    }
}

/// Overview shown in the "Geteilt" sidebar tab:
/// displays Dell-Server two-way sync status, quick sync action, notifications access,
/// customized folders with Goodnotes-parity context menus, recently modified notebooks,
/// and an honest collaboration note.
@MainActor struct LibrarySharedView: View {
    @ObservedObject var store: LibraryStore
    @ObservedObject var sync: LibrarySyncService
    let openSyncSettings: () -> Void
    let onSynced: () -> Void
    @ObservedObject private var notificationStore = NotificationStore.shared
    @ObservedObject private var appearanceStore = FolderAppearanceStore.shared
    @State private var showingNotifications = false
    @State private var folderCustomization: FolderCustomizationSheetTarget?
    @State private var folderContextID: String?

    private var recentNotebooks: [LibraryItem] {
        store.items
            .filter { !$0.folder && !store.isTrashed($0.id) }
            .sorted { $0.modified > $1.modified }
            .prefix(8)
            .map { $0 }
    }

    private var topFolders: [LibraryItem] {
        store.items
            .filter { $0.folder && !store.isTrashed($0.id) }
            .sorted { $0.title.localizedCaseInsensitiveCompare($1.title) == .orderedAscending }
            .prefix(8)
            .map { $0 }
    }

    private var syncStatusText: String {
        switch sync.state {
        case .idle:
            if let last = sync.lastSynced { return "Zuletzt synchronisiert: \(Theme.libraryDate.string(from: last))" }
            return "Noch nicht mit dem Dell-Server synchronisiert."
        case .syncing(let message): return message
        case .synced(let date, let up, let down):
            return "Synchronisiert (\(Theme.libraryDate.string(from: date))): \(up) hochgeladen, \(down) heruntergeladen."
        case .failed(let message): return "Fehler: \(message)"
        }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 24) {
                VStack(alignment: .leading, spacing: 12) {
                    HStack(spacing: 12) {
                        Image(systemName: "arrow.triangle.2.circlepath.icloud").font(.system(size: 28)).foregroundStyle(Theme.accent)
                        VStack(alignment: .leading, spacing: 4) {
                            Text("Server-Synchronisation").font(.system(size: 17, weight: .semibold))
                            Text(syncStatusText).font(.system(size: 13)).foregroundStyle(Theme.secondary)
                        }
                        Spacer()
                        Button {
                            showingNotifications.toggle()
                        } label: {
                            HStack(spacing: 6) {
                                Image(systemName: "bell")
                                Text("Benachrichtigungen")
                                if notificationStore.unreadCount > 0 {
                                    Text("\(notificationStore.unreadCount)")
                                        .font(.system(size: 11, weight: .bold))
                                        .padding(.horizontal, 6)
                                        .padding(.vertical, 1)
                                        .background(Theme.accent, in: Capsule())
                                }
                            }
                            .font(.system(size: 14, weight: .medium))
                            .padding(.horizontal, 14)
                            .frame(height: 36)
                            .background(Color(hex: "#383A3D"), in: Capsule())
                        }
                        .goodnotesPopover(isPresented: $showingNotifications, arrowEdge: .top) {
                            NotificationsSheetView(store: notificationStore) {
                                showingNotifications = false
                            }
                        }
                        Button {
                            Task {
                                await sync.sync(store: store)
                                recordSyncNotification()
                                onSynced()
                            }
                        } label: {
                            if sync.isSyncing {
                                ProgressView().controlSize(.small).tint(.white).padding(.horizontal, 18).frame(height: 36).background(Theme.libraryAccent, in: Capsule())
                            } else {
                                Label("Jetzt synchronisieren", systemImage: "arrow.triangle.2.circlepath").font(.system(size: 14, weight: .medium))
                                    .padding(.horizontal, 14).frame(height: 36).background(Theme.libraryAccent, in: Capsule())
                            }
                        }.disabled(sync.isSyncing)
                        Button("Verbindung …", action: openSyncSettings)
                            .font(.system(size: 14)).padding(.horizontal, 14).frame(height: 36).background(Color(hex: "#383A3D"), in: Capsule())
                    }
                    Text("Live-Zusammenarbeit per Link wird ohne Cloud-Kollaborationsdienst nicht unterstützt. Du kannst Notizbücher jederzeit mit deinem Dell-Server synchronisieren oder über das Optionen-Menü als PDF, Bild oder .nullmini-Datei teilen.")
                        .font(.system(size: 12)).foregroundStyle(Theme.secondary)
                }.padding(18).background(Theme.pill, in: RoundedRectangle(cornerRadius: 18))

                if !topFolders.isEmpty {
                    VStack(alignment: .leading, spacing: 12) {
                        Text("Ordner").font(.system(size: 18, weight: .semibold))
                        LazyVGrid(columns: [GridItem(.adaptive(minimum: 150, maximum: 190), spacing: 16)], alignment: .leading, spacing: 18) {
                            ForEach(topFolders) { folderItem in
                                VStack(spacing: 8) {
                                    FolderThumbnailView(item: folderItem, appearanceStore: appearanceStore)
                                        .frame(width: 112, height: 96)
                                    HStack(spacing: 4) {
                                        Text(folderItem.title)
                                            .font(.system(size: 13.5, weight: .medium))
                                            .lineLimit(1)
                                        Button {
                                            folderContextID = folderItem.id
                                        } label: {
                                            Image(systemName: "chevron.down")
                                                .font(.system(size: 10, weight: .semibold))
                                                .foregroundStyle(Theme.secondary)
                                                .frame(width: 22, height: 24)
                                        }
                                        .accessibilityLabel("Optionen für \(folderItem.title)")
                                        .goodnotesPopover(
                                            isPresented: Binding(
                                                get: { folderContextID == folderItem.id },
                                                set: { if !$0 { folderContextID = nil } }
                                            ),
                                            arrowEdge: .top
                                        ) {
                                            VStack(spacing: 0) {
                                                FolderOptionMenuRows(
                                                    item: folderItem,
                                                    onCustomizeColor: {
                                                        folderContextID = nil
                                                        folderCustomization = .color(folderItem)
                                                    },
                                                    onCustomizeSymbol: {
                                                        folderContextID = nil
                                                        folderCustomization = .symbol(folderItem)
                                                    },
                                                    onOpenInNewWindow: {
                                                        folderContextID = nil
                                                        FolderWindowLauncher.openInNewWindow(folderID: folderItem.id, title: folderItem.title)
                                                    }
                                                )
                                            }
                                            .padding(.vertical, 6)
                                            .frame(width: 260)
                                            .background(Theme.pill)
                                            .presentationBackground(Theme.pill)
                                            .presentationCompactAdaptation(.popover)
                                        }
                                    }
                                }
                                .padding(12)
                                .frame(maxWidth: .infinity)
                                .background(Theme.pill, in: RoundedRectangle(cornerRadius: 16))
                                .contextMenu {
                                    FolderContextMenuActions(
                                        item: folderItem,
                                        onCustomizeColor: { folderCustomization = .color(folderItem) },
                                        onCustomizeSymbol: { folderCustomization = .symbol(folderItem) },
                                        onOpenInNewWindow: {
                                            FolderWindowLauncher.openInNewWindow(folderID: folderItem.id, title: folderItem.title)
                                        }
                                    )
                                }
                            }
                        }
                    }
                }

                if !recentNotebooks.isEmpty {
                    VStack(alignment: .leading, spacing: 12) {
                        Text("Zuletzt bearbeitete Notizbücher").font(.system(size: 18, weight: .semibold))
                        VStack(spacing: 0) {
                            ForEach(recentNotebooks) { book in
                                Button { store.open(book.id) } label: {
                                    HStack(spacing: 14) {
                                        Image(systemName: book.kind == .whiteboard ? "rectangle.3.group" : "book.closed.fill")
                                            .font(.system(size: 20)).foregroundStyle(Theme.accent).frame(width: 28)
                                        VStack(alignment: .leading, spacing: 3) {
                                            Text(book.title).font(.system(size: 15, weight: .medium)).foregroundStyle(.white)
                                            let path = LibraryOperations.folderPathLabel(for: book.parent, lookup: { store.item($0) })
                                            Text(path.isEmpty ? "Dokumente · \(Theme.libraryDate.string(from: book.modified))" : "\(path) · \(Theme.libraryDate.string(from: book.modified))")
                                                .font(.system(size: 12)).foregroundStyle(Theme.secondary)
                                        }
                                        Spacer()
                                        Text("\(book.pages.count) S.").font(.system(size: 12)).foregroundStyle(Theme.secondary)
                                    }.padding(.vertical, 12).padding(.horizontal, 16).contentShape(Rectangle())
                                }
                                if book.id != recentNotebooks.last?.id { Divider().overlay(Theme.border).padding(.leading, 58) }
                            }
                        }.background(Theme.pill, in: RoundedRectangle(cornerRadius: 16))
                    }
                }
            }.padding(.horizontal, 20).padding(.top, 20).padding(.bottom, 40)
        }
        .scrollIndicators(.hidden)
        .folderCustomizationSheets(target: $folderCustomization, store: store, appearanceStore: appearanceStore)
    }

    private func recordSyncNotification() {
        switch sync.state {
        case .synced(_, let up, let down):
            notificationStore.post(
                title: "Synchronisation abgeschlossen",
                message: "\(up) hochgeladen, \(down) heruntergeladen.",
                category: .sync
            )
        case .failed(let message):
            notificationStore.post(
                title: "Synchronisation fehlgeschlagen",
                message: message,
                category: .sync
            )
        default:
            break
        }
    }
}

/// Reusable bell button with unread indicator that presents `NotificationsSheetView` in a Goodnotes popover.
@MainActor struct LibraryNotificationsPopoverButton: View {
    @ObservedObject var store: NotificationStore
    @State private var isPresented = false

    init(store: NotificationStore = .shared) {
        self.store = store
    }

    var body: some View {
        Button {
            isPresented.toggle()
        } label: {
            ZStack(alignment: .topTrailing) {
                Image(systemName: "bell")
                    .font(.system(size: 22))
                    .frame(width: 54, height: 40)
                if store.unreadCount > 0 {
                    Circle()
                        .fill(Theme.accent)
                        .frame(width: 8, height: 8)
                        .offset(x: -14, y: 8)
                }
            }
        }
        .accessibilityLabel("Benachrichtigungen")
        .goodnotesPopover(isPresented: $isPresented) {
            NotificationsSheetView(store: store) {
                isPresented = false
            }
        }
    }
}

/// Identifies which folder customization sheet (`Farbe anpassen` or `Symbol festlegen`) is presented.
enum FolderCustomizationSheetTarget: Identifiable, Equatable {
    case color(LibraryItem)
    case symbol(LibraryItem)

    var id: String {
        switch self {
        case .color(let item): return "color-\(item.id)"
        case .symbol(let item): return "symbol-\(item.id)"
        }
    }
}

/// Goodnotes-parity folder option rows for popover menus (`Farbe anpassen`, `Symbol festlegen`, `In neuem Fenster öffnen`).
@MainActor struct FolderOptionMenuRows: View {
    let item: LibraryItem
    let onCustomizeColor: () -> Void
    let onCustomizeSymbol: () -> Void
    let onOpenInNewWindow: () -> Void

    var body: some View {
        Group {
            row("Farbe anpassen", symbol: "paintpalette", action: onCustomizeColor)
            row("Symbol festlegen", symbol: "star.square", action: onCustomizeSymbol)
            row("In neuem Fenster öffnen", symbol: "macwindow.badge.plus", action: onOpenInNewWindow)
        }
    }

    private func row(_ label: String, symbol: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack {
                Text(label)
                Spacer()
                Image(systemName: symbol)
            }
            .font(.system(size: 15))
            .foregroundStyle(.white)
            .padding(.horizontal, 17)
            .frame(height: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(.solidPlain)
    }
}

/// Goodnotes-parity folder context menu actions (`Farbe anpassen`, `Symbol festlegen`, `In neuem Fenster öffnen`).
@MainActor struct FolderContextMenuActions: View {
    let item: LibraryItem
    let onCustomizeColor: () -> Void
    let onCustomizeSymbol: () -> Void
    let onOpenInNewWindow: () -> Void

    var body: some View {
        Group {
            Button("Farbe anpassen", systemImage: "paintpalette", action: onCustomizeColor)
            Button("Symbol festlegen", systemImage: "star.square", action: onCustomizeSymbol)
            Button("In neuem Fenster öffnen", systemImage: "macwindow.badge.plus", action: onOpenInNewWindow)
        }
    }
}

extension View {
    /// Presents `FolderColorCustomizationSheet` or `FolderSymbolCustomizationSheet` for a folder item
    /// and syncs updates to both `FolderAppearanceStore` and `LibraryStore`.
    @MainActor func folderCustomizationSheets(
        target: Binding<FolderCustomizationSheetTarget?>,
        store: LibraryStore,
        appearanceStore: FolderAppearanceStore = .shared
    ) -> some View {
        sheet(item: target) { active in
            switch active {
            case .color(let item):
                FolderColorCustomizationSheet(
                    folderID: item.id,
                    folderTitle: item.title,
                    fallbackColor: item.color,
                    fallbackSymbol: item.symbol,
                    appearanceStore: appearanceStore
                ) { newColor in
                    if var updated = store.item(item.id) {
                        updated.color = newColor
                        store.update(updated, deferred: true)
                    }
                }
            case .symbol(let item):
                FolderSymbolCustomizationSheet(
                    folderID: item.id,
                    folderTitle: item.title,
                    fallbackColor: item.color,
                    fallbackSymbol: item.symbol,
                    appearanceStore: appearanceStore
                ) { newSymbol in
                    if var updated = store.item(item.id) {
                        updated.symbol = newSymbol
                        store.update(updated, deferred: true)
                    }
                }
            }
        }
    }
}
