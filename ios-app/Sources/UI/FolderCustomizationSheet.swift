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

/// Persists recently selected folder colors in `UserDefaults` for the `Vorherige` tab.
private enum FolderRecentColorStorage {
    static let defaultsKey = "nullmini.recentFolderColors.v1"
    static let maxCount = 27

    static func load(defaults: UserDefaults = .standard) -> [String] {
        defaults.stringArray(forKey: defaultsKey) ?? []
    }

    @discardableResult
    static func record(_ colorHex: String, defaults: UserDefaults = .standard) -> [String] {
        let targetNormalized = PaperColorNaming.normalizedHex(from: colorHex)
        var list = load(defaults: defaults).filter {
            PaperColorNaming.normalizedHex(from: $0) != targetNormalized
        }
        list.insert(colorHex, at: 0)
        if list.count > maxCount {
            list = Array(list.prefix(maxCount))
        }
        defaults.set(list, forKey: defaultsKey)
        return list
    }
}

/// Fits compact Goodnotes popovers/sheets cleanly on iOS 18+ and iOS 17.
private struct FolderSheetChrome: ViewModifier {
    /// Inside a popover the page only brings its colour; as a sheet it styles the sheet.
    let embedded: Bool
    let fallbackHeight: CGFloat

    @ViewBuilder func body(content: Content) -> some View {
        if embedded {
            content.paintsPopover(Theme.surface)
        } else {
            content
                .presentationBackground(Theme.surface)
                .presentationCornerRadius(PopoverMetrics.radius)
                .modifier(FolderPopoverPresentationSizing(fallbackHeight: fallbackHeight))
                .preferredColorScheme(.dark)
        }
    }
}

private struct FolderPopoverPresentationSizing: ViewModifier {
    let fallbackHeight: CGFloat

    @ViewBuilder func body(content: Content) -> some View {
        if #available(iOS 18.0, macCatalyst 18.0, *) {
            content.presentationSizing(.fitted)
        } else {
            content.presentationDetents([.height(fallbackHeight)])
        }
    }
}

private enum FolderColorPopoverTab: Int, CaseIterable, Identifiable {
    case presets
    case custom
    case recent

    var id: Int { rawValue }

    var title: String {
        switch self {
        case .presets: return "Voreinstellungen"
        case .custom: return "Angepasst"
        case .recent: return "Vorherige"
        }
    }
}

/// Goodnotes-style `Farben` popover with 3-segment glass capsule (`Voreinstellungen` / `Angepasst` / `Vorherige`),
/// 9x3 circular swatch grid, custom color picker + hex preview, and persisted recent colors.
@MainActor struct FolderColorCustomizationSheet: View {
    let folderID: String
    let folderTitle: String
    let fallbackColor: String
    let fallbackSymbol: String?
    @ObservedObject var appearanceStore: FolderAppearanceStore
    var onSave: ((String) -> Void)?
    var embedded = false

    @Environment(\.dismiss) private var dismiss
    @Namespace private var segmentNamespace
    @State private var activeTab: FolderColorPopoverTab = .presets
    @State private var selectedColor: String
    @State private var customColor: Color
    @State private var hexInput: String
    @State private var recentColors: [String]

    init(
        folderID: String,
        folderTitle: String,
        fallbackColor: String,
        fallbackSymbol: String? = nil,
        appearanceStore: FolderAppearanceStore = .shared,
        onSave: ((String) -> Void)? = nil,
        embedded: Bool = false
    ) {
        self.embedded = embedded
        self.folderID = folderID
        self.folderTitle = folderTitle
        self.fallbackColor = fallbackColor
        self.fallbackSymbol = fallbackSymbol
        self.appearanceStore = appearanceStore
        self.onSave = onSave
        let resolved = appearanceStore.effectiveColor(for: folderID, fallback: fallbackColor)
        _selectedColor = State(initialValue: resolved)
        _customColor = State(initialValue: Color(hex: resolved))
        _hexInput = State(initialValue: PaperColorNaming.normalizedHex(from: resolved))
        _recentColors = State(initialValue: FolderRecentColorStorage.load())
    }

    private func applyColor(_ hex: String) {
        selectedColor = hex
        customColor = Color(hex: hex)
        hexInput = PaperColorNaming.normalizedHex(from: hex)
        recentColors = FolderRecentColorStorage.record(hex)
        appearanceStore.setColor(hex, for: folderID)
        onSave?(hex)
    }

    private func applyHexInput() {
        let cleaned = hexInput
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: "#", with: "")
            .uppercased()
        guard cleaned.count == 6,
              cleaned.allSatisfy({ ("0"..."9").contains($0) || ("A"..."F").contains($0) }) else {
            hexInput = PaperColorNaming.normalizedHex(from: selectedColor)
            return
        }
        applyColor("display-p3:#" + cleaned)
    }

    var body: some View {
        VStack(spacing: 0) {
            Text("Farben")
                .font(.reference(17, .semibold))
                .foregroundStyle(.white)
                .frame(maxWidth: .infinity, alignment: .center)
                .padding(.top, 20)
                .padding(.bottom, 18)

            // 3-segment glass capsule: Voreinstellungen | Angepasst | Vorherige
            HStack(spacing: 0) {
                ForEach(FolderColorPopoverTab.allCases) { tab in
                    let isSelected = activeTab == tab
                    Button {
                        withAnimation(.spring(response: 0.24, dampingFraction: 0.86)) {
                            activeTab = tab
                        }
                    } label: {
                        Text(tab.title)
                            .font(.reference(13, .medium))
                            .foregroundStyle(isSelected ? .white : .white.opacity(0.76))
                            .lineLimit(1)
                            .minimumScaleFactor(0.9)
                            .frame(maxWidth: .infinity)
                            .frame(height: 28)
                            .background {
                                if isSelected {
                                    Capsule()
                                        .fill(Color(hex: "#636366"))
                                        .matchedGeometryEffect(id: "folderColorSegment", in: segmentNamespace)
                                }
                            }
                    }
                    .buttonStyle(.solidPlain)
                    .accessibilityAddTraits(isSelected ? .isSelected : [])
                }
            }
            .padding(3)
            .background(Theme.card, in: Capsule())
            .overlay {
                Capsule().stroke(.white.opacity(0.08), lineWidth: 0.5)
            }
            .padding(.horizontal, 22)

            Group {
                switch activeTab {
                case .presets:
                    FolderColorGrid(selected: selectedColor, showCustomPicker: false) { hex in
                        withAnimation(.easeInOut(duration: 0.14)) {
                            applyColor(hex)
                        }
                    }
                case .custom:
                    customColorTab
                case .recent:
                    recentColorsTab
                }
            }
            .frame(minHeight: 118, alignment: .top)
            .padding(.horizontal, 22)
            .padding(.top, 22)
            .padding(.bottom, 26)
        }
        .frame(width: 396)
        .background(Theme.surface)
        .modifier(FolderSheetChrome(embedded: embedded, fallbackHeight: 266))
    }

    private var customColorTab: some View {
        VStack(spacing: 12) {
            HStack(spacing: 12) {
                Circle()
                    .fill(Color(hex: selectedColor))
                    .frame(width: 32, height: 32)
                    .overlay {
                        Circle().stroke(.white.opacity(0.18), lineWidth: 1)
                    }

                VStack(alignment: .leading, spacing: 2) {
                    Text("Eigene Farbe")
                        .font(.reference(13, .medium))
                        .foregroundStyle(.white.opacity(0.7))
                    Text(PaperColorNaming.normalizedHex(from: selectedColor))
                        .font(.system(size: 14, weight: .semibold, design: .monospaced))
                        .foregroundStyle(.white)
                }

                Spacer()

                ColorPicker("Eigene Farbe", selection: $customColor, supportsOpacity: false)
                    .labelsHidden()
                    .onChange(of: customColor) { _, next in
                        applyColor(UIColor(next).displayP3Hex)
                    }
            }
            .padding(.horizontal, 14)
            .frame(height: 54)
            .background(Theme.card, in: RoundedRectangle(cornerRadius: 14))

            HStack(spacing: 10) {
                Text("Hex")
                    .font(.reference(13, .medium))
                    .foregroundStyle(.white.opacity(0.65))

                TextField("#8EBFFA", text: $hexInput)
                    .font(.system(size: 14, weight: .medium, design: .monospaced))
                    .foregroundStyle(.white)
                    .autocorrectionDisabled()
                    #if os(iOS)
                    .textInputAutocapitalization(.characters)
                    #endif
                    .onSubmit { applyHexInput() }

                Button("Übernehmen") {
                    applyHexInput()
                }
                .font(.reference(13, .semibold))
                .foregroundStyle(Color(hex: "#1D9BF0"))
                .buttonStyle(.solidPlain)
            }
            .padding(.horizontal, 14)
            .frame(height: 42)
            .background(Theme.card, in: RoundedRectangle(cornerRadius: 12))
        }
    }

    @ViewBuilder
    private var recentColorsTab: some View {
        if recentColors.isEmpty {
            VStack(spacing: 8) {
                Image(systemName: "clock.arrow.circlepath")
                    .font(.system(size: 20, weight: .regular))
                    .foregroundStyle(.white.opacity(0.45))
                Text("Noch keine vorherigen Farben")
                    .font(.reference(13, .medium))
                    .foregroundStyle(.white.opacity(0.5))
            }
            .frame(maxWidth: .infinity)
            .frame(height: 114)
        } else {
            FolderColorGrid(selected: selectedColor, colors: recentColors, showCustomPicker: false) { hex in
                withAnimation(.easeInOut(duration: 0.14)) {
                    applyColor(hex)
                }
            }
        }
    }
}

/// Goodnotes-style `Symbole` popover with a 7x3 grid of crisp white thin-stroke SF Symbols
/// and a bottom-right "Kein Symbol" red diagonal slash tile.
@MainActor struct FolderSymbolCustomizationSheet: View {
    let folderID: String
    let folderTitle: String
    let fallbackColor: String
    let fallbackSymbol: String?
    @ObservedObject var appearanceStore: FolderAppearanceStore
    var onSave: ((String?) -> Void)?
    var embedded = false

    @Environment(\.dismiss) private var dismiss
    @State private var selectedSymbol: String?

    init(
        folderID: String,
        folderTitle: String,
        fallbackColor: String,
        fallbackSymbol: String? = nil,
        appearanceStore: FolderAppearanceStore = .shared,
        onSave: ((String?) -> Void)? = nil,
        embedded: Bool = false
    ) {
        self.embedded = embedded
        self.folderID = folderID
        self.folderTitle = folderTitle
        self.fallbackColor = fallbackColor
        self.fallbackSymbol = fallbackSymbol
        self.appearanceStore = appearanceStore
        self.onSave = onSave
        _selectedSymbol = State(initialValue: appearanceStore.effectiveSymbol(for: folderID, fallback: fallbackSymbol))
    }

    private func applySymbol(_ symbol: String?) {
        selectedSymbol = symbol
        appearanceStore.setSymbol(symbol, for: folderID)
        onSave?(symbol)
    }

    var body: some View {
        VStack(spacing: 0) {
            Text("Symbole")
                .font(.reference(17, .semibold))
                .foregroundStyle(.white)
                .frame(maxWidth: .infinity, alignment: .center)
                .padding(.top, 20)
                .padding(.bottom, 22)

            FolderSymbolGrid(selected: selectedSymbol) { symbol in
                withAnimation(.easeInOut(duration: 0.14)) {
                    applySymbol(symbol)
                }
            }
            .padding(.horizontal, 18)
            .padding(.bottom, 22)
        }
        .frame(width: 340)
        .background(Theme.surface)
        .modifier(FolderSheetChrome(embedded: embedded, fallbackHeight: 232))
    }
}

enum FolderMenuPage: Hashable { case color, symbol }

/// A folder's option menu; "Farbe anpassen" and "Symbol festlegen" change the content of the same popover.
@MainActor struct FolderMenuPopover<Root: View>: View {
    let item: LibraryItem
    let store: LibraryStore
    var appearanceStore: FolderAppearanceStore = .shared
    @ViewBuilder let root: (_ show: @escaping (FolderMenuPage) -> Void) -> Root
    @State private var page: FolderMenuPage?

    var body: some View {
        PopoverPages(page: $page, root: root({ page = $0 })) { page in
            switch page {
            case .color:
                FolderColorCustomizationSheet(folderID: item.id, folderTitle: item.title, fallbackColor: item.color, fallbackSymbol: item.symbol, appearanceStore: appearanceStore, onSave: { color in
                    if var updated = store.item(item.id) {
                        updated.color = color
                        store.update(updated, deferred: true)
                    }
                }, embedded: true)
            case .symbol:
                FolderSymbolCustomizationSheet(folderID: item.id, folderTitle: item.title, fallbackColor: item.color, fallbackSymbol: item.symbol, appearanceStore: appearanceStore, onSave: { symbol in
                    if var updated = store.item(item.id) {
                        updated.symbol = symbol
                        store.update(updated, deferred: true)
                    }
                }, embedded: true)
            }
        }
    }
}
