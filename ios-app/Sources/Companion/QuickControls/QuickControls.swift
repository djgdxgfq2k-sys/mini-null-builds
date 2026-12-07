import SwiftUI
import UIKit

/// What a quick gesture or shortcut does in the companion HUD.
enum QuickAction: String, CaseIterable, Codable, Identifiable, Sendable {
    case toggleZen, answerLastQuestion, toggleMic
    var id: String { rawValue }
    var title: String {
        switch self {
        case .toggleZen: return "Zen-Modus (HUD aus/ein)"
        case .answerLastQuestion: return "Letzte Frage beantworten"
        case .toggleMic: return "Mikrofon stumm/an"
        }
    }
    var systemImage: String {
        switch self {
        case .toggleZen: return "eye.slash"
        case .answerLastQuestion: return "bolt.fill"
        case .toggleMic: return "mic.slash"
        }
    }
    /// Hardware keyboard (Smart Keyboard / Magic Keyboard): ⌥⌘H, ⌥⌘A, ⌥⌘M.
    var keyEquivalent: KeyEquivalent {
        switch self {
        case .toggleZen: return "h"
        case .answerLastQuestion: return "a"
        case .toggleMic: return "m"
        }
    }
}

/// Finger gestures that do not collide with the canvas: two-finger tap = undo and three-finger tap = redo are
/// taken, so the choices are four-finger taps, multi-finger long presses and edge swipes. Fingers only:
/// Apple Pencil input never triggers them.
enum QuickGesture: String, CaseIterable, Codable, Identifiable, Sendable {
    case none, fourFingerTap, fourFingerDoubleTap, threeFingerLongPress, fourFingerLongPress, edgeSwipeLeft, edgeSwipeRight
    var id: String { rawValue }
    var title: String {
        switch self {
        case .none: return "Aus"
        case .fourFingerTap: return "Mit vier Fingern tippen"
        case .fourFingerDoubleTap: return "Mit vier Fingern doppelt tippen"
        case .threeFingerLongPress: return "Drei Finger halten"
        case .fourFingerLongPress: return "Vier Finger halten"
        case .edgeSwipeLeft: return "Vom linken Rand wischen"
        case .edgeSwipeRight: return "Vom rechten Rand wischen"
        }
    }
}

/// Which gesture triggers which action. A gesture is bound to at most one action: assigning it elsewhere
/// unbinds it from the previous action.
struct QuickGestureMap: Codable, Equatable, Sendable {
    private(set) var bindings: [QuickAction: QuickGesture]

    static let defaults = QuickGestureMap(bindings: [
        .toggleZen: .fourFingerTap,
        .answerLastQuestion: .threeFingerLongPress,
        .toggleMic: .fourFingerLongPress,
    ])

    func gesture(for action: QuickAction) -> QuickGesture { bindings[action] ?? QuickGesture.none }

    func action(for gesture: QuickGesture) -> QuickAction? {
        guard gesture != QuickGesture.none else { return nil }
        return QuickAction.allCases.first { bindings[$0] == gesture }
    }

    mutating func assign(_ gesture: QuickGesture, to action: QuickAction) {
        if gesture != QuickGesture.none {
            for other in QuickAction.allCases where other != action && bindings[other] == gesture { bindings[other] = QuickGesture.none }
        }
        bindings[action] = gesture
    }

    /// Gestures that need a recognizer right now.
    var activeGestures: Set<QuickGesture> { Set(bindings.values.filter { $0 != QuickGesture.none }) }

    // Persistence (UserDefaults JSON; unknown or broken data falls back to the defaults).
    static let storageKey = "nullmini.companion.quickGestures"

    static func load(from defaults: UserDefaults = .standard) -> QuickGestureMap {
        guard let data = defaults.data(forKey: storageKey),
              let raw = try? JSONDecoder().decode([String: String].self, from: data) else { return .defaults }
        var map = QuickGestureMap(bindings: [:])
        for action in QuickAction.allCases {
            let gesture = raw[action.rawValue].flatMap(QuickGesture.init(rawValue:)) ?? QuickGestureMap.defaults.gesture(for: action)
            map.assign(gesture, to: action)
        }
        return map
    }

    func save(to defaults: UserDefaults = .standard) {
        let raw = Dictionary(uniqueKeysWithValues: bindings.map { ($0.key.rawValue, $0.value.rawValue) })
        if let data = try? JSONEncoder().encode(raw) { defaults.set(data, forKey: Self.storageKey) }
    }
}

/// Decides whether server ink is drawn now or parked: another page is showing, or Zen mode pauses visual ink.
/// Parked frames are drawn in arrival order once their page shows and Zen mode is off.
enum InkParkingPolicy {
    static func shouldPark(framePage: Int, currentPage: Int, zen: Bool) -> Bool { zen || framePage != currentPage }

    /// Frames that may be drawn now, in arrival order, and the ones that stay parked.
    static func release<Frame>(_ parked: [Frame], page: (Frame) -> Int, currentPage: Int, zen: Bool) -> (ready: [Frame], remaining: [Frame]) {
        guard !zen else { return ([], parked) }
        var ready: [Frame] = [], remaining: [Frame] = []
        for frame in parked { if page(frame) == currentPage { ready.append(frame) } else { remaining.append(frame) } }
        return (ready, remaining)
    }
}

/// Zen mode and the gesture map. Zen hides the HUD and pauses ink drawing; audio keeps recording and streaming.
@MainActor final class QuickControlsState: ObservableObject {
    @Published private(set) var zen = false
    @Published var map: QuickGestureMap { didSet { map.save(to: defaults) } }
    static let showZenDotKey = "nullmini.companion.zen.showDot"
    static let hapticsKey = "nullmini.companion.quickHaptics"
    var showZenDot: Bool { defaults.object(forKey: Self.showZenDotKey) as? Bool ?? true }
    var haptics: Bool { defaults.object(forKey: Self.hapticsKey) as? Bool ?? true }
    /// Called whenever Zen mode changes (the controller releases parked ink when it ends).
    var onZenChange: ((Bool) -> Void)?
    private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        map = QuickGestureMap.load(from: defaults)
    }

    func setZen(_ on: Bool) {
        guard zen != on else { return }
        zen = on
        onZenChange?(on)
    }

    func feedback() {
        guard haptics else { return }
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
    }
}
