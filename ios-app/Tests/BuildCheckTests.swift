import XCTest
@testable import NullMini

final class BuildCheckTests: XCTestCase {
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
