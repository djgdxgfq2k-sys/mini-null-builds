import SwiftUI

enum CreationAccessibility {
    static let cancelLabel = "Abbrechen"
    static let closeLabel = "Schließen"
    static let createLabel = "Erstellen"
    static let createWhiteboardLabel = "Whiteboard erstellen"
    static let languageChoices = ["Auto Detect", "Deutsch", "English", "Français", "Español"]

    static func localizedLanguageLabel(for value: String) -> String {
        // The reference shows the automatic choice untranslated ("Auto Detect"), so every value is its own label.
        return value
    }
}

enum PaperColorNaming {
    private static let colorNames: [String: String] = [
        // Paper colors
        "#FFFFFF": "Weiß",
        "#EEEEC5": "Gelb",
        "#3F3B3B": "Dunkel",
        "#1B1C1C": "Dunkel",
        // Notebook cover colors
        "#754000": "Braun",
        "#57D9F5": "Hellblau",
        "#2E4A7D": "Dunkelblau",
        "#C0392B": "Rot",
        "#2F7D4A": "Grün",
        "#1D1B1B": "Schwarz",
        "#E9B949": "Gelb",
        "#8E5BB5": "Violett",
        // Folder palette (dark row)
        "#8E2E27": "Dunkelrot",
        "#904424": "Dunkelorange",
        "#8A5E1D": "Ocker",
        "#316F29": "Dunkelgrün",
        "#3A5AAA": "Dunkelblau",
        "#69469D": "Dunkelviolett",
        "#8A3B6D": "Beere",
        "#5D5C59": "Dunkelgrau",
        // Folder palette (medium row)
        "#EC6A6B": "Rot",
        "#F1A35A": "Orange",
        "#F0CC4A": "Gelb",
        "#84DA69": "Grün",
        "#8EBFFA": "Blau",
        "#C7A5F4": "Violett",
        "#ED91C4": "Rosa",
        "#BDBBB5": "Grau",
        // Folder palette (pastel row)
        "#F3B1B3": "Pastellrot",
        "#F7D0A3": "Pfirsich",
        "#F7E887": "Hellgelb",
        "#BCF39F": "Hellgrün",
        "#D1E4FC": "Hellblau",
        "#E8D8FC": "Lavendel",
        "#F5CEE7": "Hellrosa",
        "#E4E2DC": "Hellgrau"
    ]

    private static let folderSymbolNames: [String: String] = [
        "atom": "Atom",
        "apple": "Apfel",
        "banknote": "Geldschein",
        "beaker": "Labor",
        "book": "Buch",
        "briefcase": "Aktentasche",
        "building": "Gebäude",
        "calculator": "Taschenrechner",
        "codesnippet": "Code",
        "compass": "Kompass",
        "file": "Dokument",
        "globe": "Globus",
        "graduation": "Studium",
        "moonstar": "Nacht",
        "musicnote": "Musik",
        "palette": "Kunst",
        "scales": "Waage",
        "settings": "Einstellungen",
        "smile": "Smiley",
        // Additional SF Symbol names for the 7x3 Goodnotes symbol grid
        "apple.logo": "Apfel",
        "plus.forwardslash.minus": "Taschenrechner",
        "chart.bar": "Diagramm",
        "chevron.left.forwardslash.chevron.right": "Code",
        "gearshape": "Einstellungen",
        "building.columns": "Gebäude",
        "flask": "Labor",
        "graduationcap": "Studium",
        "scalemass": "Waage",
        "music.note": "Musik",
        "moon.stars": "Nacht",
        "doc.text": "Dokument",
        "paintpalette": "Kunst",
        "face.smiling": "Smiley",
        "compass.drawing": "Kompass"
    ]

    static func normalizedHex(from raw: String) -> String {
        var value = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if value.lowercased().hasPrefix("display-p3:") {
            value = String(value.dropFirst("display-p3:".count))
        }
        value = value.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        if !value.hasPrefix("#"), value.count == 6 {
            value = "#" + value
        }
        return value
    }

    static func localizedName(for color: String) -> String {
        let key = normalizedHex(from: color)
        return colorNames[key] ?? "Eigene Farbe"
    }

    static func templateLabel(paperName: String, color: String) -> String {
        "\(paperName) (\(localizedName(for: color)))"
    }

    static func coverColorLabel(for color: String) -> String {
        "Umschlagfarbe \(localizedName(for: color))"
    }

    static func folderColorLabel(for color: String) -> String {
        "Ordnerfarbe \(localizedName(for: color))"
    }

    static func folderSymbolLabel(for symbol: String?) -> String {
        guard let symbol, !symbol.isEmpty else { return "Kein Symbol" }
        let key = symbol.replacingOccurrences(of: "folder-symbols/folder_icon_", with: "")
        return folderSymbolNames[key] ?? "Symbol"
    }
}

struct FolderColorGrid: View {
    let selected: String
    let colors: [String]
    let showCustomPicker: Bool
    let action: (String) -> Void
    /// Swatch diameter, and the fixed column and row pitch of the full-screen folder creation grid.
    var swatch: CGFloat = 26
    var pitch: CGFloat? = nil
    @State private var custom = Color.blue

    init(
        selected: String,
        colors: [String] = ReferenceLayout.folderPalette,
        showCustomPicker: Bool = true,
        swatch: CGFloat = 26,
        pitch: CGFloat? = nil,
        action: @escaping (String) -> Void
    ) {
        self.swatch = swatch
        self.pitch = pitch
        self.selected = selected
        self.colors = colors
        self.showCustomPicker = showCustomPicker
        self.action = action
    }

    private func isMatch(_ color: String) -> Bool {
        PaperColorNaming.normalizedHex(from: color) == PaperColorNaming.normalizedHex(from: selected)
    }

    private func isLightSwatch(_ color: String) -> Bool {
        PaperColorNaming.normalizedHex(from: color) == "#FFFFFF"
    }

    private func isDarkSwatch(_ color: String) -> Bool {
        PaperColorNaming.normalizedHex(from: color) == "#1D1B1B"
    }

    private var columns: [GridItem] {
        if let pitch { return Array(repeating: GridItem(.fixed(swatch), spacing: pitch - swatch), count: 9) }
        return Array(repeating: GridItem(.flexible(), spacing: 12), count: 9)
    }

    private var rowSpacing: CGFloat {
        if let pitch { return pitch - swatch }
        return 18
    }

    @ViewBuilder private var rainbow: some View {
        if OriginalAssets.image("folder-palette/rainbow", in: OriginalAssets.library) != nil {
            OriginalIcon(name: "folder-palette/rainbow", catalog: OriginalAssets.library, size: swatch, original: true)
        } else {
            Circle()
                .fill(AngularGradient(colors: [.red, .yellow, .green, .cyan, .blue, .purple, .red], center: .center))
                .overlay { Circle().fill(RadialGradient(colors: [.white, .white.opacity(0)], center: .center, startRadius: 0, endRadius: swatch / 2)) }
                .frame(width: swatch, height: swatch)
        }
    }

    var body: some View {
        LazyVGrid(columns: columns, spacing: rowSpacing) {
            ForEach(colors, id: \.self) { color in
                let matched = isMatch(color)
                Button { action(color) } label: {
                    Circle()
                        .fill(Color(hex: color))
                        .frame(width: swatch, height: swatch)
                        .background {
                            if matched && pitch != nil {
                                Circle().fill(.white.opacity(0.07)).frame(width: swatch + 13.5, height: swatch + 13.5)
                            }
                        }
                        .overlay {
                            if isDarkSwatch(color) {
                                Circle().stroke(.white.opacity(0.1), lineWidth: 0.5)
                            }
                        }
                        .overlay {
                            if matched {
                                Image(systemName: "checkmark")
                                    .font(.system(size: swatch / 2, weight: .bold))
                                    .foregroundStyle(isLightSwatch(color) ? Color.black.opacity(0.85) : .white)
                            }
                        }
                }
                .accessibilityLabel(PaperColorNaming.folderColorLabel(for: color))
                .accessibilityAddTraits(matched ? .isSelected : [])
            }
            if showCustomPicker {
                ColorPicker("Eigene Farbe", selection: $custom, supportsOpacity: false)
                    .labelsHidden()
                    .frame(width: swatch, height: swatch)
                    .opacity(0.02)
                    .overlay {
                        rainbow.allowsHitTesting(false)
                    }
                    .onChange(of: custom) { _, value in
                        action(UIColor(value).displayP3Hex)
                    }
            }
        }
        .buttonStyle(.solidPlain)
    }
}

struct FolderSymbolGrid: View {
    static let curatedSymbols: [String] = [
        // Row 1 (7 icons)
        "apple.logo", "atom", "book", "briefcase", "plus.forwardslash.minus", "chart.bar", "chevron.left.forwardslash.chevron.right",
        // Row 2 (7 icons)
        "gearshape", "building.columns", "banknote", "flask", "graduationcap", "scalemass", "music.note",
        // Row 3 (6 icons + bottom-right "Kein Symbol" tile)
        "moon.stars", "doc.text", "paintpalette", "face.smiling", "compass.drawing", "globe"
    ]

    let selected: String?
    let action: (String?) -> Void

    init(selected: String?, action: @escaping (String?) -> Void) {
        self.selected = selected
        self.action = action
    }

    var body: some View {
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 4), count: 7), spacing: 10) {
            ForEach(Self.curatedSymbols, id: \.self) { symbol in
                let isSelected = selected == symbol
                Button { action(symbol) } label: {
                    Image(systemName: symbol)
                        .font(.system(size: 22, weight: .regular))
                        .foregroundStyle(.white.opacity(0.92))
                        .frame(width: 40, height: 40)
                        .background(isSelected ? Theme.card : .clear, in: RoundedRectangle(cornerRadius: 10))
                        .overlay {
                            if isSelected {
                                RoundedRectangle(cornerRadius: 10)
                                    .stroke(Color(hex: "#1D9BF0"), lineWidth: 1.5)
                            }
                        }
                }
                .accessibilityLabel(PaperColorNaming.folderSymbolLabel(for: symbol))
                .accessibilityAddTraits(isSelected ? .isSelected : [])
            }

            let isNoneSelected = selected == nil
            Button { action(nil) } label: {
                ZStack {
                    RoundedRectangle(cornerRadius: 10)
                        .fill(Theme.card.opacity(isNoneSelected ? 1.0 : 0.45))
                    Capsule()
                        .fill(Theme.destructive)
                        .frame(width: 22, height: 1.75)
                        .rotationEffect(.degrees(45))
                }
                .frame(width: 40, height: 40)
                .overlay {
                    if isNoneSelected {
                        RoundedRectangle(cornerRadius: 10)
                            .stroke(Color(hex: "#1D9BF0"), lineWidth: 1.5)
                    }
                }
            }
            .accessibilityLabel(PaperColorNaming.folderSymbolLabel(for: nil))
            .accessibilityAddTraits(isNoneSelected ? .isSelected : [])
        }
        .buttonStyle(.solidPlain)
    }
}

struct FolderCreationView: View {
    @Environment(\.dismiss) private var dismiss
    let create: (String, String, String?) -> Void
    let onDismiss: (() -> Void)?
    @State private var title = ""
    @State private var color = ReferenceLayout.folderPalette[13]
    @State private var symbol: String?
    @State private var tab = 0
    init(onDismiss: (() -> Void)? = nil, create: @escaping (String, String, String?) -> Void) { self.onDismiss = onDismiss; self.create = create }
    private func close() { if let onDismiss { onDismiss() } else { dismiss() } }
    var body: some View {
        GeometryReader { geometry in
            VStack(spacing: 0) {
                HStack {
                    roundButton("xmark", color: Color(referenceHex: "#191919"), ring: Color(referenceHex: "#3B3B3B"), ringDim: Color(referenceHex: "#1A1A1A"), weight: .regular, size: 22, label: CreationAccessibility.cancelLabel) { close() }
                    Spacer(); Text("Neuer Ordner").font(.reference(17, .semibold)).referenceTracking(17, .semibold); Spacer()
                    roundButton("checkmark", color: Color(referenceHex: "#3F8EF7"), ring: Color(referenceHex: "#64DAFB"), ringDim: Color(referenceHex: "#3F8EF7"), weight: .medium, size: 22.5, glyph: Color(referenceHex: "#9FFCFE"), label: CreationAccessibility.createLabel) { let name = title.trimmingCharacters(in: .whitespacesAndNewlines); let subject = color == ReferenceLayout.folderPalette[13] ? Theme.subjects.firstIndex(of: name) : nil; create(name.isEmpty ? "Unbenannt" : title, subject.map { Theme.folders[$0] } ?? color, symbol); close() }
                }.padding(.horizontal, 10)
                Spacer(minLength: 20)
                FolderArtwork(color: color, symbol: symbol).frame(width: 202, height: 174).frame(width: 180, height: 155).libraryFrame("new-folder").offset(y: 12).padding(.bottom, 42)
                TextField("Unbenannt", text: $title).font(.system(size: 24)).multilineTextAlignment(.center)
                    .frame(height: 30).background(Color(hex: "#404040"), in: Capsule()).overlay { Capsule().strokeBorder(.white.opacity(0.1), lineWidth: 1) }
                    .frame(maxWidth: min(geometry.size.width * 0.7, 826)).padding(.bottom, 16).offset(y: 3)
                    .accessibilityLabel("Ordnername")
                ReferenceSegmentedControl(titles: ["Farbe", "Icon"], selection: $tab, height: 31, track: Color(referenceHex: "#2B2B2E"), pill: Color(referenceHex: "#656569")).frame(width: 358).padding(.bottom, 7).offset(y: 3.5)
                Group {
                    if tab == 0 {
                        FolderColorGrid(selected: color, swatch: 22.5, pitch: 38) { selectedColor in
                            withAnimation(.easeInOut(duration: 0.15)) { color = selectedColor }
                        }
                        .frame(width: 327)
                        .transition(.opacity)
                    } else {
                        FolderSymbolGrid(selected: symbol) { selectedSymbol in
                            withAnimation(.easeInOut(duration: 0.15)) { symbol = selectedSymbol }
                        }
                        .frame(width: 312)
                        .transition(.opacity)
                    }
                }.frame(minHeight: 140, alignment: .top).animation(LibraryMotion.animation(LibraryMotion.cross), value: tab).offset(y: 13)
                Spacer(minLength: 30)
            }.frame(maxWidth: .infinity, maxHeight: .infinity)
        }.foregroundStyle(.white).background(Color(hex: "#1C1C1C").opacity(0.7).ignoresSafeArea()).preferredColorScheme(.dark)
    }
    private func roundButton(_ symbol: String, color: Color, ring: Color, ringDim: Color, weight: Font.Weight = .light, size: CGFloat = 20, glyph: Color = Color(referenceHex: "#F3F4F5"), label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: size, weight: weight))
                .foregroundStyle(glyph)
                .frame(width: 44, height: 44)
                .background(color, in: Circle())
                .overlay { ReferenceButtonRing(bright: ring, dim: ringDim) }
        }
        .accessibilityLabel(label)
    }
}

enum NotebookPaperSize: String, CaseIterable {
    case a4 = "A4, Hochformat", a4Landscape = "A4, Querformat", a5 = "A5, Hochformat", letter = "Letter, Hochformat"
    var size: CGSize {
        switch self { case .a4: return CGSize(width: 595, height: 842); case .a4Landscape: return CGSize(width: 842, height: 595); case .a5: return CGSize(width: 420, height: 595); case .letter: return CGSize(width: 612, height: 792) }
    }
}

struct NotebookCreationView: View {
    @Environment(\.dismiss) private var dismiss
    let create: (String, String, String, CGSize, String?) -> Void
    @State private var title = ""
    @State private var coverOn = false
    @State private var coverColor = NotebookCover.colors[0]
    @State private var paper = UserDefaults.standard.string(forKey: "nullmini.defaultPaper") ?? "grid"
    @State private var editingTemplates = false
    @AppStorage("nullmini.language") private var language = "Auto Detect"
    @State private var paperColor = "#FFFFFF"
    @State private var paperSize = NotebookPaperSize.a4
    private let yellowPaper = "display-p3:#EEEEC5"
    private let darkPaper = "display-p3:#3F3B3B"
    private let papers = [("blank", "Leer"), ("dotted", "Gepunktet"), ("grid", "Kariert"), ("lined", "Liniert schmal"), ("wide", "Liniert breit")]
    private var cardDivider: some View {
        Rectangle().fill(Color(referenceHex: "#434446")).frame(height: 0.5).padding(.leading, 16)
    }
    private var chevron: some View {
        Image(systemName: "chevron.down")
            .resizable()
            .scaledToFit()
            .frame(width: 13, height: 7.5)
            .foregroundStyle(Color(referenceHex: "#626364"))
            .padding(.leading, 6.5)
            .padding(.trailing, 2.25)
    }
    /// Blue disc with a thin check and a faint 2 pt blue halo.
    private var selectionBadge: some View {
        Image(systemName: "checkmark")
            .font(.system(size: 12, weight: .regular))
            .foregroundStyle(.white)
            .frame(width: 28, height: 28)
            .background(Color(referenceHex: "#3879BF"), in: Circle())
            .background(Circle().fill(Color(referenceHex: "#3879BF").opacity(0.2)).padding(-2))
    }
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
                Spacer(); Text("Neues Notizbuch").font(.reference(17, .semibold)).referenceTracking(17, .semibold); Spacer()
                Button {
                    create(title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "Unbenanntes Notizbuch" : title, paper, paperColor, paperSize.size, coverOn ? coverColor : nil)
                    dismiss()
                } label: {
                    Image(systemName: "checkmark")
                        .font(.system(size: 22.5, weight: .medium))
                        .foregroundStyle(Color(referenceHex: "#CDFEFF"))
                        .frame(width: 44, height: 44)
                        .background(Color(referenceHex: "#7CAFE7"), in: Circle())
                        .overlay { ReferenceButtonRing(bright: Color(referenceHex: "#84E4F7"), dim: Color(referenceHex: "#7CAFE7")) }
                }
                .accessibilityLabel(CreationAccessibility.createLabel)
            }.padding(.horizontal, 10).padding(.top, 10).padding(.bottom, 7.5)
            HStack(alignment: .top, spacing: 28) {
                VStack(spacing: 0) {
                    Text("PAPIER").font(.reference(11)).foregroundStyle(Theme.secondary).frame(height: 13).offset(y: 0.75)
                    ZStack {
                        PaperTemplatePreview(paper: paper, color: paperColor, notebookCorners: true)
                            .id(paper + paperColor).transition(.opacity)
                    }.frame(width: 126, height: 178).padding(.top, 14)
                        .animation(LibraryMotion.animation(LibraryMotion.cross), value: paper + paperColor)
                    Text(papers.first(where: { $0.0 == paper })?.1 ?? "").font(.reference(14)).frame(height: 17).padding(.top, 8).contentTransition(.opacity)
                }.padding(.top, 11).padding(.bottom, 12).frame(width: 160).background(Theme.pill, in: RoundedRectangle(cornerRadius: 24))
                    .overlay(alignment: .bottom) { Capsule().fill(Theme.libraryAccent).frame(width: 64, height: 4).offset(y: 2) }.frame(maxWidth: .infinity)
                VStack(alignment: .leading, spacing: 12) {
                    VStack(spacing: 0) {
                        HStack(spacing: 16) { Text("Titel"); TextField("Unbenanntes Notizbuch", text: $title).accessibilityLabel("Titel") }.frame(height: 44).padding(.horizontal, 16)
                        cardDivider
                        Menu { ForEach(CreationAccessibility.languageChoices, id: \.self) { choice in Button(CreationAccessibility.localizedLanguageLabel(for: choice)) { language = choice } } } label: { HStack(spacing: 0) { Text("Sprache"); Spacer(minLength: 8); Text(CreationAccessibility.localizedLanguageLabel(for: language)).foregroundStyle(Theme.secondary); chevron }.frame(height: 44).padding(.horizontal, 16).contentShape(Rectangle()) }
                        cardDivider
                        Toggle("Umschlag", isOn: $coverOn.animation(.easeInOut(duration: 0.2)))
                            .toggleStyle(.reference)
                            .frame(height: 44)
                            .padding(.leading, 16)
                            .padding(.trailing, 14)
                        if coverOn {
                            cardDivider
                            HStack(spacing: 10) {
                                ForEach(NotebookCover.colors, id: \.self) { color in
                                    Button { withAnimation(.easeInOut(duration: 0.15)) { coverColor = color } } label: {
                                        RoundedRectangle(cornerRadius: 4).fill(Color(hex: color)).frame(width: 24, height: 30)
                                            .overlay(alignment: .trailing) { Rectangle().fill(.black.opacity(0.3)).frame(width: 3).padding(.trailing, 4) }
                                            .overlay { RoundedRectangle(cornerRadius: 5).stroke(coverColor == color ? Theme.accent : .clear, lineWidth: 2).padding(-3) }
                                    }.buttonStyle(.solidPlain)
                                        .accessibilityLabel(PaperColorNaming.coverColorLabel(for: color))
                                        .accessibilityAddTraits(coverColor == color ? .isSelected : [])
                                }
                            }.frame(height: 48).padding(.horizontal, 16).transition(.opacity)
                        }
                    }.font(.reference(15)).background(Theme.pill, in: RoundedRectangle(cornerRadius: 24))
                        .clipShape(RoundedRectangle(cornerRadius: 24))
                        .animation(LibraryMotion.animation(LibraryMotion.expand), value: coverOn)
                    Text("PAPIER-VORLAGEN").font(.reference(11.75)).tracking(0.2).foregroundStyle(Theme.secondary).padding(.leading, 16).offset(y: 5)
                    VStack(spacing: 0) {
                        Menu { ForEach(NotebookPaperSize.allCases, id: \.self) { choice in Button(choice.rawValue) { paperSize = choice } } } label: { HStack(spacing: 0) { Text("Größe"); Spacer(minLength: 8); Text(paperSize.rawValue).foregroundStyle(Theme.secondary).padding(.trailing, 3.5); chevron }.frame(height: 44).padding(.horizontal, 16) }
                        cardDivider
                        Menu {
                            Button("Weiß") { withAnimation(.easeInOut(duration: 0.15)) { paperColor = "#FFFFFF" } }
                            Button("Gelb") { withAnimation(.easeInOut(duration: 0.15)) { paperColor = yellowPaper } }
                            Button("Dunkel") { withAnimation(.easeInOut(duration: 0.15)) { paperColor = darkPaper } }
                        } label: {
                            HStack(spacing: 0) { Text("Farbe"); Spacer(minLength: 8); HStack(spacing: 4.5) { Circle().fill(Color(hex: paperColor)).frame(width: 22, height: 22); Text(PaperColorNaming.localizedName(for: paperColor)).foregroundStyle(Theme.secondary) }; chevron.padding(.leading, 0.5) }.frame(height: 44).padding(.horizontal, 16)
                        }
                    }.font(.reference(15)).background(Theme.pill, in: RoundedRectangle(cornerRadius: 24))
                }.frame(width: 340).padding(.top, -4)
            }.padding(.horizontal, 16).padding(.top, 22.5).padding(.bottom, 15.75)
            Rectangle().fill(Color(referenceHex: "#4B4D50")).frame(height: 0.5)
            VStack(alignment: .leading, spacing: 20) {
                HStack {
                    Text("Papier-Vorlagen").font(.reference(19.5, .semibold)).referenceTracking(19.5, .semibold); Spacer()
                    if editingTemplates { Button("Als Standard") { UserDefaults.standard.set(paper, forKey: "nullmini.defaultPaper"); editingTemplates = false }.font(.reference(15, .medium)).foregroundStyle(Theme.accent).transition(.opacity) }
                    Button(editingTemplates ? "Fertig" : "Bearbeiten") { withAnimation(.easeInOut(duration: 0.2)) { editingTemplates.toggle() } }.font(.reference(15, .medium)).foregroundStyle(Theme.accent)
                }
                if editingTemplates { Text("Wähle eine Vorlage und tippe auf „Als Standard“: neue Notizbücher beginnen dann damit.").font(.reference(13)).foregroundStyle(Theme.secondary).transition(.opacity) }
                Text("Herkömmlich").font(.reference(18, .semibold)).referenceTracking(18, .semibold)
                HStack(spacing: 34) {
                    ForEach(papers, id: \.0) { value, label in
                        VStack(spacing: 12) {
                            Button { withAnimation(.easeInOut(duration: 0.15)) { paper = value } } label: {
                                VStack(spacing: 16) {
                                    PaperTemplatePreview(paper: value, color: paperColor, notebookCorners: true).frame(height: 154).overlay(alignment: .bottom) { if value == paper { selectionBadge.offset(y: 6).transition(LibraryMotion.transition(AnyTransition.scale(scale: 0.6).combined(with: .opacity))) } }
                                    Text(label).font(.reference(11.75)).lineLimit(1)
                                }
                            }
                            .accessibilityLabel(PaperColorNaming.templateLabel(paperName: label, color: paperColor))
                            .accessibilityAddTraits(value == paper ? .isSelected : [])
                            HStack(spacing: 4) {
                                ForEach([yellowPaper, "#FFFFFF", darkPaper], id: \.self) { color in
                                    let isSelected = value == paper && color == paperColor
                                    Button { withAnimation(.easeInOut(duration: 0.15)) { paper = value; paperColor = color } } label: {
                                        Circle().fill(Color(hex: color)).frame(width: 12, height: 12)
                                            .overlay { Circle().stroke(.white.opacity(0.22), lineWidth: 0.5) }
                                    }
                                    .accessibilityLabel(PaperColorNaming.templateLabel(paperName: label, color: color))
                                    .accessibilityAddTraits(isSelected ? .isSelected : [])
                                }
                            }
                        }.frame(width: 108)
                    }
                }.padding(.leading, 5).frame(width: 672, alignment: .leading).padding(.top, 3)
                Text("Weitere Vorlagen").font(.reference(15, .semibold)).referenceTracking(15, .semibold).padding(.top, -4)
            }.padding(.horizontal, 20).padding(.top, 24)
            Spacer(minLength: 12)
        }.foregroundStyle(.white).background(Theme.popover).presentationBackground(Theme.popover).presentationCornerRadius(34).preferredColorScheme(.dark).modifier(ReferenceFormSizing())
    }
}

struct ReferenceFormSizing: ViewModifier {
    @ViewBuilder func body(content: Content) -> some View {
        if #available(iOS 18.0, macCatalyst 18.0, *) {
            content.frame(minWidth: 0, idealWidth: 712, maxWidth: 712, minHeight: 0, idealHeight: 726, maxHeight: 726, alignment: .top).presentationSizing(.fitted)
        } else {
            content.frame(idealWidth: 712, idealHeight: 726, alignment: .top).presentationDetents([.height(726)])
        }
    }
}

struct PaperTemplatePreview: View {
    let paper: String
    var color = "#FFFFFF"
    var notebookCorners = false
    var body: some View {
        Canvas { context, size in
            context.fill(Path(CGRect(origin: .zero, size: size)), with: .color(Color(hex: color)))
            if paper == HandwritingTestPage.paper {
                let guides = HandwritingTestPage.guides(in: CGRect(origin: .zero, size: size))
                context.stroke(Path(guides), with: .color(Color(hex: "#95AABC")), lineWidth: 0.5)
            } else if paper != "blank" {
                var lines = Path()
                let scale = size.width / 595
                let grid = paper == "grid" || paper == "grid5mm"
                // Thumbnails spread each dot over a few pixels; sub-pixel dots rasterise as hard specks.
                let dot: CGFloat = scale < 0.5 ? max(scale, 0.75) : scale
                let spacing: CGFloat = paper == "grid5mm" ? 72 * 5 / 25.4 : (paper == "wide" ? 25 : 16)
                let gap = spacing * scale
                let top: CGFloat = grid ? 8 * scale : (paper == "dotted" ? 15 * scale : 50 * scale)
                let bottom: CGFloat = grid || paper == "dotted" ? size.height : min(size.height, top + size.height * 0.8)
                for y in stride(from: top, to: bottom, by: gap) {
                    if paper == "dotted" { for x in stride(from: CGFloat(10) * scale, to: size.width, by: gap) { lines.addEllipse(in: CGRect(x: x - (dot - scale) / 2, y: y - (dot - scale) / 2, width: dot, height: dot)) } }
                    else { lines.move(to: CGPoint(x: 0, y: y)); lines.addLine(to: CGPoint(x: size.width, y: y)) }
                }
                if grid { for x in stride(from: CGFloat(8) * scale, to: size.width, by: gap) { lines.move(to: CGPoint(x: x, y: 0)); lines.addLine(to: CGPoint(x: x, y: size.height)) } }
                if paper == "dotted" { context.fill(lines, with: .color(.gray.opacity(scale < 0.5 ? 0.04 : 0.4))) } else { context.stroke(lines, with: .color(Color(hex: "#D0D2D3")), lineWidth: 0.5 * scale) }
            }
        }.clipShape(UnevenRoundedRectangle(topLeadingRadius: notebookCorners ? 2 : 3, bottomLeadingRadius: notebookCorners ? 2 : 3, bottomTrailingRadius: notebookCorners ? 8 : 3, topTrailingRadius: notebookCorners ? 8 : 3))
    }
}

extension UIColor {
    var rgbHex: String {
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        let source = cgColor.converted(to: CGColorSpace(name: CGColorSpace.sRGB)!, intent: .defaultIntent, options: nil).map { UIColor(cgColor: $0) } ?? self
        source.getRed(&r, green: &g, blue: &b, alpha: &a)
        func byte(_ value: CGFloat) -> Int { Int((min(max(value, 0), 1) * 255).rounded()) }
        return String(format: "#%02X%02X%02X", byte(r), byte(g), byte(b))
    }
}
