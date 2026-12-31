import SwiftUI

@MainActor struct CompassOverlay: View {
    @ObservedObject var state: RulerState
    let commands: CanvasCommands
    let origin: CGPoint

    var body: some View {
        if let page = commands.target?.viewport?.document {
            let pivot = page.convert(state.center, from: nil)
            let reference = page.convert(CGPoint(x: state.center.x + cos(state.angle), y: state.center.y + sin(state.angle)), from: nil)
            let arc = CompassArc(pivot: pivot, radius: state.radius,
                                 start: atan2(reference.y - pivot.y, reference.x - pivot.x),
                                 sweep: state.sweep * .pi / 180)
            let local = CGPoint(x: state.center.x - origin.x, y: state.center.y - origin.y)
            let tip = page.convert(arc.point(at: 0), to: nil)
            let end = CGPoint(x: tip.x - origin.x, y: tip.y - origin.y)
            ZStack {
                Path { path in
                    path.move(to: local)
                    path.addLine(to: end)
                    path.addArc(center: local, radius: hypot(end.x - local.x, end.y - local.y),
                                startAngle: .radians(state.angle), endAngle: .radians(state.angle + arc.sweep), clockwise: false)
                }
                .stroke(.blue, style: StrokeStyle(lineWidth: 2, dash: [6, 4]))
                .allowsHitTesting(false)
                handle("scope", title: "Mittelpunkt")
                    .position(local)
                    .gesture(DragGesture(coordinateSpace: .global).onChanged { value in
                        if page.bounds.contains(page.convert(value.location, from: nil)) { state.center = value.location }
                    })
                handle("pencil.tip", title: "Radius und Startwinkel")
                    .position(end)
                    .gesture(DragGesture(coordinateSpace: .global).onChanged { value in
                        let p = page.convert(value.location, from: nil)
                        state.radius = max(2, min(3000, hypot(p.x - pivot.x, p.y - pivot.y)))
                        state.angle = atan2(value.location.y - state.center.y, value.location.x - state.center.x)
                    })
                VStack {
                    HStack {
                        Button("Lineal") { state.compass = false; state.triangle = false }
                        Spacer()
                        Button("Zeichnen") { commands.target?.construct(arc) }
                            .disabled(!page.bounds.contains(pivot) || !page.isUserInteractionEnabled)
                        Button("Fertig") { state.visible = false }
                    }
                    Text(String(format: "r %.1f pt · %.1f mm · %.0f°", state.radius, PenWidthModel.mm(points: state.radius), state.sweep))
                        .monospacedDigit()
                    HStack {
                        Slider(value: $state.sweep, in: 1...360, step: 1).accessibilityLabel("Öffnungswinkel")
                        Button("Kreis") { state.sweep = 360 }
                    }
                }
                .font(.subheadline).padding().frame(maxWidth: 360).background(.regularMaterial, in: RoundedRectangle(cornerRadius: 16))
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom).padding(.bottom, 24)
            }
        }
    }

    private func handle(_ symbol: String, title: String) -> some View {
        Image(systemName: symbol).foregroundStyle(.white).frame(width: 34, height: 34)
            .background(.blue, in: Circle()).padding(5).contentShape(Circle()).accessibilityLabel(title)
    }
}
