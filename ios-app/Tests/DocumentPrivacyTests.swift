import LocalAuthentication
import XCTest
@testable import NullMini

@MainActor final class DocumentPrivacyTests: XCTestCase {
    private var protected: GoodnotesSettingsState {
        var settings = GoodnotesSettingsState()
        settings.documentPasscodeLockEnabled = true
        return settings
    }

    func testLibraryAndEveryOpenIncludingSameNotebookAndSecondScene() async {
        let first = DocumentAccess()
        let second = DocumentAccess()
        XCTAssertTrue(first.permits("A", settings: GoodnotesSettingsState()))
        XCTAssertFalse(first.permits(nil, settings: protected))
        await first.unlock(nil) { _ in true }
        XCTAssertTrue(first.permits(nil, settings: protected))
        XCTAssertFalse(first.permits("A", settings: protected))
        await first.unlock("A") { _ in true }
        XCTAssertTrue(first.permits("A", settings: protected))
        XCTAssertFalse(first.permits("B", settings: protected))
        XCTAssertFalse(second.permits("A", settings: protected))
        first.destinationChanged()
        XCTAssertTrue(first.permits(nil, settings: protected))
        XCTAssertFalse(first.permits("A", settings: protected))
        first.lock()
        XCTAssertFalse(first.permits(nil, settings: protected))
    }

    func testBackgroundPolicyGrantsOnlyUntilSceneLocks() async {
        var settings = protected
        settings.documentRelockPolicy = .background
        let scene = DocumentAccess()
        await scene.unlock("A") { _ in true }
        scene.destinationChanged()
        XCTAssertTrue(scene.permits("B", settings: settings))
        scene.lock()
        XCTAssertFalse(scene.permits("B", settings: settings))
        XCTAssertFalse(scene.permits(nil, settings: settings))
    }

    func testCancellationUnavailableAndLateRepliesStayLocked() async {
        let scene = DocumentAccess()
        await scene.unlock("A") { _ in
            throw NSError(domain: LAError.errorDomain, code: LAError.Code.userCancel.rawValue)
        }
        XCTAssertFalse(scene.permits("A", settings: protected))
        XCTAssertTrue(scene.message?.contains("abgebrochen") == true)
        await scene.unlock("A") { _ in false }
        XCTAssertEqual(scene.message, DocumentAccess.unavailableMessage)
        XCTAssertFalse(scene.permits("A", settings: protected))
        await scene.unlock("A") { _ in scene.lock(); return true }
        XCTAssertFalse(scene.permits("A", settings: protected))
        await scene.unlock("A") { _ in scene.destinationChanged(); return true }
        XCTAssertFalse(scene.permits("A", settings: protected))
        XCTAssertFalse(scene.isAuthenticating)
    }

    func testLegacySettingsAndRelockPersistence() throws {
        let suite = "studio.nullmini.tests.privacy.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        // Build 18 had the lock switch but no relock policy.
        let legacy = try JSONEncoder().encode(protected)
        XCTAssertFalse(String(decoding: legacy, as: UTF8.self).contains("documentRelockPolicy"))
        defaults.set(legacy, forKey: GoodnotesSettingsStore.storageKey)
        let store = GoodnotesSettingsStore(defaults: defaults)
        XCTAssertTrue(store.state.documentPasscodeLockEnabled)
        XCTAssertEqual(store.state.relockPolicy, .eachOpen)
        XCTAssertTrue(store.state.concealPreviews)
        store.state.documentRelockPolicy = .background
        store.state.documentPasscodeLockEnabled = false
        XCTAssertFalse(store.state.concealPreviews)
        store.state.hidePreviewsInAppSwitcher = true
        let reloaded = GoodnotesSettingsStore(defaults: defaults)
        XCTAssertEqual(reloaded.state.relockPolicy, .background)
        XCTAssertTrue(reloaded.state.concealPreviews)
        reloaded.resetToDefaults()
        XCTAssertFalse(reloaded.state.concealPreviews)
        XCTAssertEqual(reloaded.state.relockPolicy, .eachOpen)
    }

    func testUnknownSettingsValueDoesNotTurnOffPrivacy() throws {
        let suite = "studio.nullmini.tests.privacy.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let data = try JSONSerialization.data(withJSONObject: [
            "documentPasscodeLockEnabled": true,
            "hidePreviewsInAppSwitcher": true,
            "stripMetadataOnExport": true,
            "documentRelockPolicy": "futurePolicy"
        ] as [String: Any])
        defaults.set(data, forKey: GoodnotesSettingsStore.storageKey)
        let store = GoodnotesSettingsStore(defaults: defaults)
        XCTAssertTrue(store.state.documentPasscodeLockEnabled)
        XCTAssertTrue(store.state.hidePreviewsInAppSwitcher)
        XCTAssertTrue(store.state.stripMetadataOnExport)
        XCTAssertEqual(store.state.relockPolicy, .eachOpen)
    }
}
