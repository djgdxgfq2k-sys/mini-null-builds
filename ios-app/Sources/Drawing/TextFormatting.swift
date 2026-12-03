import Foundation
import Combine

/// One change the text format bar can make to a text box (or to the defaults for new boxes).
enum TextFormatAction: Equatable {
    case fontFamily(String?)
    case sizeStep(Double)
    case setSize(Double)
    case toggleBold
    case toggleItalic
    case toggleUnderline
    case textColor(String?)
    case alignment(TextBoxAlignment)
}

/// What the format bar shows for the active text box.
struct TextFormatState: Equatable {
    var fontFamily: String?
    var fontSize: Double
    var bold: Bool
    var italic: Bool
    var underline: Bool
    var textColor: String?
    var alignment: TextBoxAlignment
    var isSticky: Bool

    init(fontFamily: String? = nil, fontSize: Double = TextFormatting.defaultSize, bold: Bool = false, italic: Bool = false,
         underline: Bool = false, textColor: String? = nil, alignment: TextBoxAlignment = .left, isSticky: Bool = false) {
        self.fontFamily = fontFamily; self.fontSize = fontSize; self.bold = bold; self.italic = italic
        self.underline = underline; self.textColor = textColor; self.alignment = alignment; self.isSticky = isSticky
    }
    init(box: TextBox) {
        self.init(fontFamily: box.fontName, fontSize: Double(box.effectiveFontSize), bold: box.bold == true, italic: box.italic == true,
                  underline: box.underline == true, textColor: box.textColor, alignment: box.alignment ?? .left, isSticky: box.color != nil)
    }
}

/// Pure formatting rules shared by the text format bar and the text box chrome.
enum TextFormatting {
    static let minSize = 10.0
    static let maxSize = 72.0
    static let defaultSize = 20.0
    static let sizeStep = 2.0
    /// Font design choices: title and the value stored in `TextBox.fontName`.
    static let families: [(title: String, value: String?)] = [("System", nil), ("Serif", "serif"), ("Abgerundet", "rounded"), ("Monospace", "mono")]

    static func clampedSize(_ size: Double) -> Double { min(maxSize, max(minSize, size)) }
    static func familyTitle(_ value: String?) -> String { families.first(where: { $0.value == value })?.title ?? "System" }
    static func nextAlignment(after current: TextBoxAlignment) -> TextBoxAlignment {
        let all = TextBoxAlignment.allCases
        return all[((all.firstIndex(of: current) ?? 0) + 1) % all.count]
    }

    /// Returns `box` with `action` applied. Stored flags follow the box convention: `nil` means off.
    static func apply(_ action: TextFormatAction, to box: TextBox) -> TextBox {
        var next = box
        switch action {
        case .fontFamily(let value): next.fontName = value
        case .sizeStep(let delta): next.fontSize = clampedSize(Double(box.effectiveFontSize) + delta)
        case .setSize(let size): next.fontSize = clampedSize(size)
        case .toggleBold: next.bold = box.bold == true ? nil : true
        case .toggleItalic: next.italic = box.italic == true ? nil : true
        case .toggleUnderline: next.underline = box.underline == true ? nil : true
        case .textColor(let hex): next.textColor = hex
        case .alignment(let value): next.alignment = value == .left ? nil : value
        }
        return next
    }

    /// Gives a freshly created text box the format the bar was set to while no box was active.
    static func applyDefaults(_ state: TextFormatState, to box: inout TextBox) {
        guard box.color == nil else { return }
        box.fontName = state.fontFamily
        box.fontSize = state.fontSize == defaultSize ? nil : state.fontSize
        box.bold = state.bold ? true : nil
        box.italic = state.italic ? true : nil
        box.underline = state.underline ? true : nil
        box.textColor = state.textColor
        box.alignment = state.alignment == .left ? nil : state.alignment
    }
}

/// Bridge between the text box of the page being edited and the editor's text format bar.
@MainActor final class TextFormatCenter: ObservableObject {
    static let shared = TextFormatCenter()
    /// State of the active text box; nil while no box is being edited.
    @Published private(set) var active: TextFormatState?
    /// Format for new boxes, edited by the bar while no box is active.
    @Published private(set) var defaults = TextFormatState()
    private var perform: ((TextFormatAction) -> Void)?
    private var resign: (() -> Void)?
    private weak var owner: AnyObject?

    /// `resign` asks this owner to drop its active box when another page takes over the bar.
    func activate(owner: AnyObject, state: TextFormatState, perform: @escaping (TextFormatAction) -> Void, resign: (() -> Void)? = nil) {
        if let previous = self.owner, previous !== owner { let drop = self.resign; self.owner = nil; self.perform = nil; self.resign = nil; drop?() }
        self.owner = owner; self.perform = perform; self.resign = resign
        if active != state { active = state }
    }
    func deactivate(owner: AnyObject) {
        // A released owner (page torn down while editing) must not leave the bar stuck on its box.
        guard self.owner === owner || self.owner == nil else { return }
        self.owner = nil; perform = nil; resign = nil
        if active != nil { active = nil }
    }
    /// Applies `action` to the active box, or to the defaults for new boxes when none is active.
    func send(_ action: TextFormatAction) {
        if perform != nil, owner == nil { perform = nil; resign = nil; active = nil }
        if let perform { perform(action); return }
        var probe = TextBox(text: "", x: 0, y: 0, width: 0, height: 0)
        TextFormatting.applyDefaults(defaults, to: &probe)
        defaults = TextFormatState(box: TextFormatting.apply(action, to: probe))
    }
    /// The state the bar displays.
    var shown: TextFormatState { active ?? defaults }
    var hasActiveBox: Bool { active != nil }
}
