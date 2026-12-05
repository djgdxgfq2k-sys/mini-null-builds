import SwiftUI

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
            List {
                Section("Synchronisation & Sicherung") {
                    NavigationLink(value: CloudBackupSection.cloudStorage) {
                        row(
                            title: CloudBackupSection.cloudStorage.rawValue,
                            symbol: CloudBackupSection.cloudStorage.symbol,
                            badge: settings.state.cloudSyncEnabled ? "Ein" : "Aus"
                        )
                    }
                    .listRowBackground(Theme.pill)

                    NavigationLink(value: CloudBackupSection.manualBackup) {
                        row(
                            title: CloudBackupSection.manualBackup.rawValue,
                            symbol: CloudBackupSection.manualBackup.symbol,
                            badge: settings.state.lastManualBackupDate.map { Theme.libraryDate.string(from: $0) } ?? "Nie"
                        )
                    }
                    .listRowBackground(Theme.pill)

                    NavigationLink(value: CloudBackupSection.autoBackup) {
                        row(
                            title: CloudBackupSection.autoBackup.rawValue,
                            symbol: CloudBackupSection.autoBackup.symbol,
                            badge: settings.state.autoBackupEnabled ? settings.state.autoBackupProvider.rawValue : "Aus"
                        )
                    }
                    .listRowBackground(Theme.pill)
                }
            }
            .listStyle(.insetGrouped)
            .goodnotesSheet()
            .navigationTitle("Cloud & Backup")
            .navigationBarTitleDisplayMode(.inline)
            .navigationDestination(for: CloudBackupSection.self) { section in
                switch section {
                case .cloudStorage:
                    CloudStorageSettingsView(settings: settings, store: store, sync: sync, onSynced: onSynced)
                case .manualBackup:
                    ManualBackupView(settings: settings, store: store)
                case .autoBackup:
                    AutoBackupSettingsView(settings: settings)
                }
            }
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Fertig") { dismiss() }
                }
            }
        }
        .presentationDetents([.large])
    }

    private func row(title: String, symbol: String, badge: String) -> some View {
        HStack(spacing: 12) {
            Image(systemName: symbol)
                .font(.system(size: 16, weight: .medium))
                .foregroundStyle(Theme.accent)
                .frame(width: 26)
            Text(title)
                .font(.system(size: 15))
                .foregroundStyle(.white)
            Spacer()
            Text(badge)
                .font(.system(size: 13))
                .foregroundStyle(Theme.secondary)
                .lineLimit(1)
        }
        .padding(.vertical, 3)
    }
}

// MARK: - Cloud-Speicher (cloud_storage)

@MainActor struct CloudStorageSettingsView: View {
    @Environment(\.dismiss) private var dismiss
    @ObservedObject var settings: GoodnotesSettingsStore
    var store: LibraryStore? = nil
    var sync: LibrarySyncService? = nil
    var onSynced: () -> Void = {}

    @State private var host = AgentSettings.load().host
    @State private var port = String(AgentSettings.load().port)
    @State private var token = AgentSettings.load().token
    @State private var isSyncing = false
    @State private var statusMessage: String?

    var body: some View {
        Form {
            Section {
                Toggle("iCloud / Cloud-Sync verwenden", isOn: $settings.state.cloudSyncEnabled)
                    .listRowBackground(Theme.pill)
                Toggle("Mobile Daten für Sync verwenden", isOn: $settings.state.syncOverCellular)
                    .disabled(!settings.state.cloudSyncEnabled)
                    .listRowBackground(Theme.pill)
            } footer: {
                Text("Hält deine Ordner und .nullmini-Notizbücher automatisch zwischen deinen Geräten und deinem konfigurierten Server synchron.")
                    .foregroundStyle(Theme.secondary)
            }

            Section("Server-Verbindung (Dell-Server / Tailscale)") {
                HStack {
                    Text("Host")
                    Spacer()
                    TextField("Host oder IP", text: $host)
                        .multilineTextAlignment(.trailing)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .keyboardType(.URL)
                }
                .listRowBackground(Theme.pill)

                HStack {
                    Text("Port")
                    Spacer()
                    TextField("8000", text: $port)
                        .multilineTextAlignment(.trailing)
                        .keyboardType(.numberPad)
                }
                .listRowBackground(Theme.pill)

                HStack {
                    Text("API-Token")
                    Spacer()
                    SecureField("Optional", text: $token)
                        .multilineTextAlignment(.trailing)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                }
                .listRowBackground(Theme.pill)

                Button {
                    saveServerAndSync()
                } label: {
                    HStack {
                        if isSyncing || sync?.isSyncing == true {
                            ProgressView().controlSize(.small)
                        } else {
                            Image(systemName: "arrow.triangle.2.circlepath")
                        }
                        Text((isSyncing || sync?.isSyncing == true) ? "Synchronisiert …" : "Jetzt synchronisieren")
                    }
                }
                .disabled(!settings.state.cloudSyncEnabled || isSyncing || sync?.isSyncing == true)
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
        .navigationTitle("Cloud-Speicher")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                Button("Fertig") { dismiss() }
            }
        }
    }

    private func saveServerAndSync() {
        let cleanHost = host.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanHost.isEmpty, !cleanHost.contains("/"), !cleanHost.contains(" "),
              let portNum = Int(port), (1...65535).contains(portNum) else {
            statusMessage = "Bitte gültigen Host und Port (1–65535) eingeben."
            return
        }
        UserDefaults.standard.set(cleanHost, forKey: AgentSettings.hostKey)
        UserDefaults.standard.set(portNum, forKey: AgentSettings.portKey)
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

    @State private var backingUp = false
    @State private var statusMessage: String?

    private var activeNotebooks: [LibraryItem] {
        guard let store else { return [] }
        return store.items.filter { !$0.folder && !store.isTrashed($0.id) }
    }

    var body: some View {
        Form {
            Section("Übersicht") {
                LabeledContent("Notizbücher", value: "\(activeNotebooks.count)")
                    .listRowBackground(Theme.pill)
                LabeledContent(
                    "Letztes Backup",
                    value: settings.state.lastManualBackupDate.map { Theme.libraryDate.string(from: $0) } ?? "Noch keines"
                )
                .listRowBackground(Theme.pill)
            }

            Section {
                Button {
                    runManualBackup()
                } label: {
                    HStack(spacing: 8) {
                        if backingUp {
                            ProgressView().controlSize(.small)
                        } else {
                            Image(systemName: "arrow.down.doc")
                        }
                        Text(backingUp ? "Backup wird erstellt …" : "Jetzt sichern")
                    }
                }
                .disabled(backingUp)
                .listRowBackground(Theme.pill)
            } footer: {
                Text("Erstellt eine lokale Sicherung aller aktiven Notizbücher im Ordner „Documents/NullMini-Backups“.")
                    .foregroundStyle(Theme.secondary)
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
        .navigationTitle("Manuelles Backup")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                Button("Fertig") { dismiss() }
            }
        }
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

// MARK: - Auto-Backup (auto_backup)

@MainActor struct AutoBackupSettingsView: View {
    @Environment(\.dismiss) private var dismiss
    @ObservedObject var settings: GoodnotesSettingsStore

    var body: some View {
        Form {
            Section {
                Toggle("Auto-Backup", isOn: $settings.state.autoBackupEnabled)
                    .listRowBackground(Theme.pill)
            } footer: {
                Text("Sichert geänderte Notizbücher automatisch im ausgewählten Cloud-Speicher.")
                    .foregroundStyle(Theme.secondary)
            }

            Section("Cloud-Speicher") {
                Picker("Anbieter", selection: $settings.state.autoBackupProvider) {
                    ForEach(CloudBackupProvider.allCases) { provider in
                        Label(provider.rawValue, systemImage: provider.symbol).tag(provider)
                    }
                }
                .pickerStyle(.inline)
                .labelsHidden()
                .disabled(!settings.state.autoBackupEnabled)
                .listRowBackground(Theme.pill)
            }

            Section("Optionen") {
                HStack {
                    Text("Zielordner")
                    Spacer()
                    TextField("NullMini Backups", text: $settings.state.autoBackupFolderName)
                        .multilineTextAlignment(.trailing)
                        .autocorrectionDisabled()
                }
                .disabled(!settings.state.autoBackupEnabled)
                .listRowBackground(Theme.pill)

                Picker("Dateiformat", selection: $settings.state.autoBackupFormat) {
                    ForEach(BackupFileFormat.allCases) { format in
                        Text(format.rawValue).tag(format)
                    }
                }
                .disabled(!settings.state.autoBackupEnabled)
                .listRowBackground(Theme.pill)

                Toggle("Nur über WLAN sichern", isOn: $settings.state.autoBackupWifiOnly)
                    .disabled(!settings.state.autoBackupEnabled)
                    .listRowBackground(Theme.pill)
            }
        }
        .goodnotesSheet()
        .navigationTitle("Auto-Backup")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                Button("Fertig") { dismiss() }
            }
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
            List {
                Section("Kalender-Integrationen") {
                    NavigationLink(value: IntegrationServiceKind.googleCalendar) {
                        integrationRow(
                            title: IntegrationServiceKind.googleCalendar.rawValue,
                            symbol: IntegrationServiceKind.googleCalendar.symbol,
                            connected: settings.state.googleCalendarConnected
                        )
                    }
                    .listRowBackground(Theme.pill)

                    NavigationLink(value: IntegrationServiceKind.outlookPersonal) {
                        integrationRow(
                            title: IntegrationServiceKind.outlookPersonal.rawValue,
                            symbol: IntegrationServiceKind.outlookPersonal.symbol,
                            connected: settings.state.outlookConnected
                        )
                    }
                    .listRowBackground(Theme.pill)
                }
            }
            .listStyle(.insetGrouped)
            .goodnotesSheet()
            .navigationTitle("Integrations")
            .navigationBarTitleDisplayMode(.inline)
            .navigationDestination(for: IntegrationServiceKind.self) { service in
                switch service {
                case .googleCalendar:
                    GoogleCalendarIntegrationView(settings: settings)
                case .outlookPersonal:
                    OutlookIntegrationView(settings: settings)
                }
            }
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Fertig") { dismiss() }
                }
            }
        }
        .presentationDetents([.large])
    }

    private func integrationRow(title: String, symbol: String, connected: Bool) -> some View {
        HStack(spacing: 12) {
            Image(systemName: symbol)
                .font(.system(size: 16, weight: .medium))
                .foregroundStyle(Theme.accent)
                .frame(width: 26)
            Text(title)
                .font(.system(size: 15))
                .foregroundStyle(.white)
            Spacer()
            Text(connected ? "Verbunden" : "Nicht verbunden")
                .font(.system(size: 13))
                .foregroundStyle(connected ? Color(hex: "#6FC35D") : Theme.secondary)
        }
        .padding(.vertical, 3)
    }
}

@MainActor struct GoogleCalendarIntegrationView: View {
    @Environment(\.dismiss) private var dismiss
    @ObservedObject var settings: GoodnotesSettingsStore

    var body: some View {
        Form {
            Section {
                Toggle("Google Calendar verbinden", isOn: $settings.state.googleCalendarConnected)
                    .listRowBackground(Theme.pill)
                if settings.state.googleCalendarConnected {
                    HStack {
                        Text("Konto")
                        Spacer()
                        TextField("name@gmail.com", text: $settings.state.googleCalendarAccount)
                            .multilineTextAlignment(.trailing)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                            .keyboardType(.emailAddress)
                    }
                    .listRowBackground(Theme.pill)

                    Toggle("Termine mit Notizbüchern verknüpfen", isOn: $settings.state.googleCalendarSyncEvents)
                        .listRowBackground(Theme.pill)
                }
            } footer: {
                Text("Verknüpfe Besprechungen und Unterrichtstermine aus Google Calendar direkt mit deinen Besprechungsnotizen.")
                    .foregroundStyle(Theme.secondary)
            }
        }
        .goodnotesSheet()
        .navigationTitle("Google Calendar")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                Button("Fertig") { dismiss() }
            }
        }
    }
}

@MainActor struct OutlookIntegrationView: View {
    @Environment(\.dismiss) private var dismiss
    @ObservedObject var settings: GoodnotesSettingsStore

    var body: some View {
        Form {
            Section {
                Toggle("Outlook (Personal) verbinden", isOn: $settings.state.outlookConnected)
                    .listRowBackground(Theme.pill)
                if settings.state.outlookConnected {
                    HStack {
                        Text("Konto")
                        Spacer()
                        TextField("name@outlook.com", text: $settings.state.outlookAccount)
                            .multilineTextAlignment(.trailing)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                            .keyboardType(.emailAddress)
                    }
                    .listRowBackground(Theme.pill)

                    Toggle("Termine mit Notizbüchern verknüpfen", isOn: $settings.state.outlookSyncEvents)
                        .listRowBackground(Theme.pill)
                }
            } footer: {
                Text("Synchronisiere Termine aus deinem persönlichen Outlook-Kalender für schnelle Meeting- und Tagesnotizen.")
                    .foregroundStyle(Theme.secondary)
            }
        }
        .goodnotesSheet()
        .navigationTitle("Outlook (Personal)")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                Button("Fertig") { dismiss() }
            }
        }
    }
}
