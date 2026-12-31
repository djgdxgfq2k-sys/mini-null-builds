import SwiftUI
import PencilKit

/// The ruler accessory: drag it with one finger, turn it with two. Strokes written along either edge
/// snap to a straight line on that edge, like a real ruler.
@MainActor final class RulerState: ObservableObject {
    @Published var triangle = false
    @Published var compass = false
    @Published var radius: CGFloat = 70
    @Published var sweep: CGFloat = 360
    @Published var visible = false
    /// Centre in window coordinates and rotation in radians.
    @Published var center = CGPoint(x: 600, y: 420)
    @Published var angle: CGFloat = 0
    static let length: CGFloat = 900, height: CGFloat = 76

    /// The two long edges as (point, unit direction) in window coordinates.
    static let triangleWidth: CGFloat = 380
    var size: CGSize {
        triangle ? CGSize(width: Self.triangleWidth, height: Self.triangleWidth / 2)
                 : CGSize(width: Self.length, height: Self.height)
    }

    var edges: [(CGPoint, CGVector, CGFloat)] {
        let w = size.width / 2, h = size.height / 2
        func rotate(_ x: CGFloat, _ y: CGFloat) -> CGPoint {
            CGPoint(x: center.x + x * cos(angle) - y * sin(angle), y: center.y + x * sin(angle) + y * cos(angle))
        }
        let a = rotate(-w, h), b = rotate(w, h)
        let pairs = triangle ? [(a, b), (a, rotate(0, -h)), (rotate(0, -h), b)] : [(a, b), (rotate(-w, -h), rotate(w, -h))]
        return pairs.map { start, end in
            let length = hypot(end.x - start.x, end.y - start.y)
            let direction = CGVector(dx: (end.x - start.x) / length, dy: (end.y - start.y) / length)
            return (start, direction, length)
        }
    }

    static func settled(_ angle: CGFloat, step: Int) -> CGFloat {
        let increment = CGFloat(step > 0 ? step : 45) * .pi / 180
        let target = (angle / increment).rounded() * increment
        return abs(angle - target) < 0.035 ? target : angle
    }

    /// Straightens `stroke` onto an edge when every point lies close to it; nil when it was drawn elsewhere.
    func snapped(_ stroke: PKStroke, toWindow: (CGPoint) -> CGPoint, fromWindow: (CGPoint) -> CGPoint) -> PKStroke? {
        guard visible, !compass else { return nil }
        let points = Array(stroke.path)
        guard points.count > 1 else { return nil }
        let window = points.map { toWindow($0.location.applying(stroke.transform)) }
        for (origin, d, length) in edges {
            func along(_ p: CGPoint) -> CGFloat { (p.x - origin.x) * d.dx + (p.y - origin.y) * d.dy }
            func across(_ p: CGPoint) -> CGFloat { abs(-(p.x - origin.x) * d.dy + (p.y - origin.y) * d.dx) }
            guard window.allSatisfy({ across($0) < 18 && along($0) >= -12 && along($0) <= length + 12 }) else { continue }
            let a = along(window.first!), b = along(window.last!)
            guard abs(a - b) > 3 else { continue }
            let invert = stroke.transform.inverted()
            let snappedPoints = points.enumerated().map { i, p -> PKStrokePoint in
                let t = CGFloat(i) / CGFloat(points.count - 1), s = a + (b - a) * t
                let w = CGPoint(x: origin.x + d.dx * s, y: origin.y + d.dy * s)
                return PKStrokePoint(location: fromWindow(w).applying(invert), timeOffset: p.timeOffset, size: p.size, opacity: p.opacity, force: p.force, azimuth: p.azimuth, altitude: p.altitude)
            }
            return PKStroke(ink: stroke.ink, path: PKStrokePath(controlPoints: snappedPoints, creationDate: stroke.path.creationDate), transform: stroke.transform, mask: stroke.mask)
        }
        return nil
    }
}

struct RulerFace: Shape {
    let triangle: Bool
    func path(in rect: CGRect) -> Path {
        if !triangle { return Path(roundedRect: rect, cornerRadius: 6) }
        var p = Path()
        p.move(to: CGPoint(x: rect.minX, y: rect.maxY))
        p.addLine(to: CGPoint(x: rect.midX, y: rect.minY))
        p.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY))
        p.closeSubpath()
        return p
    }
}

@MainActor struct RulerOverlay: View {
    @ObservedObject var state: RulerState
    let commands: CanvasCommands
    @State private var dragStart: CGPoint?
    @State private var angleStart: CGFloat?
    @State private var span: CGFloat = 100

    var body: some View {
        GeometryReader { geo in
            let origin = geo.frame(in: .global).origin
            TimelineView(.periodic(from: .now, by: 0.1)) { _ in
                let page = commands.target?.viewport?.document
                let edge = state.edges[0]
                let a = page?.convert(edge.0, from: nil) ?? edge.0
                let end = CGPoint(x: edge.0.x + edge.1.dx * edge.2, y: edge.0.y + edge.1.dy * edge.2)
                let b = page?.convert(end, from: nil) ?? end
                let length = max(0.01, hypot(b.x-a.x, b.y-a.y))
                let scale = edge.2 / length
                let measured = min(span, length)
                let start = CGPoint(x: a.x + (b.x-a.x) / 2, y: a.y + (b.y-a.y) / 2)
                let angle = atan2(b.y-a.y, b.x-a.x) * 180 / .pi
                if state.compass {
                    CompassOverlay(state: state, commands: commands, origin: origin)
                } else {
                face(scale: scale, value: measured)
                    .rotationEffect(.radians(state.angle))
                    .position(x: state.center.x - origin.x, y: state.center.y - origin.y)
                    .gesture(movement(in: geo.frame(in: .global)))
                VStack(spacing: 5) {
                    HStack {
                        Button(state.triangle ? "Lineal" : "Geodreieck") { state.triangle.toggle() }
                        Button("Zirkel") { state.compass = true }
                        Button("0°") { state.angle = 0 }
                        Button("90°") { state.angle = .pi / 2 }
                        Button("Schließen") { state.visible = false }
                    }
                    Text(String(format: "x %.1f  y %.1f  ·  %.1f°  ·  %.1f pt  (%.1f mm)",
                                start.x, start.y, angle, measured, PenWidthModel.mm(points: measured)))
                        .font(.caption.monospacedDigit()).minimumScaleFactor(0.65).lineLimit(1)
                    Slider(value: Binding(get: { min(span, length) }, set: { span = $0 }), in: 0...length)
                        .accessibilityLabel("Messstrecke")
                }
                .font(.subheadline).padding(10).frame(maxWidth: 390).background(.regularMaterial, in: RoundedRectangle(cornerRadius: 16))
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom).padding(.bottom, 24)
                }
            }
            .onAppear { recenter(geo.frame(in: .global)) }
            .onChange(of: geo.size) { _, _ in recenter(geo.frame(in: .global)) }
        }
    }

    private func recenter(_ bounds: CGRect) {
        if !bounds.insetBy(dx: 30, dy: 30).contains(state.center) {
            state.center = CGPoint(x: bounds.midX, y: bounds.midY)
        }
    }

    private func face(scale: CGFloat, value: CGFloat) -> some View {
        let triangle = state.triangle
        let outline = RulerFace(triangle: triangle)
        return ZStack {
            outline.fill(Color(white: 0.95).opacity(triangle ? 0.48 : 0.74))
            outline.stroke(.black.opacity(0.45), lineWidth: 1)
            Canvas { ctx, size in
                let mid = size.width / 2, h = size.height
                let step: CGFloat = scale < 0.4 ? 25 : (scale < 1 ? 10 : (scale < 4 ? 5 : 1))
                let count = min(300, Int(mid / (step * scale)))
                for i in -count...count {
                    let x = mid + CGFloat(i) * step * scale
                    let major = i % 5 == 0
                    var tick = Path()
                    tick.move(to: CGPoint(x: x, y: h))
                    tick.addLine(to: CGPoint(x: x, y: h - (major ? 15 : 7)))
                    ctx.stroke(tick, with: .color(.black), lineWidth: 0.7)
                    if major {
                        ctx.draw(Text("\(abs(i) * Int(step))").font(.caption2).foregroundColor(.black), at: CGPoint(x: x, y: h - 24))
                    }
                }
                if triangle {
                    for i in 1..<18 {
                        let angle = CGFloat(i) * .pi / 18
                        let r = 0.88 * h / (abs(cos(angle)) + sin(angle))
                        let tip = CGPoint(x: mid + r * cos(angle), y: h - r * sin(angle))
                        var ray = Path()
                        ray.move(to: CGPoint(x: mid, y: h))
                        ray.addLine(to: tip)
                        ctx.stroke(ray, with: .color(.black.opacity(i == 9 ? 0.9 : 0.35)), lineWidth: 0.8)
                        if i % 3 == 0 { ctx.draw(Text("\(i * 10)°").font(.caption2).foregroundColor(.black), at: tip) }
                    }
                }
                let width = value * scale
                ctx.fill(Path(CGRect(x: mid - width / 2, y: h - 4, width: width, height: 4)), with: .color(.blue))
            }.clipShape(outline)
        }
        .frame(width: state.size.width, height: state.size.height)
        .contentShape(outline)
    }

    private func movement(in rect: CGRect) -> some Gesture {
        SimultaneousGesture(
            DragGesture(coordinateSpace: .global).onChanged { v in
                let start = dragStart ?? state.center
                dragStart = start
                state.center = CGPoint(x: min(rect.maxX - 20, max(rect.minX + 20, start.x + v.translation.width)),
                                       y: min(rect.maxY - 20, max(rect.minY + 20, start.y + v.translation.height)))
            }.onEnded { _ in dragStart = nil },
            RotationGesture().onChanged { r in
                let start = angleStart ?? state.angle
                angleStart = start
                state.angle = RulerState.settled(start + CGFloat(r.radians), step: UserDefaults.standard.integer(forKey: ConstructionGuides.angleKey))
            }.onEnded { _ in angleStart = nil }
        )
    }
}
