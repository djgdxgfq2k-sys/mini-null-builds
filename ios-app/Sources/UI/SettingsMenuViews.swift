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
    var scrollingDirection: DocumentScrollDirection = .vertical
    var openDocumentsAsTabs: Bool = true

    // 2. Datenschutz des Dokuments
    var documentPasscodeLockEnabled: Bool = false
    var hidePreviewsInAppSwitcher: Bool = false
    var stripMetadataOnExport: Bool = false

    // 3. Stylus- & Handballenerkennung
    var writingPosture: WritingPosture = .rightBottom
    var palmRejectionSensitivity: PalmRejectionSensitivity = .medium
    var pencilDoubleTapAction: PencilGestureAction = .switchToEraser
    var pencilSqueezeAction: PencilGestureAction = .showToolPalette
    var singleFingerPanning: Bool = true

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
        if let data = defaults.data(forKey: Self.storageKey),
           let decoded = try? JSONDecoder().decode(GoodnotesSettingsState.self, from: data) {
            self.state = decoded
        } else {
            self.state = GoodnotesSettingsState()
        }
    }

    func persist() {
        if let encoded = try? JSONEncoder().encode(state) {
            defaults.set(encoded, forKey: Self.storageKey)
        }
    }

    func resetToDefaults() {
        state = GoodnotesSettingsState()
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

// MARK: - Goodnotes Settings Sheet

@MainActor struct GoodnotesSettingsSheet: View {
    @Environment(\.dismiss) private var dismiss
    @ObservedObject var settings: GoodnotesSettingsStore
    var store: LibraryStore? = nil

    init(settings: GoodnotesSettingsStore = .shared, store: LibraryStore? = nil) {
        self.settings = settings
        self.store = store
    }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    ForEach(GoodnotesSettingsSection.allCases) { section in
                        NavigationLink(value: section) {
                            HStack(spacing: 12) {
                                Image(systemName: section.symbol)
                                    .font(.system(size: 16, weight: .medium))
                                    .foregroundStyle(Theme.accent)
                                    .frame(width: 26)
                                Text(section.rawValue)
                                    .font(.system(size: 15))
                                    .foregroundStyle(.white)
                            }
                            .padding(.vertical, 3)
                        }
                        .listRowBackground(Theme.pill)
                    }
                }
            }
            .listStyle(.insetGrouped)
            .goodnotesSheet()
            .navigationTitle("Einstellungen")
            .navigationBarTitleDisplayMode(.inline)
            .navigationDestination(for: GoodnotesSettingsSection.self) { section in
                destinationView(for: section)
            }
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Fertig") { dismiss() }
                }
            }
        }
        .presentationDetents([.large])
    }

    @ViewBuilder private func destinationView(for section: GoodnotesSettingsSection) -> some View {
        switch section {
        case .documentEditing:
            DocumentEditingSettingsView(settings: settings)
        case .documentPrivacy:
            DocumentPrivacySettingsView(settings: settings)
        case .stylusAndPalmRejection:
            StylusPalmRejectionSettingsView(settings: settings)
        case .language:
            LanguageSettingsView(settings: settings)
        case .handwritingRecognition:
            HandwritingRecognitionSettingsView(settings: settings)
        case .writingAids:
            WritingAidsSettingsView(settings: settings)
        case .notifications:
            NotificationSettingsView(settings: settings)
        case .troubleshooting:
            TroubleshootingSettingsView(settings: settings, store: store)
        }
    }
}

// MARK: - 1. Dokumentbearbeitung

@MainActor struct DocumentEditingSettingsView: View {
    @Environment(\.dismiss) private var dismiss
    @ObservedObject var settings: GoodnotesSettingsStore

    var body: some View {
        Form {
            Section {
                Toggle("Automatische Bildschirmsperre", isOn: $settings.state.autoLockEnabled)
                    .listRowBackground(Theme.pill)
                Toggle("Statusleiste", isOn: $settings.state.statusBarVisible)
                    .listRowBackground(Theme.pill)
                Toggle("Ziehen, um Seite hinzuzufügen", isOn: $settings.state.pullToAddPage)
                    .listRowBackground(Theme.pill)
                Toggle("Dokumente als neue Tabs öffnen", isOn: $settings.state.openDocumentsAsTabs)
                    .listRowBackground(Theme.pill)
            } footer: {
                Text("Wenn „Ziehen, um Seite hinzuzufügen“ aktiviert ist, wird am Ende eines Dokuments durch Weiterziehen automatisch eine neue Seite erstellt.")
                    .foregroundStyle(Theme.secondary)
            }

            Section("Scrollrichtung") {
                Picker("Scrollrichtung", selection: $settings.state.scrollingDirection) {
                    ForEach(DocumentScrollDirection.allCases) { direction in
                        Text(direction.rawValue).tag(direction)
                    }
                }
                .pickerStyle(.inline)
                .labelsHidden()
                .listRowBackground(Theme.pill)
            }
        }
        .goodnotesSheet()
        .navigationTitle("Dokumentbearbeitung")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                Button("Fertig") { dismiss() }
            }
        }
    }
}

// MARK: - 2. Datenschutz des Dokuments

@MainActor struct DocumentPrivacySettingsView: View {
    @Environment(\.dismiss) private var dismiss
    @ObservedObject var settings: GoodnotesSettingsStore

    var body: some View {
        Form {
            Section("Zugriffsschutz") {
                Toggle("Dokumente mit Code/Face ID schützen", isOn: $settings.state.documentPasscodeLockEnabled)
                    .listRowBackground(Theme.pill)
                Toggle("Vorschau im App-Umschalter ausblenden", isOn: $settings.state.hidePreviewsInAppSwitcher)
                    .listRowBackground(Theme.pill)
            }

            Section {
                Toggle("Metadaten beim Export entfernen", isOn: $settings.state.stripMetadataOnExport)
                    .listRowBackground(Theme.pill)
            } header: {
                Text("Export & Teilen")
            } footer: {
                Text("Alle Notizbücher werden lokal auf deinem Gerät mit iOS-Dateischutz gespeichert.")
                    .foregroundStyle(Theme.secondary)
            }
        }
        .goodnotesSheet()
        .navigationTitle("Datenschutz des Dokuments")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                Button("Fertig") { dismiss() }
            }
        }
    }
}

// MARK: - 3. Stylus- & Handballenerkennung

@MainActor struct StylusPalmRejectionSettingsView: View {
    @Environment(\.dismiss) private var dismiss
    @ObservedObject var settings: GoodnotesSettingsStore

    var body: some View {
        Form {
            Section("Schreibhaltung") {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 135), spacing: 10)], spacing: 10) {
                    ForEach(WritingPosture.allCases) { posture in
                        let selected = settings.state.writingPosture == posture
                        Button {
                            settings.state.writingPosture = posture
                        } label: {
                            VStack(spacing: 6) {
                                Image(systemName: posture.symbol)
                                    .font(.system(size: 22))
                                    .foregroundStyle(selected ? Theme.accent : .white)
                                Text(posture.rawValue)
                                    .font(.system(size: 12, weight: selected ? .semibold : .regular))
                                    .foregroundStyle(.white)
                                    .lineLimit(1)
                            }
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 12)
                            .background(selected ? Theme.libraryAccent.opacity(0.32) : Color(hex: "#232526"), in: RoundedRectangle(cornerRadius: 12))
                            .overlay {
                                RoundedRectangle(cornerRadius: 12)
                                    .stroke(selected ? Theme.accent : Theme.border.opacity(0.4), lineWidth: selected ? 1.5 : 0.75)
                            }
                        }
                        .buttonStyle(.solidPlain)
                        .accessibilityAddTraits(selected ? .isSelected : [])
                    }
                }
                .padding(.vertical, 6)
                .listRowBackground(Theme.pill)
            }

            Section("Handballenerkennung") {
                Picker("Empfindlichkeit", selection: $settings.state.palmRejectionSensitivity) {
                    ForEach(PalmRejectionSensitivity.allCases) { level in
                        Text(level.rawValue).tag(level)
                    }
                }
                .pickerStyle(.segmented)
                .listRowBackground(Theme.pill)

                Toggle("Mit einem Finger scrollen", isOn: $settings.state.singleFingerPanning)
                    .listRowBackground(Theme.pill)
            }

            Section("Apple Pencil") {
                Picker("Doppeltippen", selection: $settings.state.pencilDoubleTapAction) {
                    ForEach(PencilGestureAction.allCases) { action in
                        Text(action.rawValue).tag(action)
                    }
                }
                .listRowBackground(Theme.pill)

                Picker("Drücken (Apple Pencil Pro)", selection: $settings.state.pencilSqueezeAction) {
                    ForEach(PencilGestureAction.allCases) { action in
                        Text(action.rawValue).tag(action)
                    }
                }
                .listRowBackground(Theme.pill)
            }
        }
        .goodnotesSheet()
        .navigationTitle("Stylus- & Handballenerkennung")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                Button("Fertig") { dismiss() }
            }
        }
    }
}

// MARK: - 4. Sprache

@MainActor struct LanguageSettingsView: View {
    @Environment(\.dismiss) private var dismiss
    @ObservedObject var settings: GoodnotesSettingsStore

    var body: some View {
        Form {
            Section("Sprache der Handschrifterkennung") {
                Picker("Sprache der Handschrifterkennung", selection: $settings.state.handwritingLanguage) {
                    ForEach(GoodnotesSettingsStore.supportedHandwritingLanguages, id: \.code) { item in
                        Text(item.label).tag(item.code)
                    }
                }
                .pickerStyle(.inline)
                .labelsHidden()
                .listRowBackground(Theme.pill)
            }

            Section("KI-Antwortsprache") {
                Picker("KI-Antwortsprache", selection: $settings.state.aiResponseLanguage) {
                    ForEach(GoodnotesSettingsStore.supportedAILanguages, id: \.code) { item in
                        Text(item.label).tag(item.code)
                    }
                }
                .pickerStyle(.inline)
                .labelsHidden()
                .listRowBackground(Theme.pill)
            }
        }
        .goodnotesSheet()
        .navigationTitle("Sprache")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                Button("Fertig") { dismiss() }
            }
        }
    }
}

// MARK: - 5. Handschrifterkennung

@MainActor struct HandwritingRecognitionSettingsView: View {
    @Environment(\.dismiss) private var dismiss
    @ObservedObject var settings: GoodnotesSettingsStore

    var body: some View {
        Form {
            Section {
                Toggle("PDF und handschriftliche Notizen indexieren", isOn: $settings.state.indexPDFAndHandwriting)
                    .listRowBackground(Theme.pill)
                Toggle("Mathematik automatisch erkennen", isOn: $settings.state.autoConvertMath)
                    .listRowBackground(Theme.pill)
            } footer: {
                Text("Ermöglicht die Volltextsuche in handschriftlichen Seiten und importierten PDF-Dokumenten direkt auf dem Gerät.")
                    .foregroundStyle(Theme.secondary)
            }

            Section {
                Toggle("Handschrift beitragen", isOn: $settings.state.contributeHandwriting)
                    .listRowBackground(Theme.pill)
            } footer: {
                Text("Optional: Hilf mit anonymisierten Schriftproben, die Erkennung zu verbessern. Standardmäßig deaktiviert.")
                    .foregroundStyle(Theme.secondary)
            }
        }
        .goodnotesSheet()
        .navigationTitle("Handschrifterkennung")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                Button("Fertig") { dismiss() }
            }
        }
    }
}

// MARK: - 6. Schreibhilfen

@MainActor struct WritingAidsSettingsView: View {
    @Environment(\.dismiss) private var dismiss
    @ObservedObject var settings: GoodnotesSettingsStore

    var body: some View {
        Form {
            Section {
                Toggle("Rechtschreibprüfung für neue Dokumente aktivieren", isOn: $settings.state.spellcheckForNewDocuments)
                    .listRowBackground(Theme.pill)
            } footer: {
                Text("Unterstreicht erkannte Rechtschreibfehler in handschriftlichen und getippten Texten.")
                    .foregroundStyle(Theme.secondary)
            }

            Section("Wörterbuch") {
                NavigationLink {
                    CustomWordsManagerView(settings: settings)
                } label: {
                    HStack {
                        Text("Eigene Wörter")
                        Spacer()
                        Text("\(settings.state.customWords.count)")
                            .foregroundStyle(Theme.secondary)
                    }
                }
                .listRowBackground(Theme.pill)
            }
        }
        .goodnotesSheet()
        .navigationTitle("Schreibhilfen")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                Button("Fertig") { dismiss() }
            }
        }
    }
}

@MainActor struct CustomWordsManagerView: View {
    @ObservedObject var settings: GoodnotesSettingsStore
    @State private var newWord = ""

    var body: some View {
        Form {
            Section("Wort hinzufügen") {
                HStack(spacing: 10) {
                    TextField("Fachbegriff oder Name", text: $newWord)
                        .autocorrectionDisabled()
                    Button("Hinzufügen") {
                        if settings.addCustomWord(newWord) {
                            newWord = ""
                        }
                    }
                    .disabled(newWord.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
                .listRowBackground(Theme.pill)
            }

            Section("Gespeicherte Wörter (\(settings.state.customWords.count))") {
                if settings.state.customWords.isEmpty {
                    Text("Noch keine eigenen Wörter hinterlegt.")
                        .foregroundStyle(Theme.secondary)
                        .listRowBackground(Theme.pill)
                } else {
                    ForEach(settings.state.customWords, id: \.self) { word in
                        Text(word)
                            .listRowBackground(Theme.pill)
                    }
                    .onDelete { offsets in
                        settings.removeCustomWords(at: offsets)
                    }
                }
            }
        }
        .goodnotesSheet()
        .navigationTitle("Eigene Wörter")
        .navigationBarTitleDisplayMode(.inline)
    }
}

// MARK: - 7. Benachrichtigungseinstellungen

@MainActor struct NotificationSettingsView: View {
    @Environment(\.dismiss) private var dismiss
    @ObservedObject var settings: GoodnotesSettingsStore

    var body: some View {
        Form {
            Section {
                Toggle("Benachrichtigungen erlauben", isOn: $settings.state.notificationsEnabled)
                    .listRowBackground(Theme.pill)
            }

            Section("Kategorien") {
                Toggle("Änderungen an geteilten Dokumenten", isOn: $settings.state.sharedDocumentUpdates)
                    .disabled(!settings.state.notificationsEnabled)
                    .listRowBackground(Theme.pill)
                Toggle("Backup- und Sync-Hinweise", isOn: $settings.state.backupAlerts)
                    .disabled(!settings.state.notificationsEnabled)
                    .listRowBackground(Theme.pill)
                Toggle("Lernset-Erinnerungen", isOn: $settings.state.studyReminders)
                    .disabled(!settings.state.notificationsEnabled)
                    .listRowBackground(Theme.pill)
            }
        }
        .goodnotesSheet()
        .navigationTitle("Benachrichtigungseinstellungen")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                Button("Fertig") { dismiss() }
            }
        }
    }
}

// MARK: - 8. Problembehebung

@MainActor struct TroubleshootingSettingsView: View {
    @Environment(\.dismiss) private var dismiss
    @ObservedObject var settings: GoodnotesSettingsStore
    var store: LibraryStore? = nil

    @State private var statusMessage: String?
    @State private var confirmingReset = false

    private var notebookCount: Int {
        store?.items.filter { !$0.folder && $0.trashed != true }.count ?? 0
    }

    private var folderCount: Int {
        store?.items.filter { $0.folder && $0.trashed != true }.count ?? 0
    }

    var body: some View {
        Form {
            Section("Diagnose") {
                LabeledContent("Notizbücher", value: "\(notebookCount)")
                    .listRowBackground(Theme.pill)
                LabeledContent("Ordner", value: "\(folderCount)")
                    .listRowBackground(Theme.pill)
                LabeledContent("Eigene Vorlagen", value: "\(CustomTemplateStore.shared.templates.count)")
                    .listRowBackground(Theme.pill)
                LabeledContent("Server-Host", value: AgentSettings.load().host)
                    .listRowBackground(Theme.pill)
            }

            Section("Wartung") {
                Button {
                    let count = settings.clearTemporaryCache()
                    statusMessage = count == 0
                        ? "Temporärer Cache ist bereits leer."
                        : "\(count) temporäre Cache-Datei(en) entfernt."
                } label: {
                    Label("Temporären Cache leeren", systemImage: "trash.circle")
                }
                .listRowBackground(Theme.pill)

                Button {
                    settings.resetSyncTimestamp()
                    statusMessage = "Sync- & Backup-Zeitstempel wurden zurückgesetzt."
                } label: {
                    Label("Sync-Status zurücksetzen", systemImage: "arrow.counterclockwise.circle")
                }
                .listRowBackground(Theme.pill)

                Button(role: .destructive) {
                    confirmingReset = true
                } label: {
                    Label("Alle Einstellungen zurücksetzen", systemImage: "exclamationmark.triangle")
                }
                .listRowBackground(Theme.pill)
            }

            if let statusMessage {
                Section("Status") {
                    Text(statusMessage)
                        .font(.system(size: 13))
                        .foregroundStyle(Theme.secondary)
                        .listRowBackground(Theme.pill)
                }
            }
        }
        .goodnotesSheet()
        .navigationTitle("Problembehebung")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                Button("Fertig") { dismiss() }
            }
        }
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
            Form {
                Section {
                    HStack(spacing: 14) {
                        Image(systemName: "note.text")
                            .font(.system(size: 28, weight: .semibold))
                            .foregroundStyle(.white)
                            .frame(width: 56, height: 56)
                            .background(Theme.libraryAccent, in: RoundedRectangle(cornerRadius: 14))
                        VStack(alignment: .leading, spacing: 4) {
                            Text("NullMini")
                                .font(.system(size: 19, weight: .bold))
                            Text("Version \(appVersion)")
                                .font(.system(size: 13))
                                .foregroundStyle(Theme.secondary)
                        }
                    }
                    .padding(.vertical, 4)
                    .listRowBackground(Theme.pill)
                }

                Section("System & Diagnose") {
                    LabeledContent("Gerät", value: UIDevice.current.model)
                        .listRowBackground(Theme.pill)
                    LabeledContent("Systemversion", value: "\(UIDevice.current.systemName) \(UIDevice.current.systemVersion)")
                        .listRowBackground(Theme.pill)
                    if let store {
                        LabeledContent("Dokumente", value: "\(store.items.filter { !$0.folder && $0.trashed != true }.count)")
                            .listRowBackground(Theme.pill)
                        LabeledContent("Ordner", value: "\(store.items.filter { $0.folder && $0.trashed != true }.count)")
                            .listRowBackground(Theme.pill)
                    }
                    LabeledContent("Eigene Vorlagen", value: "\(CustomTemplateStore.shared.templates.count)")
                        .listRowBackground(Theme.pill)
                }

                Section("Hinweis") {
                    Text("NullMini speichert Notizbücher lokal im .nullmini-Format und unterstützt Zwei-Wege-Synchronisation mit deinem eigenen Server.")
                        .font(.system(size: 13))
                        .foregroundStyle(Theme.secondary)
                        .listRowBackground(Theme.pill)
                }
            }
            .goodnotesSheet()
            .navigationTitle("Über")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Fertig") { dismiss() }
                }
            }
        }
        .presentationDetents([.medium, .large])
    }
}
