import XCTest
import UIKit
@testable import NullMini

final class ReferenceShelfTests: XCTestCase {
    func testPortablePicture() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let picture = UIGraphicsImageRenderer(size: CGSize(width: 8, height: 8)).image { _ in }
        let file = try PageImageDisk.writeAsset(picture, directory: root)
        var clip = LassoClipboardBundle(images: [PageImage(file: file, x: 2, y: 3, width: 8, height: 8)])
        try clip.collectAssets(in: root)
        try FileManager.default.removeItem(at: root.appendingPathComponent(file))
        try clip.installAssets(in: root)
        XCTAssertNotEqual(file, clip.images.first?.file)
        XCTAssertNotNil(PageImageDisk.loadAsset(clip.images[0].file, directory: root))
    }
}
