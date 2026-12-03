import SwiftUI

/// Full-screen presentation of a notebook's pages: no toolbars, swipe / tap edges / arrow keys to change page.
@MainActor struct PresentationView: View {
    let pages: [NotebookPage]
    let directory: URL
    @State var index: Int
    let close: () -> Void
    @FocusState private var focused: Bool

    private func move(_ delta: Int) { index = PDFExportSupport.presentationIndex(current: index, delta: delta, count: pages.count) }

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            if pages.indices.contains(index) {
                GeometryReader { geometry in
                    NotebookPreview(page: pages[index], directory: directory, width: min(1600, max(600, geometry.size.width - 24)), sharedCache: false).padding(12)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
            HStack(spacing: 0) {
                Color.clear.contentShape(Rectangle()).onTapGesture { move(-1) }
                Color.clear.contentShape(Rectangle()).onTapGesture { move(1) }
            }
            VStack {
                HStack {
                    Spacer()
                    Text("\(index + 1) / \(max(1, pages.count))").font(.footnote).foregroundStyle(.white.opacity(0.6))
                    Button(action: close) { Image(systemName: "xmark.circle.fill").font(.title2).foregroundStyle(.white.opacity(0.7)) }.accessibilityLabel("Präsentation beenden")
                }.padding(14)
                Spacer()
            }
        }
        .gesture(DragGesture(minimumDistance: 40).onEnded { value in
            if abs(value.translation.width) > abs(value.translation.height) { move(value.translation.width < 0 ? 1 : -1) }
        })
        .focusable()
        .focused($focused)
        .onKeyPress(.leftArrow) { move(-1); return .handled }
        .onKeyPress(.rightArrow) { move(1); return .handled }
        .onKeyPress(.upArrow) { move(-1); return .handled }
        .onKeyPress(.downArrow) { move(1); return .handled }
        .onKeyPress(.space) { move(1); return .handled }
        .onKeyPress(.escape) { close(); return .handled }
        .onAppear { focused = true }
        .statusBarHidden(true)
    }
}
