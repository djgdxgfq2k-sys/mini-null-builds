import PhotosUI
import SwiftUI
import UIKit
import UniformTypeIdentifiers

@MainActor struct TemplateManagerView: View {
    @Environment(\.dismiss) private var dismiss
    @ObservedObject var customStore: CustomTemplateStore
    @ObservedObject var settings: GoodnotesSettingsStore
    let onClose: (() -> Void)?

    @State private var isEditing = false
    @State private var selectedPaper: String = UserDefaults.standard.string(forKey: "nullmini.defaultPaper") ?? "blank"
    @State private var selectedCustomTemplateID: String?
    @State private var selectedColor: String = "#FFFFFF"
    @State private var paperSize: NotebookPaperSize = .a4
    @State private var coverOn = false
    @State private var coverColor: String = NotebookCover.colors.first ?? "#2E4A7D"
    @State private var selectedEditIDs: Set<String> = []
    @State private var importingPDF = false
    @State private var importingPhoto = false
    @State private var photoItem: PhotosPickerItem?
    @State private var localError: String?

    private enum Palette {
        static let sheetBackground = Theme.surface
        static let closeCircle = Color(hex: "#2C2C2E")
        static let card = Theme.card
        static let divider = Color(hex: "#323235")
        static let innerDivider = Theme.divider
        static let secondary = Color(hex: "#8E8E93")
        static let accentBlue = Color(hex: "#3DA6FF")
        static let checkmarkBlue = Color(hex: "#1D9BF0")
        static let toggleGreen = Color(hex: "#30D158")
        static let destructiveRed = Theme.destructive
        static let disabledText = Color(hex: "#6E6E73")

        static let yellowPaper = "display-p3:#EEEEC5"
        static let whitePaper = "#FFFFFF"
        static let darkPaper = "display-p3:#3F3B3B"
        static let paperColorDots = [yellowPaper, whitePaper, darkPaper]
    }

    private struct BuiltInPaper: Identifiable {
        let id: String
        let title: String
        let paper: String
    }

    private let builtInPapers: [BuiltInPaper] = [
        BuiltInPaper(id: "blank", title: "Leer", paper: "blank"),
        BuiltInPaper(id: "dotted", title: "Gepunktet", paper: "dotted"),
        BuiltInPaper(id: "grid", title: "Kariert", paper: "grid"),
        BuiltInPaper(id: "lined", title: "Liniert schmal", paper: "lined"),
        BuiltInPaper(id: "wide", title: "Liniert breit", paper: "wide")
    ]

    private let gridColumns = Array(repeating: GridItem(.flexible(), spacing: 18), count: 5)

    init(
        customStore: CustomTemplateStore = .shared,
        settings: GoodnotesSettingsStore = .shared,
        onClose: (() -> Void)? = nil
    ) {
        self.customStore = customStore
        self.settings = settings
        self.onClose = onClose
    }

    private var orderedCustomTemplates: [CustomTemplate] {
        settings.orderedTemplates(from: customStore.templates)
    }

    private var selectedCustomTemplate: CustomTemplate? {
        guard let selectedCustomTemplateID else { return nil }
        return orderedCustomTemplates.first(where: { $0.id == selectedCustomTemplateID })
    }

    /// Changes whenever the preview shows something else, so it cross-fades.
    private var previewKey: String {
        if let custom = selectedCustomTemplate { return "custom/" + custom.id }
        return selectedPaper + selectedColor
    }

    private var activePreviewTitle: String {
        if let custom = selectedCustomTemplate {
            return custom.title
        }
        return builtInPapers.first(where: { $0.paper == selectedPaper })?.title ?? "Leer"
    }

    private var deletableSelectedCustomIDs: [String] {
        let customIDs = Set(orderedCustomTemplates.map(\.id))
        return selectedEditIDs.filter { customIDs.contains($0) }
    }

    var body: some View {
        VStack(spacing: 0) {
            headerBar

            if !isEditing {
                topPreviewSection
                    .transition(.opacity.combined(with: .move(edge: .top)))
                Rectangle()
                    .fill(Palette.divider)
                    .frame(height: 1)
            }

            if let localError {
                Text(localError)
                    .font(.reference(12))
                    .foregroundStyle(Palette.destructiveRed)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 24)
                    .padding(.top, 10)
            }

            ScrollView {
                VStack(alignment: .leading, spacing: 22) {
                    libraryHeaderRow
                    builtInSection
                    customTemplatesSection
                }
                .padding(.horizontal, 24)
                .padding(.top, isEditing ? 10 : 20)
                .padding(.bottom, 28)
            }
        }
        .animation(LibraryMotion.animation(LibraryMotion.cross), value: previewKey)
        .animation(LibraryMotion.animation(LibraryMotion.expand), value: coverOn)
        .animation(LibraryMotion.animation(LibraryMotion.expand), value: localError)
        .animation(LibraryMotion.animation(LibraryMotion.reflow), value: orderedCustomTemplates.map(\.id))
        .foregroundStyle(.white)
        .background(Palette.sheetBackground)
        .presentationBackground(Palette.sheetBackground)
        .presentationCornerRadius(34)
        .preferredColorScheme(.dark)
        .modifier(ReferenceFormSizing())
        .fileImporter(isPresented: $importingPDF, allowedContentTypes: [.pdf]) { result in
            switch result {
            case .success(let url):
                do {
                    let imported = try customStore.importPDF(from: url)
                    selectedCustomTemplateID = imported.id
                    localError = nil
                } catch {
                    localError = error.localizedDescription
                }
            case .failure(let error):
                if (error as NSError).code != NSUserCancelledError {
                    localError = error.localizedDescription
                }
            }
        }
        .photosPicker(isPresented: $importingPhoto, selection: $photoItem, matching: .images)
        .onChange(of: photoItem) { _, selected in
            guard let selected else { return }
            Task {
                do {
                    guard let data = try await selected.loadTransferable(type: Data.self),
                          let image = UIImage(data: data) else {
                        throw NotebookError.invalid("Bild konnte nicht geladen werden.")
                    }
                    let imported = try customStore.importImage(image)
                    selectedCustomTemplateID = imported.id
                    localError = nil
                } catch {
                    localError = error.localizedDescription
                }
                photoItem = nil
            }
        }
    }

    // MARK: - Header

    private var headerBar: some View {
        ZStack {
            Text(isEditing ? "\(selectedEditIDs.count) Vorlagen ausgewählt" : "Notizbuch-Vorlagen")
                .font(.reference(17, .semibold))
                .foregroundStyle(.white)
                .lineLimit(1)

            HStack {
                if isEditing {
                    Button {
                        exitEditMode()
                    } label: {
                        Image(systemName: "checkmark")
                            .font(.system(size: 20, weight: .medium))
                            .foregroundStyle(.white)
                            .frame(width: 44, height: 44)
                            .background(Palette.accentBlue, in: Circle())
                    }
                    .buttonStyle(.solidPlain)
                    .accessibilityLabel("Fertig")
                } else {
                    Button {
                        closeSheet()
                    } label: {
                        Image(systemName: "xmark")
                            .font(.system(size: 20, weight: .light))
                            .foregroundStyle(.white)
                            .frame(width: 44, height: 44)
                            .background(Palette.closeCircle, in: Circle())
                            .overlay {
                                Circle().stroke(.white.opacity(0.10), lineWidth: 0.75)
                            }
                    }
                    .buttonStyle(.solidPlain)
                    .accessibilityLabel("Schließen")
                }

                Spacer()

                if isEditing {
                    let canDelete = !deletableSelectedCustomIDs.isEmpty
                    Button {
                        deleteSelectedCustomTemplates()
                    } label: {
                        Text("Löschen")
                            .font(.reference(15, .medium))
                            .foregroundStyle(canDelete ? Palette.destructiveRed : Palette.disabledText)
                            .padding(.horizontal, 18)
                            .frame(height: 40)
                            .background(Palette.card, in: Capsule())
                            .overlay {
                                Capsule().stroke(.white.opacity(0.10), lineWidth: 0.75)
                            }
                    }
                    .buttonStyle(.solidPlain)
                    .disabled(!canDelete)
                    .accessibilityLabel("Löschen")
                } else {
                    Color.clear.frame(width: 44, height: 44)
                }
            }
        }
        .padding(.horizontal, 16)
        .padding(.top, 14)
        .padding(.bottom, 10)
    }

    // MARK: - Top Preview Section

    private var topPreviewSection: some View {
        HStack(alignment: .center, spacing: 28) {
            VStack(spacing: 0) {
                Text("PAPIER")
                    .font(.reference(11, .medium))
                    .tracking(0.3)
                    .foregroundStyle(Palette.secondary)
                    .padding(.top, 12)

                Group {
                    if let custom = selectedCustomTemplate {
                        CustomTemplateThumbnail(url: customStore.fileURL(for: custom))
                    } else {
                        PaperTemplatePreview(paper: selectedPaper, color: selectedColor, notebookCorners: false)
                    }
                }
                .id(previewKey)
                .transition(.opacity)
                .frame(width: 118, height: 162)
                .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                .overlay {
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .stroke(.white.opacity(0.10), lineWidth: 0.5)
                }
                .padding(.top, 12)

                Text(activePreviewTitle)
                    .contentTransition(.opacity)
                    .font(.reference(14, .medium))
                    .foregroundStyle(.white)
                    .lineLimit(1)
                    .padding(.horizontal, 10)
                    .padding(.top, 10)
                    .padding(.bottom, 14)
            }
            .frame(width: 152)
            .background(Palette.card, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
            .overlay(alignment: .bottom) {
                Capsule()
                    .fill(Palette.accentBlue)
                    .frame(width: 56, height: 3)
            }
            .frame(maxWidth: .infinity)

            VStack(alignment: .leading, spacing: 0) {
                VStack(spacing: 0) {
                    Toggle(isOn: $coverOn.animation(.easeInOut(duration: 0.2))) {
                        Text("Umschlag")
                            .font(.reference(15))
                            .foregroundStyle(.white)
                    }
                    .toggleStyle(.reference)
                    .frame(height: 48)
                    .padding(.horizontal, 16)

                    if coverOn {
                        Rectangle()
                            .fill(Palette.innerDivider)
                            .frame(height: 0.5)
                            .padding(.leading, 16)

                        HStack(spacing: 10) {
                            ForEach(NotebookCover.colors, id: \.self) { color in
                                Button {
                                    withAnimation(.easeInOut(duration: 0.15)) {
                                        coverColor = color
                                    }
                                } label: {
                                    RoundedRectangle(cornerRadius: 4)
                                        .fill(Color(hex: color))
                                        .frame(width: 24, height: 30)
                                        .overlay(alignment: .trailing) {
                                            Rectangle()
                                                .fill(.black.opacity(0.28))
                                                .frame(width: 3)
                                                .padding(.trailing, 4)
                                        }
                                        .overlay {
                                            RoundedRectangle(cornerRadius: 5)
                                                .stroke(coverColor == color ? Palette.accentBlue : .clear, lineWidth: 2)
                                                .padding(-3)
                                        }
                                }
                                .buttonStyle(.solidPlain)
                                .accessibilityLabel(PaperColorNaming.coverColorLabel(for: color))
                                .accessibilityAddTraits(coverColor == color ? .isSelected : [])
                            }
                        }
                        .frame(height: 46)
                        .padding(.horizontal, 16)
                        .transition(.opacity)
                    }
                }
                .background(Palette.card, in: RoundedRectangle(cornerRadius: 18, style: .continuous))

                Text("PAPIER-VORLAGEN")
                    .font(.reference(12))
                    .tracking(0.3)
                    .foregroundStyle(Palette.secondary)
                    .padding(.leading, 16)
                    .padding(.top, 14)
                    .padding(.bottom, 6)

                VStack(spacing: 0) {
                    Menu {
                        ForEach(NotebookPaperSize.allCases, id: \.self) { choice in
                            Button(choice.rawValue) {
                                paperSize = choice
                            }
                        }
                    } label: {
                        HStack(spacing: 6) {
                            Text("Größe")
                                .font(.reference(15))
                                .foregroundStyle(.white)
                            Spacer()
                            Text(paperSize.rawValue)
                                .font(.reference(15))
                                .foregroundStyle(Palette.secondary)
                            Image(systemName: "chevron.down")
                                .font(.system(size: 12, weight: .medium))
                                .foregroundStyle(Palette.secondary)
                        }
                        .frame(height: 48)
                        .padding(.horizontal, 16)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.solidPlain)

                    Rectangle()
                        .fill(Palette.innerDivider)
                        .frame(height: 0.5)
                        .padding(.leading, 16)

                    Menu {
                        Button("Weiß") {
                            withAnimation(.easeInOut(duration: 0.15)) {
                                selectedColor = Palette.whitePaper
                            }
                        }
                        Button("Gelb") {
                            withAnimation(.easeInOut(duration: 0.15)) {
                                selectedColor = Palette.yellowPaper
                            }
                        }
                        Button("Dunkel") {
                            withAnimation(.easeInOut(duration: 0.15)) {
                                selectedColor = Palette.darkPaper
                            }
                        }
                    } label: {
                        HStack(spacing: 8) {
                            Text("Farbe")
                                .font(.reference(15))
                                .foregroundStyle(.white)
                            Spacer()
                            Circle()
                                .fill(Color(hex: selectedColor))
                                .frame(width: 20, height: 20)
                                .overlay {
                                    Circle().stroke(.white.opacity(0.22), lineWidth: 0.5)
                                }
                            Text(PaperColorNaming.localizedName(for: selectedColor))
                                .font(.reference(15))
                                .foregroundStyle(Palette.secondary)
                            Image(systemName: "chevron.down")
                                .font(.system(size: 12, weight: .medium))
                                .foregroundStyle(Palette.secondary)
                        }
                        .frame(height: 48)
                        .padding(.horizontal, 16)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.solidPlain)
                }
                .background(Palette.card, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
            }
            .frame(width: 332)
        }
        .padding(.horizontal, 24)
        .padding(.top, 10)
        .padding(.bottom, 22)
    }

    // MARK: - Bottom Template Library

    private var libraryHeaderRow: some View {
        HStack {
            Text("Papier-Vorlagen")
                .font(.reference(20, .bold))
                .foregroundStyle(.white)
            Spacer()
            Button(isEditing ? "Fertig" : "Bearbeiten") {
                withAnimation(.easeInOut(duration: 0.2)) {
                    if isEditing {
                        selectedEditIDs.removeAll()
                        isEditing = false
                    } else {
                        isEditing = true
                    }
                }
            }
            .font(.reference(15, .medium))
            .foregroundStyle(Palette.accentBlue)
            .buttonStyle(.solidPlain)
        }
    }

    private var builtInSection: some View {
        VStack(alignment: .leading, spacing: 16) {
            sectionTitleRow(
                title: "Herkömmlich",
                editItemIDs: builtInPapers.map { "builtin-\($0.id)" },
                showReorderGrip: isEditing
            )

            LazyVGrid(columns: gridColumns, spacing: 18) {
                ForEach(builtInPapers) { item in
                    builtInPaperCard(item)
                }
            }
        }
    }

    private func builtInPaperCard(_ item: BuiltInPaper) -> some View {
        let editID = "builtin-\(item.id)"
        let isSelected = selectedCustomTemplateID == nil && selectedPaper == item.paper
        let isEditSelected = selectedEditIDs.contains(editID)

        return VStack(spacing: 10) {
            Button {
                withAnimation(.easeInOut(duration: 0.15)) {
                    if isEditing {
                        toggleEditSelection(editID)
                    } else {
                        selectedCustomTemplateID = nil
                        selectedPaper = item.paper
                        UserDefaults.standard.set(item.paper, forKey: "nullmini.defaultPaper")
                    }
                }
            } label: {
                PaperTemplatePreview(paper: item.paper, color: selectedColor, notebookCorners: true)
                    .aspectRatio(595.0 / 842.0, contentMode: .fit)
                    .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                    .overlay {
                        RoundedRectangle(cornerRadius: 6, style: .continuous)
                            .stroke(.white.opacity(0.10), lineWidth: 0.5)
                    }
                    .overlay(alignment: .bottom) {
                        if isEditing {
                            editSelectionBadge(isSelected: isEditSelected)
                                .offset(y: 7)
                        } else if isSelected {
                            selectedCheckmarkBadge
                                .offset(y: 7)
                        }
                    }
            }
            .buttonStyle(.solidPlain)
            .accessibilityLabel(PaperColorNaming.templateLabel(paperName: item.title, color: selectedColor))
            .accessibilityAddTraits((isEditing ? isEditSelected : isSelected) ? .isSelected : [])

            HStack(spacing: 4) {
                Text(item.title)
                    .font(.reference(12))
                    .foregroundStyle(.white)
                    .lineLimit(1)
                    .minimumScaleFactor(0.85)
                if isEditing {
                    Image(systemName: "pencil")
                        .font(.system(size: 10))
                        .foregroundStyle(Palette.secondary)
                }
            }
            .padding(.top, 4)

            HStack(spacing: 6) {
                ForEach(Palette.paperColorDots, id: \.self) { dotColor in
                    let isDotActive = !isEditing && isSelected && selectedColor == dotColor
                    Button {
                        guard !isEditing else { return }
                        withAnimation(.easeInOut(duration: 0.15)) {
                            selectedCustomTemplateID = nil
                            selectedPaper = item.paper
                            selectedColor = dotColor
                            UserDefaults.standard.set(item.paper, forKey: "nullmini.defaultPaper")
                        }
                    } label: {
                        Circle()
                            .fill(Color(hex: dotColor))
                            .frame(width: 12, height: 12)
                            .overlay {
                                Circle()
                                    .stroke(
                                        isDotActive ? Palette.accentBlue : .white.opacity(0.22),
                                        lineWidth: isDotActive ? 1.5 : 0.5
                                    )
                            }
                    }
                    .buttonStyle(.solidPlain)
                    .accessibilityLabel(PaperColorNaming.templateLabel(paperName: item.title, color: dotColor))
                    .accessibilityAddTraits(isDotActive ? .isSelected : [])
                }
            }
        }
    }

    private var customTemplatesSection: some View {
        let templates = orderedCustomTemplates

        return VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 10) {
                sectionTitleRow(
                    title: "Eigene Vorlagen",
                    editItemIDs: templates.map(\.id),
                    showReorderGrip: false
                )
                Spacer()
                Menu {
                    Button {
                        importingPDF = true
                    } label: {
                        Label("PDF importieren", systemImage: "doc.badge.plus")
                    }
                    Button {
                        importingPhoto = true
                    } label: {
                        Label("Bild importieren", systemImage: "photo.badge.plus")
                    }
                } label: {
                    HStack(spacing: 5) {
                        Image(systemName: "plus")
                            .font(.system(size: 13, weight: .semibold))
                        Text("Importieren")
                            .font(.reference(14, .medium))
                    }
                    .foregroundStyle(Palette.accentBlue)
                }
                .accessibilityLabel("Importieren")
            }

            if templates.isEmpty {
                HStack(spacing: 14) {
                    Image(systemName: "doc.on.doc")
                        .font(.system(size: 22))
                        .foregroundStyle(Palette.accentBlue)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Keine eigenen Vorlagen")
                            .font(.reference(14, .semibold))
                            .foregroundStyle(.white)
                        Text("Importiere PDF- oder Bildvorlagen für deine Notizbücher.")
                            .font(.reference(12))
                            .foregroundStyle(Palette.secondary)
                    }
                    Spacer()
                    Button {
                        importingPDF = true
                    } label: {
                        Text("PDF")
                            .font(.reference(13, .medium))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 12)
                            .frame(height: 30)
                            .background(Palette.checkmarkBlue, in: Capsule())
                    }
                    .buttonStyle(.solidPlain)

                    Button {
                        importingPhoto = true
                    } label: {
                        Text("Bild")
                            .font(.reference(13, .medium))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 12)
                            .frame(height: 30)
                            .background(Palette.closeCircle, in: Capsule())
                            .overlay {
                                Capsule().stroke(.white.opacity(0.10), lineWidth: 0.75)
                            }
                    }
                    .buttonStyle(.solidPlain)
                }
                .padding(14)
                .background(Palette.card, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            } else {
                LazyVGrid(columns: gridColumns, spacing: 18) {
                    ForEach(Array(templates.enumerated()), id: \.element.id) { index, template in
                        customTemplateCard(template, index: index, totalCount: templates.count)
                    }
                }
            }
        }
    }

    private func customTemplateCard(_ template: CustomTemplate, index: Int, totalCount: Int) -> some View {
        let isSelected = selectedCustomTemplateID == template.id
        let isEditSelected = selectedEditIDs.contains(template.id)

        return VStack(spacing: 10) {
            Button {
                withAnimation(.easeInOut(duration: 0.15)) {
                    if isEditing {
                        toggleEditSelection(template.id)
                    } else {
                        selectedCustomTemplateID = template.id
                    }
                }
            } label: {
                CustomTemplateThumbnail(url: customStore.fileURL(for: template))
                    .aspectRatio(595.0 / 842.0, contentMode: .fit)
                    .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                    .overlay {
                        RoundedRectangle(cornerRadius: 6, style: .continuous)
                            .stroke(.white.opacity(0.12), lineWidth: 0.5)
                    }
                    .overlay(alignment: .bottom) {
                        if isEditing {
                            editSelectionBadge(isSelected: isEditSelected)
                                .offset(y: 7)
                        } else if isSelected {
                            selectedCheckmarkBadge
                                .offset(y: 7)
                        }
                    }
            }
            .buttonStyle(.solidPlain)
            .accessibilityLabel(template.title)
            .accessibilityAddTraits((isEditing ? isEditSelected : isSelected) ? .isSelected : [])

            HStack(spacing: 4) {
                Text(template.title)
                    .font(.reference(12))
                    .foregroundStyle(.white)
                    .lineLimit(1)
                    .minimumScaleFactor(0.85)
                if isEditing {
                    Image(systemName: "pencil")
                        .font(.system(size: 10))
                        .foregroundStyle(Palette.secondary)
                }
            }
            .padding(.top, 4)

            if isEditing {
                HStack(spacing: 8) {
                    Button {
                        moveCustomTemplate(from: index, to: index - 1)
                    } label: {
                        Image(systemName: "chevron.left")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(index > 0 ? .white : Palette.disabledText)
                            .frame(width: 24, height: 22)
                            .background(Palette.card, in: Capsule())
                    }
                    .buttonStyle(.solidPlain)
                    .disabled(index == 0)
                    .accessibilityLabel("Nach links verschieben")

                    Button {
                        moveCustomTemplate(from: index, to: index + 2)
                    } label: {
                        Image(systemName: "chevron.right")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(index < totalCount - 1 ? .white : Palette.disabledText)
                            .frame(width: 24, height: 22)
                            .background(Palette.card, in: Capsule())
                    }
                    .buttonStyle(.solidPlain)
                    .disabled(index >= totalCount - 1)
                    .accessibilityLabel("Nach rechts verschieben")

                    Button(role: .destructive) {
                        deleteTemplate(template)
                    } label: {
                        Image(systemName: "trash")
                            .font(.system(size: 11))
                            .foregroundStyle(Palette.destructiveRed)
                            .frame(width: 24, height: 22)
                            .background(Palette.card, in: Capsule())
                    }
                    .buttonStyle(.solidPlain)
                    .accessibilityLabel("Löschen")
                }
            }
        }
    }

    // MARK: - Reusable Badges & Section Row

    private func sectionTitleRow(title: String, editItemIDs: [String], showReorderGrip: Bool) -> some View {
        let allSelected = !editItemIDs.isEmpty && editItemIDs.allSatisfy { selectedEditIDs.contains($0) }

        return HStack(spacing: 10) {
            if isEditing {
                Button {
                    withAnimation(.easeInOut(duration: 0.15)) {
                        if allSelected {
                            for id in editItemIDs { selectedEditIDs.remove(id) }
                        } else {
                            for id in editItemIDs { selectedEditIDs.insert(id) }
                        }
                    }
                } label: {
                    editSelectionBadge(isSelected: allSelected, size: 22)
                }
                .buttonStyle(.solidPlain)
                .disabled(editItemIDs.isEmpty)
            }

            Text(title)
                .font(.reference(16, .semibold))
                .foregroundStyle(.white)

            if isEditing {
                Image(systemName: "pencil")
                    .font(.system(size: 13))
                    .foregroundStyle(Palette.secondary)
            }

            if showReorderGrip {
                Spacer()
                Image(systemName: "line.3.horizontal")
                    .font(.system(size: 15, weight: .medium))
                    .foregroundStyle(Palette.secondary.opacity(0.7))
            }
        }
    }

    private var selectedCheckmarkBadge: some View {
        ZStack {
            Circle()
                .fill(Palette.checkmarkBlue)
                .frame(width: 26, height: 26)
                .shadow(color: .black.opacity(0.28), radius: 3, y: 1)
            Image(systemName: "checkmark")
                .font(.system(size: 12, weight: .bold))
                .foregroundStyle(.white)
        }
    }

    private func editSelectionBadge(isSelected: Bool, size: CGFloat = 26) -> some View {
        ZStack {
            if isSelected {
                Circle()
                    .fill(Palette.checkmarkBlue)
                    .frame(width: size, height: size)
                Image(systemName: "checkmark")
                    .font(.system(size: size * 0.46, weight: .bold))
                    .foregroundStyle(.white)
            } else {
                Circle()
                    .fill(Color.black.opacity(0.22))
                    .frame(width: size, height: size)
                    .overlay {
                        Circle()
                            .stroke(Palette.secondary, lineWidth: 1.5)
                    }
            }
        }
    }

    // MARK: - Actions

    private func closeSheet() {
        if let onClose {
            onClose()
        } else {
            dismiss()
        }
    }

    private func exitEditMode() {
        withAnimation(.easeInOut(duration: 0.2)) {
            selectedEditIDs.removeAll()
            isEditing = false
        }
    }

    private func toggleEditSelection(_ id: String) {
        if selectedEditIDs.contains(id) {
            selectedEditIDs.remove(id)
        } else {
            selectedEditIDs.insert(id)
        }
    }

    private func moveCustomTemplate(from sourceIndex: Int, to destinationIndex: Int) {
        let current = customStore.templates
        let orderedCount = orderedCustomTemplates.count
        guard sourceIndex >= 0, sourceIndex < orderedCount,
              destinationIndex >= 0, destinationIndex <= orderedCount else { return }
        withAnimation(.easeInOut(duration: 0.2)) {
            settings.moveTemplates(fromOffsets: IndexSet(integer: sourceIndex), toOffset: destinationIndex, current: current)
        }
    }

    private func deleteSelectedCustomTemplates() {
        let idsToDelete = deletableSelectedCustomIDs
        for id in idsToDelete {
            if let template = orderedCustomTemplates.first(where: { $0.id == id }) {
                deleteTemplate(template)
            }
            selectedEditIDs.remove(id)
        }
    }

    private func deleteTemplate(_ template: CustomTemplate) {
        if selectedCustomTemplateID == template.id {
            selectedCustomTemplateID = nil
        }
        selectedEditIDs.remove(template.id)
        customStore.delete(template.id)
        settings.removeTemplateIDFromOrder(template.id)
    }
}
