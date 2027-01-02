import SwiftUI

/// The lecture summary: a small paper card below the floating tool bar at the top right. It exists only while there
/// is an answer to show, and only its own area takes touches, so the page around it stays writable.
@MainActor struct AnswerHUD: View {
    static let alignment: Alignment = .topTrailing
    /// Below the floating capsules (row 3) with the same gap they keep to the toolbar.
    static let topInset = ReferenceLayout.floatingGap + ReferenceLayout.floatingHeight + CompanionStyle.s

    let hud: LectureHUDModel
    @ObservedObject var quick: QuickControlsState
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        ZStack(alignment: .topTrailing) {
            if let card = hud.card, !quick.zen {
                LectureSummaryCard(card: card) { hud.dismiss() }
                    .equatable()
                    .padding(.top, Self.topInset).padding(.trailing, CompanionStyle.m)
                    .transition(reduceMotion ? .opacity : .move(edge: .top).combined(with: .opacity))
            }
        }
        .animation(reduceMotion ? nil : .spring(response: 0.32, dampingFraction: 0.86), value: hud.card)
        .onChange(of: hud.card?.headline) { _, headline in
            if let headline { AccessibilityNotification.Announcement(headline).post() }
        }
    }
}

struct LectureSummaryCard: View, Equatable {
    let card: LectureHUDModel.Card
    let dismiss: () -> Void

    nonisolated static func == (a: LectureSummaryCard, b: LectureSummaryCard) -> Bool { a.card == b.card }

    var body: some View {
        VStack(alignment: .leading, spacing: CompanionStyle.s) {
            HStack(alignment: .firstTextBaseline, spacing: CompanionStyle.s) {
                Text(card.headline)
                    .font(CompanionStyle.hudHeadline).foregroundStyle(CompanionStyle.paperInk)
                    .lineLimit(3).fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
                if card.checking {
                    Circle().fill(CompanionStyle.accent).frame(width: 5, height: 5)
                        .accessibilityElement().accessibilityLabel("Antwort wird geprüft")
                }
            }
            ForEach(Array(card.bullets.enumerated()), id: \.offset) { _, bullet in
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text("•").foregroundStyle(CompanionStyle.paperSecondary)
                    Text(bullet).foregroundStyle(CompanionStyle.paperInk.opacity(0.86)).fixedSize(horizontal: false, vertical: true)
                }
                .font(CompanionStyle.hudBody)
            }
            Text(card.anchor.isEmpty ? card.status : card.status + " · " + card.anchor)
                .font(CompanionStyle.caption).foregroundStyle(CompanionStyle.paperSecondary)
                .lineLimit(2).fixedSize(horizontal: false, vertical: true)
        }
        .padding(.horizontal, 14).padding(.vertical, CompanionStyle.m)
        .frame(width: CompanionStyle.hudWidth, alignment: .leading)
        .modifier(CompanionPaperBackground())
        .onTapGesture(perform: dismiss)
        .gesture(DragGesture(minimumDistance: 12).onEnded { value in
            if value.translation.height < -20, abs(value.translation.width) < -value.translation.height { dismiss() }
        })
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isButton)
        .accessibilityHint("Tippen oder nach oben wischen zum Ausblenden")
        .accessibilityAction(.escape, dismiss)
    }
}
