import SwiftUI
import UIKit

/// Installs the quick gestures on the editor's window (so they work anywhere on the page, also above the canvas)
/// and removes them again when the editor closes. Fingers only (`allowedTouchTypes = direct`): Pencil strokes
/// never trigger them, and taps do not cancel touches in the views below.
struct QuickGestureInstaller: UIViewRepresentable {
    var gestures: Set<QuickGesture>
    var onGesture: (QuickGesture) -> Void

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeUIView(context: Context) -> HostView {
        let view = HostView()
        view.isUserInteractionEnabled = false
        view.coordinator = context.coordinator
        return view
    }

    func updateUIView(_ view: HostView, context: Context) {
        context.coordinator.onGesture = onGesture
        context.coordinator.wanted = gestures
        context.coordinator.install(on: view.window)
    }

    static func dismantleUIView(_ view: HostView, coordinator: Coordinator) { coordinator.uninstall() }

    final class HostView: UIView {
        weak var coordinator: Coordinator?
        override func didMoveToWindow() {
            super.didMoveToWindow()
            if let window { coordinator?.install(on: window) } else { coordinator?.uninstall() }
        }
    }

    @MainActor final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        var onGesture: ((QuickGesture) -> Void)?
        var wanted: Set<QuickGesture> = []
        private weak var window: UIWindow?
        private var installed: [QuickGesture: UIGestureRecognizer] = [:]

        func install(on window: UIWindow?) {
            guard let window else { return }
            if self.window !== window { uninstall(); self.window = window }
            for (gesture, recognizer) in installed where !wanted.contains(gesture) {
                window.removeGestureRecognizer(recognizer); installed[gesture] = nil
            }
            for gesture in wanted where installed[gesture] == nil {
                guard let recognizer = makeRecognizer(gesture) else { continue }
                window.addGestureRecognizer(recognizer)
                installed[gesture] = recognizer
            }
            // A single four-finger tap waits until a double tap is ruled out (only when both are in use).
            if let single = installed[.fourFingerTap], let double = installed[.fourFingerDoubleTap] {
                single.require(toFail: double)
            }
        }

        func uninstall() {
            for recognizer in installed.values { recognizer.view?.removeGestureRecognizer(recognizer) }
            installed = [:]
        }

        private func makeRecognizer(_ gesture: QuickGesture) -> UIGestureRecognizer? {
            let recognizer: UIGestureRecognizer
            switch gesture {
            case .none: return nil
            case .fourFingerTap, .fourFingerDoubleTap:
                let tap = UITapGestureRecognizer(target: self, action: #selector(fired(_:)))
                tap.numberOfTouchesRequired = 4
                tap.numberOfTapsRequired = gesture == .fourFingerTap ? 1 : 2
                recognizer = tap
            case .threeFingerLongPress, .fourFingerLongPress:
                let press = UILongPressGestureRecognizer(target: self, action: #selector(fired(_:)))
                press.numberOfTouchesRequired = gesture == .threeFingerLongPress ? 3 : 4
                press.minimumPressDuration = 0.45
                press.allowableMovement = 24
                recognizer = press
            case .edgeSwipeLeft, .edgeSwipeRight:
                let edge = UIScreenEdgePanGestureRecognizer(target: self, action: #selector(fired(_:)))
                edge.edges = gesture == .edgeSwipeLeft ? .left : .right
                recognizer = edge
            }
            recognizer.name = "nullmini.quick.\(gesture.rawValue)"
            recognizer.allowedTouchTypes = [NSNumber(value: UITouch.TouchType.direct.rawValue)]
            recognizer.cancelsTouchesInView = !(recognizer is UITapGestureRecognizer)
            recognizer.delegate = self
            return recognizer
        }

        @objc private func fired(_ recognizer: UIGestureRecognizer) {
            let isContinuous = recognizer is UILongPressGestureRecognizer || recognizer is UIScreenEdgePanGestureRecognizer
            // Long press and edge pan report .began once; taps report .ended once.
            guard (isContinuous && recognizer.state == .began) || (!isContinuous && recognizer.state == .ended) else { return }
            guard let gesture = installed.first(where: { $0.value === recognizer })?.key else { return }
            onGesture?(gesture)
        }

        // Do not steal touches from text fields, menus or sheets.
        func gestureRecognizer(_ recognizer: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
            !(touch.view is UITextView || touch.view is UITextField)
        }
    }
}

/// Everything quick-control related that sits on the editor: gesture installer, keyboard shortcuts and, while
/// Zen mode is on, a tiny dot in the bottom-right corner that brings the HUD back with one tap.
struct QuickControlsLayer: View {
    @ObservedObject var controller: CompanionController
    @ObservedObject var quick: QuickControlsState
    @Binding var hudVisible: Bool

    var body: some View {
        ZStack(alignment: .bottomTrailing) {
            QuickGestureInstaller(gestures: quick.map.activeGestures) { gesture in
                guard let action = quick.map.action(for: gesture) else { return }
                run(action)
            }
            .frame(width: 0, height: 0)
            .allowsHitTesting(false)

            // Hardware keyboard shortcuts (invisible, still reachable via ⌘-hold overlay).
            ForEach(QuickAction.allCases) { action in
                Button(action.title) { run(action) }
                    .keyboardShortcut(action.keyEquivalent, modifiers: [.command, .option])
                    .frame(width: 0, height: 0).opacity(0).accessibilityHidden(true)
            }

            if quick.zen && quick.showZenDot {
                Button { run(.toggleZen) } label: {
                    Circle().fill(controller.listening ? Color.green.opacity(0.55) : Color.gray.opacity(0.45))
                        .frame(width: 10, height: 10)
                        .frame(width: 44, height: 44)               // comfortable hit area, tiny visual
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .padding(.bottom, 6).padding(.trailing, 6)
                .accessibilityLabel("Zen-Modus beenden")
                .transition(.opacity)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomTrailing)   // empty area takes no touches
        .animation(.easeInOut(duration: 0.15), value: quick.zen)
    }

    private func run(_ action: QuickAction) {
        quick.feedback()
        switch action {
        case .toggleZen:
            let entering = !quick.zen
            controller.setZen(entering)
            if !entering { hudVisible = true }
        case .answerLastQuestion:
            controller.answerLastQuestion()
            if !quick.zen { hudVisible = true }        // in Zen the answer waits silently until the HUD returns
        case .toggleMic:
            controller.setListening(!controller.listening)
        }
    }
}

/// Settings sheet: which gesture does what, plus the Zen dot and haptics.
struct QuickControlsSettingsView: View {
    @ObservedObject var quick: QuickControlsState
    var onDone: () -> Void
    @AppStorage(QuickControlsState.showZenDotKey) private var showDot = true
    @AppStorage(QuickControlsState.hapticsKey) private var haptics = true

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    ForEach(QuickAction.allCases) { action in
                        Picker(selection: Binding(get: { quick.map.gesture(for: action) },
                                                  set: { gesture in var map = quick.map; map.assign(gesture, to: action); quick.map = map })) {
                            ForEach(QuickGesture.allCases) { Text($0.title).tag($0) }
                        } label: { Label(action.title, systemImage: action.systemImage) }
                    }
                } header: { Text("Gesten") } footer: {
                    Text("Nur mit den Fingern, nie mit dem Apple Pencil. Zwei Finger tippen (Rückgängig) und drei Finger tippen (Wiederholen) bleiben unverändert. Tastatur: ⌥⌘H Zen, ⌥⌘A Antwort, ⌥⌘M Mikrofon.")
                }
                Section {
                    Toggle("Punkt zum Zurückholen anzeigen", isOn: $showDot)
                    Toggle("Haptisches Feedback", isOn: $haptics)
                } header: { Text("Zen-Modus") } footer: {
                    Text("Zen-Modus blendet den Assistenten sofort aus und pausiert das Schreiben von Antworten auf die Seite. Die Audioaufnahme läuft weiter; geparkte Tinte erscheint, sobald du Zen beendest.")
                }
                Section {
                    Button("Standard wiederherstellen") { quick.map = .defaults }
                }
            }
            .navigationTitle("Gesten & Zen-Modus")
            .scrollContentBackground(.hidden)
            .background(CompanionStyle.card.ignoresSafeArea())
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Fertig", action: onDone) } }
        }
    }
}
