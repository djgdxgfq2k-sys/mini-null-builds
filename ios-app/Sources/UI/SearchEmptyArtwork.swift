import SwiftUI
import UIKit

/// Illustration of the empty search panel, 248 × 222 pt. Original artwork when the local catalog
/// has it, otherwise the same motif drawn from paths.
struct SearchEmptyArtwork: View {
    var body: some View {
        Group {
            if let image = OriginalAssets.image("emptystates_search", in: OriginalAssets.app) {
                Image(uiImage: image).renderingMode(.original).resizable().scaledToFit()
            } else {
                SearchArtworkDrawing()
            }
        }
        .frame(width: 248, height: 222)
        .accessibilityHidden(true)
    }
}

private struct SearchArtworkDrawing: View {
    private let page: Color = Color(hex: "#1E213F")
    private let line: Color = Color(hex: "#B9CCE6")
    private let teal: Color = Color(hex: "#00828A")
    private let yellow: Color = Color(hex: "#FFE35A")

    var body: some View {
        ZStack(alignment: .topLeading) {
            sheet(x: 12, y: 10.5)
            sheet(x: 23, y: 23.5)
            frontSheet
            magnifier
            bubble
            Text("hello!")
                .font(.system(size: 24, weight: .regular, design: .serif).italic())
                .foregroundStyle(teal)
                .rotationEffect(.degrees(-12))
                .position(x: 103, y: 116)
        }
        .frame(width: 248, height: 222)
    }

    private func sheet(x: CGFloat, y: CGFloat) -> some View {
        let rect: CGRect = CGRect(x: x, y: y, width: 103, height: 139)
        return ZStack {
            Path { path in path.addRect(rect) }.fill(page)
            Path { path in path.addRect(rect) }.stroke(line, lineWidth: 3)
        }
    }

    private var frontSheet: some View {
        ZStack {
            frontOutline.fill(page)
            frontOutline.stroke(line, style: StrokeStyle(lineWidth: 3, lineJoin: .round))
            Path { path in
                path.move(to: CGPoint(x: 118, y: 35))
                path.addLine(to: CGPoint(x: 118, y: 53.5))
                path.addLine(to: CGPoint(x: 137.5, y: 53.5))
            }
            .stroke(line, style: StrokeStyle(lineWidth: 3, lineJoin: .round))
        }
    }

    private var frontOutline: Path {
        Path { path in
            path.move(to: CGPoint(x: 34.5, y: 35))
            path.addLine(to: CGPoint(x: 118, y: 35))
            path.addLine(to: CGPoint(x: 137.5, y: 53.5))
            path.addLine(to: CGPoint(x: 137.5, y: 174.5))
            path.addLine(to: CGPoint(x: 34.5, y: 174.5))
            path.closeSubpath()
        }
    }

    private var magnifier: some View {
        let handle: Path = Path { path in
            path.move(to: CGPoint(x: 138, y: 154))
            path.addLine(to: CGPoint(x: 177, y: 205))
        }
        return ZStack {
            handle.stroke(line, style: StrokeStyle(lineWidth: 17, lineCap: .round))
            handle.stroke(page, style: StrokeStyle(lineWidth: 11, lineCap: .round))
            Path { path in path.addEllipse(in: CGRect(x: 53.5, y: 68.5, width: 100, height: 100)) }.stroke(line, lineWidth: 3.5)
            Path { path in path.addEllipse(in: CGRect(x: 65.5, y: 80.5, width: 76, height: 76)) }.stroke(line, lineWidth: 3)
        }
    }

    private var bubble: some View {
        let outline: Path = Path { path in
            path.move(to: CGPoint(x: 160, y: 52))
            path.addLine(to: CGPoint(x: 236, y: 52))
            path.addLine(to: CGPoint(x: 237.5, y: 93.5))
            path.addLine(to: CGPoint(x: 160, y: 92))
            path.addLine(to: CGPoint(x: 160, y: 85))
            path.addLine(to: CGPoint(x: 149, y: 83))
            path.addLine(to: CGPoint(x: 159, y: 72))
            path.closeSubpath()
        }
        return ZStack {
            outline.fill(yellow)
            outline.stroke(line, style: StrokeStyle(lineWidth: 2.5, lineJoin: .round))
            Text("hello!")
                .font(.system(size: 22, weight: .semibold, design: .rounded))
                .foregroundStyle(page)
                .position(x: 197, y: 71)
        }
    }
}
