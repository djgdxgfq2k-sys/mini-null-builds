import SwiftUI
import UIKit

@main @MainActor struct NullMiniApp: App {
    @StateObject private var store = LibraryStore()
    @Environment(\.scenePhase) private var scenePhase
    var body: some Scene {
        WindowGroup {
            RootView().environmentObject(store).preferredColorScheme(.dark).tint(Theme.accent)
                .onOpenURL { url in
                    Task {
                        do { let item = try await NotebookArchive.importAsync(url, into:store,parent:nil); store.open(item.id) }
                        catch { store.error = error.localizedDescription }
                    }
                }
                .onAppear {
                    if ProcessInfo.processInfo.arguments.contains("--notebook"), let item = store.items.first(where: { !$0.folder }) { store.open(item.id) }
                    ScreenshotRun.startIfRequested()
                    HangMonitor.shared.start()
                    if ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] == nil { ServerRouter.shared.startMonitoring() }
                    // One guarded, recoverable sweep per launch (see OrphanSweep); extra scenes are no-ops.
                    OrphanSweep.runOnce(store: store)
                }
                .onChange(of: scenePhase) { _, phase in
                    if phase == .background {
                        store.checkpoint()
                    }
                }
        }
        // A second window shows one notebook on its own, e.g. next to another one in Split View.
        WindowGroup("Notizbuch", id: "notebook", for: NotebookWindowTarget.self) { $target in
            if let target, store.item(target.bookID) != nil {
                DocumentPrivacyGate(bookID: target.bookID) {
                    NotebookWindow(target: target)
                }
                .environmentObject(store).preferredColorScheme(.dark).tint(Theme.accent)
            }
        }
    }
}

struct NotebookWindowTarget: Codable, Hashable { let bookID: String; let pageID: String }

@MainActor struct NotebookWindow: View {
    let target: NotebookWindowTarget
    @EnvironmentObject private var store: LibraryStore
    var body: some View {
        EditorView(bookID: target.bookID, separateWindow: true, initialPageID: target.pageID)
            .id(store.restoredEditors[target.bookID])
            .alert("Hinweis", isPresented: Binding(get: { store.error != nil }, set: { if !$0 { store.error = nil } })) { Button("OK") { store.error = nil } } message: { Text(store.error ?? "") }
    }
}

@MainActor struct RootView: View {
    @EnvironmentObject private var store: LibraryStore
    var body: some View {
        // Check and render the same destination even when another scene changes the shared store.
        let destination = store.active
        DocumentPrivacyGate(bookID: destination, returnToLibrary: { store.active = nil }) {
            LibraryContent(activeBookID: destination)
        }
    }
}

@MainActor private struct LibraryContent: View {
    let activeBookID: String?
    @EnvironmentObject private var store: LibraryStore
    @ObservedObject private var opening = LibraryOpening.shared
    var body: some View {
        let closed: Bool = activeBookID == nil
        ZStack {
            // The library stays alive under an open notebook, so closing it returns to the same folder and scroll position.
            LibraryView()
                .allowsHitTesting(closed).accessibilityHidden(!closed)
            // Opening covers the library with the editor's background at once; closing lets go of it at once,
            // so the fading editor cross-fades straight into the library.
            Theme.canvas.ignoresSafeArea()
                .opacity(closed ? 0 : 1)
                .animation(nil, value: closed)
                .allowsHitTesting(false)
                .zIndex(1)
            if let item = store.item(activeBookID) {
                // The editor is only faded, never scaled: the tapped cover grows above it instead.
                EditorView(bookID:item.id).id(item.id + (store.restoredEditors[item.id]?.uuidString ?? ""))
                    .transition(.opacity)
                    .zIndex(2)
            }
            if let cover = opening.cover, (cover.closing ? closed : cover.itemID == activeBookID), !LibraryMotion.reducesMotion {
                LibraryOpeningCoverView(cover: cover).id(cover.id)
                    .transition(.identity)
                    .zIndex(3)
            }
        }
        // Only opening and closing animate; switching tabs inside the editor is instant.
        .animation(LibraryMotion.animation(closed ? LibraryMotion.close : LibraryMotion.open), value: closed)
        .onChange(of: activeBookID, initial: true) { previous, id in
            HangMonitor.shared.context = id == nil ? "library" : "editor \(store.item(id)?.pages.count ?? 0) pages"
            if id == nil && previous != nil && !LibraryMotion.reducesMotion && !LibraryMotion.captureRun {
                opening.close(previous, visible: opening.frame("viewport") ?? .zero)
            } else if id == nil || opening.cover?.itemID != id || opening.cover?.closing == true {
                opening.forget()
            }
        }
        .onDisappear { opening.forget() }
        .alert("Hinweis",isPresented:Binding(get:{ store.error != nil },set:{ if !$0 {store.error = nil} })) { Button("OK") { store.error = nil } } message: { Text(store.error ?? "") }
    }
}

@MainActor final class ScreenshotRun: NSObject {
    private static var runner: ScreenshotRun?
    private var link: CADisplayLink?
    private var frames = 0
    private let destination: String
    init(destination:String) { self.destination = destination }
    static func startIfRequested() {
        let args = ProcessInfo.processInfo.arguments
        guard runner == nil, let index = args.firstIndex(of:"--screenshot"), index+1 < args.count else { return }
        let r = ScreenshotRun(destination:args[index+1]); runner = r
        r.link = CADisplayLink(target:r,selector:#selector(tick)); r.link?.add(to:.main,forMode:.common)
    }
    @objc private func tick() {
        frames += 1; guard frames >= 120 else { return }
        link?.invalidate()
        guard let window = UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene }).flatMap(\.windows).first(where: \.isKeyWindow) else { exit(2) }
        let renderer = UIGraphicsImageRenderer(bounds:window.bounds)
        let picture = renderer.image { _ in window.drawHierarchy(in:window.bounds,afterScreenUpdates:true) }
        do {
            let url = URL(fileURLWithPath:destination)
            try FileManager.default.createDirectory(at:url.deletingLastPathComponent(),withIntermediateDirectories:true)
            guard let png = picture.pngData() else { exit(3) }
            try png.write(to:url,options:.atomic); exit(0)
        } catch { fputs("Screenshot failed: \(error)\n",stderr); exit(4) }
    }
}
