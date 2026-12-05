import XCTest
@testable import NullMini

@MainActor final class NotificationsAndFolderTests: XCTestCase {
    private func makeIsolatedDefaults() -> (UserDefaults, String) {
        let suite = "studio.nullmini.tests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        return (defaults, suite)
    }

    private func cleanupDefaults(suite: String) {
        UserDefaults.standard.removePersistentDomain(forName: suite)
    }

    // MARK: - NotificationStore Tests

    func testNotificationStoreSelectAllAndToggleSelectAll() {
        let (defaults, suite) = makeIsolatedDefaults()
        defer { cleanupDefaults(suite: suite) }

        let now = Date()
        let n1 = AppNotification(id: "n-1", title: "Sync fertig", message: "2 hochgeladen", timestamp: now.addingTimeInterval(-60), isRead: false)
        let n2 = AppNotification(id: "n-2", title: "Neues Dokument", message: "Mathe erstellt", timestamp: now, isRead: true)
        let n3 = AppNotification(id: "n-3", title: "Archiviert", message: "Alt", timestamp: now.addingTimeInterval(-120), isRead: true, isArchived: true)

        let store = NotificationStore(defaults: defaults, initialItems: [n1, n2, n3])
        XCTAssertEqual(store.activeItems.map(\.id), ["n-2", "n-1"])
        XCTAssertEqual(store.archivedItems.map(\.id), ["n-3"])
        XCTAssertEqual(store.unreadCount, 1)

        store.toggleSelectionMode()
        XCTAssertTrue(store.isSelecting)
        XCTAssertFalse(store.allActiveSelected)

        store.toggleSelectAll()
        XCTAssertTrue(store.allActiveSelected)
        XCTAssertEqual(store.activeSelectedIDs, Set(["n-1", "n-2"]))

        store.toggleSelectAll()
        XCTAssertFalse(store.allActiveSelected)
        XCTAssertTrue(store.activeSelectedIDs.isEmpty)

        store.toggleSelectionMode()
        XCTAssertFalse(store.isSelecting)
    }

    func testNotificationStoreMarkReadUnreadAndArchive() {
        let (defaults, suite) = makeIsolatedDefaults()
        defer { cleanupDefaults(suite: suite) }

        let n1 = AppNotification(id: "a", title: "Eins", message: "Text 1", isRead: false)
        let n2 = AppNotification(id: "b", title: "Zwei", message: "Text 2", isRead: false)
        let store = NotificationStore(defaults: defaults, initialItems: [n1, n2])

        XCTAssertEqual(store.unreadCount, 2)

        store.toggleSelectionMode()
        store.toggleSelect("a")
        store.markSelectedRead()
        XCTAssertFalse(store.isSelecting)
        XCTAssertEqual(store.unreadCount, 1)
        XCTAssertTrue(store.activeItems.first(where: { $0.id == "a" })?.isRead == true)

        store.toggleSelectionMode()
        store.toggleSelect("a")
        store.markSelectedUnread()
        XCTAssertEqual(store.unreadCount, 2)
        XCTAssertTrue(store.activeItems.first(where: { $0.id == "a" })?.isRead == false)

        store.toggleSelectionMode()
        store.selectAll()
        store.archiveSelected()
        XCTAssertFalse(store.isSelecting)
        XCTAssertTrue(store.activeItems.isEmpty)
        XCTAssertEqual(store.archivedItems.count, 2)
        XCTAssertEqual(store.unreadCount, 0)

        // Cannot enter selection mode when there are no active notifications.
        store.toggleSelectionMode()
        XCTAssertFalse(store.isSelecting)

        // Unarchiving brings the notification back.
        store.unarchive("a")
        XCTAssertEqual(store.activeItems.map(\.id), ["a"])
    }

    func testNotificationStorePersistsAcrossInstances() throws {
        let (defaults, suite) = makeIsolatedDefaults()
        defer { cleanupDefaults(suite: suite) }

        let key = "test.notifications.persist"
        let store = NotificationStore(defaults: defaults, storageKey: key)
        store.post(title: "Backup erstellt", message: "Alle Notizbücher gesichert.", category: .sync)
        store.post(title: "Import abgeschlossen", message: "Biologie.goodnotes importiert.", category: .document)

        let firstID = try XCTUnwrap(store.activeItems.first?.id)
        store.markRead([firstID])

        let reloaded = NotificationStore(defaults: defaults, storageKey: key)
        XCTAssertEqual(reloaded.activeItems.count, 2)
        XCTAssertEqual(reloaded.unreadCount, 1)
        XCTAssertTrue(reloaded.activeItems.first(where: { $0.id == firstID })?.isRead == true)

        reloaded.archive([firstID])
        let reloadedAfterArchive = NotificationStore(defaults: defaults, storageKey: key)
        XCTAssertEqual(reloadedAfterArchive.activeItems.count, 1)
        XCTAssertEqual(reloadedAfterArchive.archivedItems.count, 1)
    }

    // MARK: - FolderAppearanceStore & Customization Tests

    func testFolderAppearanceStoreSaveLoadAndReset() {
        let (defaults, suite) = makeIsolatedDefaults()
        defer { cleanupDefaults(suite: suite) }

        let key = "test.folder.appearances"
        let store = FolderAppearanceStore(defaults: defaults, storageKey: key)

        XCTAssertNil(store.appearance(for: "folder-math"))
        XCTAssertEqual(store.effectiveColor(for: "folder-math", fallback: "#34C759"), "#34C759")
        XCTAssertNil(store.effectiveSymbol(for: "folder-math", fallback: nil))

        store.setColor("display-p3:#3A5AAA", for: "folder-math")
        store.setSymbol("function", for: "folder-math")

        XCTAssertEqual(store.effectiveColor(for: "folder-math", fallback: "#34C759"), "display-p3:#3A5AAA")
        XCTAssertEqual(store.effectiveSymbol(for: "folder-math", fallback: nil), "function")

        // Verify persistence across a new store instance.
        let reloaded = FolderAppearanceStore(defaults: defaults, storageKey: key)
        XCTAssertEqual(reloaded.appearance(for: "folder-math"), FolderAppearance(colorHex: "display-p3:#3A5AAA", symbolName: "function"))

        // Resetting symbol keeps color.
        reloaded.setSymbol(nil, for: "folder-math")
        XCTAssertEqual(reloaded.effectiveColor(for: "folder-math", fallback: "#34C759"), "display-p3:#3A5AAA")
        XCTAssertNil(reloaded.effectiveSymbol(for: "folder-math", fallback: nil))

        // Resetting folder removes entry completely.
        reloaded.reset(for: "folder-math")
        XCTAssertNil(reloaded.appearance(for: "folder-math"))

        let reloadedAfterReset = FolderAppearanceStore(defaults: defaults, storageKey: key)
        XCTAssertNil(reloadedAfterReset.appearance(for: "folder-math"))
    }

    func testFolderThumbnailViewResolvesCustomAppearanceAndFallback() {
        let (defaults, suite) = makeIsolatedDefaults()
        defer { cleanupDefaults(suite: suite) }

        let appearanceStore = FolderAppearanceStore(defaults: defaults)
        let folder = LibraryItem(id: "folder-bio", title: "Biologie", folder: true, color: "#34C759", symbol: nil)

        let defaultThumb = FolderThumbnailView(item: folder, appearanceStore: appearanceStore)
        XCTAssertEqual(defaultThumb.resolvedColor, "#34C759")
        XCTAssertNil(defaultThumb.resolvedSymbol)

        appearanceStore.setColor("display-p3:#316F29", for: folder.id)
        appearanceStore.setSymbol("leaf.fill", for: folder.id)

        let customizedThumb = FolderThumbnailView(item: folder, appearanceStore: appearanceStore)
        XCTAssertEqual(customizedThumb.resolvedColor, "display-p3:#316F29")
        XCTAssertEqual(customizedThumb.resolvedSymbol, "leaf.fill")
    }

    func testFolderPresetsCategoriesAndWindowActivity() {
        let presets = FolderColorPreset.curated
        XCTAssertEqual(presets.count, ReferenceLayout.folderPalette.count)
        XCTAssertEqual(Set(presets.map(\.id)).count, presets.count)

        let categories = FolderSymbolCategory.all
        XCTAssertFalse(categories.isEmpty)
        for category in categories {
            XCTAssertFalse(category.title.isEmpty)
            XCTAssertFalse(category.symbols.isEmpty)
        }

        let activity = FolderWindowLauncher.userActivity(for: "folder-42", title: "Physik")
        XCTAssertEqual(activity.activityType, FolderWindowLauncher.folderActivityType)
        XCTAssertEqual(activity.title, "Physik")
        XCTAssertEqual(activity.userInfo?[FolderWindowLauncher.folderIDUserInfoKey] as? String, "folder-42")
        XCTAssertEqual(activity.userInfo?[FolderWindowLauncher.folderTitleUserInfoKey] as? String, "Physik")
    }
}
