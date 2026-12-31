import SwiftUI
import UIKit

// MARK: - Settings Enums & Persisted State

enum DocumentScrollDirection: String, CaseIterable, Codable, Identifiable {
    case vertical = "Vertikal"
    case horizontal = "Horizontal"
    var id: String { rawValue }
}

enum WritingPosture: String, CaseIterable, Codable, Identifiable {
    case rightBottom = "Rechts · Unten"
    case rightSide = "Rechts · Seitlich"
    case rightTop = "Rechts · Oben"
    case leftBottom = "Links · Unten"
    case leftSide = "Links · Seitlich"
    case leftTop = "Links · Oben"

    var id: String { rawValue }

    var symbol: String {
        switch self {
        case .rightBottom, .rightSide, .rightTop: return "hand.draw"
        case .leftBottom, .leftSide, .leftTop: return "hand.draw.fill"
        }
    }
}

enum PalmRejectionSensitivity: String, CaseIterable, Codable, Identifiable {
    case low = "Niedrig"
    case medium = "Mittel"
    case high = "Hoch"
    var id: String { rawValue }
}

enum PencilGestureAction: String, CaseIterable, Codable, Identifiable {
    case switchToEraser = "Zwischen aktuellem Werkzeug & Radierer wechseln"
    case switchLastUsed = "Zwischen aktuellem & letztem Werkzeug wechseln"
    case showColorPalette = "Farbpalette einblenden"
    case showToolPalette = "Werkzeugpalette einblenden"
    case disabled = "Aus"
    var id: String { rawValue }
}

enum CloudBackupProvider: String, CaseIterable, Codable, Identifiable {
    case googleDrive = "Google Drive"
    case dropbox = "Dropbox"
    case oneDrive = "OneDrive"
    case dellServer = "Dell-Server (WebDAV / Sync)"
    var id: String { rawValue }

    var symbol: String {
        switch self {
        case .googleDrive: return "externaldrive.badge.icloud"
        case .dropbox: return "shippingbox"
        case .oneDrive: return "cloud"
        case .dellServer: return "server.rack"
        }
    }
}

enum BackupFileFormat: String, CaseIterable, Codable, Identifiable {
    case nullmini = "NullMini (.nullmini)"
    case pdf = "PDF"
    case nullminiAndPDF = "NullMini & PDF"
    var id: String { rawValue }
}

enum GoodnotesSettingsSection: String, CaseIterable, Identifiable {
    case documentEditing = "Dokumentbearbeitung"
    case documentPrivacy = "Datenschutz des Dokuments"
    case stylusAndPalmRejection = "Stylus- & Handballenerkennung"
    case language = "Sprache"
    case handwritingRecognition = "Handschrifterkennung"
    case writingAids = "Schreibhilfen"
    case notifications = "Benachrichtigungseinstellungen"
    case troubleshooting = "Problembehebung"

    var id: String { rawValue }

    var symbol: String {
        switch self {
        case .documentEditing: return "doc.text"
        case .documentPrivacy: return "lock.shield"
        case .stylusAndPalmRejection: return "applepencil.and.scribble"
        case .language: return "globe"
        case .handwritingRecognition: return "scribble.variable"
        case .writingAids: return "textformat.abc.dottedunderline"
        case .notifications: return "bell.badge"
        case .troubleshooting: return "wrench.and.screwdriver"
        }
    }
}

struct GoodnotesSettingsState: Codable, Equatable {
    // 1. Dokumentbearbeitung
    var autoLockEnabled: Bool = true
    var statusBarVisible: Bool = true
    var pullToAddPage: Bool = true
    var showLayers: Bool = true
    var showHoverStrokePreview: Bool = true
    var scrollingDirection: DocumentScrollDirection = .vertical
    var openDocumentsAsTabs: Bool = true

    // 2. Datenschutz des Dokuments
    var documentPasscodeLockEnabled: Bool = false
    // Missing in Build 18. Optional storage keeps existing settings decodable.
    var documentRelockPolicy: DocumentRelockPolicy?
    var relockPolicy: DocumentRelockPolicy { documentRelockPolicy ?? .eachOpen }
    var concealPreviews: Bool { documentPasscodeLockEnabled || hidePreviewsInAppSwitcher }
    var hidePreviewsInAppSwitcher: Bool = false
    var stripMetadataOnExport: Bool = false

    // 3. Stylus- & Handballenerkennung
    var writingPosture: WritingPosture = .rightBottom
    var palmRejectionSensitivity: PalmRejectionSensitivity = .medium
    var pencilDoubleTapAction: PencilGestureAction = .switchToEraser
    var pencilSqueezeAction: PencilGestureAction = .showToolPalette
    var singleFingerPanning: Bool = true
    // Missing keys in older settings use the original zoom and no long press.
    var fingerDoubleTap: CanvasFingerAction?
    var fingerLongPress: CanvasFingerAction?

    // 4. Sprache
    var handwritingLanguage: String = "de-DE"
    var aiResponseLanguage: String = "auto"

    // 5. Handschrifterkennung
    var indexPDFAndHandwriting: Bool = true
    var contributeHandwriting: Bool = false
    var autoConvertMath: Bool = false

    // 6. Schreibhilfen
    var spellcheckForNewDocuments: Bool = true
    var customWords: [String] = []

    // 7. Benachrichtigungseinstellungen
    var notificationsEnabled: Bool = true
    var sharedDocumentUpdates: Bool = true
    var backupAlerts: Bool = true
    var studyReminders: Bool = false

    // Cloud & Backup
    var cloudSyncEnabled: Bool = true
    var syncOverCellular: Bool = false
    var autoBackupEnabled: Bool = false
    var autoBackupProvider: CloudBackupProvider = .dellServer
    var autoBackupFormat: BackupFileFormat = .nullminiAndPDF
    var autoBackupFolderName: String = "NullMini Backups"
    var autoBackupWifiOnly: Bool = true
    var lastManualBackupDate: Date? = nil
    var lastAutoBackupDate: Date? = nil

    // Integrations
    var googleCalendarConnected: Bool = false
    var googleCalendarAccount: String = ""
    var googleCalendarSyncEvents: Bool = true
    var outlookConnected: Bool = false
    var outlookAccount: String = ""
    var outlookSyncEvents: Bool = true

    // Template Manager ordering
    var customTemplateOrder: [String] = []
}

@MainActor final class GoodnotesSettingsStore: ObservableObject {
    static let shared = GoodnotesSettingsStore()
    static let storageKey = "nullmini.goodnotesSettings.v1"

    static let supportedHandwritingLanguages: [(code: String, label: String)] = [
        ("de-DE", "Deutsch"),
        ("en-US", "Englisch (USA)"),
        ("en-GB", "Englisch (UK)"),
        ("fr-FR", "Französisch"),
        ("es-ES", "Spanisch"),
        ("it-IT", "Italienisch"),
        ("ja-JP", "Japanisch"),
        ("zh-Hans", "Chinesisch (Vereinfacht)")
    ]

    static let supportedAILanguages: [(code: String, label: String)] = [
        ("auto", "Automatisch (Dokumentsprache)"),
        ("de-DE", "Deutsch"),
        ("en-US", "Englisch"),
        ("fr-FR", "Französisch"),
        ("es-ES", "Spanisch")
    ]

    private let defaults: UserDefaults
    private var isRestoring = false

    @Published var state: GoodnotesSettingsState {
        didSet {
            guard !isRestoring, oldValue != state else { return }
            persist()
        }
    }

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        let data = defaults.data(forKey: Self.storageKey)
        if let data, let decoded = try? JSONDecoder().decode(GoodnotesSettingsState.self, from: data) {
            self.state = decoded
        } else {
            // A newer gesture, provider or policy value must not silently disable privacy.
            var fallback = GoodnotesSettingsState()
            if let data, let fields = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] {
                fallback.documentPasscodeLockEnabled = fields["documentPasscodeLockEnabled"] as? Bool ?? false
                fallback.hidePreviewsInAppSwitcher = fields["hidePreviewsInAppSwitcher"] as? Bool ?? false
                fallback.stripMetadataOnExport = fields["stripMetadataOnExport"] as? Bool ?? false
            }
            self.state = fallback
        }
    }

    func persist() {
        if let encoded = try? JSONEncoder().encode(state) {
            defaults.set(encoded, forKey: Self.storageKey)
        }
    }

    func resetToDefaults() {
        state = GoodnotesSettingsState()
        for key in ["showPageNumber", "toolbarPosition", "undoRedoPosition"] {
            defaults.removeObject(forKey: "nullmini.editor." + key)
        }
    }

    // MARK: - Custom Words (Schreibhilfen -> Eigene Wörter)

    @discardableResult func addCustomWord(_ raw: String) -> Bool {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return false }
        let exists = state.customWords.contains { $0.compare(trimmed, options: [.caseInsensitive, .diacriticInsensitive]) == .orderedSame }
        guard !exists else { return false }
        var updated = state.customWords
        updated.append(trimmed)
        updated.sort { $0.localizedCaseInsensitiveCompare($1) == .orderedAscending }
        state.customWords = updated
        return true
    }

    func removeCustomWord(_ word: String) {
        state.customWords.removeAll { $0 == word }
    }

    func removeCustomWords(at offsets: IndexSet) {
        var updated = state.customWords
        updated.remove(atOffsets: offsets)
        state.customWords = updated
    }

    // MARK: - Custom Template Ordering (Notizbuch-Vorlagen verwalten)

    func orderedTemplates(from templates: [CustomTemplate]) -> [CustomTemplate] {
        guard !state.customTemplateOrder.isEmpty else { return templates }
        let orderIndex = Dictionary(uniqueKeysWithValues: state.customTemplateOrder.enumerated().map { ($1, $0) })
        return templates.enumerated().sorted { lhs, rhs in
            let lRank = orderIndex[lhs.element.id]
            let rRank = orderIndex[rhs.element.id]
            switch (lRank, rRank) {
            case let (l?, r?): return l < r
            case (_?, nil): return true
            case (nil, _?): return false
            case (nil, nil): return lhs.offset < rhs.offset
            }
        }.map(\.element)
    }

    func moveTemplates(fromOffsets source: IndexSet, toOffset destination: Int, current: [CustomTemplate]) {
        var orderedIDs = orderedTemplates(from: current).map(\.id)
        orderedIDs.move(fromOffsets: source, toOffset: destination)
        state.customTemplateOrder = orderedIDs
    }

    func removeTemplateIDFromOrder(_ id: String) {
        state.customTemplateOrder.removeAll { $0 == id }
    }

    // MARK: - Troubleshooting Utilities

    @discardableResult func clearTemporaryCache(in directory: URL = FileManager.default.temporaryDirectory) -> Int {
        let prefixes = ["sync-", "backup-", "export-", "nullmini-tmp-"]
        guard let entries = try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil) else {
            return 0
        }
        var removed = 0
        for url in entries where prefixes.contains(where: { url.lastPathComponent.hasPrefix($0) }) {
            if (try? FileManager.default.removeItem(at: url)) != nil {
                removed += 1
            }
        }
        return removed
    }

    func resetSyncTimestamp() {
        defaults.removeObject(forKey: "nullmini.lastLibrarySync")
        state.lastManualBackupDate = nil
        state.lastAutoBackupDate = nil
    }
}

// MARK: - Shared Goodnotes iPadOS 26 Dark Modal Chrome

enum GoodnotesModalTheme {
    static let background = Theme.surface
    static let card = Theme.card
    static let divider = Theme.divider
    static let backCircle = Color(hex: "#2C2C2E")
    static let doneBlue = Color(hex: "#6BB8F7")
    static let chevron = Color(hex: "#6E6E73")
    static let secondaryText = Color(hex: "#8E8E93")
    static let sectionHeader = Color(hex: "#9A9AA0")
    static let toggleGreen = Color(hex: "#30D158")
    static let destructiveRed = Theme.destructive
    static let cardCornerRadius: CGFloat = 24
    static let rowHeight: CGFloat = 54
}

@MainActor struct GoodnotesModalContainer<Content: View>: View {
    let title: String
    var showBack: Bool = false
    var onBack: (() -> Void)? = nil
    let onDone: () -> Void
    @ViewBuilder let content: () -> Content

    var body: some View {
        VStack(spacing: 0) {
            // Custom Goodnotes iPadOS 26 modal header bar
            ZStack {
                Text(title)
                    .font(.reference(17, .semibold))
                    .foregroundStyle(.white)
                    .lineLimit(1)
                    .padding(.horizontal, 68)

                HStack {
                    if showBack {
                        Button {
                            onBack?()
                        } label: {
                            Image(systemName: "chevron.left")
                                .font(.system(size: 17, weight: .semibold))
                                .foregroundStyle(.white)
                                .frame(width: 44, height: 44)
                                .background(GoodnotesModalTheme.backCircle, in: Circle())
                                .overlay {
                                    Circle().stroke(.white.opacity(0.10), lineWidth: 1)
                                }
                        }
                        .buttonStyle(.solidPlain)
                        .accessibilityLabel("Zurück")
                    }

                    Spacer(minLength: 0)

                    Button(action: onDone) {
                        Image(systemName: "checkmark")
                            .font(.system(size: 18, weight: .semibold))
                            .foregroundStyle(.white)
                            .frame(width: 44, height: 44)
                            .background(GoodnotesModalTheme.doneBlue, in: Circle())
                    }
                    .buttonStyle(.solidPlain)
                    .accessibilityLabel("Fertig")
                }
            }
            .padding(.horizontal, 16)
            .padding(.top, 14)
            .padding(.bottom, 16)

            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    content()
                }
                .padding(.horizontal, 20)
                .padding(.top, 6)
                .padding(.bottom, 32)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(GoodnotesModalTheme.background.ignoresSafeArea())
        .toolbar(.hidden, for: .navigationBar)
        .preferredColorScheme(.dark)
    }
}

@MainActor struct GoodnotesGroupedCard<Content: View>: View {
    @ViewBuilder let content: () -> Content

    var body: some View {
        VStack(spacing: 0) {
            content()
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            GoodnotesModalTheme.card,
            in: RoundedRectangle(cornerRadius: GoodnotesModalTheme.cardCornerRadius, style: .continuous)
        )
        .clipShape(RoundedRectangle(cornerRadius: GoodnotesModalTheme.cardCornerRadius, style: .continuous))
    }
}

@MainActor struct GoodnotesModalSection<Content: View>: View {
    var header: String? = nil
    var footer: String? = nil
    @ViewBuilder let content: () -> Content

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if let header {
                Text(header)
                    .font(.reference(14, .medium))
                    .foregroundStyle(GoodnotesModalTheme.sectionHeader)
                    .padding(.horizontal, 18)
            }

            GoodnotesGroupedCard {
                content()
            }

            if let footer {
                Text(footer)
                    .font(.reference(13, .regular))
                    .foregroundStyle(GoodnotesModalTheme.secondaryText)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, 18)
                    .padding(.top, 2)
            }
        }
    }
}

struct GoodnotesCardDivider: View {
    var body: some View {
        Rectangle()
            .fill(GoodnotesModalTheme.divider)
            .frame(height: 0.5)
            .padding(.leading, 18)
    }
}

struct GoodnotesNavigationRowLabel: View {
    let title: String
    var detail: String? = nil
    var detailColor: Color = GoodnotesModalTheme.secondaryText

    var body: some View {
        HStack(spacing: 10) {
            Text(title)
                .font(.reference(16, .regular))
                .foregroundStyle(.white)
                .lineLimit(1)
            Spacer(minLength: 8)
            if let detail {
                Text(detail)
                    .font(.reference(15, .regular))
                    .foregroundStyle(detailColor)
                    .lineLimit(1)
            }
            Image(systemName: "chevron.right")
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(GoodnotesModalTheme.chevron)
        }
        .padding(.horizontal, 18)
        .frame(minHeight: GoodnotesModalTheme.rowHeight)
        .contentShape(Rectangle())
    }
}

/// Keep planned settings discoverable without suggesting an effect or changing stored values.
struct UnavailableSetting: View {
    let title: String
    init(_ title: String) { self.title = title }
    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(title).font(.reference(16))
            Text("Noch nicht verfügbar").font(.reference(13))
        }
        .foregroundStyle(GoodnotesModalTheme.secondaryText)
        .padding(.horizontal, 18)
        .padding(.vertical, 9)
        .frame(maxWidth: .infinity, minHeight: GoodnotesModalTheme.rowHeight, alignment: .leading)
        .accessibilityElement(children: .combine)
        .disabled(true)
    }
}

struct GoodnotesToggleRow: View {
    let title: String
    @Binding var isOn: Bool
    var disabled: Bool = false

    var body: some View {
        HStack(spacing: 12) {
            Text(title)
                .font(.reference(16, .regular))
                .foregroundStyle(disabled ? GoodnotesModalTheme.secondaryText : .white)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 8)
            Toggle(title, isOn: $isOn)
                .toggleStyle(ReferenceToggleStyle(showsLabel: false))
                .accessibilityLabel(title)
                .disabled(disabled)
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 6)
        .frame(minHeight: GoodnotesModalTheme.rowHeight)
    }
}

struct GoodnotesMenuPickerRow<MenuContent: View>: View {
    let title: String
    let selectionLabel: String
    var disabled: Bool = false
    @ViewBuilder let menuContent: () -> MenuContent

    var body: some View {
        HStack(spacing: 12) {
            Text(title)
                .font(.reference(16, .regular))
                .foregroundStyle(disabled ? GoodnotesModalTheme.secondaryText : .white)
                .lineLimit(1)
            Spacer(minLength: 8)
            Menu {
                menuContent()
            } label: {
                HStack(spacing: 5) {
                    Text(selectionLabel)
                        .font(.reference(15, .regular))
                        .foregroundStyle(GoodnotesModalTheme.secondaryText)
                        .lineLimit(1)
                    Image(systemName: "chevron.up.chevron.down")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(GoodnotesModalTheme.chevron)
                }
                .contentShape(Rectangle())
            }
            .disabled(disabled)
        }
        .padding(.horizontal, 18)
        .frame(minHeight: GoodnotesModalTheme.rowHeight)
    }
}

struct GoodnotesCheckmarkRow: View {
    let title: String
    let selected: Bool
    var disabled: Bool = false
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 12) {
                Text(title)
                    .font(.reference(16, .regular))
                    .foregroundStyle(disabled ? GoodnotesModalTheme.secondaryText : .white)
                    .lineLimit(1)
                Spacer(minLength: 8)
                if selected {
                    Image(systemName: "checkmark")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(GoodnotesModalTheme.doneBlue)
                        .transition(.opacity)
                }
            }
            .animation(LibraryMotion.animation(LibraryMotion.cross), value: selected)
            .padding(.horizontal, 18)
            .frame(minHeight: GoodnotesModalTheme.rowHeight)
            .contentShape(Rectangle())
        }
        .buttonStyle(.solidPlain)
        .disabled(disabled)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

struct GoodnotesValueRow: View {
    let title: String
    let value: String

    var body: some View {
        HStack(spacing: 12) {
            Text(title)
                .font(.reference(16, .regular))
                .foregroundStyle(.white)
                .lineLimit(1)
            Spacer(minLength: 8)
            Text(value)
                .font(.reference(15, .regular))
                .foregroundStyle(GoodnotesModalTheme.secondaryText)
                .lineLimit(1)
        }
        .padding(.horizontal, 18)
        .frame(minHeight: GoodnotesModalTheme.rowHeight)
    }
}

struct GoodnotesTextFieldRow: View {
    let title: String
    let placeholder: String
    @Binding var text: String
    var secure: Bool = false
    var keyboard: UIKeyboardType = .default
    var disabled: Bool = false

    var body: some View {
        HStack(spacing: 12) {
            Text(title)
                .font(.reference(16, .regular))
                .foregroundStyle(disabled ? GoodnotesModalTheme.secondaryText : .white)
                .lineLimit(1)
            Spacer(minLength: 8)
            Group {
                if secure {
                    SecureField(placeholder, text: $text)
                } else {
                    TextField(placeholder, text: $text)
                        .keyboardType(keyboard)
                }
            }
            .font(.reference(15, .regular))
            .foregroundStyle(disabled ? GoodnotesModalTheme.secondaryText : .white)
            .multilineTextAlignment(.trailing)
            .textInputAutocapitalization(.never)
            .autocorrectionDisabled()
            .disabled(disabled)
        }
        .padding(.horizontal, 18)
        .frame(minHeight: GoodnotesModalTheme.rowHeight)
    }
}

struct GoodnotesActionRow: View {
    let title: String
    var destructive: Bool = false
    var isLoading: Bool = false
    var disabled: Bool = false
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 10) {
                if isLoading {
                    ProgressView()
                        .controlSize(.small)
                        .tint(.white)
                }
                Text(title)
                    .font(.reference(16, .regular))
                    .foregroundStyle(
                        disabled
                            ? GoodnotesModalTheme.secondaryText
                            : (destructive ? GoodnotesModalTheme.destructiveRed : GoodnotesModalTheme.doneBlue)
                    )
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 18)
            .frame(minHeight: GoodnotesModalTheme.rowHeight)
            .contentShape(Rectangle())
        }
        .buttonStyle(.solidPlain)
        .disabled(disabled)
    }
}

// MARK: - Goodnotes Settings Sheet

@MainActor struct GoodnotesSettingsSheet: View {
    @Environment(\.dismiss) private var dismiss
    @ObservedObject var settings: GoodnotesSettingsStore
    var store: LibraryStore? = nil
    @StateObject private var connection = ServerConnectionModel()

    init(settings: GoodnotesSettingsStore = .shared, store: LibraryStore? = nil) {
        self.settings = settings
        self.store = store
    }

    var body: some View {
        NavigationStack {
            GoodnotesModalContainer(title: "Einstellungen", showBack: false, onDone: { dismiss() }) {
                // Card 0: where the iPad finds the server (Tailscale). First, so it is easy to find.
                GoodnotesGroupedCard {
                    NavigationLink {
                        ServerConnectionSettingsView(showBack: true, onDismissSheet: { dismiss() })
                    } label: {
                        HStack(spacing: 10) {
                            Text("Server & Tailscale").font(.reference(16)).foregroundStyle(.white).lineLimit(1)
                            Spacer(minLength: 8)
                            CompanionStatusDot(tone: connection.status.tone, size: 8)
                            Text(connection.status.short).font(.reference(15))
                                .foregroundStyle(connection.status.tone == .bad ? CompanionStyle.bad : GoodnotesModalTheme.secondaryText).lineLimit(1)
                            Image(systemName: "chevron.right").font(.system(size: 13, weight: .semibold)).foregroundStyle(GoodnotesModalTheme.chevron)
                        }
                        .padding(.horizontal, 18)
                        .frame(minHeight: GoodnotesModalTheme.rowHeight)
                        .contentShape(Rectangle())
                        .accessibilityElement(children: .combine)
                    }
                    .buttonStyle(.solidPlain)
                }
                // Re-check each time Settings shows again (e.g. after fixing the address on the next screen).
                .onAppear { Task { await connection.check() } }

                // Card 1: Dokumentbearbeitung, Datenschutz des Dokuments, Stylus- & Handballenerkennung
                GoodnotesGroupedCard {
                    settingsLink(.documentEditing)
                    GoodnotesCardDivider()
                    settingsLink(.documentPrivacy)
                    GoodnotesCardDivider()
                    settingsLink(.stylusAndPalmRejection)
                }

                // Card 2: Sprache, Handschrifterkennung, Schreibhilfen
                GoodnotesGroupedCard {
                    settingsLink(.language)
                    GoodnotesCardDivider()
                    settingsLink(.handwritingRecognition)
                    GoodnotesCardDivider()
                    settingsLink(.writingAids)
                }

                // Card 3: Benachrichtigungseinstellungen, Feedback und Umfragen, Problembehebung
                GoodnotesGroupedCard {
                    settingsLink(.notifications)
                    GoodnotesCardDivider()
                    NavigationLink {
                        FeedbackSurveysSettingsView(onDismissSheet: { dismiss() })
                    } label: {
                        GoodnotesNavigationRowLabel(title: "Feedback und Umfragen")
                    }
                    .buttonStyle(.solidPlain)
                    GoodnotesCardDivider()
                    settingsLink(.troubleshooting)
                }
            }
            .navigationDestination(for: GoodnotesSettingsSection.self) { section in
                destinationView(for: section)
            }
        }
        .presentationDetents([.large])
        .presentationBackground(GoodnotesModalTheme.background)
    }

    private func settingsLink(_ section: GoodnotesSettingsSection) -> some View {
        NavigationLink(value: section) {
            GoodnotesNavigationRowLabel(title: section.rawValue)
        }
        .buttonStyle(.solidPlain)
    }

    @ViewBuilder private func destinationView(for section: GoodnotesSettingsSection) -> some View {
        switch section {
        case .documentEditing:
            DocumentEditingSettingsView(settings: settings, onDismissSheet: { dismiss() })
        case .documentPrivacy:
            DocumentPrivacySettingsView(settings: settings, onDismissSheet: { dismiss() })
        case .stylusAndPalmRejection:
            StylusPalmRejectionSettingsView(settings: settings, onDismissSheet: { dismiss() })
        case .language:
            LanguageSettingsView(settings: settings, onDismissSheet: { dismiss() })
        case .handwritingRecognition:
            HandwritingRecognitionSettingsView(settings: settings, onDismissSheet: { dismiss() })
        case .writingAids:
            WritingAidsSettingsView(settings: settings, onDismissSheet: { dismiss() })
        case .notifications:
            NotificationSettingsView(settings: settings, onDismissSheet: { dismiss() })
        case .troubleshooting:
            TroubleshootingSettingsView(settings: settings, store: store, onDismissSheet: { dismiss() })
        }
    }
}

// MARK: - 1. Dokumentbearbeitung

@MainActor struct DocumentEditingSettingsView: View {
    @Environment(\.dismiss) private var dismiss
    @ObservedObject var settings: GoodnotesSettingsStore
    @AppStorage("nullmini.editor.showLayers") private var showLayers = true
    @AppStorage("nullmini.editor.showPageNumber") private var showPageNumber = true
    @AppStorage("nullmini.editor.toolbarPosition") private var toolbarPositionRaw = EditorToolbarPosition.top.rawValue
    @AppStorage("nullmini.editor.undoRedoPosition") private var undoRedoPositionRaw = EditorUndoRedoPosition.leading.rawValue
    @State private var customizingToolbar = false
    @State private var toolSettings = ToolSettingsStore.load()
    var onDismissSheet: (() -> Void)? = nil

    private var toolbarPosition: EditorToolbarPosition {
        EditorToolbarPosition(rawValue: toolbarPositionRaw) ?? .top
    }

    private var undoRedoPosition: EditorUndoRedoPosition {
        EditorUndoRedoPosition(rawValue: undoRedoPositionRaw) ?? .leading
    }

    var body: some View {
        GoodnotesModalContainer(
            title: "Dokumentbearbeitung",
            showBack: true,
            onBack: { dismiss() },
            onDone: { (onDismissSheet ?? { dismiss() })() }
        ) {
            GoodnotesModalSection(
                header: "Dokumentbearbeitung",
                footer: "Wenn „Ziehen, um Seite hinzuzufügen“ aktiviert ist, wird am Ende eines Dokuments durch Weiterziehen automatisch eine neue Seite erstellt."
            ) {
                GoodnotesToggleRow(title: "Automatische Bildschirmsperre", isOn: $settings.state.autoLockEnabled)
                GoodnotesCardDivider()
                GoodnotesToggleRow(title: "Statusleiste", isOn: $settings.state.statusBarVisible)
                GoodnotesCardDivider()
                GoodnotesToggleRow(title: "Ziehen, um Seite hinzuzufügen", isOn: $settings.state.pullToAddPage)
                GoodnotesCardDivider()
                GoodnotesToggleRow(title: "Seitenzahl anzeigen", isOn: $showPageNumber)
                GoodnotesCardDivider()
                GoodnotesToggleRow(title: "Ebenen anzeigen", isOn: $showLayers)
                GoodnotesCardDivider()
                GoodnotesMenuPickerRow(
                    title: "Scrollrichtung",
                    selectionLabel: settings.state.scrollingDirection.rawValue
                ) {
                    ForEach(DocumentScrollDirection.allCases) { direction in
                        Button {
                            settings.state.scrollingDirection = direction
                        } label: {
                            if settings.state.scrollingDirection == direction {
                                Label(direction.rawValue, systemImage: "checkmark")
                            } else {
                                Text(direction.rawValue)
                            }
                        }
                    }
                }
                GoodnotesCardDivider()
                UnavailableSetting("Strich-Vorschau bei schwebender Maus anzeigen")
                GoodnotesCardDivider()
                UnavailableSetting("Dokumente als neue Tabs öffnen")
            }

            GoodnotesModalSection(header: "Werkzeugleiste") {
                Button {
                    toolSettings = ToolSettingsStore.load()
                    customizingToolbar = true
                } label: {
                    GoodnotesNavigationRowLabel(title: "Werkzeugleiste anpassen")
                }
                .buttonStyle(.solidPlain)
                GoodnotesCardDivider()
                GoodnotesMenuPickerRow(
                    title: "Werkzeugposition",
                    selectionLabel: toolbarPosition.rawValue
                ) {
                    ForEach(EditorToolbarPosition.allCases, id: \.self) { pos in
                        Button {
                            toolbarPositionRaw = pos.rawValue
                        } label: {
                            if toolbarPosition == pos {
                                Label(pos.rawValue, systemImage: "checkmark")
                            } else {
                                Text(pos.rawValue)
                            }
                        }
                    }
                }
                GoodnotesCardDivider()
                GoodnotesMenuPickerRow(
                    title: "Position widerrufen und wiederholen",
                    selectionLabel: undoRedoPosition.rawValue
                ) {
                    ForEach(EditorUndoRedoPosition.allCases, id: \.self) { pos in
                        Button {
                            undoRedoPositionRaw = pos.rawValue
                        } label: {
                            if undoRedoPosition == pos {
                                Label(pos.rawValue, systemImage: "checkmark")
                            } else {
                                Text(pos.rawValue)
                            }
                        }
                    }
                }
            }
        }
        .sheet(isPresented: $customizingToolbar) {
            ToolbarCustomizationView(settings: $toolSettings)
        }
        .onChange(of: toolSettings) { _, updated in
            ToolSettingsStore.save(updated)
        }
    }
}

// MARK: - 2. Datenschutz des Dokuments

@MainActor struct DocumentPrivacySettingsView: View {
    @State private var unavailable = false
    @Environment(\.dismiss) private var dismiss
    @ObservedObject var settings: GoodnotesSettingsStore
    var onDismissSheet: (() -> Void)? = nil

    var body: some View {
        GoodnotesModalContainer(
            title: "Datenschutz des Dokuments",
            showBack: true,
            onBack: { dismiss() },
            onDone: { (onDismissSheet ?? { dismiss() })() }
        ) {
            GoodnotesModalSection(
                header: "Zugriffsschutz",
                footer: "Schützt die gesamte Bibliothek in jedem Fenster. Im Hintergrund wird immer gesperrt und die Vorschau ausgeblendet. Dateien in der Dateien-App, Exporte und Backups bleiben separat zugänglich."
            ) {
                GoodnotesToggleRow(title: "Dokumente mit Code/Face ID schützen", isOn: Binding(
                    get: { settings.state.documentPasscodeLockEnabled },
                    set: { enabled in
                        guard !enabled || DocumentAccess.canAuthenticate else { unavailable = true; return }
                        settings.state.documentPasscodeLockEnabled = enabled
                    }
                ))
                GoodnotesCardDivider()
                GoodnotesMenuPickerRow(title: "Erneut entsperren", selectionLabel: settings.state.relockPolicy.title) {
                    ForEach(DocumentRelockPolicy.allCases, id: \.self) { policy in
                        Button { settings.state.documentRelockPolicy = policy } label: {
                            if policy == settings.state.relockPolicy {
                                Label(policy.title, systemImage: "checkmark")
                            } else {
                                Text(policy.title)
                            }
                        }
                    }
                }
                GoodnotesCardDivider()
                GoodnotesToggleRow(title: "Vorschau im App-Umschalter ausblenden", isOn: Binding(
                    get: { settings.state.concealPreviews },
                    set: { settings.state.hidePreviewsInAppSwitcher = $0 }
                ))
                .disabled(settings.state.documentPasscodeLockEnabled)
            }

            GoodnotesModalSection(
                header: "Export & Teilen",
                footer: "PDFs ohne Dokumentinformationen und Lesezeichen, Bilder ohne Quelldaten. Dateinamen und Seiteninhalte bleiben sichtbar. Notizbuch- und Originalfreigaben sind dann gesperrt. Backups und Sync bleiben vollständig."
            ) {
                GoodnotesToggleRow(title: "Metadaten beim Export entfernen", isOn: $settings.state.stripMetadataOnExport)
            }
        }
        .alert("Schutz nicht verfügbar", isPresented: $unavailable) {
            Button("OK") {}
        } message: { Text(DocumentAccess.unavailableMessage) }
    }
}

// MARK: - 3. Stylus- & Handballenerkennung

@MainActor struct StylusPalmRejectionSettingsView: View {
    private func actionPicker(_ title: String, _ selection: Binding<CanvasFingerAction>) -> some View {
        GoodnotesMenuPickerRow(title: title, selectionLabel: selection.wrappedValue.rawValue) {
            ForEach(CanvasFingerAction.allCases, id: \.self) { action in
                Button { selection.wrappedValue = action } label: {
                    if selection.wrappedValue == action {
                        Label(action.rawValue, systemImage: "checkmark")
                    } else { Text(action.rawValue) }
                }
            }
        }
    }

    @Environment(\.dismiss) private var dismiss
    @ObservedObject var settings: GoodnotesSettingsStore
    var onDismissSheet: (() -> Void)? = nil

    var body: some View {
        GoodnotesModalContainer(
            title: "Stylus- & Handballenerkennung",
            showBack: true,
            onBack: { dismiss() },
            onDone: { (onDismissSheet ?? { dismiss() })() }
        ) {
            GoodnotesModalSection(header: "Schreibhaltung") {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 135), spacing: 10)], spacing: 10) {
                    ForEach(WritingPosture.allCases) { posture in
                        let selected = settings.state.writingPosture == posture
                        Button {
                            settings.state.writingPosture = posture
                        } label: {
                            VStack(spacing: 6) {
                                Image(systemName: posture.symbol)
                                    .font(.system(size: 22))
                                    .foregroundStyle(selected ? GoodnotesModalTheme.doneBlue : .white)
                                Text(posture.rawValue)
                                    .font(.system(size: 13, weight: selected ? .semibold : .regular))
                                    .foregroundStyle(.white)
                                    .lineLimit(1)
                            }
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 12)
                            .background(
                                selected ? GoodnotesModalTheme.doneBlue.opacity(0.22) : Theme.surface,
                                in: RoundedRectangle(cornerRadius: 14, style: .continuous)
                            )
                            .overlay {
                                RoundedRectangle(cornerRadius: 14, style: .continuous)
                                    .stroke(selected ? GoodnotesModalTheme.doneBlue : GoodnotesModalTheme.divider, lineWidth: selected ? 1.5 : 0.75)
                            }
                        }
                        .buttonStyle(.solidPlain)
                        .accessibilityAddTraits(selected ? .isSelected : [])
                    }
                }
                .padding(14)
            }

            GoodnotesModalSection(header: "Handballenerkennung") {
                GoodnotesMenuPickerRow(
                    title: "Empfindlichkeit",
                    selectionLabel: settings.state.palmRejectionSensitivity.rawValue
                ) {
                    ForEach(PalmRejectionSensitivity.allCases) { level in
                        Button {
                            settings.state.palmRejectionSensitivity = level
                        } label: {
                            if settings.state.palmRejectionSensitivity == level {
                                Label(level.rawValue, systemImage: "checkmark")
                            } else {
                                Text(level.rawValue)
                            }
                        }
                    }
                }
                GoodnotesCardDivider()
                GoodnotesToggleRow(title: "Mit einem Finger scrollen", isOn: $settings.state.singleFingerPanning)
            }

            GoodnotesModalSection(header: "Fingergesten", footer: "Beim Schreiben mit dem Finger oder einem passiven Stift hat die Eingabe Vorrang. In PDFs bleibt langes Drücken für die Textauswahl reserviert.") {
                actionPicker("Doppeltippen", $settings.state.doubleTapAction)
                GoodnotesCardDivider()
                actionPicker("Lange drücken", $settings.state.longPressAction)
                GoodnotesCardDivider()
                GoodnotesActionRow(title: "Fingergesten zurücksetzen") { settings.state.resetFingerActions() }
            }

            GoodnotesModalSection(header: "Apple Pencil") {
                GoodnotesMenuPickerRow(
                    title: "Doppeltippen",
                    selectionLabel: settings.state.pencilDoubleTapAction.rawValue
                ) {
                    ForEach(PencilGestureAction.allCases) { action in
                        Button {
                            settings.state.pencilDoubleTapAction = action
                        } label: {
                            if settings.state.pencilDoubleTapAction == action {
                                Label(action.rawValue, systemImage: "checkmark")
                            } else {
                                Text(action.rawValue)
                            }
                        }
                    }
                }
                GoodnotesCardDivider()
                GoodnotesMenuPickerRow(
                    title: "Drücken (Apple Pencil Pro)",
                    selectionLabel: settings.state.pencilSqueezeAction.rawValue
                ) {
                    ForEach(PencilGestureAction.allCases) { action in
                        Button {
                            settings.state.pencilSqueezeAction = action
                        } label: {
                            if settings.state.pencilSqueezeAction == action {
                                Label(action.rawValue, systemImage: "checkmark")
                            } else {
                                Text(action.rawValue)
                            }
                        }
                    }
                }
            }
        }
    }
}

// MARK: - 4. Sprache

@MainActor struct LanguageSettingsView: View {
    @Environment(\.dismiss) private var dismiss
    @ObservedObject var settings: GoodnotesSettingsStore
    var onDismissSheet: (() -> Void)? = nil

    var body: some View {
        GoodnotesModalContainer(
            title: "Sprache",
            showBack: true,
            onBack: { dismiss() },
            onDone: { (onDismissSheet ?? { dismiss() })() }
        ) {
            GoodnotesModalSection(header: "Sprache der Handschrifterkennung · Noch nicht verfügbar") {
                ForEach(Array(GoodnotesSettingsStore.supportedHandwritingLanguages.enumerated()), id: \.element.code) { index, item in
                    if index > 0 { GoodnotesCardDivider() }
                    GoodnotesCheckmarkRow(
                        title: item.label,
                        selected: settings.state.handwritingLanguage == item.code, disabled: true
                    ) {
                        settings.state.handwritingLanguage = item.code
                    }
                }
            }

            GoodnotesModalSection(header: "KI-Antwortsprache · Noch nicht verfügbar") {
                ForEach(Array(GoodnotesSettingsStore.supportedAILanguages.enumerated()), id: \.element.code) { index, item in
                    if index > 0 { GoodnotesCardDivider() }
                    GoodnotesCheckmarkRow(
                        title: item.label,
                        selected: settings.state.aiResponseLanguage == item.code, disabled: true
                    ) {
                        settings.state.aiResponseLanguage = item.code
                    }
                }
            }
        }
    }
}

// MARK: - 5. Handschrifterkennung

@MainActor struct HandwritingRecognitionSettingsView: View {
    @Environment(\.dismiss) private var dismiss
    @ObservedObject var settings: GoodnotesSettingsStore
    var onDismissSheet: (() -> Void)? = nil

    var body: some View {
        GoodnotesModalContainer(
            title: "Handschrifterkennung",
            showBack: true,
            onBack: { dismiss() },
            onDone: { (onDismissSheet ?? { dismiss() })() }
        ) {
            GoodnotesModalSection(
                footer: "Die Einstellungen für Indexierung und automatische Mathematikerkennung sind in Vorbereitung."
            ) {
                UnavailableSetting("PDF und handschriftliche Notizen indexieren")
                GoodnotesCardDivider()
                UnavailableSetting("Mathematik automatisch erkennen")
            }

            GoodnotesModalSection(
                footer: "Es werden keine Schriftproben beigetragen."
            ) {
                UnavailableSetting("Handschrift beitragen")
            }
        }
    }
}

// MARK: - 6. Schreibhilfen

@MainActor struct WritingAidsSettingsView: View {
    @Environment(\.dismiss) private var dismiss
    @ObservedObject var settings: GoodnotesSettingsStore
    var onDismissSheet: (() -> Void)? = nil

    var body: some View {
        GoodnotesModalContainer(
            title: "Schreibhilfen",
            showBack: true,
            onBack: { dismiss() },
            onDone: { (onDismissSheet ?? { dismiss() })() }
        ) {
            GoodnotesModalSection(
                footer: "Die Wortliste wird lokal gespeichert. Die Rechtschreibprüfung ist noch nicht verfügbar."
            ) {
                UnavailableSetting("Rechtschreibprüfung für neue Dokumente aktivieren")
            }

            GoodnotesModalSection(header: "Wörterbuch") {
                NavigationLink {
                    CustomWordsManagerView(settings: settings, onDismissSheet: onDismissSheet)
                } label: {
                    GoodnotesNavigationRowLabel(
                        title: "Eigene Wörter",
                        detail: "\(settings.state.customWords.count)"
                    )
                }
                .buttonStyle(.solidPlain)
            }
        }
    }
}

@MainActor struct CustomWordsManagerView: View {
    @Environment(\.dismiss) private var dismiss
    @ObservedObject var settings: GoodnotesSettingsStore
    var onDismissSheet: (() -> Void)? = nil
    @State private var newWord = ""

    var body: some View {
        GoodnotesModalContainer(
            title: "Eigene Wörter",
            showBack: true,
            onBack: { dismiss() },
            onDone: { (onDismissSheet ?? { dismiss() })() }
        ) {
            GoodnotesModalSection(header: "Wort hinzufügen") {
                HStack(spacing: 10) {
                    TextField("Fachbegriff oder Name", text: $newWord)
                        .font(.reference(16))
                        .foregroundStyle(.white)
                        .autocorrectionDisabled()
                    Button("Hinzufügen") {
                        if settings.addCustomWord(newWord) {
                            newWord = ""
                        }
                    }
                    .font(.reference(15, .semibold))
                    .foregroundStyle(
                        newWord.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                            ? GoodnotesModalTheme.secondaryText
                            : GoodnotesModalTheme.doneBlue
                    )
                    .disabled(newWord.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    .buttonStyle(.solidPlain)
                }
                .padding(.horizontal, 18)
                .frame(minHeight: GoodnotesModalTheme.rowHeight)
            }

            GoodnotesModalSection(header: "Gespeicherte Wörter (\(settings.state.customWords.count))") {
                if settings.state.customWords.isEmpty {
                    Text("Noch keine eigenen Wörter hinterlegt.")
                        .font(.reference(15))
                        .foregroundStyle(GoodnotesModalTheme.secondaryText)
                        .padding(.horizontal, 18)
                        .frame(minHeight: GoodnotesModalTheme.rowHeight, alignment: .leading)
                } else {
                    ForEach(Array(settings.state.customWords.enumerated()), id: \.element) { index, word in
                        if index > 0 { GoodnotesCardDivider() }
                        HStack(spacing: 12) {
                            Text(word)
                                .font(.reference(16))
                                .foregroundStyle(.white)
                            Spacer(minLength: 8)
                            Button {
                                settings.removeCustomWord(word)
                            } label: {
                                Image(systemName: "minus.circle.fill")
                                    .font(.system(size: 18))
                                    .foregroundStyle(GoodnotesModalTheme.destructiveRed)
                            }
                            .buttonStyle(.solidPlain)
                            .accessibilityLabel("\(word) entfernen")
                        }
                        .padding(.horizontal, 18)
                        .frame(minHeight: GoodnotesModalTheme.rowHeight)
                        .transition(.opacity)
                    }
                }
            }
        }
        .animation(LibraryMotion.animation(LibraryMotion.reflow), value: settings.state.customWords)
    }
}

// MARK: - 7. Benachrichtigungseinstellungen

@MainActor struct NotificationSettingsView: View {
    @Environment(\.dismiss) private var dismiss
    @ObservedObject var settings: GoodnotesSettingsStore
    var onDismissSheet: (() -> Void)? = nil

    var body: some View {
        GoodnotesModalContainer(
            title: "Benachrichtigungseinstellungen",
            showBack: true,
            onBack: { dismiss() },
            onDone: { (onDismissSheet ?? { dismiss() })() }
        ) {
            GoodnotesModalSection {
                UnavailableSetting("Benachrichtigungen erlauben")
            }

            GoodnotesModalSection(header: "Kategorien") {
                UnavailableSetting("Änderungen an geteilten Dokumenten")
                GoodnotesCardDivider()
                UnavailableSetting("Backup- und Sync-Hinweise")
                GoodnotesCardDivider()
                UnavailableSetting("Lernset-Erinnerungen")
            }
        }
    }
}

// MARK: - Feedback und Umfragen

@MainActor struct FeedbackSurveysSettingsView: View {
    @Environment(\.dismiss) private var dismiss
    var onDismissSheet: (() -> Void)? = nil


    var body: some View {
        GoodnotesModalContainer(
            title: "Feedback und Umfragen",
            showBack: true,
            onBack: { dismiss() },
            onDone: { (onDismissSheet ?? { dismiss() })() }
        ) {
            GoodnotesModalSection(
                footer: "Die Teilnahme an Umfragen ist noch nicht verfügbar."
            ) {
                UnavailableSetting("An Produktumfragen teilnehmen")
            }
        }
    }
}

// MARK: - 8. Problembehebung

@MainActor struct TroubleshootingSettingsView: View {
    @Environment(\.dismiss) private var dismiss
    @ObservedObject var settings: GoodnotesSettingsStore
    var store: LibraryStore? = nil
    var onDismissSheet: (() -> Void)? = nil

    @State private var statusMessage: String?
    @State private var confirmingReset = false

    private var notebookCount: Int {
        store?.items.filter { !$0.folder && $0.trashed != true }.count ?? 0
    }

    private var folderCount: Int {
        store?.items.filter { $0.folder && $0.trashed != true }.count ?? 0
    }

    var body: some View {
        GoodnotesModalContainer(
            title: "Problembehebung",
            showBack: true,
            onBack: { dismiss() },
            onDone: { (onDismissSheet ?? { dismiss() })() }
        ) {
            GoodnotesModalSection(header: "Diagnose") {
                GoodnotesValueRow(title: "Notizbücher", value: "\(notebookCount)")
                GoodnotesCardDivider()
                GoodnotesValueRow(title: "Ordner", value: "\(folderCount)")
                GoodnotesCardDivider()
                GoodnotesValueRow(title: "Eigene Vorlagen", value: "\(CustomTemplateStore.shared.templates.count)")
                GoodnotesCardDivider()
                GoodnotesValueRow(title: "Server", value: AgentSettings.load().host)
            }

            GoodnotesModalSection(header: "Wartung") {
                GoodnotesActionRow(title: "Temporären Cache leeren") {
                    let count = settings.clearTemporaryCache()
                    statusMessage = count == 0
                        ? "Temporärer Cache ist bereits leer."
                        : "\(count) temporäre Cache-Datei(en) entfernt."
                }
                GoodnotesCardDivider()
                GoodnotesActionRow(title: "Sync-Status zurücksetzen") {
                    settings.resetSyncTimestamp()
                    statusMessage = "Sync- & Backup-Zeitstempel wurden zurückgesetzt."
                }
                GoodnotesCardDivider()
                GoodnotesActionRow(title: "Alle Einstellungen zurücksetzen", destructive: true) {
                    confirmingReset = true
                }
            }

            if let statusMessage {
                GoodnotesModalSection(header: "Status") {
                    Text(statusMessage)
                        .font(.reference(14))
                        .foregroundStyle(GoodnotesModalTheme.secondaryText)
                        .padding(.horizontal, 18)
                        .padding(.vertical, 14)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
        }
        .animation(LibraryMotion.animation(LibraryMotion.expand), value: statusMessage)
        .confirmationDialog("Einstellungen zurücksetzen?", isPresented: $confirmingReset, titleVisibility: .visible) {
            Button("Zurücksetzen", role: .destructive) {
                settings.resetToDefaults()
                statusMessage = "Alle Einstellungen wurden auf Standardwerte zurückgesetzt."
            }
            Button("Abbrechen", role: .cancel) {}
        } message: {
            Text("Alle Goodnotes-Einstellungen, Wörterbuch-Einträge und Backup-Optionen werden auf die Werkseinstellungen zurückgesetzt.")
        }
    }
}

// MARK: - Über NullMini Sheet

@MainActor struct AboutNullMiniView: View {
    @Environment(\.dismiss) private var dismiss
    var store: LibraryStore? = nil

    private var appVersion: String {
        let short = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "0.5.0"
        let build = Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "15"
        return "\(short) (\(build))"
    }

    var body: some View {
        NavigationStack {
            GoodnotesModalContainer(title: "Über", showBack: false, onDone: { dismiss() }) {
                GoodnotesGroupedCard {
                    HStack(spacing: 14) {
                        Text("NM")
                            .font(.reference(18, .semibold))
                            .foregroundStyle(.white)
                            .frame(width: 48, height: 48)
                            .background(Color(hex: "#B85D3B"), in: Circle())
                        VStack(alignment: .leading, spacing: 3) {
                            Text("NullMini")
                                .font(.reference(17, .semibold))
                                .foregroundStyle(.white)
                            Text("Version \(appVersion)")
                                .font(.reference(14))
                                .foregroundStyle(GoodnotesModalTheme.secondaryText)
                        }
                        Spacer(minLength: 0)
                    }
                    .padding(.horizontal, 18)
                    .padding(.vertical, 16)
                }

                GoodnotesModalSection(header: "Gerätetest") { DeviceRunView() }
                GoodnotesModalSection(header: "App-Updates") { BuildCheckView() }
                GoodnotesModalSection(
                    header: "System & Diagnose",
                    footer: "NullMini speichert Notizbücher lokal im .nullmini-Format und unterstützt Zwei-Wege-Synchronisation mit deinem eigenen Server."
                ) {
                    GoodnotesValueRow(title: "Gerät", value: UIDevice.current.model)
                    GoodnotesCardDivider()
                    GoodnotesValueRow(title: "Systemversion", value: "\(UIDevice.current.systemName) \(UIDevice.current.systemVersion)")
                    if let store {
                        GoodnotesCardDivider()
                        GoodnotesValueRow(title: "Dokumente", value: "\(store.items.filter { !$0.folder && $0.trashed != true }.count)")
                        GoodnotesCardDivider()
                        GoodnotesValueRow(title: "Ordner", value: "\(store.items.filter { $0.folder && $0.trashed != true }.count)")
                    }
                    GoodnotesCardDivider()
                    GoodnotesValueRow(title: "Eigene Vorlagen", value: "\(CustomTemplateStore.shared.templates.count)")
                }
            }
        }
        .presentationDetents([.medium, .large])
        .presentationBackground(GoodnotesModalTheme.background)
    }
}
