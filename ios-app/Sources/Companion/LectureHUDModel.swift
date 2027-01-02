import Observation
import SwiftUI

/// Content of the summary card. Only the card view reads it, so answers arriving during a lecture never
/// re-render the editor or the page canvas.
@MainActor @Observable final class LectureHUDModel {
    struct Card: Equatable {
        var questionID: String
        var headline: String
        var bullets: [String]
        /// The quick answer is on screen, the checked one is still being written.
        var checking: Bool
        var corrected: Bool
        var anchor = ""
        var source: String?
        var status: String {
            if checking { return "Wird geprüft" }
            guard let source else { return "Vorläufig" }
            return (corrected ? "Korrigiert" : "Geprüft") + " · " + source
        }
    }

    /// nil = nothing to show, no view exists.
    private(set) var card: Card?
    @ObservationIgnored private(set) var state = AnswerHUDState()
    @ObservationIgnored private var dismissedID = ""

    /// Applies `question`, `hud_flash`, `hud_verified` or `error`. A new question keeps the current card until its
    /// own answer arrives; a dismissed answer does not come back when it is verified.
    @discardableResult
    func apply(_ frame: [String: Any]) -> Bool {
        guard state.apply(frame) else { return false }
        switch state.phase {
        case .flash, .verified:
            guard state.questionID != dismissedID else { return true }
            show(Card(questionID: state.questionID, headline: state.headline, bullets: Array(state.bullets.prefix(3)),
                      checking: state.phase == .flash, corrected: state.corrected, anchor: state.anchor, source: state.source?.label))
        case .failed, .pending: stopChecking()
        case .idle: break
        }
        return true
    }

    func dismiss() {
        dismissedID = card?.questionID ?? dismissedID
        show(nil)
    }

    /// The server lost the running question; what is already on screen stays readable.
    func connectionReset() { state = AnswerHUDState(); stopChecking() }

    func clear() { state = AnswerHUDState(); show(nil) }

    private func stopChecking() {
        guard var next = card, next.checking else { return }
        next.checking = false
        show(next)
    }
    private func show(_ next: Card?) { if next != card { card = next } }
}

/// What the status dot on the lecture icon shows. Written only when it really changes.
@MainActor @Observable final class LectureIndicatorModel {
    struct Snapshot: Equatable {
        var tone = CompanionLinkTone.idle
        var listening = false
        var label = "Bereit"
    }
    private(set) var snapshot = Snapshot()

    func update(audio: CompanionSocket.State, ink: CompanionSocket.State, microphone: LiveAudioStreamer.State) {
        let next = Self.snapshot(audio: audio, ink: ink, microphone: microphone)
        if next != snapshot { snapshot = next }
    }

    nonisolated static func snapshot(audio: CompanionSocket.State, ink: CompanionSocket.State, microphone: LiveAudioStreamer.State) -> Snapshot {
        if case .failed(let message) = microphone { return Snapshot(tone: .bad, listening: false, label: message) }
        if case .failed(let message) = audio { return Snapshot(tone: .bad, listening: microphone == .streaming, label: message) }
        switch microphone {
        case .stopped, .failed:
            if case .failed(let message) = ink { return Snapshot(tone: .bad, listening: false, label: message) }
            return Snapshot()
        case .interrupted: return Snapshot(tone: .warn, listening: true, label: "Mikrofon unterbrochen")
        case .starting: return Snapshot(tone: .busy, listening: true, label: "Startet …")
        case .streaming:
            return audio == .connected ? Snapshot(tone: .ok, listening: true, label: "Hört zu")
                                       : Snapshot(tone: .warn, listening: true, label: "Hört zu, verbindet neu …")
        }
    }
}
