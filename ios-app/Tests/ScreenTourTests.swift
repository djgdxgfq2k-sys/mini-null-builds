import XCTest
import SwiftUI
import UIKit
@testable import NullMini

/// Renders every main screen at iPad landscape size and attaches a PNG per screen ("tour-NN-name").
/// CI exports the attachments as the `ipad-reference-captures` artifact, so each build shows how the app looks.
/// Only checks that each screen renders something; layout assertions live in the other UI tests.
@MainActor final class ScreenTourTests: XCTestCase {
    private let ipad = CGSize(width: 1180, height: 820)
    private var root: URL!

    override func setUp() async throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent("tour-" + UUID().uuidString)
    }

    override func tearDown() async throws {
        try? FileManager.default.removeItem(at: root)
        UserDefaults.standard.removeObject(forKey: CompanionDefaults.hudVisibleKey)
    }

    func testTourLibraryAndEditor() async throws {
        let store = LibraryStore(root: root)
        await capture("tour-01-library", LibraryView().environmentObject(store))
        let book = try XCTUnwrap(store.items.first(where: { !$0.folder }))
        store.open(book.id)
        UserDefaults.standard.set(false, forKey: CompanionDefaults.hudVisibleKey)
        await capture("tour-02-editor", EditorView(bookID: book.id).environmentObject(store), wait: 900)
        UserDefaults.standard.set(true, forKey: CompanionDefaults.hudVisibleKey)
        await capture("tour-03-editor-companion-hud", EditorView(bookID: book.id).environmentObject(store), wait: 900)
    }

    func testTourSettings() async throws {
        let store = LibraryStore(root: root)
        await capture("tour-10-settings", GoodnotesSettingsSheet(store: store))
        await capture("tour-11-cloud-storage-server", NavigationStack { CloudStorageSettingsView(settings: .shared, store: store) })
        await capture("tour-12-server-connection", ServerConnectionSettingsView(), wait: 1500)
    }

    func testTourCompanionPanels() async throws {
        let companion = CompanionController()
        await capture("tour-20-answer-hud", ZStack { Color(white: 0.95).ignoresSafeArea(); AnswerHUD(controller: companion, onClose: {}) })
        await capture("tour-21-exam-sprint", ExamSprintView(controller: companion, onClose: {}))
        await capture("tour-22-lecture-timeline", panel(LectureTimelinePanel(timeline: .shared)))
        await capture("tour-23-quick-controls", QuickControlsSettingsView(quick: companion.quick, onDone: {}))
        await capture("tour-24-smart-scan", panel(SmartScanSettingsView()))
        await capture("tour-26-handwriting-calibration", HandwritingCalibrationView(onDone: {}))
        await capture("tour-27-batch-queue", panel(BatchQueueView(controller: BatchSolveController(), jump: { _ in })))
    }

    /// Small panels are shown the way the app shows them: a card on the dark canvas backdrop.
    private func panel<V: View>(_ content: V) -> some View {
        ZStack {
            Color(white: 0.12).ignoresSafeArea()
            content.padding(16).frame(width: 380)
                .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        }
    }

    private func capture<V: View>(_ name: String, _ view: V, wait milliseconds: UInt64 = 500) async {
        let host = UIHostingController(rootView: AnyView(view.preferredColorScheme(.dark).tint(Theme.accent)))
        host.overrideUserInterfaceStyle = .dark
        let window = UIWindow(frame: CGRect(origin: .zero, size: ipad))
        window.rootViewController = host; window.makeKeyAndVisible()
        host.view.frame = window.bounds; host.view.layoutIfNeeded()
        try? await Task.sleep(nanoseconds: milliseconds * 1_000_000)
        host.view.layoutIfNeeded()
        let format = UIGraphicsImageRendererFormat(); format.scale = 2
        let image = UIGraphicsImageRenderer(size: ipad, format: format).image { _ in
            host.view.drawHierarchy(in: CGRect(origin: .zero, size: ipad), afterScreenUpdates: true)
        }
        XCTAssertGreaterThan(image.size.width, 0, name)
        let attachment = XCTAttachment(image: image); attachment.name = name; attachment.lifetime = .keepAlways; add(attachment)
        window.isHidden = true; window.rootViewController = nil
    }
}
