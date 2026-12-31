import XCTest
import CryptoKit
@testable import NullMini

final class PageSyncTests: XCTestCase {
    func testDeltaOmitsIdenticalAssetsAndListsOnlyLiveNames() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let asset = Data("shared".utf8)
        let digest = SHA256.hash(data: asset).map { String(format: "%02x", $0) }.joined()
        try asset.write(to: root.appendingPathComponent("shared.png"))
        try Data("changed".utf8).write(to: root.appendingPathComponent("one.drawing"))
        let inventory = PageSyncInventory(revision: "rev", files: ["nullmini/files/shared.png": digest, "nullmini/files/deleted": digest])
        let url = root.appendingPathComponent("patch.zip")
        try inventory.writeChanges(LibraryItem(title: "Probe", pages: [NotebookPage()]), from: root, to: url)
        let entries = try NotebookArchive.entries(url)
        XCTAssertNil(entries["nullmini/files/shared.png"])
        XCTAssertNotNil(entries["nullmini/files/one.drawing"])
        XCTAssertEqual(try JSONDecoder().decode([String].self, from: XCTUnwrap(entries["retain.json"])), ["nullmini/files/shared.png"])
    }
}
