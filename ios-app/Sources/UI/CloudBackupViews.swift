import SwiftUI
import UIKit

// MARK: - Cloud & Backup

enum CloudBackupSection: String, CaseIterable, Identifiable {
    case cloudStorage = "Cloud-Speicher"
    case manualBackup = "Manuelles Backup"
    case autoBackup = "Auto-Backup"

    var id: String { rawValue }

    var symbol: String {
        switch self {
        case .cloudStorage: return "icloud"
        case .manualBackup: return "arrow.clockwise.icloud"
        case .autoBackup: return "externaldrive.badge.timemachine"
        }
    }
}

@MainActor struct CloudBackupView: View {
    @Environment(\.dismiss) private var dismiss
    @ObservedObject var settings: GoodnotesSettingsStore
    var store: LibraryStore? = nil
    var sync: LibrarySyncService? = nil
    var onSynced: () -> Void = {}

    init(
        settings: GoodnotesSettingsStore = .shared,
        store: LibraryStore? = nil,
        sync: LibrarySyncService? = nil,
        onSynced: @escaping () -> Void = {}
    ) {
        self.settings = settings
        self.store = store
        self.sync = sync
        self.onSynced = onSynced
    }

    var body: some View {
        NavigationStack {
            GoodnotesModalContainer(title: "Cloud & Backup", showBack: false, onDone: { dismiss() }) {
                // Card 1: Cloud-Synchronisierung
                GoodnotesGroupedCard {
                    NavigationLink(value: CloudBackupSection.cloudStorage) {
                        GoodnotesNavigationRowLabel(
                            title: "Cloud-Synchronisierung",
                            detail: settings.state.cloudSyncEnabled ? "iCloud aktiviert" : "Deaktiviert"
                        )
                    }
                    .buttonStyle(.solidPlain)
                }

                // Card 2: Manuelle Dokumentensicherung & Automatisches Backup + exact German footer
                GoodnotesModalSection(
                    footer: "Wenn diese Option aktiviert ist, wird automatisch eine Kopie vom Notizbuch erstellt und mit deinem bevorzugten Cloud-Dienst synchronisiert."
                ) {
                    NavigationLink(value: CloudBackupSection.manualBackup) {
                        GoodnotesNavigationRowLabel(title: "Manuelle Dokumentensicherung")
                    }
                    .buttonStyle(.solidPlain)

                    GoodnotesCardDivider()

                    NavigationLink(value: CloudBackupSection.autoBackup) {
                        GoodnotesNavigationRowLabel(
                            title: "Automatisches Backup",
                            detail: settings.state.autoBackupEnabled ? "Aktiviert" : "Deaktiviert"
                        )
                    }
                    .buttonStyle(.solidPlain)
                }
            }
            .navigationDestination(for: CloudBackupSection.self) { section in
                switch section {
                case .cloudStorage:
                    CloudStorageSettingsView(
                        settings: settings,
                        store: store,
                        sync: sync,
                        onSynced: onSynced,
                        onDismissSheet: { dismiss() }
                    )
                case .manualBackup:
                    ManualBackupView(
                        settings: settings,
                        store: store,
                        onDismissSheet: { dismiss() }
                    )
                case .autoBackup:
                    AutoBackupSettingsView(
                        settings: settings,
                        onDismissSheet: { dismiss() }
                    )
                }
            }
        }
        .presentationDetents([.large])
        .presentationBackground(GoodnotesModalTheme.background)
    }
}

// MARK: - Cloud-Speicher (cloud_storage)

@MainActor struct CloudStorageSettingsView: View {
    @Environment(\.dismiss) private var dismiss
    @ObservedObject var settings: GoodnotesSettingsStore
    var store: LibraryStore? = nil
    var sync: LibrarySyncService? = nil
    var onSynced: () -> Void = {}
    var onDismissSheet: (() -> Void)? = nil

    @State private var host = AgentSettings.primary().host
    @State private var port = String(AgentSettings.primary().port)
    @State private var token = AgentSettings.load().token
    @State private var isSyncing = false
    @State private var statusMessage: String?

    var body: some View {
        GoodnotesModalContainer(
            title: "Cloud-Synchronisierung",
            showBack: true,
            onBack: { dismiss() },
            onDone: { (onDismissSheet ?? { dismiss() })() }
        ) {
            GoodnotesModalSection(
                footer: "Hält deine Ordner und .nullmini-Notizbücher automatisch zwischen deinen Geräten und deinem konfigurierten Server synchron."
            ) {
                GoodnotesToggleRow(title: "iCloud / Cloud-Sync verwenden", isOn: $settings.state.cloudSyncEnabled)
                GoodnotesCardDivider()
                GoodnotesToggleRow(
                    title: "Mobile Daten für Sync verwenden",
                    isOn: $settings.state.syncOverCellular,
                    disabled: !settings.state.cloudSyncEnabled
                )
            }

            GoodnotesModalSection(header: "Server-Verbindung (Dell-Server / Tailscale)") {
                GoodnotesTextFieldRow(title: "Host", placeholder: "Host oder IP", text: $host, keyboard: .URL)
                GoodnotesCardDivider()
                GoodnotesTextFieldRow(title: "Port", placeholder: "8088", text: $port, keyboard: .numberPad)
                GoodnotesCardDivider()
                GoodnotesTextFieldRow(title: "API-Token", placeholder: "Optional", text: $token, secure: true)
                GoodnotesCardDivider()
                GoodnotesActionRow(
                    title: (isSyncing || sync?.isSyncing == true) ? "Synchronisiert …" : "Jetzt synchronisieren",
                    isLoading: isSyncing || sync?.isSyncing == true,
                    disabled: !settings.state.cloudSyncEnabled || isSyncing || sync?.isSyncing == true
                ) {
                    saveServerAndSync()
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
    }

    private func saveServerAndSync() {
        guard let typed = Int(port), let endpoint = ServerEndpoint.parse(host, defaultPort: typed) else {
            statusMessage = "Bitte gültigen Host und Port (1–65535) eingeben."
            return
        }
        statusMessage = nil
        AgentSettings.save(primary: endpoint)
        host = endpoint.host; port = String(endpoint.port)
        try? SecureStore.set(token.trimmingCharacters(in: .whitespacesAndNewlines), key: AgentSettings.tokenKey)

        guard let store, let sync else {
            statusMessage = "Server-Einstellungen gespeichert."
            return
        }
        isSyncing = true
        statusMessage = "Synchronisation gestartet …"
        Task {
            await sync.sync(store: store)
            switch sync.state {
            case .synced(let date, let up, let down):
                statusMessage = "Synchronisiert (\(Theme.libraryDate.string(from: date))): ↑ \(up)  ↓ \(down)"
                onSynced()
            case .failed(let message):
                statusMessage = "Fehler: \(message)"
            default:
                break
            }
            isSyncing = false
        }
    }
}

// MARK: - Manuelles Backup (manual_backup)

@MainActor struct ManualBackupView: View {
    @Environment(\.dismiss) private var dismiss
    @ObservedObject var settings: GoodnotesSettingsStore
    var store: LibraryStore? = nil
    var onDismissSheet: (() -> Void)? = nil

    @State private var backingUp = false
    @State private var statusMessage: String?

    private var activeNotebooks: [LibraryItem] {
        guard let store else { return [] }
        return store.items.filter { !$0.folder && !store.isTrashed($0.id) }
    }

    var body: some View {
        GoodnotesModalContainer(
            title: "Manuelle Dokumentensicherung",
            showBack: true,
            onBack: { dismiss() },
            onDone: { (onDismissSheet ?? { dismiss() })() }
        ) {
            GoodnotesModalSection(header: "Übersicht") {
                GoodnotesValueRow(title: "Notizbücher", value: "\(activeNotebooks.count)")
                GoodnotesCardDivider()
                GoodnotesValueRow(
                    title: "Letztes Backup",
                    value: settings.state.lastManualBackupDate.map { Theme.libraryDate.string(from: $0) } ?? "Noch keines"
                )
            }

            GoodnotesModalSection(
                footer: "Erstellt eine lokale Sicherung aller aktiven Notizbücher im Ordner „Documents/NullMini-Backups“."
            ) {
                GoodnotesActionRow(
                    title: backingUp ? "Backup wird erstellt …" : "Jetzt sichern",
                    isLoading: backingUp,
                    disabled: backingUp
                ) {
                    runManualBackup()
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
    }

    private func runManualBackup() {
        backingUp = true
        statusMessage = nil
        let notebooks = activeNotebooks
        let backupRoot = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("NullMini-Backups", isDirectory: true)
            .appendingPathComponent(ISO8601DateFormatter().string(from: Date()).replacingOccurrences(of: ":", with: "-"), isDirectory: true)

        Task {
            do {
                try FileManager.default.createDirectory(at: backupRoot, withIntermediateDirectories: true)
                var exportedCount = 0
                if let store {
                    for book in notebooks {
                        let safeName = book.title.replacingOccurrences(of: "/", with: "-")
                        let destination = backupRoot.appendingPathComponent("\(safeName)-\(book.id.prefix(6)).nullmini")
                        let directory = store.directory(book.id)
                        let snapshot = book
                        try await Task.detached(priority: .userInitiated) {
                            try NotebookArchive.exportNative(item: snapshot, directory: directory, to: destination)
                        }.value
                        exportedCount += 1
                    }
                }
                let now = Date()
                settings.state.lastManualBackupDate = now
                statusMessage = "Backup erfolgreich abgeschlossen (\(exportedCount) Notizbücher gesichert)."
            } catch {
                statusMessage = "Backup fehlgeschlagen: \(error.localizedDescription)"
            }
            backingUp = false
        }
    }
}

// MARK: - Auto-Backup Coordinator

/// Observes `.nullMiniItemDidSave` notifications and writes debounced/throttled `.nullmini` backup copies
/// into `Documents/NullMini-Backups/<AutoBackupFolder>/` on a background utility task.
@MainActor final class AutoBackupCoordinator: ObservableObject {
    static let shared = AutoBackupCoordinator()

    /// Minimum interval between automatic backups of the same notebook (seconds).
    let minimumInterval: TimeInterval
    /// Short coalesce delay for bursts of saves on the same notebook (seconds).
    let debounceInterval: TimeInterval

    @Published private(set) var isBackingUp = false
    @Published private(set) var lastError: String?

    private let settings: GoodnotesSettingsStore
    private let backupBaseDirectory: () -> URL
    nonisolated(unsafe) private var observer: NSObjectProtocol?
    private var lastBackupByItemID: [String: Date] = [:]
    private var pendingTasks: [String: Task<Void, Never>] = [:]
    private var activeBackups = 0

    init(
        settings: GoodnotesSettingsStore = .shared,
        minimumInterval: TimeInterval = 30,
        debounceInterval: TimeInterval = 2,
        backupBaseDirectory: @escaping () -> URL = {
            FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
                .appendingPathComponent("NullMini-Backups", isDirectory: true)
        }
    ) {
        self.settings = settings
        self.minimumInterval = minimumInterval
        self.debounceInterval = debounceInterval
        self.backupBaseDirectory = backupBaseDirectory
        start()
    }

    deinit {
        if let observer {
            NotificationCenter.default.removeObserver(observer)
        }
    }

    func start() {
        guard observer == nil else { return }
        observer = NotificationCenter.default.addObserver(
            forName: .nullMiniItemDidSave,
            object: nil,
            queue: .main
        ) { [weak self] notification in
            let item = notification.userInfo?["item"] as? LibraryItem
            let directory = notification.userInfo?["directory"] as? URL
            Task { @MainActor [weak self] in
                guard let self, let item, let directory else { return }
                self.scheduleBackup(for: item, directory: directory)
            }
        }
    }

    func stop() {
        if let observer {
            NotificationCenter.default.removeObserver(observer)
            self.observer = nil
        }
        for task in pendingTasks.values {
            task.cancel()
        }
        pendingTasks.removeAll()
    }

    func scheduleBackup(for item: LibraryItem, directory: URL) {
        guard settings.state.autoBackupEnabled, !item.folder, item.trashed != true else { return }

        pendingTasks[item.id]?.cancel()

        let now = Date()
        let delay: TimeInterval
        if let last = lastBackupByItemID[item.id] {
            let elapsed = now.timeIntervalSince(last)
            delay = elapsed >= minimumInterval ? debounceInterval : max(debounceInterval, minimumInterval - elapsed)
        } else {
            delay = debounceInterval
        }

        let itemID = item.id
        pendingTasks[itemID] = Task { @MainActor [weak self] in
            if delay > 0 {
                try? await Task.sleep(nanoseconds: UInt64(delay * 1_000_000_000))
            }
            guard let self, !Task.isCancelled else { return }
            self.pendingTasks[itemID] = nil
            await self.performBackup(item: item, directory: directory)
        }
    }

    private func performBackup(item: LibraryItem, directory: URL) async {
        guard settings.state.autoBackupEnabled, !item.folder, item.trashed != true else { return }

        let rawFolder = settings.state.autoBackupFolderName.trimmingCharacters(in: .whitespacesAndNewlines)
        let folderName = ExportNaming.sanitize(rawFolder.isEmpty ? "NullMini Backups" : rawFolder, fallback: "NullMini Backups")
        let targetFolder = backupBaseDirectory().appendingPathComponent(folderName, isDirectory: true)
        let safeTitle = ExportNaming.sanitize(item.title, fallback: "Notizbuch")
        let destination = targetFolder.appendingPathComponent("\(safeTitle)-\(item.id.prefix(6)).nullmini")
        let snapshot = item

        activeBackups += 1
        isBackingUp = true
        defer {
            activeBackups = max(0, activeBackups - 1)
            isBackingUp = activeBackups > 0
        }

        do {
            try await Task.detached(priority: .utility) {
                try FileManager.default.createDirectory(at: targetFolder, withIntermediateDirectories: true)
                try NotebookArchive.exportNative(item: snapshot, directory: directory, to: destination)
            }.value
            let completedAt = Date()
            lastBackupByItemID[snapshot.id] = completedAt
            settings.state.lastAutoBackupDate = completedAt
            lastError = nil
        } catch {
            lastError = error.localizedDescription
        }
    }
}

// MARK: - Auto-Backup (auto_backup)

@MainActor struct AutoBackupSettingsView: View {
    @Environment(\.dismiss) private var dismiss
    @ObservedObject var settings: GoodnotesSettingsStore
    var onDismissSheet: (() -> Void)? = nil

    var body: some View {
        GoodnotesModalContainer(
            title: "Automatisches Backup",
            showBack: true,
            onBack: { dismiss() },
            onDone: { (onDismissSheet ?? { dismiss() })() }
        ) {
            GoodnotesModalSection(
                footer: "Sichert geänderte Notizbücher automatisch im ausgewählten Cloud-Speicher."
            ) {
                GoodnotesToggleRow(title: "Automatisches Backup", isOn: $settings.state.autoBackupEnabled)
            }

            GoodnotesModalSection(header: "Cloud-Speicher") {
                ForEach(Array(CloudBackupProvider.allCases.enumerated()), id: \.element.id) { index, provider in
                    if index > 0 { GoodnotesCardDivider() }
                    GoodnotesCheckmarkRow(
                        title: provider.rawValue,
                        selected: settings.state.autoBackupProvider == provider,
                        disabled: !settings.state.autoBackupEnabled
                    ) {
                        settings.state.autoBackupProvider = provider
                    }
                }
            }

            GoodnotesModalSection(header: "Optionen") {
                GoodnotesTextFieldRow(
                    title: "Zielordner",
                    placeholder: "NullMini Backups",
                    text: $settings.state.autoBackupFolderName,
                    disabled: !settings.state.autoBackupEnabled
                )
                GoodnotesCardDivider()
                GoodnotesMenuPickerRow(
                    title: "Dateiformat",
                    selectionLabel: settings.state.autoBackupFormat.rawValue,
                    disabled: !settings.state.autoBackupEnabled
                ) {
                    ForEach(BackupFileFormat.allCases) { format in
                        Button {
                            settings.state.autoBackupFormat = format
                        } label: {
                            if settings.state.autoBackupFormat == format {
                                Label(format.rawValue, systemImage: "checkmark")
                            } else {
                                Text(format.rawValue)
                            }
                        }
                    }
                }
                GoodnotesCardDivider()
                GoodnotesToggleRow(
                    title: "Nur über WLAN sichern",
                    isOn: $settings.state.autoBackupWifiOnly,
                    disabled: !settings.state.autoBackupEnabled
                )
                GoodnotesCardDivider()
                GoodnotesValueRow(
                    title: "Letztes Auto-Backup",
                    value: settings.state.lastAutoBackupDate.map { Theme.libraryDate.string(from: $0) } ?? "Noch keines"
                )
            }
        }
        .animation(LibraryMotion.animation(LibraryMotion.expand), value: settings.state.autoBackupEnabled)
        .onAppear {
            AutoBackupCoordinator.shared.start()
        }
    }
}

// MARK: - Integrations

enum IntegrationServiceKind: String, CaseIterable, Identifiable {
    case googleCalendar = "Google Calendar"
    case outlookPersonal = "Outlook (Personal)"

    var id: String { rawValue }

    var symbol: String {
        switch self {
        case .googleCalendar: return "calendar"
        case .outlookPersonal: return "calendar.badge.clock"
        }
    }
}

@MainActor struct IntegrationsView: View {
    @Environment(\.dismiss) private var dismiss
    @ObservedObject var settings: GoodnotesSettingsStore

    init(settings: GoodnotesSettingsStore = .shared) {
        self.settings = settings
    }

    var body: some View {
        NavigationStack {
            GoodnotesModalContainer(title: "Integrations", showBack: false, onDone: { dismiss() }) {
                GoodnotesGroupedCard {
                    NavigationLink(value: IntegrationServiceKind.googleCalendar) {
                        GoodnotesNavigationRowLabel(
                            title: IntegrationServiceKind.googleCalendar.rawValue,
                            detail: settings.state.googleCalendarConnected ? "Verbunden" : "Need Connect",
                            detailColor: settings.state.googleCalendarConnected
                                ? GoodnotesModalTheme.toggleGreen
                                : GoodnotesModalTheme.secondaryText
                        )
                    }
                    .buttonStyle(.solidPlain)

                    GoodnotesCardDivider()

                    NavigationLink(value: IntegrationServiceKind.outlookPersonal) {
                        GoodnotesNavigationRowLabel(
                            title: IntegrationServiceKind.outlookPersonal.rawValue,
                            detail: settings.state.outlookConnected ? "Verbunden" : "Need Connect",
                            detailColor: settings.state.outlookConnected
                                ? GoodnotesModalTheme.toggleGreen
                                : GoodnotesModalTheme.secondaryText
                        )
                    }
                    .buttonStyle(.solidPlain)
                }
            }
            .navigationDestination(for: IntegrationServiceKind.self) { service in
                switch service {
                case .googleCalendar:
                    GoogleCalendarIntegrationView(settings: settings, onDismissSheet: { dismiss() })
                case .outlookPersonal:
                    OutlookIntegrationView(settings: settings, onDismissSheet: { dismiss() })
                }
            }
        }
        .presentationDetents([.large])
        .presentationBackground(GoodnotesModalTheme.background)
    }
}

@MainActor struct GoogleCalendarIntegrationView: View {
    @Environment(\.dismiss) private var dismiss
    @ObservedObject var settings: GoodnotesSettingsStore
    var onDismissSheet: (() -> Void)? = nil

    var body: some View {
        GoodnotesModalContainer(
            title: "Google Calendar",
            showBack: true,
            onBack: { dismiss() },
            onDone: { (onDismissSheet ?? { dismiss() })() }
        ) {
            GoodnotesModalSection(
                footer: "Verknüpfe Besprechungen und Unterrichtstermine aus Google Calendar direkt mit deinen Besprechungsnotizen."
            ) {
                GoodnotesToggleRow(title: "Google Calendar verbinden", isOn: $settings.state.googleCalendarConnected)
                if settings.state.googleCalendarConnected {
                    GoodnotesCardDivider()
                    GoodnotesTextFieldRow(
                        title: "Konto",
                        placeholder: "name@gmail.com",
                        text: $settings.state.googleCalendarAccount,
                        keyboard: .emailAddress
                    )
                    GoodnotesCardDivider()
                    GoodnotesToggleRow(
                        title: "Termine mit Notizbüchern verknüpfen",
                        isOn: $settings.state.googleCalendarSyncEvents
                    )
                }
            }
        }
        .animation(LibraryMotion.animation(LibraryMotion.expand), value: settings.state.googleCalendarConnected)
    }
}

@MainActor struct OutlookIntegrationView: View {
    @Environment(\.dismiss) private var dismiss
    @ObservedObject var settings: GoodnotesSettingsStore
    var onDismissSheet: (() -> Void)? = nil

    var body: some View {
        GoodnotesModalContainer(
            title: "Outlook (Personal)",
            showBack: true,
            onBack: { dismiss() },
            onDone: { (onDismissSheet ?? { dismiss() })() }
        ) {
            GoodnotesModalSection(
                footer: "Synchronisiere Termine aus deinem persönlichen Outlook-Kalender für schnelle Meeting- und Tagesnotizen."
            ) {
                GoodnotesToggleRow(title: "Outlook (Personal) verbinden", isOn: $settings.state.outlookConnected)
                if settings.state.outlookConnected {
                    GoodnotesCardDivider()
                    GoodnotesTextFieldRow(
                        title: "Konto",
                        placeholder: "name@outlook.com",
                        text: $settings.state.outlookAccount,
                        keyboard: .emailAddress
                    )
                    GoodnotesCardDivider()
                    GoodnotesToggleRow(
                        title: "Termine mit Notizbüchern verknüpfen",
                        isOn: $settings.state.outlookSyncEvents
                    )
                }
            }
        }
        .animation(LibraryMotion.animation(LibraryMotion.expand), value: settings.state.outlookConnected)
    }
}
