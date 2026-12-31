import XCTest
@testable import NullMini

@MainActor final class WritingProfileTests: XCTestCase {
    func testNotebookIsolationAndResetToCurrentGlobalPreferences() throws {
        let suite = UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        var a = ToolSettingsStore.load(for: "A", defaults: defaults)
        XCTAssertFalse(ToolSettingsStore.usesProfile("A", defaults: defaults))
        ToolSettingsStore.setProfile(a, for: "A", defaults: defaults)
        a.penStyle = .brush
        a.pressureMode = .unavailable
        a.pressure = 0.1
        a.stabilization = 0.52
        a.color = "#AA4411"
        a.finger = true
        a.readOnly = true
        a.hiddenToolbarItems = ["audio"]
        ToolSettingsStore.save(a, for: "A", defaults: defaults)

        var b = ToolSettingsStore.load(for: "B", defaults: defaults)
        XCTAssertEqual(b.penStyle, .ballpoint)
        XCTAssertEqual(b.pressureMode, .automatic)
        XCTAssertFalse(b.finger)
        XCTAssertNotEqual(b.color, a.color)
        XCTAssertEqual(b.hiddenToolbarItems, ["audio"])
        b.penStyle = .fountain
        b.pressure = 0.85
        b.tool = .eraser
        ToolSettingsStore.save(b, for: "B", defaults: defaults)

        var restored = ToolSettingsStore.load(for: "A", defaults: defaults)
        XCTAssertFalse(restored.readOnly)
        XCTAssertEqual(restored.tool, .eraser)
        restored.tool = .pen
        XCTAssertEqual(restored.color, a.color)
        XCTAssertEqual(restored.pressureMode, .unavailable)
        XCTAssertEqual(restored.stabilization, 0.52)
        XCTAssertEqual(restored.penStyle, .brush)
        XCTAssertEqual(restored.pressure, 0.1)
        ToolSettingsStore.setProfile(nil, for: "A", defaults: defaults)
        XCTAssertEqual(ToolSettingsStore.load(for: "A", defaults: defaults), b)
    }

    func testResetAlsoClearsEditorDisplayOverrides() throws {
        let suite = UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let store = GoodnotesSettingsStore(defaults: defaults)
        store.state.stripMetadataOnExport = true
        defaults.set(false, forKey: "nullmini.editor.showPageNumber")
        defaults.set("bottom", forKey: "nullmini.editor.toolbarPosition")
        XCTAssertTrue(GoodnotesSettingsStore(defaults: defaults).state.stripMetadataOnExport)
        store.resetToDefaults()
        XCTAssertNil(defaults.object(forKey: "nullmini.editor.showPageNumber"))
        XCTAssertNil(defaults.object(forKey: "nullmini.editor.toolbarPosition"))
        XCTAssertEqual(GoodnotesSettingsStore(defaults: defaults).state, GoodnotesSettingsState())
    }
}
