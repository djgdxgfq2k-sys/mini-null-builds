import UIKit

enum CanvasFingerAction: String, Codable, CaseIterable {
    case zoom = "Zoom wechseln"
    case undo = "Rückgängig"
    case redo = "Wiederholen"
    case disabled = "Aus"

    func allowed(readOnly: Bool) -> Bool {
        self == .zoom || (!readOnly && self != .disabled)
    }
}

extension GoodnotesSettingsState {
    var doubleTapAction: CanvasFingerAction {
        get { fingerDoubleTap ?? .zoom }
        set { fingerDoubleTap = newValue }
    }
    var longPressAction: CanvasFingerAction {
        get { fingerLongPress ?? .disabled }
        set { fingerLongPress = newValue }
    }
    mutating func resetFingerActions() {
        fingerDoubleTap = nil
        fingerLongPress = nil
    }
}

enum CanvasTouchPolicy {
    static func canNavigateWithFinger(_ tools: ToolSettings) -> Bool {
        tools.readOnly || tools.tool == .hand || (tools.pencilConnected && !tools.finger)
    }

    static func panMinimum(_ tools: ToolSettings, singleFinger: Bool) -> Int {
        singleFinger && canNavigateWithFinger(tools) ? 1 : 2
    }

    // Radius is measured in screen points, independent of the notebook's zoom.
    // A broad contact on the resting-hand side needs less evidence than one
    // opposite the tip. Missing radii and narrow passive styluses pass through.
    static func rejects(type: UITouch.TouchType, radius: CGFloat, offset: CGPoint,
                        posture: WritingPosture, sensitivity: PalmRejectionSensitivity) -> Bool {
        guard type == .direct, radius.isFinite, radius > 0 else { return false }
        let right = [.rightTop, .rightSide, .rightBottom].contains(posture)
        let onSide = right ? offset.x >= 0 : offset.x <= 0
        let inBand: Bool
        switch posture {
        case .leftTop, .rightTop: inBand = offset.y < -abs(offset.x) * 0.4
        case .leftSide, .rightSide: inBand = abs(offset.y) <= abs(offset.x) * 0.4
        case .leftBottom, .rightBottom: inBand = offset.y > abs(offset.x) * 0.4
        }
        let limit: CGFloat
        switch sensitivity {
        case .low: limit = 48
        case .medium: limit = 38
        case .high: limit = 30
        }
        return radius >= limit - (onSide && inBand ? 8 : 0)
    }

    @MainActor static func rejects(_ touch: UITouch, event: UIEvent?) -> Bool {
        guard touch.type == .direct, touch.majorRadius >= 22, let window = touch.window else { return false }
        let pencil = event?.allTouches?.first {
            $0.type == .pencil && $0.window === window && $0.phase != .ended && $0.phase != .cancelled
        }
        let tip = pencil?.location(in: window) ?? CGPoint(x: window.bounds.midX, y: window.bounds.midY)
        let point = touch.location(in: window)
        let state = GoodnotesSettingsStore.shared.state
        return rejects(type: touch.type, radius: touch.majorRadius,
                       offset: CGPoint(x: point.x - tip.x, y: point.y - tip.y),
                       posture: state.writingPosture, sensitivity: state.palmRejectionSensitivity)
    }
}

/// Discard just the broad contact. Disabling whole recognizers would cancel an
/// active Pencil stroke whenever the other hand comes to rest on the display.
final class CanvasPalmFilter: UIGestureRecognizer {
    override func canBePrevented(by preventingGestureRecognizer: UIGestureRecognizer) -> Bool { false }
    override func canPrevent(_ preventedGestureRecognizer: UIGestureRecognizer) -> Bool { false }

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent) {
        for touch in touches {
            // Stay available for a second contact while a passive stylus is down.
            defer { ignore(touch, for: event) }
            guard CanvasTouchPolicy.rejects(touch, event: event) else { continue }
            for recognizer in touch.gestureRecognizers ?? [] where recognizer !== self {
                guard let host = recognizer.view, let view, host === view || host.isDescendant(of: view) else { continue }
                recognizer.ignore(touch, for: event)
            }
        }
    }
}
