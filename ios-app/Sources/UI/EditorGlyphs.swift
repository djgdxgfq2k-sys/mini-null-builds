import SwiftUI

/// Vector stand-ins, on a 24 pt grid, for toolbar art that no system symbol resembles.
/// Used by builds without the local catalogs.
struct EditorGlyph: Shape {
    enum Kind {
        case readOnly, sidebar, lassoRectangle, lassoFreehand, writingPen, eraser(EraserStyle), shapes, laser, accessories
        case assistant, microphone, elbow, curve, drawShape
    }
    let kind: Kind

    static func kind(for name: String) -> Kind? {
        switch name.replacingOccurrences(of: "_selected", with: "") {
        case "newToolbar/document_mode": return .readOnly
        case "navbar/sidebar": return .sidebar
        case "newToolbar/lasso/lasso_rectangular": return .lassoRectangle
        case "newToolbar/lasso/lasso_freehand", "newToolbar/lasso/lasso": return .lassoFreehand
        case "newToolbar/writing_tools/writing_tools": return .writingPen
        case "newToolbar/eraser/eraser_stroke": return .eraser(.stroke)
        case "newToolbar/eraser/eraser_standard": return .eraser(.standard)
        case "newToolbar/eraser/eraser_precision": return .eraser(.precision)
        case "newToolbar/shapes": return .shapes
        case "newToolbar/laser_pointer": return .laser
        case "newToolbar/accessories3": return .accessories
        case "nexus/agent": return .assistant
        case "mediaAndDevices/microphone-01": return .microphone
        case "ShapeTool/line_type/elbow_none_triangle": return .elbow
        case "ShapeTool/line_type/curved_none_triangle": return .curve
        case "newToolbar/shapes/drawing_mode": return .drawShape
        default: return nil
        }
    }

    func path(in rect: CGRect) -> Path {
        var path = Path()
        switch kind {
        case .readOnly: readOnly(&path)
        case .sidebar: sidebar(&path)
        case .lassoRectangle: lassoRectangle(&path)
        case .lassoFreehand: lassoFreehand(&path)
        case .writingPen: writingPen(&path)
        case .eraser(let style):
            eraserBody(&path, style: style)
            eraserCap(&path)
            if style == .stroke { line(&path, 1, 21, 20, 21) }
            if style == .standard { line(&path, 5, 21, 15, 21) }
        case .shapes: shapes(&path)
        case .laser: laser(&path)
        case .accessories: accessories(&path)
        case .assistant: assistant(&path)
        case .microphone: microphone(&path)
        case .elbow: elbow(&path)
        case .curve: curve(&path)
        case .drawShape: drawShape(&path)
        }
        let side: CGFloat = min(rect.width, rect.height)
        let scale: CGFloat = side / 24
        let transform = CGAffineTransform(translationX: rect.midX - side / 2, y: rect.midY - side / 2)
            .scaledBy(x: scale, y: scale)
        return path.applying(transform)
    }

    /// Selection colours for the 24 pt vector fallback. Catalog builds use their
    /// own selected art. Reuse the outline paths so the fill stays registered.
    var selectedArtwork: some View {
        ZStack {
            selectedFills
            self.stroke(EditorColors.selectedInk, style: StrokeStyle(lineWidth: 1.5, lineCap: .round, lineJoin: .round))
            if case .laser = kind {
                Path { laserLight(&$0) }
                    .stroke(Color(hex: "#E50109"), style: StrokeStyle(lineWidth: 1.5, lineCap: .round))
            }
        }
        .frame(width: 24, height: 24)
        .accessibilityHidden(true)
    }

    @ViewBuilder private var selectedFills: some View {
        switch kind {
        case .writingPen:
            Path { penBarrel(&$0) }.fill(Color(hex: "#00C2DF"))
            Path { penTip(&$0) }.fill(Color(hex: "#E2D48D"))
        case .eraser(let style):
            Path { eraserBody(&$0, style: style) }.fill(Color(hex: "#E1DDDC"))
            Path { eraserCap(&$0) }.fill(Color(hex: "#00C2DF"))
        case .shapes:
            Path { triangle(&$0) }.fill(Color(hex: "#E2D48D"))
            Path { circle(&$0, 7, 17.5, 4) }.fill(Color(hex: "#B7CDE2"))
            Path { box(&$0, 13.5, 13.5, 8, 8, 2) }.fill(Color(hex: "#C8DA74"))
        case .lassoRectangle, .lassoFreehand:
            Path { path in
                if case .lassoFreehand = kind {
                    path.move(to: point(4, 7))
                    path.addCurve(to: point(17, 3.5), control1: point(5, 1), control2: point(10, 5))
                    path.addCurve(to: point(10, 20), control1: point(27, 3), control2: point(13, 19))
                    path.addCurve(to: point(4, 7), control1: point(1, 23), control2: point(6, 14))
                } else {
                    box(&path, 3, 3, 17, 17, 4)
                }
            }.fill(Color(hex: "#B9F4FE"))
            Path { cursor(&$0) }.stroke(EditorColors.selectedPill, style: StrokeStyle(lineWidth: 4, lineJoin: .round))
            Path { cursor(&$0) }.fill(.white)
        case .laser:
            Path { laserBody(&$0) }.fill(Color(hex: "#726E6E"), style: FillStyle(eoFill: true))
        default:
            EmptyView()
        }
    }

    private func point(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: x, y: y) }

    private func line(_ path: inout Path, _ x1: CGFloat, _ y1: CGFloat, _ x2: CGFloat, _ y2: CGFloat) {
        path.move(to: point(x1, y1))
        path.addLine(to: point(x2, y2))
    }

    private func circle(_ path: inout Path, _ x: CGFloat, _ y: CGFloat, _ radius: CGFloat) {
        path.addEllipse(in: CGRect(x: x - radius, y: y - radius, width: radius * 2, height: radius * 2))
    }

    private func box(_ path: inout Path, _ x: CGFloat, _ y: CGFloat, _ width: CGFloat, _ height: CGFloat, _ radius: CGFloat) {
        path.addRoundedRect(in: CGRect(x: x, y: y, width: width, height: height), cornerSize: CGSize(width: radius, height: radius))
    }

    private func sparkle(_ path: inout Path, _ x: CGFloat, _ y: CGFloat, _ radius: CGFloat) {
        path.move(to: point(x, y - radius))
        path.addQuadCurve(to: point(x + radius, y), control: point(x, y))
        path.addQuadCurve(to: point(x, y + radius), control: point(x, y))
        path.addQuadCurve(to: point(x - radius, y), control: point(x, y))
        path.addQuadCurve(to: point(x, y - radius), control: point(x, y))
    }

    /// Page with three lines and an eye at the lower right, traced from the reference glyph.
    private func readOnly(_ path: inout Path) {
        path.move(to: point(11, 21.5))
        path.addLine(to: point(6, 21.5))
        path.addQuadCurve(to: point(3, 18.5), control: point(3, 21.5))
        path.addLine(to: point(3, 5))
        path.addQuadCurve(to: point(6, 2), control: point(3, 2))
        path.addLine(to: point(16.2, 2))
        path.addQuadCurve(to: point(19.2, 5), control: point(19.2, 2))
        path.addLine(to: point(19.2, 13))
        line(&path, 6.8, 7, 15.2, 7)
        line(&path, 6.8, 11, 13.2, 11)
        line(&path, 6.8, 15, 9.2, 15)
        path.move(to: point(12.6, 19))
        path.addQuadCurve(to: point(21.8, 19), control: point(17.2, 13.6))
        path.addQuadCurve(to: point(12.6, 19), control: point(17.2, 24.4))
        circle(&path, 17.2, 19, 0.8)
    }

    private func sidebar(_ path: inout Path) {
        box(&path, 2.5, 3.5, 19, 17, 3)
        line(&path, 13.5, 3.5, 13.5, 20.5)
        line(&path, 6, 8, 10, 8)
        line(&path, 6, 12, 10, 12)
        line(&path, 6, 16, 10, 16)
    }

    private func cursor(_ path: inout Path) {
        path.move(to: point(12, 11.5))
        path.addLine(to: point(21.5, 14.8))
        path.addLine(to: point(17.4, 16.8))
        path.addLine(to: point(15.2, 21))
        path.closeSubpath()
    }

    private func lassoRectangle(_ path: inout Path) {
        path.move(to: point(3, 7))
        path.addQuadCurve(to: point(7, 3), control: point(3, 3))
        line(&path, 10, 3, 13, 3)
        path.move(to: point(16, 3))
        path.addQuadCurve(to: point(20, 7), control: point(20, 3))
        line(&path, 20, 9.5, 20, 11)
        line(&path, 3, 10, 3, 13)
        path.move(to: point(3, 16))
        path.addQuadCurve(to: point(7, 20), control: point(3, 20))
        line(&path, 9, 20, 11, 20)
        cursor(&path)
    }

    private func lassoFreehand(_ path: inout Path) {
        path.move(to: point(4, 7))
        path.addQuadCurve(to: point(9, 3), control: point(5, 2))
        line(&path, 12, 4, 14.5, 4)
        path.move(to: point(17, 3.5))
        path.addQuadCurve(to: point(20, 10), control: point(22, 4))
        line(&path, 4, 10, 5, 13)
        path.move(to: point(3.5, 16))
        path.addQuadCurve(to: point(10, 20), control: point(3, 22))
        cursor(&path)
    }

    private func writingPen(_ path: inout Path) {
        penBarrel(&path)
        penTip(&path)
        path.move(to: point(11, 20.5))
        path.addCurve(to: point(16, 16), control1: point(15, 20.5), control2: point(18, 16))
        path.addCurve(to: point(21.5, 19.5), control1: point(13, 16), control2: point(14, 24))
    }

    private func penBarrel(_ path: inout Path) {
        path.move(to: point(4, 15))
        path.addLine(to: point(16, 3))
        path.addCurve(to: point(20, 7), control1: point(18.5, 0.5), control2: point(22.5, 4.5))
        path.addLine(to: point(8, 19))
        path.closeSubpath()
    }

    private func penTip(_ path: inout Path) {
        path.move(to: point(4, 15))
        path.addLine(to: point(2, 21))
        path.addLine(to: point(8, 19))
    }

    private func eraserBody(_ path: inout Path, style: EraserStyle) {
        path.move(to: point(10, 6.5))
        path.addLine(to: point(3, 13.5))
        path.addQuadCurve(to: point(3, 18), control: point(1, 16))
        if style == .precision {
            path.addQuadCurve(to: point(10, 21), control: point(7.5, 24))
        } else {
            path.addLine(to: point(6, 21))
            path.addLine(to: point(10, 21))
        }
        path.addLine(to: point(17.5, 13.5))
    }

    private func eraserCap(_ path: inout Path) {
        path.move(to: point(10, 6.5))
        path.addLine(to: point(13, 3.5))
        path.addQuadCurve(to: point(18, 3.5), control: point(15.5, 1))
        path.addLine(to: point(21, 6.5))
        path.addQuadCurve(to: point(21, 10), control: point(23, 8.25))
        path.addLine(to: point(17.5, 13.5))
        path.closeSubpath()
    }

    private func triangle(_ path: inout Path) {
        path.move(to: point(7, 2.5))
        path.addLine(to: point(11, 10))
        path.addLine(to: point(3, 10))
        path.closeSubpath()
    }

    private func shapes(_ path: inout Path) {
        triangle(&path)
        path.move(to: point(14, 4))
        path.addQuadCurve(to: point(19, 10), control: point(20, 3))
        line(&path, 19, 10, 16.5, 8)
        line(&path, 19, 10, 21.5, 7.5)
        circle(&path, 7, 17.5, 4)
        box(&path, 13.5, 13.5, 8, 8, 2)
    }

    private func laser(_ path: inout Path) {
        laserBody(&path)
        laserLight(&path)
    }

    private func laserBody(_ path: inout Path) {
        var body = Path()
        body.addRoundedRect(in: CGRect(x: -8, y: -3.2, width: 16, height: 6.4), cornerSize: CGSize(width: 3.2, height: 3.2))
        body.addEllipse(in: CGRect(x: -6, y: -1.4, width: 2.8, height: 2.8))
        let turn = CGAffineTransform(translationX: 9, y: 15).rotated(by: -CGFloat.pi / 4)
        path.addPath(body.applying(turn))
    }

    private func laserLight(_ path: inout Path) {
        circle(&path, 18, 6, 1.3)
        line(&path, 18, 2, 18, 3)
        line(&path, 18, 9, 18, 10)
        line(&path, 14, 6, 15, 6)
        line(&path, 21, 6, 22, 6)
        line(&path, 15.2, 3.2, 15.9, 3.9)
        line(&path, 20.1, 8.1, 20.8, 8.8)
        line(&path, 20.8, 3.2, 20.1, 3.9)
    }

    private func accessories(_ path: inout Path) {
        box(&path, 2.5, 3, 8, 18, 2)
        line(&path, 2.5, 7.5, 5.5, 7.5)
        line(&path, 2.5, 12, 6.5, 12)
        line(&path, 2.5, 16.5, 5.5, 16.5)
        circle(&path, 16.5, 7, 3.8)
        line(&path, 14.8, 7, 18.2, 7)
        line(&path, 16.5, 5.3, 16.5, 8.7)
        line(&path, 19.2, 9.8, 21.5, 12)
        box(&path, 13, 14, 8, 7.5, 3)
        line(&path, 17, 16, 17, 18)
        line(&path, 17, 18, 18.6, 18)
    }

    private func assistant(_ path: inout Path) {
        path.move(to: point(3, 13))
        path.addCurve(to: point(16, 16.5), control1: point(4, 21), control2: point(13, 22))
        sparkle(&path, 17, 6.5, 4.5)
    }

    private func microphone(_ path: inout Path) {
        box(&path, 7, 3, 6, 12, 3)
        path.move(to: point(3.5, 11))
        path.addCurve(to: point(16.5, 11), control1: point(3.5, 20.5), control2: point(16.5, 20.5))
        line(&path, 10, 18.2, 10, 21.5)
        line(&path, 7, 21.5, 13, 21.5)
        sparkle(&path, 18, 5, 3.8)
    }

    private func arrowhead(_ path: inout Path) {
        line(&path, 17, 21, 14, 17.5)
        line(&path, 17, 21, 20, 17.5)
    }

    private func elbow(_ path: inout Path) {
        circle(&path, 6, 4.5, 2)
        path.move(to: point(6, 6.5))
        path.addLine(to: point(6, 13))
        path.addLine(to: point(17, 13))
        path.addLine(to: point(17, 21))
        arrowhead(&path)
    }

    private func curve(_ path: inout Path) {
        circle(&path, 6, 4.5, 2)
        path.move(to: point(6, 6.5))
        path.addCurve(to: point(11.5, 12), control1: point(6, 17), control2: point(10, 16))
        path.addCurve(to: point(17, 21), control1: point(13.5, 6), control2: point(17, 9))
        arrowhead(&path)
    }

    private func drawShape(_ path: inout Path) {
        circle(&path, 9, 15, 6.5)
        path.move(to: point(8.5, 8))
        path.addLine(to: point(8.5, 6))
        path.addQuadCurve(to: point(11.5, 3), control: point(8.5, 3))
        path.addLine(to: point(18, 3))
        path.addQuadCurve(to: point(21, 6), control: point(21, 3))
        path.addLine(to: point(21, 13))
        path.addQuadCurve(to: point(18, 16), control: point(21, 16))
        path.addLine(to: point(16, 16))
    }
}
