import LocalAuthentication
import SwiftUI
import UIKit

enum DocumentRelockPolicy: String, Codable, CaseIterable {
    case eachOpen, background

    var title: String {
        switch self {
        case .eachOpen: return "Bei jedem Öffnen"
        case .background: return "Nach dem Hintergrundwechsel"
        }
    }
}

/// One grant per scene, never persisted or shared with a second window.
@MainActor final class DocumentAccess: ObservableObject {
    static let unavailableMessage = "Entsperren zurzeit nicht möglich. Prüfe den Gerätecode in den iPad-Einstellungen und versuche es erneut."
    static var canAuthenticate: Bool {
        LAContext().canEvaluatePolicy(.deviceOwnerAuthentication, error: nil)
    }

    @Published private(set) var hasLibraryAccess = false
    @Published private var authorizedBook: String?
    @Published private(set) var message: String?
    @Published private(set) var isAuthenticating = false
    private var current: LAContext?

    func permits(_ bookID: String?, settings: GoodnotesSettingsState) -> Bool {
        guard settings.documentPasscodeLockEnabled else { return true }
        return hasLibraryAccess && (settings.relockPolicy == .background || bookID == nil || bookID == authorizedBook)
    }

    func lock() {
        hasLibraryAccess = false
        destinationChanged()
    }

    func destinationChanged() {
        current?.invalidate()
        current = nil
        isAuthenticating = false
        message = nil
        authorizedBook = nil
    }

    func unlock(_ bookID: String?, evaluate: @MainActor (LAContext) async throws -> Bool = { context in
        guard context.canEvaluatePolicy(.deviceOwnerAuthentication, error: nil) else { return false }
        return try await context.evaluatePolicy(
            .deviceOwnerAuthentication,
            localizedReason: "Deine geschützten Notizen entsperren."
        )
    }) async {
        guard !isAuthenticating else { return }
        let context = LAContext()
        current = context
        isAuthenticating = true
        message = nil
        defer {
            if current === context {
                current = nil
                isAuthenticating = false
            }
        }
        do {
            let success = try await evaluate(context)
            // Navigation, scene suspension or a settings change can invalidate a pending reply.
            guard current === context else { return }
            guard success else { message = Self.unavailableMessage; return }
            authorizedBook = bookID
            hasLibraryAccess = true
        } catch {
            guard current === context else { return }
            switch (error as? LAError)?.code {
            case .userCancel, .appCancel, .systemCancel:
                message = "Entsperren abgebrochen. Deine Notizen bleiben gesperrt."
            default:
                message = Self.unavailableMessage
            }
        }
    }
}

/// Wrap the whole scene so library thumbnails, search snippets, opening animations
/// and sheet presentations use the same boundary as the editor.
@MainActor struct DocumentPrivacyGate<Content: View>: View {
    let bookID: String?
    let returnToLibrary: (() -> Void)?
    let content: () -> Content
    @ObservedObject private var settings = GoodnotesSettingsStore.shared
    @StateObject private var access = DocumentAccess()
    @Environment(\.scenePhase) private var phase

    init(bookID: String?, returnToLibrary: (() -> Void)? = nil, @ViewBuilder content: @escaping () -> Content) {
        self.bookID = bookID
        self.returnToLibrary = returnToLibrary
        self.content = content
    }

    var body: some View {
        ZStack {
            if access.permits(bookID, settings: settings.state) {
                content()
            } else {
                VStack(spacing: 18) {
                    Image(systemName: "lock.fill").font(.largeTitle)
                    Text("Notizen gesperrt").font(.title2.bold())
                    Text(access.message ?? "Verwende Face ID, Touch ID oder deinen Gerätecode.")
                        .multilineTextAlignment(.center)
                    Button("Entsperren") { Task { await access.unlock(bookID) } }
                        .buttonStyle(.borderedProminent)
                        .disabled(phase != .active || access.isAuthenticating)
                    if access.hasLibraryAccess, let returnToLibrary {
                        Button("Zur Bibliothek", action: returnToLibrary)
                    }
                }
                .padding()
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(Color(uiColor: .systemBackground).ignoresSafeArea())
            }
        }
        .background(ScenePreviewShield(enabled: settings.state.concealPreviews, access: access))
        .onChange(of: bookID) { _, _ in access.destinationChanged() }
        .onChange(of: settings.state.documentPasscodeLockEnabled) { _, _ in access.lock() }
        .onChange(of: phase) { _, newPhase in
            if newPhase == .background && access.hasLibraryAccess { access.lock() }
        }
    }
}

/// SwiftUI overlays sit below sheets. Install a non-key cover above this scene's
/// windows synchronously on deactivation, before UIKit takes its switcher snapshot.
private struct ScenePreviewShield: UIViewRepresentable {
    let enabled: Bool
    let access: DocumentAccess

    func makeUIView(context: Context) -> Anchor {
        let anchor = Anchor()
        anchor.access = access
        return anchor
    }
    func updateUIView(_ view: Anchor, context: Context) { view.enabled = enabled }
    static func dismantleUIView(_ view: Anchor, coordinator: ()) { view.detach() }

    final class Anchor: UIView {
        weak var access: DocumentAccess?
        private var cover: UIWindow?
        private weak var scene: UIWindowScene?
        var enabled = false {
            didSet {
                if enabled != oldValue { updateCover() }
            }
        }

        override func didMoveToWindow() {
            super.didMoveToWindow()
            // A full-screen presentation can temporarily remove its presenter.
            guard let scene = window?.windowScene, scene !== self.scene else { return }
            detach()
            self.scene = scene
            let center = NotificationCenter.default
            center.addObserver(self, selector: #selector(deactivate(_:)), name: UIScene.willDeactivateNotification, object: scene)
            center.addObserver(self, selector: #selector(relock(_:)), name: UIScene.didEnterBackgroundNotification, object: scene)
            center.addObserver(self, selector: #selector(activate(_:)), name: UIScene.didActivateNotification, object: scene)
            updateCover()
        }

        func detach() {
            NotificationCenter.default.removeObserver(self)
            hide()
            scene = nil
        }

        // Authentication can temporarily deactivate the scene. Only a genuine
        // background transition should invalidate its request and unlock grant.
        @objc private func relock(_ notification: Notification) {
            show()
            access?.lock()
        }

        @objc private func activate(_ notification: Notification) { hide() }
        @objc private func deactivate(_ notification: Notification) { show() }

        private func updateCover() {
            if enabled && scene?.activationState != .foregroundActive { show() }
            else { hide() }
        }

        private func show() {
            guard enabled, cover == nil, let scene else { return }
            let shield = UIWindow(windowScene: scene)
            let controller = UIViewController()
            controller.view.backgroundColor = .black
            shield.rootViewController = controller
            shield.windowLevel = .alert + 1
            shield.isHidden = false
            cover = shield
        }

        private func hide() {
            cover?.isHidden = true
            cover = nil
        }
    }
}
