import SwiftUI
#if os(iOS)
import UIKit
#endif

/// Custom color and SF Symbol override for a library folder, persisted independently of `Models.swift`.
struct FolderAppearance: Codable, Equatable, Hashable {
    var colorHex: String?
    var symbolName: String?

    var isDefault: Bool {
        colorHex == nil && symbolName == nil
    }
}

/// Curated Goodnotes-style folder color preset with an accessible German display name.
struct FolderColorPreset: Identifiable, Equatable, Hashable {
    let id: String
    let name: String
    let hex: String

    static let curated: [FolderColorPreset] = {
        let names = [
            "Dunkelrot", "Terrakotta", "Ocker", "Waldgrün", "Kobaltblau", "Violett", "Beere", "Steingrau", "Graphit",
            "Koralle", "Orange", "Sonnengelb", "Apfelgrün", "Himmelblau", "Lavendel", "Rosa", "Sandgrau", "Weiß",
            "Pastellrosa", "Aprikose", "Vanille", "Minzgrün", "Eisblau", "Flieder", "Blütenrosa", "Creme"
        ]
        return zip(names, ReferenceLayout.folderPalette).enumerated().map { index, pair in
            FolderColorPreset(id: "gn-folder-\(index)", name: pair.0, hex: pair.1)
        }
    }()
}

/// Curated SF Symbol category for `FolderSymbolCustomizationSheet`.
struct FolderSymbolCategory: Identifiable, Equatable {
    let id: String
    let title: String
    let symbols: [String]

    static let all: [FolderSymbolCategory] = [
        FolderSymbolCategory(
            id: "general",
            title: "Allgemein",
            symbols: [
                "star.fill", "heart.fill", "bookmark.fill", "flag.fill",
                "tag.fill", "pin.fill", "tray.full.fill", "archivebox.fill",
                "paperclip", "sparkles"
            ]
        ),
        FolderSymbolCategory(
            id: "school",
            title: "Schule & Studium",
            symbols: [
                "graduationcap.fill", "book.fill", "books.vertical.fill", "function",
                "atom", "flask.fill", "globe.europe.africa.fill", "compass.drawing",
                "ruler.fill", "pencil.and.outline"
            ]
        ),
        FolderSymbolCategory(
            id: "work",
            title: "Arbeit & Projekte",
            symbols: [
                "briefcase.fill", "calendar", "clock.fill", "chart.bar.fill",
                "doc.text.fill", "checklist", "lightbulb.fill", "gearshape.fill",
                "wrench.and.screwdriver.fill", "laptopcomputer"
            ]
        ),
        FolderSymbolCategory(
            id: "creative",
            title: "Kreativ & Freizeit",
            symbols: [
                "paintpalette.fill", "music.note", "camera.fill", "leaf.fill",
                "flame.fill", "bolt.fill", "moon.stars.fill", "sun.max.fill",
                "airplane", "gamecontroller.fill"
            ]
        )
    ]
}

/// Persistent store for folder color and SF Symbol customizations, keyed by folder ID or path.
@MainActor final class FolderAppearanceStore: ObservableObject {
    static let shared = FolderAppearanceStore()
    static let defaultStorageKey = "nullmini.folderAppearances.v1"

    @Published private(set) var appearances: [String: FolderAppearance] = [:]

    private let defaults: UserDefaults
    private let storageKey: String

    init(
        defaults: UserDefaults = .standard,
        storageKey: String = FolderAppearanceStore.defaultStorageKey
    ) {
        self.defaults = defaults
        self.storageKey = storageKey
        self.appearances = load()
    }

    func appearance(for folderKey: String) -> FolderAppearance? {
        appearances[folderKey]
    }

    func effectiveColor(for folderKey: String, fallback: String) -> String {
        appearances[folderKey]?.colorHex ?? fallback
    }

    func effectiveSymbol(for folderKey: String, fallback: String?) -> String? {
        guard let custom = appearances[folderKey] else { return fallback }
        return custom.symbolName ?? fallback
    }

    func setColor(_ colorHex: String?, for folderKey: String) {
        var current = appearances[folderKey] ?? FolderAppearance()
        current.colorHex = colorHex
        update(current, for: folderKey)
    }

    func setSymbol(_ symbolName: String?, for folderKey: String) {
        var current = appearances[folderKey] ?? FolderAppearance()
        current.symbolName = symbolName
        update(current, for: folderKey)
    }

    func setAppearance(_ appearance: FolderAppearance, for folderKey: String) {
        update(appearance, for: folderKey)
    }

    func reset(for folderKey: String) {
        guard appearances.removeValue(forKey: folderKey) != nil else { return }
        persist()
    }

    func resetAll() {
        appearances.removeAll()
        defaults.removeObject(forKey: storageKey)
    }

    private func update(_ appearance: FolderAppearance, for folderKey: String) {
        if appearance.isDefault {
            appearances.removeValue(forKey: folderKey)
        } else {
            appearances[folderKey] = appearance
        }
        persist()
    }

    private func load() -> [String: FolderAppearance] {
        guard let data = defaults.data(forKey: storageKey) else { return [:] }
        return (try? JSONDecoder().decode([String: FolderAppearance].self, from: data)) ?? [:]
    }

    private func persist() {
        if appearances.isEmpty {
            defaults.removeObject(forKey: storageKey)
            return
        }
        guard let data = try? JSONEncoder().encode(appearances) else { return }
        defaults.set(data, forKey: storageKey)
    }
}

/// Multi-window launcher for opening a folder in a separate iPadOS scene (`In neuem Fenster öffnen`).
enum FolderWindowLauncher {
    static let folderActivityType = "studio.nullmini.open-folder"
    static let folderIDUserInfoKey = "folderID"
    static let folderTitleUserInfoKey = "folderTitle"

    static func userActivity(for folderID: String, title: String? = nil) -> NSUserActivity {
        let activity = NSUserActivity(activityType: folderActivityType)
        activity.title = title ?? "Ordner"
        var info: [AnyHashable: Any] = [folderIDUserInfoKey: folderID]
        if let title, !title.isEmpty {
            info[folderTitleUserInfoKey] = title
        }
        activity.userInfo = info
        return activity
    }

    @MainActor
    static func openInNewWindow(folderID: String, title: String? = nil, onError: ((Error) -> Void)? = nil) {
        let activity = userActivity(for: folderID, title: title)
        #if os(iOS)
        let options = UIScene.ActivationRequestOptions()
        UIApplication.shared.requestSceneSessionActivation(nil, userActivity: activity, options: options) { error in
            onError?(error)
        }
        #else
        _ = activity
        _ = onError
        #endif
    }
}

/// Goodnotes-style `Farbe anpassen` sheet with live folder preview, curated Goodnotes palette,
/// and custom color picker.
@MainActor struct FolderColorCustomizationSheet: View {
    let folderID: String
    let folderTitle: String
    let fallbackColor: String
    let fallbackSymbol: String?
    @ObservedObject var appearanceStore: FolderAppearanceStore
    var onSave: ((String) -> Void)?

    @Environment(\.dismiss) private var dismiss
    @State private var selectedColor: String
    @State private var customColor: Color

    init(
        folderID: String,
        folderTitle: String,
        fallbackColor: String,
        fallbackSymbol: String? = nil,
        appearanceStore: FolderAppearanceStore = .shared,
        onSave: ((String) -> Void)? = nil
    ) {
        self.folderID = folderID
        self.folderTitle = folderTitle
        self.fallbackColor = fallbackColor
        self.fallbackSymbol = fallbackSymbol
        self.appearanceStore = appearanceStore
        self.onSave = onSave
        let resolved = appearanceStore.effectiveColor(for: folderID, fallback: fallbackColor)
        _selectedColor = State(initialValue: resolved)
        _customColor = State(initialValue: Color(hex: resolved))
    }

    private var previewSymbol: String? {
        appearanceStore.effectiveSymbol(for: folderID, fallback: fallbackSymbol)
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 22) {
                    VStack(spacing: 10) {
                        FolderThumbnailView(
                            folderID: folderID,
                            defaultColor: selectedColor,
                            defaultSymbol: previewSymbol,
                            overrideColor: selectedColor,
                            overrideSymbol: previewSymbol,
                            appearanceStore: appearanceStore
                        )
                        .frame(width: 146, height: 126)

                        Text(folderTitle)
                            .font(.system(size: 16, weight: .semibold))
                            .lineLimit(1)
                    }
                    .padding(.top, 10)

                    VStack(alignment: .leading, spacing: 12) {
                        Text("Farbpalette")
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(Theme.secondary)
                            .padding(.horizontal, 4)

                        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 10), count: 9), spacing: 14) {
                            ForEach(FolderColorPreset.curated) { preset in
                                let isSelected = preset.hex == selectedColor
                                Button {
                                    selectedColor = preset.hex
                                } label: {
                                    Circle()
                                        .fill(Color(hex: preset.hex))
                                        .frame(width: 28, height: 28)
                                        .overlay {
                                            if isSelected {
                                                Image(systemName: "checkmark")
                                                    .font(.system(size: 12, weight: .bold))
                                                    .foregroundStyle(preset.hex.hasSuffix("#FFFFFF") ? .black : .white)
                                            }
                                        }
                                        .background {
                                            if isSelected {
                                                Circle()
                                                    .stroke(Theme.accent, lineWidth: 2)
                                                    .frame(width: 36, height: 36)
                                            }
                                        }
                                }
                                .accessibilityLabel(preset.name)
                                .accessibilityAddTraits(isSelected ? .isSelected : [])
                            }
                        }
                        .padding(16)
                        .background(Theme.pill, in: RoundedRectangle(cornerRadius: 16))
                    }

                    HStack {
                        Label("Eigene Farbe", systemImage: "eyedropper.halffull")
                            .font(.system(size: 15, weight: .medium))
                        Spacer()
                        ColorPicker("Eigene Farbe", selection: $customColor, supportsOpacity: false)
                            .labelsHidden()
                            .onChange(of: customColor) { _, next in
                                selectedColor = UIColor(next).displayP3Hex
                            }
                    }
                    .padding(.horizontal, 16)
                    .frame(height: 50)
                    .background(Theme.pill, in: RoundedRectangle(cornerRadius: 14))

                    if appearanceStore.appearance(for: folderID)?.colorHex != nil {
                        Button(role: .destructive) {
                            appearanceStore.setColor(nil, for: folderID)
                            selectedColor = fallbackColor
                            onSave?(fallbackColor)
                            dismiss()
                        } label: {
                            Text("Standardfarbe wiederherstellen")
                                .font(.system(size: 14, weight: .medium))
                                .frame(maxWidth: .infinity)
                                .frame(height: 44)
                                .background(Theme.pill, in: RoundedRectangle(cornerRadius: 12))
                        }
                    }
                }
                .padding(.horizontal, 20)
                .padding(.bottom, 24)
            }
            .goodnotesSheet()
            .navigationTitle("Farbe anpassen")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Abbrechen") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Fertig") {
                        appearanceStore.setColor(selectedColor, for: folderID)
                        onSave?(selectedColor)
                        dismiss()
                    }
                    .fontWeight(.semibold)
                }
            }
        }
        .presentationDetents([.medium, .large])
        .preferredColorScheme(.dark)
    }
}

/// Goodnotes-style `Symbol festlegen` sheet with live folder preview and categorized SF Symbols.
@MainActor struct FolderSymbolCustomizationSheet: View {
    let folderID: String
    let folderTitle: String
    let fallbackColor: String
    let fallbackSymbol: String?
    @ObservedObject var appearanceStore: FolderAppearanceStore
    var onSave: ((String?) -> Void)?

    @Environment(\.dismiss) private var dismiss
    @State private var selectedSymbol: String?

    init(
        folderID: String,
        folderTitle: String,
        fallbackColor: String,
        fallbackSymbol: String? = nil,
        appearanceStore: FolderAppearanceStore = .shared,
        onSave: ((String?) -> Void)? = nil
    ) {
        self.folderID = folderID
        self.folderTitle = folderTitle
        self.fallbackColor = fallbackColor
        self.fallbackSymbol = fallbackSymbol
        self.appearanceStore = appearanceStore
        self.onSave = onSave
        _selectedSymbol = State(initialValue: appearanceStore.effectiveSymbol(for: folderID, fallback: fallbackSymbol))
    }

    private var previewColor: String {
        appearanceStore.effectiveColor(for: folderID, fallback: fallbackColor)
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    VStack(spacing: 10) {
                        FolderThumbnailView(
                            folderID: folderID,
                            defaultColor: previewColor,
                            defaultSymbol: selectedSymbol,
                            overrideColor: previewColor,
                            overrideSymbol: selectedSymbol,
                            appearanceStore: appearanceStore
                        )
                        .frame(width: 146, height: 126)

                        Text(folderTitle)
                            .font(.system(size: 16, weight: .semibold))
                            .lineLimit(1)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.top, 10)

                    Button {
                        selectedSymbol = nil
                    } label: {
                        HStack(spacing: 12) {
                            Image(systemName: "nosign")
                                .font(.system(size: 18))
                                .foregroundStyle(selectedSymbol == nil ? Theme.accent : Theme.secondary)
                                .frame(width: 30)
                            Text("Kein Symbol")
                                .font(.system(size: 15, weight: .medium))
                            Spacer()
                            if selectedSymbol == nil {
                                Image(systemName: "checkmark")
                                    .font(.system(size: 14, weight: .semibold))
                                    .foregroundStyle(Theme.accent)
                            }
                        }
                        .padding(.horizontal, 16)
                        .frame(height: 46)
                        .background(selectedSymbol == nil ? Theme.selectedRow : Theme.pill, in: RoundedRectangle(cornerRadius: 14))
                    }
                    .buttonStyle(.solidPlain)

                    ForEach(FolderSymbolCategory.all) { category in
                        VStack(alignment: .leading, spacing: 10) {
                            Text(category.title)
                                .font(.system(size: 13, weight: .semibold))
                                .foregroundStyle(Theme.secondary)
                                .padding(.horizontal, 4)

                            LazyVGrid(columns: [GridItem(.adaptive(minimum: 52, maximum: 64), spacing: 12)], spacing: 12) {
                                ForEach(category.symbols, id: \.self) { symbol in
                                    let isSelected = selectedSymbol == symbol
                                    Button {
                                        selectedSymbol = symbol
                                    } label: {
                                        Image(systemName: symbol)
                                            .font(.system(size: 22, weight: .medium))
                                            .foregroundStyle(isSelected ? .white : Theme.accent)
                                            .frame(width: 50, height: 50)
                                            .background(isSelected ? Theme.libraryAccent : Theme.pill, in: RoundedRectangle(cornerRadius: 12))
                                            .overlay {
                                                if isSelected {
                                                    RoundedRectangle(cornerRadius: 12)
                                                        .stroke(.white.opacity(0.25), lineWidth: 1)
                                                }
                                            }
                                    }
                                    .buttonStyle(.solidPlain)
                                    .accessibilityLabel(symbol)
                                    .accessibilityAddTraits(isSelected ? .isSelected : [])
                                }
                            }
                        }
                    }
                }
                .padding(.horizontal, 20)
                .padding(.bottom, 24)
            }
            .goodnotesSheet()
            .navigationTitle("Symbol festlegen")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Abbrechen") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Fertig") {
                        appearanceStore.setSymbol(selectedSymbol, for: folderID)
                        onSave?(selectedSymbol)
                        dismiss()
                    }
                    .fontWeight(.semibold)
                }
            }
        }
        .presentationDetents([.medium, .large])
        .preferredColorScheme(.dark)
    }
}
