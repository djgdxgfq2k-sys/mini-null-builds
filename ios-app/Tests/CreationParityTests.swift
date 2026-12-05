import XCTest
@testable import NullMini

final class CreationParityTests: XCTestCase {
    private let paperNames = ["Leer", "Gepunktet", "Kariert", "Liniert schmal", "Liniert breit"]
    private let paperColors = ["#FFFFFF", "display-p3:#EEEEC5", "display-p3:#3F3B3B", "#1B1C1C"]

    func testPaperTemplateAccessibilityLabelsAreCleanGerman() {
        XCTAssertEqual(PaperColorNaming.templateLabel(paperName: "Gepunktet", color: "#FFFFFF"), "Gepunktet (Weiß)")
        XCTAssertEqual(PaperColorNaming.templateLabel(paperName: "Gepunktet", color: "display-p3:#EEEEC5"), "Gepunktet (Gelb)")
        XCTAssertEqual(PaperColorNaming.templateLabel(paperName: "Gepunktet", color: "display-p3:#3F3B3B"), "Gepunktet (Dunkel)")
        XCTAssertEqual(PaperColorNaming.templateLabel(paperName: "Kariert", color: "#1B1C1C"), "Kariert (Dunkel)")

        for paperName in paperNames {
            for color in paperColors {
                let label = PaperColorNaming.templateLabel(paperName: paperName, color: color)
                XCTAssertFalse(label.contains("#"), "Template label should not leak raw hex: \(label)")
                XCTAssertFalse(label.lowercased().contains("display-p3:"), "Template label should not leak display-p3 prefix: \(label)")
                XCTAssertTrue(label.hasPrefix(paperName + " (") && label.hasSuffix(")"), "Unexpected template label format: \(label)")
            }
        }
    }

    func testCoverAndFolderColorLabelsNeverLeakHexOrColorSpace() {
        for coverColor in NotebookCover.colors {
            let label = PaperColorNaming.coverColorLabel(for: coverColor)
            XCTAssertTrue(label.hasPrefix("Umschlagfarbe "), "Cover label should start with Umschlagfarbe: \(label)")
            XCTAssertFalse(label.contains("#"), "Cover label should not contain #: \(label)")
            XCTAssertFalse(label.lowercased().contains("display-p3:"), "Cover label should not contain display-p3: \(label)")
            XCTAssertNotEqual(label, "Umschlagfarbe Eigene Farbe", "All built-in cover colors should have named German labels: \(coverColor)")
        }

        for folderColor in ReferenceLayout.folderPalette {
            let label = PaperColorNaming.folderColorLabel(for: folderColor)
            XCTAssertTrue(label.hasPrefix("Ordnerfarbe "), "Folder color label should start with Ordnerfarbe: \(label)")
            XCTAssertFalse(label.contains("#"), "Folder color label should not contain #: \(label)")
            XCTAssertFalse(label.lowercased().contains("display-p3:"), "Folder color label should not contain display-p3: \(label)")
            XCTAssertNotEqual(label, "Ordnerfarbe Eigene Farbe", "All built-in folder palette colors should have named German labels: \(folderColor)")
        }
    }

    func testUnknownCustomColorFallsBackCleanly() {
        let customHex = "display-p3:#123456"
        XCTAssertEqual(PaperColorNaming.localizedName(for: customHex), "Eigene Farbe")
        let label = PaperColorNaming.templateLabel(paperName: "Leer", color: customHex)
        XCTAssertEqual(label, "Leer (Eigene Farbe)")
        XCTAssertFalse(label.contains("#"))
        XCTAssertFalse(label.lowercased().contains("display-p3:"))
    }

    func testFolderSymbolLabelsAreLocalizedGerman() {
        XCTAssertEqual(PaperColorNaming.folderSymbolLabel(for: nil), "Kein Symbol")
        XCTAssertEqual(PaperColorNaming.folderSymbolLabel(for: ""), "Kein Symbol")
        XCTAssertEqual(PaperColorNaming.folderSymbolLabel(for: "book"), "Buch")
        XCTAssertEqual(PaperColorNaming.folderSymbolLabel(for: "folder-symbols/folder_icon_graduation"), "Studium")
        XCTAssertEqual(PaperColorNaming.folderSymbolLabel(for: "unknown-icon"), "Symbol")

        let knownSymbols = [
            "atom", "apple", "banknote", "beaker", "book", "briefcase", "building",
            "calculator", "codesnippet", "compass", "file", "globe", "graduation",
            "moonstar", "musicnote", "palette", "scales", "settings", "smile"
        ]
        for symbol in knownSymbols {
            let label = PaperColorNaming.folderSymbolLabel(for: "folder-symbols/folder_icon_" + symbol)
            XCTAssertFalse(label.contains("folder-symbols"), "Symbol label should not leak asset path: \(label)")
            XCTAssertNotEqual(label, "Symbol", "Known symbol \(symbol) should have a specific German label")
        }
    }

    func testCreationConfirmCancelAndLanguageNamingHelpers() {
        XCTAssertEqual(CreationAccessibility.createLabel, "Erstellen")
        XCTAssertEqual(CreationAccessibility.cancelLabel, "Abbrechen")
        XCTAssertEqual(CreationAccessibility.closeLabel, "Schließen")
        XCTAssertEqual(CreationAccessibility.createWhiteboardLabel, "Whiteboard erstellen")
        XCTAssertNotEqual(CreationAccessibility.createLabel, "Selected")
        XCTAssertNotEqual(CreationAccessibility.cancelLabel, "Close")

        XCTAssertEqual(CreationAccessibility.localizedLanguageLabel(for: "Auto Detect"), "Automatisch")
        XCTAssertEqual(CreationAccessibility.localizedLanguageLabel(for: "Deutsch"), "Deutsch")
        XCTAssertEqual(CreationAccessibility.localizedLanguageLabel(for: "English"), "English")
    }
}
