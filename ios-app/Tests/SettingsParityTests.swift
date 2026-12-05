import XCTest
@testable import NullMini

@MainActor final class SettingsParityTests: XCTestCase {
    private var suiteName: String!
    private var defaults: UserDefaults!

    override func setUp() {
        super.setUp()
        suiteName = "studio.nullmini.tests.settings.\(UUID().uuidString)"
        defaults = UserDefaults(suiteName: suiteName)!
        defaults.removePersistentDomain(forName: suiteName)
    }

    override func tearDown() {
        defaults.removePersistentDomain(forName: suiteName)
        defaults = nil
        suiteName = nil
        super.tearDown()
    }

    func testDefaultsMatchGoodnotesBaseline() {
        let store = GoodnotesSettingsStore(defaults: defaults)
        let state = store.state

        // Dokumentbearbeitung
        XCTAssertTrue(state.autoLockEnabled)
        XCTAssertTrue(state.statusBarVisible)
        XCTAssertTrue(state.pullToAddPage)
        XCTAssertEqual(state.scrollingDirection, .vertical)
        XCTAssertTrue(state.openDocumentsAsTabs)

        // Datenschutz des Dokuments
        XCTAssertFalse(state.documentPasscodeLockEnabled)
        XCTAssertFalse(state.hidePreviewsInAppSwitcher)
        XCTAssertFalse(state.stripMetadataOnExport)

        // Stylus- & Handballenerkennung
        XCTAssertEqual(state.writingPosture, .rightBottom)
        XCTAssertEqual(state.palmRejectionSensitivity, .medium)
        XCTAssertEqual(state.pencilDoubleTapAction, .switchToEraser)
        XCTAssertEqual(state.pencilSqueezeAction, .showToolPalette)
        XCTAssertTrue(state.singleFingerPanning)

        // Sprache & Handschrifterkennung & Schreibhilfen
        XCTAssertEqual(state.handwritingLanguage, "de-DE")
        XCTAssertEqual(state.aiResponseLanguage, "auto")
        XCTAssertTrue(state.indexPDFAndHandwriting)
        XCTAssertFalse(state.contributeHandwriting)
        XCTAssertTrue(state.spellcheckForNewDocuments)
        XCTAssertTrue(state.customWords.isEmpty)

        // Benachrichtigungen
        XCTAssertTrue(state.notificationsEnabled)
        XCTAssertTrue(state.sharedDocumentUpdates)
        XCTAssertTrue(state.backupAlerts)
        XCTAssertFalse(state.studyReminders)

        // Cloud & Backup + Integrations
        XCTAssertTrue(state.cloudSyncEnabled)
        XCTAssertFalse(state.autoBackupEnabled)
        XCTAssertEqual(state.autoBackupProvider, .dellServer)
        XCTAssertEqual(state.autoBackupFormat, .nullminiAndPDF)
        XCTAssertEqual(state.autoBackupFolderName, "NullMini Backups")
        XCTAssertFalse(state.googleCalendarConnected)
        XCTAssertFalse(state.outlookConnected)
    }

    func testSettingsPersistAcrossReloadAndResetToDefaults() {
        let store = GoodnotesSettingsStore(defaults: defaults)
        store.state.autoLockEnabled = false
        store.state.statusBarVisible = false
        store.state.pullToAddPage = false
        store.state.scrollingDirection = .horizontal
        store.state.writingPosture = .leftTop
        store.state.palmRejectionSensitivity = .high
        store.state.pencilDoubleTapAction = .showColorPalette
        store.state.pencilSqueezeAction = .switchLastUsed
        store.state.handwritingLanguage = "en-US"
        store.state.aiResponseLanguage = "de-DE"
        store.state.indexPDFAndHandwriting = false
        store.state.contributeHandwriting = true
        store.state.spellcheckForNewDocuments = false
        store.state.notificationsEnabled = false

        let reloaded = GoodnotesSettingsStore(defaults: defaults)
        XCTAssertEqual(reloaded.state, store.state)
        XCTAssertFalse(reloaded.state.autoLockEnabled)
        XCTAssertEqual(reloaded.state.scrollingDirection, .horizontal)
        XCTAssertEqual(reloaded.state.writingPosture, .leftTop)
        XCTAssertEqual(reloaded.state.palmRejectionSensitivity, .high)
        XCTAssertEqual(reloaded.state.handwritingLanguage, "en-US")
        XCTAssertTrue(reloaded.state.contributeHandwriting)

        reloaded.resetToDefaults()
        let afterReset = GoodnotesSettingsStore(defaults: defaults)
        XCTAssertEqual(afterReset.state, GoodnotesSettingsState())
    }

    func testCustomWordsTrimDeduplicateSortAndPersist() {
        let store = GoodnotesSettingsStore(defaults: defaults)

        XCTAssertFalse(store.addCustomWord("   "))
        XCTAssertTrue(store.addCustomWord("  Stochastik  "))
        XCTAssertTrue(store.addCustomWord("Analysis"))
        XCTAssertFalse(store.addCustomWord("stochastik"))
        XCTAssertTrue(store.addCustomWord("Mitochondrien"))

        XCTAssertEqual(store.state.customWords, ["Analysis", "Mitochondrien", "Stochastik"])

        store.removeCustomWord("Mitochondrien")
        XCTAssertEqual(store.state.customWords, ["Analysis", "Stochastik"])

        store.removeCustomWords(at: IndexSet(integer: 0))
        XCTAssertEqual(store.state.customWords, ["Stochastik"])

        let reloaded = GoodnotesSettingsStore(defaults: defaults)
        XCTAssertEqual(reloaded.state.customWords, ["Stochastik"])
    }

    func testCustomTemplateOrderingMoveAndDeletion() {
        let store = GoodnotesSettingsStore(defaults: defaults)
        let t1 = CustomTemplate(id: "tpl-1", title: "Millimeterpapier", fileName: "1.pdf", width: 595, height: 842)
        let t2 = CustomTemplate(id: "tpl-2", title: "Vokabeln", fileName: "2.pdf", width: 595, height: 842)
        let t3 = CustomTemplate(id: "tpl-3", title: "Notenblatt", fileName: "3.pdf", width: 595, height: 842)
        let all = [t1, t2, t3]

        XCTAssertEqual(store.orderedTemplates(from: all).map(\.id), ["tpl-1", "tpl-2", "tpl-3"])

        // Move "tpl-3" (index 2) to the front (destination 0).
        store.moveTemplates(fromOffsets: IndexSet(integer: 2), toOffset: 0, current: all)
        XCTAssertEqual(store.orderedTemplates(from: all).map(\.id), ["tpl-3", "tpl-1", "tpl-2"])

        // Newly imported template not yet in order is appended at the end.
        let t4 = CustomTemplate(id: "tpl-4", title: "Kalender", fileName: "4.pdf", width: 595, height: 842)
        XCTAssertEqual(store.orderedTemplates(from: all + [t4]).map(\.id), ["tpl-3", "tpl-1", "tpl-2", "tpl-4"])

        // Removing a deleted template cleans up persisted order.
        store.removeTemplateIDFromOrder("tpl-1")
        let reloaded = GoodnotesSettingsStore(defaults: defaults)
        XCTAssertEqual(reloaded.state.customTemplateOrder, ["tpl-3", "tpl-2"])
    }

    func testCloudBackupAndIntegrationsPersistence() {
        let store = GoodnotesSettingsStore(defaults: defaults)
        let backupDate = Date(timeIntervalSince1970: 1_765_000_000)

        store.state.cloudSyncEnabled = false
        store.state.syncOverCellular = true
        store.state.autoBackupEnabled = true
        store.state.autoBackupProvider = .googleDrive
        store.state.autoBackupFormat = .pdf
        store.state.autoBackupFolderName = "Schule Backups"
        store.state.autoBackupWifiOnly = false
        store.state.lastManualBackupDate = backupDate

        store.state.googleCalendarConnected = true
        store.state.googleCalendarAccount = "student@gmail.com"
        store.state.outlookConnected = true
        store.state.outlookAccount = "student@outlook.com"

        let reloaded = GoodnotesSettingsStore(defaults: defaults)
        XCTAssertFalse(reloaded.state.cloudSyncEnabled)
        XCTAssertTrue(reloaded.state.syncOverCellular)
        XCTAssertTrue(reloaded.state.autoBackupEnabled)
        XCTAssertEqual(reloaded.state.autoBackupProvider, .googleDrive)
        XCTAssertEqual(reloaded.state.autoBackupFormat, .pdf)
        XCTAssertEqual(reloaded.state.autoBackupFolderName, "Schule Backups")
        XCTAssertEqual(reloaded.state.lastManualBackupDate, backupDate)
        XCTAssertTrue(reloaded.state.googleCalendarConnected)
        XCTAssertEqual(reloaded.state.googleCalendarAccount, "student@gmail.com")
        XCTAssertTrue(reloaded.state.outlookConnected)
        XCTAssertEqual(reloaded.state.outlookAccount, "student@outlook.com")

        reloaded.resetSyncTimestamp()
        XCTAssertNil(reloaded.state.lastManualBackupDate)
        XCTAssertNil(reloaded.state.lastAutoBackupDate)
    }

    func testClearTemporaryCacheOnlyRemovesPrefixedTempFiles() throws {
        let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent("settings-cache-test-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let syncTemp = tempDir.appendingPathComponent("sync-up-123.nullmini")
        let backupTemp = tempDir.appendingPathComponent("backup-test.zip")
        let unrelated = tempDir.appendingPathComponent("keep-me.txt")
        try Data("a".utf8).write(to: syncTemp)
        try Data("b".utf8).write(to: backupTemp)
        try Data("c".utf8).write(to: unrelated)

        let store = GoodnotesSettingsStore(defaults: defaults)
        let removed = store.clearTemporaryCache(in: tempDir)

        XCTAssertEqual(removed, 2)
        XCTAssertFalse(FileManager.default.fileExists(atPath: syncTemp.path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: backupTemp.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: unrelated.path))
    }

    func testGoodnotesParityLabelsComplete() {
        XCTAssertEqual(
            GoodnotesSettingsSection.allCases.map(\.rawValue),
            [
                "Dokumentbearbeitung",
                "Datenschutz des Dokuments",
                "Stylus- & Handballenerkennung",
                "Sprache",
                "Handschrifterkennung",
                "Schreibhilfen",
                "Benachrichtigungseinstellungen",
                "Problembehebung"
            ]
        )
        XCTAssertEqual(
            LibraryProfileSheet.allCases.map(\.rawValue),
            [
                "Einstellungen",
                "Notizbuch-Vorlagen verwalten",
                "Cloud & Backup",
                "Integrations",
                "Über"
            ]
        )
        XCTAssertEqual(
            CloudBackupSection.allCases.map(\.rawValue),
            ["Cloud-Speicher", "Manuelles Backup", "Auto-Backup"]
        )
        XCTAssertEqual(
            IntegrationServiceKind.allCases.map(\.rawValue),
            ["Google Calendar", "Outlook (Personal)"]
        )
    }
}
