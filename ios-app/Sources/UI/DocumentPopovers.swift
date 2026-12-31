import SwiftUI

struct PageAddPopover: View {
    let insert: (String, Int) -> Void
    let currentPaper: String
    let paperColor: String
    let importMedia: (PageMediaKind, Int) -> Void
    /// Nil asks the device; a capture sets these to show the rows as on an iPad with a camera.
    private let canScan: Bool?
    private let canUseCamera: Bool?
    @State private var position = 1
    init(currentPaper: String = "grid", paperColor: String = "#FFFFFF", importMedia: @escaping (PageMediaKind, Int) -> Void = { _, _ in }, canScan: Bool? = nil, canUseCamera: Bool? = nil, insert: @escaping (String, Int) -> Void) { self.currentPaper = currentPaper; self.paperColor = paperColor; self.importMedia = importMedia; self.canScan = canScan; self.canUseCamera = canUseCamera; self.insert = insert }
    private var papers: [(String, String)] { [(currentPaper, "Aktuelle Vorlage"), ("lined", "Liniert schmal"), ("wide", "Liniert breit")] }
    var body: some View {
        PopoverScrollScaffold(title: "Seite hinzufügen", fadeHeight: 63) {
            VStack(alignment: .leading, spacing: 0) {
                ReferenceSegmentedControl(titles: ["Vor dieser", "Nach dieser", "Letzte Seite"], selection: $position, height: 32, font: .reference(12), tracking: ReferenceFont.tracking(for: 12, available: ReferenceFont.isAvailable))
                VStack(alignment: .leading, spacing: 8) {
                    Text("Neue Vorlagen").font(.reference(15, .semibold)).referenceTracking(15, .semibold)
                        .frame(height: 18)
                    Text("Die hier gezeigten Vorlagen übernehmen wenn möglich die Eigenschaften der aktuellen Seite.")
                        .font(.reference(12)).referenceTracking(12)
                        .foregroundStyle(PopoverPalette.secondaryText)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(.horizontal, 8)
                .padding(.top, 15.5)
                HStack(alignment: .top, spacing: 32.5) {
                    ForEach(papers, id: \.1) { paper, title in
                        templateCard(paper: paper, title: title)
                    }
                }
                .padding(.leading, 4.5)
                .padding(.top, 15.5)
                VStack(spacing: 0) {
                    mediaRow(.templates, "Mehr Vorlagen …", asset: "files/file-04", height: 52)
                    mediaDivider
                    mediaRow(.photos, "Bild", asset: "images/image-01")
                    mediaDivider
                    mediaRow(.scan, "Dokumente scannen", asset: "newDocumentPopover/scan-document", catalog: OriginalAssets.toolbar, enabled: canScan ?? DocumentMediaPDF.canScan)
                    mediaDivider
                    mediaRow(.camera, "Foto aufnehmen", asset: "images/camera-01", enabled: canUseCamera ?? DocumentMediaPDF.canUseCamera)
                    mediaDivider
                    mediaRow(.pdf, "Importieren", asset: "general/download-01")
                }
                .background(PopoverPalette.addPageCard, in: RoundedRectangle(cornerRadius: PopoverPalette.cardRadius, style: .continuous))
                .padding(.top, 26.5)
            }
            .padding(.leading, 16)
            .padding(.trailing, 16)
            .padding(.top, 0.5)
            .padding(.bottom, 10)
        }
        .frame(width: 390)
        .frame(idealHeight: 650, maxHeight: 650)
        .foregroundStyle(.white)
        .background(PopoverPalette.surface)
        .paintsPopover(PopoverPalette.surface)
        .buttonStyle(.solidPlain)
    }
    private func templateCard(paper: String, title: String) -> some View {
        let shape: UnevenRoundedRectangle = UnevenRoundedRectangle(topLeadingRadius: 2, bottomLeadingRadius: 2, bottomTrailingRadius: 9, topTrailingRadius: 9, style: .continuous)
        return Button { insert(paper, position) } label: {
            VStack(spacing: 16) {
                PaperTemplatePreview(paper: paper, color: paperColor)
                    .frame(width: 90.5, height: 128)
                    .clipShape(shape)
                    // The references show no rim, only a faint glow around the sheet.
                    .shadow(color: Color.white.opacity(0.06), radius: 4)
                Text(title)
                    .font(.reference(12)).referenceTracking(12)
                    .lineLimit(1)
                    .fixedSize()
                    .frame(width: 90.5, height: 16)
            }
        }
    }
    private var mediaDivider: some View { PopoverDivider(color: PopoverPalette.addPageDivider, leading: 54, trailing: 16) }
    private func mediaRow(_ kind: PageMediaKind, _ title: String, asset: String, catalog: Bundle? = OriginalAssets.icons, enabled: Bool = true, height: CGFloat = 55) -> some View {
        Button { importMedia(kind, position) } label: { HStack(spacing: 11.5) { OriginalIcon(name: asset, catalog: catalog, size: 24).frame(width: 24); Text(title).font(.reference(15)).referenceTracking(15); Spacer() }.padding(.leading, 19).padding(.trailing, 16).frame(height: height).contentShape(Rectangle()) }.disabled(!enabled).opacity(enabled ? 1 : 0.4)
    }
}

/// The 1 pt card separator of the reference popovers. It takes no layout height, so row pitch stays exact.
private struct PopoverDivider: View {
    var color: Color = PopoverPalette.divider
    let leading: CGFloat
    let trailing: CGFloat
    var body: some View {
        Color.clear
            .frame(height: 0)
            // The line lies above the boundary, on whole points, as in the references.
            .overlay(alignment: .bottom) {
                Rectangle()
                    .fill(color)
                    .frame(height: 1)
                    .padding(.leading, leading)
                    .padding(.trailing, trailing)
            }
            .zIndex(1)
    }
}

/// Popover body whose content scrolls under the title and fades out there. At rest nothing sits under the fade.
private struct PopoverScrollScaffold<Content: View>: View {
    let title: String
    var headerHeight: CGFloat = 63
    /// Reaches down to the first content at rest, so the resting picture is untouched.
    let fadeHeight: CGFloat
    var startsAtBottom: Bool = false
    @ViewBuilder let content: Content

    var body: some View {
        ZStack(alignment: .top) {
            ScrollView {
                content.padding(.top, headerHeight)
            }
            .scrollIndicators(.hidden)
            .defaultScrollAnchor(startsAtBottom ? .bottom : .top)
            fade
            Text(title)
                .font(.reference(17, .semibold)).referenceTracking(17, .semibold)
                .foregroundStyle(.white)
                .frame(maxWidth: .infinity)
                .frame(height: headerHeight)
                // Swallows taps so rows scrolled under the title cannot be hit.
                .contentShape(Rectangle())
                .onTapGesture {}
        }
    }

    private var fade: some View {
        let surface: Color = PopoverPalette.surface
        let stops: [Gradient.Stop] = [
            Gradient.Stop(color: surface.opacity(0.92), location: 0),
            Gradient.Stop(color: surface.opacity(0.87), location: 0.3),
            Gradient.Stop(color: surface.opacity(0.67), location: 0.47),
            Gradient.Stop(color: surface.opacity(0.4), location: 0.6),
            Gradient.Stop(color: surface.opacity(0.22), location: 0.75),
            Gradient.Stop(color: surface.opacity(0), location: 1)
        ]
        return LinearGradient(stops: stops, startPoint: .top, endPoint: .bottom)
            .frame(height: fadeHeight)
            .allowsHitTesting(false)
    }
}

/// What the audience sees while presenting. Remembered; no external-display output reads it yet.
enum PresentationMirrorMode: String, CaseIterable {
    case screen, pageCrop, fullPage
}

private enum PopoverPalette {
    static let surface = Theme.surface
    static let card = Theme.card
    static let divider = Theme.divider
    static let secondaryText = Color(hex: "#8E8E93")
    static let chevron = Color(hex: "#6E6E73")
    static let checkmark = Color(referenceHex: "#3F8EF7")
    static let addPageCard = Color(referenceHex: "#2C2C2D")
    static let addPageDivider = Color(referenceHex: "#404042")
    static let destructive = Theme.destructive
    static let sectionHeader = Color(hex: "#98989E")
    static let width: CGFloat = 338.5
    static let cardRadius: CGFloat = 26
    static let rowHeight: CGFloat = 52
}

struct ExportPopover: View {
    static let title = EditorChromeLabels.shareAndExport
    static let exportSectionTitle = "Exportieren"
    static let notebookSectionTitle = "Notizbuch"

    let exportPage: () -> Void
    let exportAll: () -> Void
    @ObservedObject var privacy = GoodnotesSettingsStore.shared
    let exportNative: () -> Void
    let exportOriginal: (() -> Void)?
    let printDocument: () -> Void
    var exportRange: (() -> Void)? = nil
    /// When set, "Drucken" is split into "Diese Seite drucken" / "Alles drucken".
    var printPage: (() -> Void)? = nil
    /// No server-side collaboration exists: shares the notebook file (.nullmini) so others get their own copy.
    var shareLink: (() -> Void)? = nil
    /// Opens scrolled to the presentation rows (used by the reference capture).
    var startsAtBottom: Bool = false

    @AppStorage("nullmini.presentationMode") private var presentationMode: PresentationMirrorMode = .pageCrop

    var body: some View {
        PopoverScrollScaffold(title: Self.title, fadeHeight: 90, startsAtBottom: startsAtBottom) {
            VStack(alignment: .leading, spacing: 26.5) {
                section(title: "Zusammenarbeit") {
                    if shareLink != nil || exportOriginal != nil || exportRange != nil {
                        Menu {
                            Button("Als NullMini-Notizbuch teilen", action: exportNative)
                                .disabled(privacy.state.stripMetadataOnExport)
                            if let shareLink {
                                Button("Link/Kopie teilen", action: shareLink).disabled(privacy.state.stripMetadataOnExport)
                            }
                            if let exportRange {
                                Button("Seiten auswählen …", action: exportRange)
                            }
                            if let exportOriginal {
                                Button("Unverändertes Goodnotes-Original", action: exportOriginal).disabled(privacy.state.stripMetadataOnExport)
                            }
                        } label: {
                            shareRow
                        }
                    } else {
                        Button(action: exportNative) {
                            shareRow
                        }.disabled(privacy.state.stripMetadataOnExport)
                    }
                }

                section(title: "Export") {
                    Button(action: exportPage) {
                        actionRow(asset: "document/export-page", icon: "arrow.up.doc", title: "Diese Seite exportieren")
                    }
                    insetDivider
                    Button(action: exportAll) {
                        actionRow(asset: "document/export-document", icon: "arrow.up.square", title: "Alle exportieren")
                    }
                    insetDivider
                    if let printPage {
                        Menu {
                            Button("Diese Seite drucken", action: printPage)
                            Button("Alles drucken", action: printDocument)
                        } label: {
                            actionRow(asset: "mediaAndDevices/printer", icon: "printer", title: "Drucken", chevron: true)
                        }
                    } else {
                        Button(action: printDocument) {
                            actionRow(asset: "mediaAndDevices/printer", icon: "printer", title: "Drucken", chevron: true)
                        }
                    }
                }

                section(title: "Präsentationsmodus") {
                    presentationRow(.screen, asset: "document/presentation-screen", icon: "display", title: "Gesamten Bildschirm spiegeln", subtitle: "Publikum sieht, was der\nPräsentierende sieht")
                    insetDivider
                    presentationRow(.pageCrop, asset: "document/presentation-userview", icon: "rectangle.on.rectangle", title: "Seitenausschnitt spiegeln", subtitle: "Publikum sieht die\nBenutzeroberfläche nicht")
                    insetDivider
                    presentationRow(.fullPage, asset: "document/presentation-page", icon: "doc.richtext", title: "Volle Seite spiegeln", subtitle: "Publikum sieht Benutzer-\noberfläche und Zoom nicht")
                }
            }
            .padding(.leading, 16)
            .padding(.trailing, 14.5)
            .padding(.top, 27.5)
            .padding(.bottom, 15)
        }
        .frame(width: PopoverPalette.width)
        .frame(idealHeight: 666, maxHeight: 666)
        .foregroundStyle(.white)
        .background(PopoverPalette.surface)
        .paintsPopover(PopoverPalette.surface)
        .buttonStyle(.solidPlain)
    }

    private func section<Content: View>(title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 11.5) {
            Text(title)
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(PopoverPalette.sectionHeader)
                .frame(height: 18)
                .padding(.leading, 16)
            VStack(spacing: 0) {
                content()
            }
            .background(PopoverPalette.card, in: RoundedRectangle(cornerRadius: PopoverPalette.cardRadius, style: .continuous))
        }
    }

    private var insetDivider: some View {
        PopoverDivider(leading: 52, trailing: 16)
    }

    private func rowIcon(asset: String, fallback: String) -> some View {
        CatalogIcon(name: asset) {
            Image(systemName: fallback)
                .font(.system(size: 19, weight: .medium))
        }
        .foregroundStyle(.white)
        .frame(width: 24, height: 24)
    }

    private func presentationRow(_ mode: PresentationMirrorMode, asset: String, icon: String, title: String, subtitle: String) -> some View {
        Button { presentationMode = mode } label: {
            subtitleRow(asset: asset, icon: icon, title: title, subtitle: subtitle, checked: presentationMode == mode)
        }
        .accessibilityAddTraits(presentationMode == mode ? .isSelected : [])
    }

    private func actionRow(asset: String, icon: String, title: String, chevron: Bool = false) -> some View {
        HStack(spacing: 14) {
            rowIcon(asset: asset, fallback: icon)
            Text(title)
                .font(.reference(15)).referenceTracking(15)
                .foregroundStyle(.white)
                .lineLimit(1)
                .minimumScaleFactor(0.88)
            Spacer(minLength: 0)
            if chevron {
                Image(systemName: "chevron.right")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(PopoverPalette.chevron)
            }
        }
        .padding(.leading, 13.5)
        .padding(.trailing, 16)
        .frame(height: PopoverPalette.rowHeight)
        .contentShape(Rectangle())
    }

    private var shareRow: some View {
        subtitleRow(asset: "users/users-01", icon: "person.2", title: "Teilen …", subtitle: "Arbeitspartner anzeigen\nund einladen", size: 15, lineHeight: 17.5, gap: 2.25, height: 88)
    }

    /// Title centre 24.5 pt below the row top; subtitle lines are set one by one to match the reference pitch.
    private func subtitleRow(asset: String, icon: String, title: String, subtitle: String, checked: Bool = false, size: CGFloat = 13.5, lineHeight: CGFloat = 19.5, gap: CGFloat = 0.75, height: CGFloat = 89.5) -> some View {
        HStack(alignment: .center, spacing: 14) {
            rowIcon(asset: asset, fallback: icon)
            VStack(alignment: .leading, spacing: 0) {
                Text(title)
                    .font(.reference(15)).referenceTracking(15)
                    .foregroundStyle(.white)
                    .lineLimit(1)
                    .frame(height: 22)
                    .padding(.bottom, gap)
                ForEach(subtitle.components(separatedBy: "\n"), id: \.self) { line in
                    Text(line)
                        .font(.reference(size))
                        .foregroundStyle(PopoverPalette.secondaryText)
                        .lineLimit(1)
                        .minimumScaleFactor(0.85)
                        .frame(height: lineHeight)
                }
            }
            .padding(.top, 13.5)
            .frame(height: height, alignment: .top)
            Spacer(minLength: 8)
            if checked {
                Image(systemName: "checkmark")
                    .font(.system(size: 13, weight: .bold))
                    .foregroundStyle(PopoverPalette.checkmark)
                    .transition(.opacity)
            }
        }
        .editorAnimation(EditorMotion.selection, value: checked)
        .padding(.leading, 13.5)
        .padding(.trailing, 19.5)
        .frame(height: height)
        .contentShape(Rectangle())
    }
}

/// Actions of the "Werkzeuge" group; nil hides the row.
struct DocumentMoreTools {
    var training: () -> Void
    var assistant: () -> Void
    var zoomWindow: (() -> Void)?
    var ruler: (() -> Void)?
    var timer: (() -> Void)?
}

struct DocumentMorePopover: View {
    @AppStorage(ConstructionGuides.gridKey) private var snapGrid = false
    @AppStorage(ConstructionGuides.angleKey) private var snapDegrees = 0
    static let title = EditorChromeLabels.more
    static let clearSectionTitle = "Seite leeren oder löschen"
    static let documentOptionsSectionTitle = EditorChromeLabels.documentOptions
    static let toolsSectionTitle = "Werkzeuge"

    let pageNumber: Int
    let bookmarked: Bool
    let bookmark: () -> Void
    let rename: () -> Void
    var changeTemplate: (String) -> Void = { _ in }
    let readOnly: Binding<Bool>
    let finger: Binding<Bool>
    let report: () -> Void
    var pageCount = 1
    var page: NotebookPage? = nil
    var directory: URL? = nil
    var pageAction: (PageMenuAction) -> Void = { _ in }
    var rotatePage: (Int) -> Void = { _ in }
    var goToPage: (Int) -> Void = { _ in }
    var clearObjects: (ClearKind) -> Void = { _ in }
    var customizeToolbar: () -> Void = {}
    var study: (() -> Void)? = nil
    var present: (() -> Void)? = nil
    var openTemplatePicker: (() -> Void)? = nil
    var horizontalPaging: Binding<Bool>? = nil
    var snapObjects: Binding<Bool>? = nil
    var tools: DocumentMoreTools? = nil
    var writingProfile: Binding<Bool>? = nil
    var history: (() -> Void)? = nil
    var paperAppearance: Binding<PaperAppearance>? = nil
    var studio: (() -> Void)? = nil
    var tagEditor: (() -> Void)? = nil
    var reference: (() -> Void)? = nil
    var sharedRooms: (() -> Void)? = nil
    var links: (() -> Void)? = nil
    var layers: (() -> Void)? = nil
    var studyDesk: (() -> Void)? = nil
    @State private var goingToPage = false
    @State private var pageInput = ""

    private var canDeletePage: Bool { pageCount > 1 }

    private enum Metrics {
        static let width: CGFloat = 325
        static let height: CGFloat = 667
        static let row: CGFloat = 52
        static let pageRow: CGFloat = 68
        static let header: CGFloat = 63
        static let card: CGFloat = 24
    }
    private var cardShape: RoundedRectangle { RoundedRectangle(cornerRadius: Metrics.card, style: .continuous) }

    var body: some View {
        PopoverScrollScaffold(title: Self.title, headerHeight: Metrics.header, fadeHeight: 80) {
            VStack(alignment: .leading, spacing: 21) {
                VStack(spacing: 0) {
                    HStack(spacing: 12) {
                        Text("Seite „\(pageNumber)“")
                            .font(.system(size: 16, weight: .semibold))
                            .foregroundStyle(.white)
                        Spacer(minLength: 0)
                        pageThumbnailPreview
                    }
                    .padding(.horizontal, 16)
                    .frame(height: Metrics.pageRow)

                    divider(full: true)

                    if !readOnly.wrappedValue {
                        Button(action: bookmark) {
                            systemRow(
                                icon: bookmarked ? "bookmark.fill" : "bookmark",
                                title: bookmarked ? "Aus Favoriten entfernen" : "Zu Favoriten hinzufügen",
                                asset: bookmarked ? nil : "general/bookmark"
                            )
                            .contentTransition(.opacity)
                            .editorAnimation(EditorMotion.selection, value: bookmarked)
                        }
                        divider()
                    }
                    Button { pageAction(.copy) } label: {
                        systemRow(icon: "doc.on.doc", title: "Seite kopieren", asset: "thumbnails/copy", catalog: OriginalAssets.toolbar)
                    }
                    divider()

                    if !readOnly.wrappedValue {
                        Menu {
                            Button("90° nach rechts") { rotatePage(1) }
                            Button("180°") { rotatePage(2) }
                            Button("90° nach links") { rotatePage(-1) }
                        } label: {
                            systemRow(icon: "rotate.right", title: "Seite drehen", chevron: true, asset: "thumbnails/rotate", catalog: OriginalAssets.toolbar)
                        }
                        divider()

                        Button { pageAction(.outline) } label: {
                            systemRow(icon: "list.bullet.indent", title: "Seite zur Gliederung hinzufügen", asset: "thumbnails/document-outline", catalog: OriginalAssets.toolbar)
                        }
                        divider()

                        if let openTemplatePicker {
                            Button(action: openTemplatePicker) {
                                systemRow(icon: "paintpalette", title: "Vorlage wechseln", asset: "editor/palette")
                            }
                        } else {
                            Menu {
                                Button("Leer") { changeTemplate("blank") }
                                Button("Kariert") { changeTemplate("grid") }
                                Button("Gepunktet") { changeTemplate("dotted") }
                                Button("Liniert schmal") { changeTemplate("lined") }
                                Button("Liniert breit") { changeTemplate("wide") }
                            } label: {
                                systemRow(icon: "paintpalette", title: "Vorlage wechseln", asset: "editor/palette")
                            }
                        }
                        divider()
                    }
                    Button {
                        pageInput = "\(pageNumber)"
                        goingToPage = true
                    } label: {
                        systemRow(
                            icon: "arrow.right.square",
                            title: "Gehe zu Seite",
                            trailingText: "(1 – \(pageCount))",
                            asset: "arrows/arrow-square-right"
                        )
                    }
                }
                .padding(.bottom, 1)
                .background(PopoverPalette.card, in: cardShape)

                if !readOnly.wrappedValue {
                    VStack(alignment: .leading, spacing: 11) {
                        sectionTitle(Self.clearSectionTitle)

                        VStack(spacing: 0) {
                            Menu {
                                ForEach(ClearKind.allCases) { kind in
                                    Button(kind.rawValue, role: .destructive) { clearObjects(kind) }
                                }
                            } label: {
                                HStack(spacing: 0) {
                                    ObjectClearIcon()
                                        .stroke(.white, style: StrokeStyle(lineWidth: 1.5, lineCap: .round))
                                        .frame(width: 20, height: 20)
                                        .frame(width: 24, height: 24)
                                    Text("Bestimmte Objekte löschen")
                                        .font(.reference(15)).referenceTracking(15)
                                        .foregroundStyle(.white)
                                        .lineLimit(1)
                                        .padding(.leading, 15.5)
                                    Spacer(minLength: 0)
                                    Image(systemName: "chevron.right")
                                        .font(.system(size: 12, weight: .semibold))
                                        .foregroundStyle(PopoverPalette.chevron)
                                }
                                .padding(.leading, 15)
                                .padding(.trailing, 16)
                                .frame(height: Metrics.row)
                                .contentShape(Rectangle())
                            }

                            divider()

                            Button { pageAction(.clear) } label: {
                                systemRow(
                                    icon: "eraser",
                                    title: "Seite leeren",
                                    tint: PopoverPalette.destructive,
                                    asset: "files/file-x-03"
                                )
                            }

                            if canDeletePage {
                                divider()
                                Button { pageAction(.trash) } label: {
                                    systemRow(
                                        icon: "trash",
                                        title: "Seite in den Papierkorb legen",
                                        tint: PopoverPalette.destructive,
                                        asset: "thumbnails/trash",
                                        catalog: OriginalAssets.toolbar
                                    )
                                }
                            }
                        }
                        .background(PopoverPalette.card, in: cardShape)
                    }

                    if let snapObjects {
                        VStack(alignment: .leading, spacing: 11) {
                            sectionTitle("Objekte ausrichten")
                            Toggle(isOn: snapObjects) {
                                Label("Objekte ausrichten", systemImage: "square.grid.2x2")
                            }
                            .toggleStyle(.reference)
                            .font(.reference(15))
                            .padding(.horizontal, 16)
                            .frame(height: Metrics.row)
                            .background(PopoverPalette.card, in: cardShape)
                            if snapObjects.wrappedValue {
                                Toggle("Am Papierraster", isOn: $snapGrid).toggleStyle(.reference).padding(.horizontal, 16)
                                Picker("Winkelschritte", selection: $snapDegrees) {
                                    Text("Aus").tag(0)
                                    ForEach([5, 10, 15, 30, 45, 90], id: \.self) { value in Text("\(value)°").tag(value) }
                                }.pickerStyle(.menu).padding(.horizontal, 16)
                            }
                        }
                    }
                    if let tools { toolsSection(tools) }
                }

                VStack(alignment: .leading, spacing: 11) {
                    sectionTitle(Self.documentOptionsSectionTitle)

                    VStack(spacing: 0) {
                        if !readOnly.wrappedValue {
                            Button { pageAction(.after) } label: {
                                systemRow(icon: "doc.badge.plus", title: "Seite hinzufügen")
                            }
                            divider()
                            Button(action: rename) {
                                systemRow(icon: "pencil", title: "Umbenennen")
                            }
                        }
                        if let tagEditor {
                            Divider()
                            Button(action: tagEditor) { systemRow(icon: "tag", title: "Fach & Tags") }
                        }
                        if let reference {
                            Divider()
                            Button(action: reference) { systemRow(icon: "rectangle.on.rectangle", title: "Referenz & Ausschnitte") }
                        }
                        if let sharedRooms {
                            Divider()
                            Button(action: sharedRooms) { systemRow(icon: "person.2", title: "Gemeinsame Notizbücher") }
                        }
                        if let links {
                            Divider()
                            Button(action: links) { systemRow(icon: "link", title: "Verknüpfungen & Zurück") }
                        }
                        if let layers {
                            Divider()
                            Button(action: layers) { systemRow(icon: "square.3.layers.3d", title: "Ebenen anzeigen") }
                        }
                        if let studyDesk {
                            divider()
                            Button(action: studyDesk) { systemRow(icon: "checklist", title: "Lernplan") }
                        }
                        if let studio {
                            divider()
                            Button(action: studio) { systemRow(icon: "pencil.and.scribble", title: "Handschrift-Studio") }
                        }
                        if let paperAppearance {
                            divider()
                            Menu {
                                Picker("Papieransicht", selection: paperAppearance) {
                                    ForEach(PaperAppearance.allCases, id: \.self) { mode in
                                        Text(mode.rawValue).tag(mode)
                                    }
                                }
                            } label: {
                                systemRow(icon: "circle.lefthalf.filled", title: "Papieransicht · " + paperAppearance.wrappedValue.rawValue, chevron: true)
                            }
                        }
                        if let history {
                            divider()
                            Button(action: history) {
                                systemRow(icon: "clock.arrow.circlepath", title: "Versionsverlauf")
                            }
                        }
                        if let study {
                            divider()
                            Button(action: study) {
                                systemRow(icon: "rectangle.stack", title: "Lernen")
                            }
                        }
                        if let present {
                            divider()
                            Button(action: present) {
                                systemRow(icon: "play.rectangle", title: "Präsentieren")
                            }
                        }
                        divider()
                        Button(action: customizeToolbar) {
                            systemRow(icon: "slider.horizontal.3", title: "Werkzeugleiste anpassen")
                        }
                        divider()
                        Toggle(EditorChromeLabels.readOnlyMode, isOn: readOnly)
                            .toggleStyle(.reference)
                            .font(.reference(15))
                            .padding(.horizontal, 16)
                            .frame(height: Metrics.row)
                        divider()
                        Toggle("Mit Finger zeichnen", isOn: finger)
                            .toggleStyle(.reference)
                            .font(.reference(15))
                            .padding(.horizontal, 16)
                            .frame(height: Metrics.row)
                        if let writingProfile {
                            divider()
                            Toggle("Eigenes Schreibprofil", isOn: writingProfile)
                                .toggleStyle(.reference)
                                .font(.reference(15))
                                .padding(.horizontal, 16)
                                .frame(height: Metrics.row)
                            if writingProfile.wrappedValue {
                                Button("Auf globale Schreibwerte zurücksetzen") {
                                    writingProfile.wrappedValue = false
                                }
                                .font(.reference(14))
                                .padding(.bottom, 12)
                            }
                        }
                        if let horizontalPaging {
                            divider()
                            Menu {
                                Picker("Scrollrichtung", selection: horizontalPaging) {
                                    Text("Vertikal").tag(false)
                                    Text("Horizontal").tag(true)
                                }
                            } label: {
                                systemRow(icon: "arrow.up.and.down", title: "Scrollrichtung",
                                          trailingText: horizontalPaging.wrappedValue ? "Horizontal" : "Vertikal")
                            }
                        }
                        divider()
                        Button(action: report) {
                            systemRow(icon: "info.circle", title: "Importbericht")
                        }
                    }
                    .background(PopoverPalette.card, in: cardShape)
                }
            }
            .padding(.horizontal, 16)
            .padding(.top, 17)
            .padding(.bottom, 18)
        }
        .frame(width: Metrics.width, height: Metrics.height)
        .foregroundStyle(.white)
        .background(PopoverPalette.surface)
        .paintsPopover(PopoverPalette.surface)
        .buttonStyle(.solidPlain)
        .alert("Gehe zu Seite", isPresented: $goingToPage) {
            TextField("1 – \(pageCount)", text: $pageInput).keyboardType(.numberPad)
            Button("Abbrechen", role: .cancel) {}
            Button("Öffnen") {
                if let number = Int(pageInput), (1...max(1, pageCount)).contains(number) {
                    goToPage(number - 1)
                }
            }
        }
    }

    private func toolsSection(_ tools: DocumentMoreTools) -> some View {
        VStack(alignment: .leading, spacing: 11) {
            sectionTitle(Self.toolsSectionTitle)
            VStack(spacing: 0) {
                Button(action: tools.training) { systemRow(icon: "signature", title: HandwritingTrainingView.title) }
                divider()
                Button(action: tools.assistant) { systemRow(icon: "sparkles", title: EditorChromeLabels.assistant) }
                if let zoomWindow = tools.zoomWindow {
                    divider()
                    Button(action: zoomWindow) { systemRow(icon: "plus.magnifyingglass", title: "Zoom-Ansicht") }
                }
                if let ruler = tools.ruler {
                    divider()
                    Button(action: ruler) { systemRow(icon: "ruler", title: "Lineal") }
                }
                if let timer = tools.timer {
                    divider()
                    Button(action: timer) { systemRow(icon: "timer", title: "Zeitmesser") }
                }
            }
            .background(PopoverPalette.card, in: cardShape)
        }
    }

    private var pageThumbnailPreview: some View {
        Group {
            if let page, let directory {
                NotebookPreview(page: page, directory: directory)
            } else {
                PaperTemplatePreview(paper: "blank")
            }
        }
        .frame(width: 34, height: 48)
        .background(Color.white)
        .clipShape(RoundedRectangle(cornerRadius: 4, style: .continuous))
        // A 1 pt grey rim outside the sheet.
        .overlay(
            RoundedRectangle(cornerRadius: 5, style: .continuous)
                .strokeBorder(Color(referenceHex: "#515151"), lineWidth: 1)
                .padding(-1)
        )
    }

    private func divider(full: Bool = false) -> some View {
        PopoverDivider(leading: full ? 15.5 : 55, trailing: 16)
    }

    private func sectionTitle(_ title: String) -> some View {
        Text(title)
            .font(.system(size: 15, weight: .semibold))
            .foregroundStyle(Color(referenceHex: "#98989E"))
            .frame(height: 18)
            .padding(.leading, 16)
    }

    private func systemRow(
        icon: String,
        title: String,
        trailingText: String? = nil,
        chevron: Bool = false,
        tint: Color = .white,
        asset: String? = nil,
        catalog: Bundle? = OriginalAssets.icons
    ) -> some View {
        HStack(spacing: 0) {
            rowIcon(icon, asset: asset, catalog: catalog)
                .foregroundStyle(tint)
                .frame(width: 24, height: 24)
            Text(title)
                .font(.reference(15)).referenceTracking(15)
                .foregroundStyle(tint)
                .lineLimit(1)
                .fixedSize(horizontal: true, vertical: false)
                .padding(.leading, 15.5)
            Spacer(minLength: 0)
            if let trailingText {
                Text(trailingText)
                    .font(.reference(14))
                    .foregroundStyle(PopoverPalette.secondaryText)
            }
            if chevron {
                Image(systemName: "chevron.right")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(PopoverPalette.chevron)
            }
        }
        .padding(.leading, 15)
        .padding(.trailing, 16)
        .frame(height: Metrics.row)
        .contentShape(Rectangle())
    }

    @ViewBuilder private func rowIcon(_ symbol: String, asset: String?, catalog: Bundle?) -> some View {
        let fallback = Image(systemName: symbol).font(.system(size: 19, weight: .medium))
        if let asset { CatalogIcon(name: asset, catalog: catalog) { fallback } }
        else { fallback }
    }
}

private struct ObjectClearIcon: Shape {
    func path(in rect: CGRect) -> Path {
        var path = Path()
        for origin in [CGPoint(x: 2, y: 2), CGPoint(x: 2, y: 14), CGPoint(x: 14, y: 14)] { path.addRoundedRect(in: CGRect(x: origin.x * rect.width / 24, y: origin.y * rect.height / 24, width: rect.width / 4, height: rect.height / 4), cornerSize: CGSize(width: 0.8, height: 0.8)) }
        path.move(to: CGPoint(x: rect.width * 14 / 24, y: rect.height * 2 / 24)); path.addLine(to: CGPoint(x: rect.width * 20 / 24, y: rect.height * 8 / 24))
        path.move(to: CGPoint(x: rect.width * 20 / 24, y: rect.height * 2 / 24)); path.addLine(to: CGPoint(x: rect.width * 14 / 24, y: rect.height * 8 / 24))
        return path
    }
}

struct ReferenceActionGroup<Content: View>: View {
    @ViewBuilder let content: Content
    var body: some View { VStack(spacing: 0) { content }.background(Theme.pill, in: RoundedRectangle(cornerRadius: 16)) }
}
struct ReferenceActionRow: View {
    let title: String
    var asset: String? = nil
    var system: String? = nil
    let action: () -> Void
    init(_ title: String, asset: String? = nil, system: String? = nil, action: @escaping () -> Void) { self.title = title; self.asset = asset; self.system = system; self.action = action }
    var body: some View { Button(action: action) { ReferenceRowLabel(title: title, asset: asset, system: system) }.buttonStyle(.solidPlain) }
}
struct ReferenceRowLabel: View {
    let title: String
    var asset: String? = nil
    var system: String? = nil
    var body: some View {
        HStack(spacing: 12) {
            if let asset { OriginalIcon(name: asset, catalog: OriginalAssets.icons, size: 20) }
            else if let system { Image(systemName: system).font(.system(size: 18)).frame(width: 20) }
            Text(title).font(.reference(15)).referenceTracking(15); Spacer()
        }.padding(.horizontal, 14).frame(height: 44.5).contentShape(Rectangle())
    }
}
