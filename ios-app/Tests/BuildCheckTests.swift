import XCTest
@testable import NullMini

final class BuildCheckTests: XCTestCase {
    func testPackagedFileInventory() {
        let assets = InstalledAssets(hasFile: { _ in true }, hasFont: { _ in true })
        XCTAssertEqual(Set(InstalledAssets.expected).count, 54)
        XCTAssertEqual(assets.count, 54)
        XCTAssertEqual(assets.details, "Originaldateien 54/54 · Schriften 3/3")
    }

    func testReportDistinguishesMissingFilesFromUnloadedFonts() {
        let assets = InstalledAssets(hasFile: { $0 != "Templates/grid.svg" }, hasFont: { $0 != "Roobert-Medium" })
        XCTAssertEqual(assets.missing, ["Templates/grid.svg"])
        XCTAssertEqual(assets.unloaded, ["Roobert-Medium"])
        XCTAssertEqual(assets.summary, "Originaldateien 53/54 · Schriften 2/3")
        XCTAssertTrue(assets.details.contains("Roobert-Medium"))
        XCTAssertTrue(assets.details.contains("Templates/grid.svg"))
    }

    func testFramePercentilesAndStalls() {
        var frames = FrameTimings()
        frames.record(seconds: .nan)
        frames.record(seconds: -1)
        XCTAssertEqual(frames.percentile(95), "n/a")
        XCTAssertEqual(frames.count, 0)
        for _ in 0..<94 { frames.record(seconds: 1.0 / 60) }
        for _ in 0..<5 { frames.record(seconds: 0.05) }
        frames.record(seconds: 1.25)
        XCTAssertEqual(frames.count, 100)
        XCTAssertEqual(frames.stalls, 6)
        XCTAssertEqual(frames.percentile(50), "17")
        XCTAssertEqual(frames.percentile(95), "50")
        XCTAssertEqual(frames.percentile(99), "50")
        XCTAssertEqual(frames.percentile(100), "≥1000")
        XCTAssertEqual(frames.worst, 1250)
    }

    func testEligibility() {
        let sha = String(repeating: "a", count: 40)
        func result(_ number: Int?, conclusion: String = "success", branch: String = "main", expired: Bool = false) -> BuildCheck.Decision {
            let run = BuildCheck.Run(id: 1, run_number: 4, head_branch: branch, head_sha: sha, status: "completed", conclusion: conclusion, path: ".github/workflows/ios-build.yml", head_repository: .init(full_name: BuildCheck.repo))
            return BuildCheck.decide(run, sha: sha, installed: number, revision: nil,
                                     artifacts: [.init(name: "NullMini-ipa", expired: expired, size_in_bytes: 10)])
        }
        XCTAssertEqual(result(2), .update)
        XCTAssertEqual(result(4), .current)
        XCTAssertEqual(result(nil), .unknown)
        XCTAssertEqual(result(2, conclusion: "failure"), .unavailable)
        XCTAssertEqual(result(2, branch: "other"), .unavailable)
        XCTAssertEqual(result(2, expired: true), .unavailable)
    }
}
