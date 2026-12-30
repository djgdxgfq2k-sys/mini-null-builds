import SwiftUI

/// Original blueprint previews. The opaque contents.dat object graphs are never presented as editable objects.
struct WhiteboardTemplate: Identifiable {
    let name: String
    var id: String { name }
    static let sections: [(String, [WhiteboardTemplate])] = [
        ("Zusammenarbeit", ["Daily Standup", "Icebreaker", "Retrospective", "Team Meeting"]),
        ("Bildung", ["Study Board", "KWL Chart"]),
        ("Brainstorming", ["Brainstorming", "Brainstorming (Large)", "Crazy 8s", "Idea Poster", "Spider Map"]),
        ("Planung", ["Project Planning", "SWOT Analysis"]),
        ("Diagramme", ["2-Venn Diagram", "3-Venn Diagram", "Concept Map", "Flowchart"])
    ].map { ($0.0, $0.1.map { WhiteboardTemplate(name: $0) }) }

    func image(dark: Bool = false) -> UIImage? {
        guard let root = Bundle.main.resourceURL else { return nil }
        let path = root.appendingPathComponent("OriginalAssets/WhiteboardTemplates/\(name)-\(dark ? "dark" : "light").jpg")
        return UIImage(contentsOfFile: path.path)
    }

    @MainActor static func create(_ template: WhiteboardTemplate, dark: Bool, title: String, store: LibraryStore, parent: String?) async throws {
        guard let image = template.image(dark: dark) else { throw NotebookError.invalid("Die Vorlage konnte nicht geladen werden.") }
        let boardWidth = PageSize.infiniteWhiteboard.width
        let boardSize = CGSize(width: boardWidth, height: boardWidth * 3 / 4)
        let backgroundHex = dark ? "#1B1C1C" : "#FFFFFF"
        let pdf = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".pdf")
        let renderer = UIGraphicsPDFRenderer(bounds: CGRect(origin: .zero, size: boardSize))
        try renderer.writePDF(to: pdf) { context in
            context.beginPage()
            UIColor(hex: backgroundHex).setFill()
            context.fill(CGRect(origin: .zero, size: boardSize))
            let maxTemplateSize = CGSize(width: 1120, height: 840)
            let imageSize = image.size.width > 0 && image.size.height > 0 ? image.size : maxTemplateSize
            let scale = min(maxTemplateSize.width / imageSize.width, maxTemplateSize.height / imageSize.height)
            let drawSize = CGSize(width: imageSize.width * scale, height: imageSize.height * scale)
            let drawRect = CGRect(
                x: (boardSize.width - drawSize.width) / 2,
                y: (boardSize.height - drawSize.height) / 2,
                width: drawSize.width,
                height: drawSize.height
            )
            image.draw(in: drawRect)
        }
        defer { try? FileManager.default.removeItem(at: pdf) }
        var item = try await NotebookArchive.importAsync(pdf, into: store, parent: parent)
        item.title = title; item.kind = .whiteboard
        if !item.pages.isEmpty {
            item.pages[0].paper = "dotted"
            item.pages[0].paperColor = backgroundHex
        }
        store.update(item); store.open(item.id)
    }
}

struct WhiteboardCreationView: View {
    @Environment(\.dismiss) private var dismiss
    let create: (String, String, String, WhiteboardTemplate?) -> Void
    @State private var title = ""
    @State private var paper = "dotted"
    @State private var color = "#FFFFFF"
    @State private var template: WhiteboardTemplate?
    @AppStorage("nullmini.language") private var language = "Auto Detect"
    private let patterns = [("dotted", "Gepunktetes Raster"), ("grid", "Kariert"), ("lined", "Liniert"), ("blank", "Leer")]
    private var patternName: String { patterns.first { $0.0 == paper }?.1 ?? "Leer" }
    private let sheetSurface = Theme.surface
    private let cardSurface = Theme.card
    private let cardDividerColor = Color(referenceHex: "#434446")

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Button { dismiss() } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 22, weight: .regular))
                        .foregroundStyle(Color(referenceHex: "#F3F4F5"))
                        .frame(width: 44, height: 44)
                        .background(Color(referenceHex: "#232525"), in: Circle())
                        .overlay { ReferenceButtonRing(bright: Color(referenceHex: "#484A4D"), dim: Color(referenceHex: "#252627")) }
                }
                .accessibilityLabel(CreationAccessibility.cancelLabel)
                Spacer()
                Text("Neues Whiteboard")
                    .font(.reference(17, .semibold)).referenceTracking(17, .semibold)
                Spacer()
                Button {
                    create(title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "Unbenanntes Whiteboard" : title, paper, color, template)
                    dismiss()
                } label: {
                    Image(systemName: "checkmark")
                        .font(.system(size: 22.5, weight: .medium))
                        .foregroundStyle(Color(referenceHex: "#CDFEFF"))
                        .frame(width: 44, height: 44)
                        .background(Color(referenceHex: "#7CAFE7"), in: Circle())
                        .overlay { ReferenceButtonRing(bright: Color(referenceHex: "#84E4F7"), dim: Color(referenceHex: "#7CAFE7")) }
                }
                .accessibilityLabel(CreationAccessibility.createWhiteboardLabel)
            }
            .padding(.horizontal, 10)
            .padding(.top, 10)
            .padding(.bottom, 7.5)
            HStack(alignment: .top, spacing: 13.5) {
                VStack(spacing: 0) {
                    Text("HINTERGRUND")
                        .font(.reference(12)).referenceTracking(12)
                        .foregroundStyle(Theme.secondary)
                        .padding(.top, 3)
                    ZStack {
                        Group {
                            if let image = template?.image(dark: color == "#1B1C1C") { Image(uiImage: image).resizable().scaledToFit() }
                            else { WhiteboardBackgroundPreview(paper: paper, color: color) }
                        }
                        .id((template?.name ?? paper) + color)
                        .transition(.opacity)
                    }
                    .animation(LibraryMotion.animation(LibraryMotion.cross), value: (template?.name ?? paper) + color)
                    .frame(width: 203, height: 152)
                    .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                    .overlay {
                        RoundedRectangle(cornerRadius: 14, style: .continuous)
                            .stroke(.white.opacity(color == "#1B1C1C" ? 0.08 : 0), lineWidth: 0.75)
                    }
                    .padding(.top, 12)
                    Text(template?.name ?? patternName).font(.reference(12.4)).referenceTracking(12.4).lineLimit(1)
                        .contentTransition(.opacity)
                        .padding(.top, 16)
                    if template != nil { Text("Vorlage als festes Hintergrundbild").font(.reference(10)).foregroundStyle(Theme.secondary).padding(.top, 8).transition(.opacity) }
                }.frame(width: 244)
                VStack(alignment: .leading, spacing: 16) {
                    VStack(spacing: 0) {
                        HStack(spacing: 16) {
                            Text("Name")
                            TextField("Unbenanntes Whiteboard", text: $title)
                                .accessibilityLabel("Name")
                        }
                        .frame(height: 44)
                        .padding(.horizontal, 16)
                        cardDivider
                        Menu {
                            ForEach(CreationAccessibility.languageChoices, id: \.self) { choice in
                                Button(CreationAccessibility.localizedLanguageLabel(for: choice)) { language = choice }
                            }
                        } label: {
                            HStack(spacing: 7) {
                                Text("Sprache")
                                Spacer()
                                Text(CreationAccessibility.localizedLanguageLabel(for: language))
                                    .foregroundStyle(Theme.secondary)
                                chevron
                            }
                            .frame(height: 44)
                            .padding(.horizontal, 16)
                            .contentShape(Rectangle())
                        }
                    }
                    .background(cardSurface, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                    .padding(.top, 0.5)
                    VStack(alignment: .leading, spacing: 8) {
                        Text("HINTERGRUND")
                            .font(.reference(12)).referenceTracking(12)
                            .foregroundStyle(Theme.secondary)
                            .padding(.leading, 16)
                        VStack(spacing: 0) {
                            Menu {
                                ForEach(patterns, id: \.0) { value, label in Button(label) { withAnimation(.easeInOut(duration: 0.15)) { paper = value; template = nil } } }
                            } label: {
                                HStack(spacing: 7) {
                                    Text("Muster")
                                    Spacer()
                                    Text(patternName).foregroundStyle(Theme.secondary).padding(.trailing, 4)
                                    Image(systemName: "chevron.up.chevron.down")
                                        .resizable()
                                        .fontWeight(.medium)
                                        .frame(width: 11, height: 17.5)
                                        .foregroundStyle(Color(referenceHex: "#626364"))
                                        .padding(.trailing, 6.5)
                                }
                                .frame(height: 44)
                                .padding(.horizontal, 16)
                                .contentShape(Rectangle())
                            }
                            cardDivider
                            Menu {
                                Button("Weiß") { withAnimation(.easeInOut(duration: 0.15)) { color = "#FFFFFF" } }
                                Button("Dunkel") { withAnimation(.easeInOut(duration: 0.15)) { color = "#1B1C1C" } }
                            } label: {
                                HStack(spacing: 7) {
                                    Text("Farbe")
                                    Spacer()
                                    HStack(spacing: 4.5) {
                                        Circle()
                                            .fill(Color(hex: color))
                                            .frame(width: 23, height: 23)
                                            .overlay {
                                                Circle().stroke(.white.opacity(0.18), lineWidth: 0.75)
                                            }
                                        Text(PaperColorNaming.localizedName(for: color)).foregroundStyle(Theme.secondary)
                                    }
                                    chevron
                                }
                                .frame(height: 44)
                                .padding(.horizontal, 16)
                                .contentShape(Rectangle())
                            }
                        }
                        .background(cardSurface, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                    }
                }.font(.reference(15)).frame(width: 340)
            }.frame(height: 214, alignment: .top).frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 46).padding(.top, 38).padding(.bottom, 38)
            Rectangle().fill(Color(referenceHex: "#4B4D50")).frame(height: 0.5)
            ScrollView {
                VStack(alignment: .leading, spacing: 28) {
                    Text("Lege mit einer Vorlage los").font(.reference(20, .semibold)).referenceTracking(20, .semibold)
                    ForEach(WhiteboardTemplate.sections, id: \.0) { title, entries in
                        VStack(alignment: .leading, spacing: 28) {
                            Text(title).font(.reference(15, .semibold)).referenceTracking(15, .semibold).padding(.horizontal, 20)
                            ScrollView(.horizontal) {
                                HStack(alignment: .top, spacing: 16) {
                                    ForEach(entries) { entry in
                                        let isSelected = template?.id == entry.id
                                        Button { withAnimation(.easeInOut(duration: 0.15)) { template = entry } } label: {
                                            VStack(spacing: 12) {
                                                templateCard(entry, isSelected: isSelected)
                                                Text(entry.name).font(.reference(12)).referenceTracking(12)
                                            }.frame(width: 205)
                                        }
                                        .accessibilityLabel(entry.name)
                                        .accessibilityAddTraits(isSelected ? .isSelected : [])
                                        .accessibilityHint("Als festen Whiteboard-Hintergrund auswählen")
                                    }
                                }.padding(.horizontal, 20)
                            }.scrollIndicators(.hidden)
                        }.padding(.horizontal, -20)
                    }
                }.padding(.horizontal, 20).padding(.top, 24).padding(.bottom, 30)
            }.scrollIndicators(.hidden)
        }.foregroundStyle(.white).background(sheetSurface).presentationBackground(sheetSurface).presentationCornerRadius(34).preferredColorScheme(.dark).modifier(ReferenceFormSizing()).buttonStyle(.solidPlain)
    }
    /// Fixed frame, so the layout is the same with and without the local template artwork.
    private func templateCard(_ entry: WhiteboardTemplate, isSelected: Bool) -> some View {
        let shape = RoundedRectangle(cornerRadius: 15, style: .continuous)
        return Group {
            if let image = entry.image(dark: color == "#1B1C1C") {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFit()
            } else {
                Color(referenceHex: "#2A2C2C")
            }
        }
        .frame(width: 205, height: 154)
        .clipShape(shape)
        .overlay {
            shape.strokeBorder(isSelected ? Color(hex: "#6BB8F7") : .white.opacity(0.08), lineWidth: isSelected ? 2.5 : 0.75)
        }
    }
    private var cardDivider: some View {
        Rectangle()
            .fill(cardDividerColor)
            .frame(height: 0.5)
            .padding(.leading, 16)
    }
    private var chevron: some View {
        Image(systemName: "chevron.down")
            .resizable()
            .scaledToFit()
            .frame(width: 13, height: 7.5)
            .foregroundStyle(Color(referenceHex: "#626364"))
            .padding(.trailing, 2.5)
    }
}

private struct WhiteboardBackgroundPreview: View {
    let paper: String
    let color: String
    var body: some View {
        Canvas { context, size in
            context.fill(Path(CGRect(origin: .zero, size: size)), with: .color(Color(hex: color)))
            var path = Path()
            for y in stride(from: CGFloat(15), to: size.height, by: 20) {
                if paper == "dotted" {
                    for x in stride(from: CGFloat(12), to: size.width, by: 20) { path.addEllipse(in: CGRect(x: x, y: y, width: 2, height: 2)) }
                } else if paper != "blank" { path.move(to: CGPoint(x: 0, y: y)); path.addLine(to: CGPoint(x: size.width, y: y)) }
            }
            if paper == "grid" { for x in stride(from: CGFloat(12), to: size.width, by: 20) { path.move(to: CGPoint(x: x, y: 0)); path.addLine(to: CGPoint(x: x, y: size.height)) } }
            if paper == "dotted" { context.fill(path, with: .color(Color(hex: "#DDDDDD"))) }
            else { context.stroke(path, with: .color(Color(hex: "#D0D2D3")), lineWidth: 0.5) }
        }
    }
}

@MainActor struct WhiteboardArtwork: View {
    let page: NotebookPage
    let directory: URL
    var revision = 0
    /// Vector stand-ins for the frame and pen tray in builds without the catalog.
    private var frameStandIn: some View {
        RoundedRectangle(cornerRadius: 8).fill(Color(white: 0.72))
    }
    private var trayStandIn: some View {
        ZStack(alignment: .trailing) {
            UnevenRoundedRectangle(topLeadingRadius: 3, bottomLeadingRadius: 9, bottomTrailingRadius: 9, topTrailingRadius: 3).fill(Color(white: 0.8))
            Capsule().fill(.white).frame(width: 23, height: 6).padding(.trailing, 11)
        }
    }
    var body: some View {
        GeometryReader { geometry in
            ZStack(alignment: .bottom) {
                if let catalog = OriginalAssets.library { Image("canvases/back/canvas_back", bundle: catalog).resizable().scaledToFit() }
                else { frameStandIn }
                NotebookPreview(page: page, directory: directory, revision: revision, fill: true).padding(.horizontal, geometry.size.width * 0.025).padding(.top, geometry.size.height * 0.025).padding(.bottom, geometry.size.height * 0.06)
                if let catalog = OriginalAssets.library { Image("canvases/front/canvas_front", bundle: catalog).resizable().scaledToFit().frame(width: geometry.size.width * 0.77).offset(y: 4) }
                else { trayStandIn.frame(width: geometry.size.width * 0.77, height: 16).offset(y: 3) }
            }
        }
    }
}
