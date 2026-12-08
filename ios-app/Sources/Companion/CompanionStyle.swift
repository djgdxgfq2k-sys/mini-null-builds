import SwiftUI

/// One small design system for everything the live companion adds to the editor (HUD, panels, sheets).
/// Colors come from the app's existing dark palette (`Theme`), so the companion looks like part of the app
/// instead of a second UI on top of it.
enum CompanionStyle {
    // Spacing (4-pt grid)
    static let xs: CGFloat = 4
    static let s: CGFloat = 8
    static let m: CGFloat = 12
    static let l: CGFloat = 16
    static let xl: CGFloat = 24

    // Shape
    static let cardRadius: CGFloat = 18
    static let controlRadius: CGFloat = 12
    static let controlHeight: CGFloat = 40
    static let hudWidth: CGFloat = 340

    // Color
    static let card = Theme.surface
    static let raised = Theme.card
    static let divider = Theme.divider
    static let secondary = Theme.secondary
    static let accent = Theme.accent
    static let ok = Theme.toggleGreen
    static let warn = Color(hex: "#FF9F0A")
    static let bad = Theme.destructive
    static let idle = Color(hex: "#636366")

    // Type
    static let caption = Font.system(size: 12, weight: .regular)
    static let label = Font.system(size: 13, weight: .semibold)
    static let body = Font.system(size: 15, weight: .regular)
    static let answer = Font.system(size: 18, weight: .semibold)
    static let title = Font.system(size: 17, weight: .semibold)
}

/// Connection state shown the same way everywhere (HUD, settings row, connection screen).
enum CompanionLinkTone: Equatable {
    case ok, busy, warn, bad, idle

    var color: Color {
        switch self {
        case .ok: return CompanionStyle.ok
        case .busy: return CompanionStyle.accent
        case .warn: return CompanionStyle.warn
        case .bad: return CompanionStyle.bad
        case .idle: return CompanionStyle.idle
        }
    }
}

struct CompanionStatusDot: View {
    var tone: CompanionLinkTone
    var size: CGFloat = 8
    var body: some View {
        Circle().fill(tone.color).frame(width: size, height: size)
            .overlay { Circle().stroke(tone.color.opacity(0.35), lineWidth: 3).scaleEffect(1.6) }
            .accessibilityHidden(true)
    }
}

/// Dark floating card used by the HUD and the small status pill.
struct CompanionCardBackground: ViewModifier {
    var radius: CGFloat = CompanionStyle.cardRadius
    func body(content: Content) -> some View {
        content
            .background(CompanionStyle.card.opacity(0.96), in: RoundedRectangle(cornerRadius: radius, style: .continuous))
            .overlay { RoundedRectangle(cornerRadius: radius, style: .continuous).stroke(.white.opacity(0.08)) }
            .shadow(color: .black.opacity(0.4), radius: 16, y: 6)
    }
}

extension View {
    func companionCard(radius: CGFloat = CompanionStyle.cardRadius) -> some View { modifier(CompanionCardBackground(radius: radius)) }
}

/// Round icon button with a 44 pt hit area (HUD header and footer).
struct CompanionIconButton: View {
    let symbol: String
    let label: String
    var tint: Color = .white
    var filled = false
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(filled ? .white : tint)
                .frame(width: CompanionStyle.controlHeight, height: CompanionStyle.controlHeight)
                .background(filled ? tint : CompanionStyle.raised, in: Circle())
                .frame(width: 44, height: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
    }
}

/// Section title for companion panels ("Vorlesung", "Mehrseitig lösen", …).
struct CompanionPanelHeader: View {
    let title: String
    var subtitle: String? = nil
    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title).font(CompanionStyle.title).foregroundStyle(.white)
            if let subtitle { Text(subtitle).font(CompanionStyle.caption).foregroundStyle(CompanionStyle.secondary).fixedSize(horizontal: false, vertical: true) }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}
