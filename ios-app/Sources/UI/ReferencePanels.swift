import SwiftUI

struct ReferenceToolMenu: View {
    let title: String
    let entries: [(String, String)]
    var enabled: Set<Int> = [0, 1, 2, 3]
    let action: (Int) -> Void
    private let popoverSurface = Color(hex: "#1C1C1E")
    private let cardSurface = Color(hex: "#2A2A2D")
    private let dividerColor = Color(hex: "#3A3A3D")
    var body: some View {
        VStack(spacing: 14) {
            Text(title).font(.system(size: 17, weight: .semibold)).padding(.top, 4)
            VStack(spacing: 0) {
                ForEach(entries.indices, id: \.self) { index in
                    Button { action(index) } label: {
                        HStack(spacing: 12) {
                            OriginalIcon(name: entries[index].1, size: 22).frame(width: 24)
                            Text(entries[index].0)
                            Spacer()
                        }
                        .font(.system(size: 15))
                        .padding(.horizontal, 16)
                        .frame(height: 48)
                        .contentShape(Rectangle())
                    }
                    .disabled(!enabled.contains(index))
                    .opacity(enabled.contains(index) ? 1 : 0.4)
                    if index < entries.count - 1 {
                        Rectangle().fill(dividerColor).frame(height: 0.5).padding(.leading, 52).padding(.trailing, 16)
                    }
                }
            }.background(cardSurface, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        }
        .padding(16)
        .frame(width: 280)
        .foregroundStyle(.white)
        .background(popoverSurface)
        .presentationBackground(popoverSurface)
        .presentationCompactAdaptation(.popover)
        .buttonStyle(.solidPlain)
    }
}
