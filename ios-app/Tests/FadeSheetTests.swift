import XCTest
import SwiftUI
import UIKit
@testable import NullMini

@MainActor final class FadeSheetTests: XCTestCase {
    private func wait(_ condition: () -> Bool) async throws {
        for _ in 0..<1000 {
            if condition() { return }
            try await Task.sleep(for: .milliseconds(10))
        }
        XCTFail("timed out")
    }

    func testExportWindowFadesInAndItsBindingFollows() async throws {
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: scene)
        let anchor = UIViewController()
        window.rootViewController = anchor
        window.makeKeyAndVisible()
        defer { window.isHidden = true }
        let presenter = FadeSheetPresenter()
        var resets = 0
        func update(_ id: String?) {
            presenter.update(anchor: anchor, id: id.map { AnyHashable($0) }, content: { AnyView(Color.black) }, reset: { resets += 1 })
        }

        update("a")
        try await wait { presenter.host != nil && presenter.host?.isBeingPresented == false }
        let host = try XCTUnwrap(presenter.host)
        XCTAssertTrue(anchor.presentedViewController === host)
        XCTAssertEqual(host.modalPresentationStyle, .formSheet)
        XCTAssertEqual(host.modalTransitionStyle, .crossDissolve)
        XCTAssertEqual(host.preferredContentSize, FadeSheetHost.size)

        update(nil)
        try await wait { anchor.presentedViewController == nil }
        XCTAssertNil(presenter.host)
        XCTAssertEqual(resets, 0, "the binding was already empty")

        update("b")
        try await wait { presenter.host != nil && presenter.host?.isBeingPresented == false }
        // Dismissed from outside, as by a tap on the dimmed screen.
        anchor.dismiss(animated: true)
        try await wait { resets == 1 }
        XCTAssertNil(presenter.host)
    }
}
