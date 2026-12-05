import XCTest
import SwiftUI
@testable import NullMini

@MainActor final class EditorParityTests: XCTestCase {
    func testGermanEditorChromeAndToolLabels() {
        XCTAssertEqual(EditorChromeLabels.fillBucket, "Fülleimer")
        XCTAssertNotEqual(EditorChromeLabels.fillBucket, "Milcheimer")

        XCTAssertEqual(DocumentSidebar.moreMenuLabel, "Mehr")
        XCTAssertNotEqual(DocumentSidebar.moreMenuLabel, "More")
        XCTAssertEqual(DocumentSidebar.closeSidebarLabel, "Seitenleiste schließen")

        XCTAssertEqual(EditorChromeLabels.assistant, "KI-Assistent")
        XCTAssertNotEqual(EditorChromeLabels.assistant, "Goodnotes AI")

        XCTAssertEqual(EditorChromeLabels.drawShape, "Formen zeichnen")
        XCTAssertEqual(EditorChromeLabels.tape, "Klebeband")
        XCTAssertEqual(EditorChromeLabels.editMode, "Bearbeitungsmodus")
        XCTAssertEqual(EditorChromeLabels.readOnlyMode, "Nur lesen")
    }

    func testToolOptionsPanelTitlesUseGermanLabels() {
        var settings = ToolSettings()
        XCTAssertEqual(ToolOptionsView.panelTitle(for: .shapes, settings: settings), "Formen zeichnen")
        XCTAssertEqual(ToolOptionsView.panelTitle(for: .eraser, settings: settings), "Radierertyp")
        XCTAssertEqual(ToolOptionsView.panelTitle(for: .lasso, settings: settings), "Lasso-Werkzeug")

        settings.tape = false
        XCTAssertEqual(ToolOptionsView.panelTitle(for: .marker, settings: settings), "Textmarker")

        settings.tape = true
        XCTAssertEqual(ToolOptionsView.panelTitle(for: .marker, settings: settings), "Klebeband")
    }

    func testDocumentPopoversMatchGoodnotesGermanSections() {
        XCTAssertEqual(EditorChromeLabels.documentOptions, "Dokumentoptionen")
        XCTAssertEqual(EditorChromeLabels.sidebar, "Seitenleiste")
        XCTAssertEqual(EditorChromeLabels.share, "Teilen")
        XCTAssertEqual(EditorChromeLabels.more, "Mehr")

        XCTAssertEqual(ExportPopover.title, "Teilen und Exportieren")
        XCTAssertEqual(ExportPopover.exportSectionTitle, "Exportieren")
        XCTAssertEqual(ExportPopover.notebookSectionTitle, "Notizbuch")

        XCTAssertEqual(DocumentMorePopover.title, "Mehr")
        XCTAssertEqual(DocumentMorePopover.clearSectionTitle, "Seite leeren oder löschen")
        XCTAssertEqual(DocumentMorePopover.documentOptionsSectionTitle, "Dokumentoptionen")
    }

    func testBearbeitungsmodusStateTransitions() {
        var settings = ToolSettings()
        XCTAssertFalse(settings.readOnly)

        let initial = EditorEditModeTransition(readOnly: settings.readOnly)
        XCTAssertTrue(initial.showsDrawingTools)
        XCTAssertTrue(initial.showsFloatingControls)
        XCTAssertEqual(initial.toolbarAssetName, "navbar/pen_selected")
        XCTAssertEqual(initial.accessibilityLabel, "Bearbeitungsmodus")
        XCTAssertEqual(initial.accessibilityValue, "Aktiv")

        // Entering read-only mode collapses the drawing tool strip and floating controls.
        let readOnly = EditorEditModeTransition.applyToggle(to: &settings)
        XCTAssertTrue(settings.readOnly)
        XCTAssertTrue(readOnly.readOnly)
        XCTAssertFalse(readOnly.showsDrawingTools)
        XCTAssertFalse(readOnly.showsFloatingControls)
        XCTAssertEqual(readOnly.toolbarAssetName, "navbar/pen")
        XCTAssertEqual(readOnly.accessibilityValue, "Nur lesen")

        // Toggling back restores editing mode and the drawing tool strip.
        let restored = EditorEditModeTransition.applyToggle(to: &settings)
        XCTAssertFalse(settings.readOnly)
        XCTAssertFalse(restored.readOnly)
        XCTAssertTrue(restored.showsDrawingTools)
        XCTAssertTrue(restored.showsFloatingControls)
        XCTAssertEqual(restored.toolbarAssetName, "navbar/pen_selected")
        XCTAssertEqual(restored.accessibilityValue, "Aktiv")
    }

    func testEditModeToolbarIconsExistInOriginalAssets() throws {
        try XCTSkipIf(
            OriginalAssets.image("navbar/pen", in: OriginalAssets.toolbar) == nil
                && Bundle.main.url(forResource: "OriginalAssets", withExtension: nil) == nil,
            "OriginalAssets are local-only and excluded from public CI builds"
        )
        XCTAssertNotNil(OriginalAssets.image("navbar/pen", in: OriginalAssets.toolbar))
        XCTAssertNotNil(OriginalAssets.image("navbar/pen_selected", in: OriginalAssets.toolbar))
    }
}
