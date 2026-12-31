import XCTest
@testable import NullMini

final class ConstructionGuideTests: XCTestCase {
    func testPaperSpacingAndZoom() throws {
        for paper in ["grid", "grid5mm"] {
            let step = try XCTUnwrap(ConstructionGuides.spacing(paper))
            let hit = CGPoint(x: 8 + step * 3, y: 8 + step)
            for zoom: CGFloat in [1, 4] {
                let p = CGPoint(x: hit.x + 5 / zoom, y: hit.y)
                XCTAssertEqual(ConstructionGuides.intersection(p, paper: paper, tolerance: 12 / zoom), hit)
                XCTAssertNil(ConstructionGuides.intersection(p, paper: paper, tolerance: 0))
            }
        }
        XCTAssertNil(ConstructionGuides.spacing("lined"))
    }

    func testParallelPerpendicularAndAngle() throws {
        let line = PageShape(kind: .freehand, vertices: [.init(x: 0, y: 0), .init(x: 90, y: 0)], closed: false, strokeColor: "#000000", strokeWidth: 1)
        func match(_ p: CGPoint) throws -> ConstructionGuides.Match {
            try XCTUnwrap(ConstructionGuides.direction(from: .zero, to: p, among: [line], degrees: 0, tolerance: 6))
        }
        XCTAssertTrue(try match(CGPoint(x: 2, y: 90)).rightAngle)
        XCTAssertFalse(try match(CGPoint(x: 90, y: 2)).rightAngle)
        let diagonal = try XCTUnwrap(ConstructionGuides.direction(from: .zero, to: CGPoint(x: 90, y: 91), among: [], degrees: 45, tolerance: 6))
        XCTAssertEqual(diagonal.end.x, diagonal.end.y, accuracy: 0.001)
    }
}
