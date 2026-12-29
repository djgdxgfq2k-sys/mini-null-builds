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

    // Shape (same radii as the app's settings cards and floating bars)
    static let cardRadius: CGFloat = GoodnotesModalTheme.cardCornerRadius
    static let controlRadius: CGFloat = 14
    static let controlHeight: CGFloat = 40
    static let hudWidth: CGFloat = 288

    // Color
    static let card = GoodnotesModalTheme.background
    static let raised = GoodnotesModalTheme.card
    static let divider = GoodnotesModalTheme.divider
    static let secondary = GoodnotesModalTheme.secondaryText
    static let accent = Theme.accent
    static let action = GoodnotesModalTheme.doneBlue
    static let ok = Theme.toggleGreen
    static let warn = Color(hex: "#FF9F0A")
    static let bad = Theme.destructive
    static let idle = GoodnotesModalTheme.chevron

    // Frosted paper (lecture summary card on the page)
    static let paper = Color(hex: "#FBF8F1")
    static let paperInk = Color(hex: "#1D1B1B")
    static let paperSecondary = Color(hex: "#6E6A62")

    // Type: system text styles, so Dynamic Type and Bold Text work like everywhere else on iPadOS
    static let caption = Font.footnote
    static let label = Font.subheadline.weight(.semibold)
    static let body = Font.body
    static let hudHeadline = Font.headline.weight(.bold)
    static let hudBody = Font.subheadline
    static let title = Font.headline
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

/// Floating glass card, the same recipe as the editor's floating tool bars (`FloatingSubBarGlass`):
/// ultra-thin material under the app's dark surface, a hairline edge and a soft shadow.
struct CompanionCardBackground: ViewModifier {
    var radius: CGFloat = CompanionStyle.cardRadius
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.colorSchemeContrast) private var contrast
    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        content
            .background {
                ZStack {
                    if !reduceTransparency { shape.fill(.ultraThinMaterial) }
                    shape.fill(CompanionStyle.card.opacity(reduceTransparency ? 1 : 0.92))
                }
            }
            .clipShape(shape)
            .overlay { shape.strokeBorder(Color.white.opacity(contrast == .increased ? 0.4 : 0.14), lineWidth: 0.75) }
            .shadow(color: .black.opacity(0.32), radius: 12, y: 4)
    }
}

/// Light frosted paper: readable over ink and white pages, clearly not part of the page.
struct CompanionPaperBackground: ViewModifier {
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: CompanionStyle.controlRadius, style: .continuous)
        content
            .background {
                ZStack {
                    if !reduceTransparency { shape.fill(.regularMaterial).environment(\.colorScheme, .light) }
                    shape.fill(CompanionStyle.paper.opacity(reduceTransparency ? 1 : 0.82))
                }
            }
            .overlay { shape.strokeBorder(Color.black.opacity(0.08), lineWidth: 0.5) }
            .shadow(color: .black.opacity(0.16), radius: 10, y: 3)
            .contentShape(shape)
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
                .font(.body.weight(.semibold))
                .symbolRenderingMode(.hierarchical)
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

/// Settings-card row with a stepper, matching `GoodnotesToggleRow` (54 pt, 18 pt insets).
struct CompanionStepperRow: View {
    let title: String
    @Binding var value: Int
    let range: ClosedRange<Int>

    var body: some View {
        Stepper(value: $value, in: range) {
            Text(title).font(.body).foregroundStyle(.white)
        }
        .padding(.horizontal, 18)
        .frame(minHeight: GoodnotesModalTheme.rowHeight)
    }
}

/// Segmented control inside a settings card.
struct CompanionSegmentRow<Value: Hashable, Item: Identifiable>: View {
    let items: [Item]
    @Binding var selection: Value
    let tag: (Item) -> Value
    let title: (Item) -> String

    var body: some View {
        Picker("", selection: $selection) {
            ForEach(items) { Text(title($0)).tag(tag($0)) }
        }
        .pickerStyle(.segmented).labelsHidden()
        .padding(.horizontal, 14).padding(.vertical, 10)
    }
}
