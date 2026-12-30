import SwiftUI

private struct GoodnotesSheetStyle: ViewModifier {
    func body(content: Content) -> some View {
        content.scrollContentBackground(.hidden).background(Theme.popover)
            .toolbarBackground(Theme.sidebar, for: .navigationBar)
            .toolbarBackground(.visible, for: .navigationBar)
            .tint(Theme.accent).preferredColorScheme(.dark)
    }
}
extension View {
    func goodnotesSheet() -> some View { modifier(GoodnotesSheetStyle()) }
    func goodnotesPill() -> some View {
        background(Theme.pill, in: RoundedRectangle(cornerRadius: 18))
            .overlay { RoundedRectangle(cornerRadius: 18).strokeBorder(Theme.border, lineWidth: 0.5) }
            .shadow(color: .black.opacity(0.28), radius: 12, y: 4)
    }
}

/// Back flap colour of a folder: a more saturated, slightly darker version of the front, never an opacity.
enum FolderTone {
    static func back(_ hex: String) -> UIColor {
        let p3 = hex.hasPrefix("display-p3:")
        let digits = hex.replacingOccurrences(of: "display-p3:", with: "").replacingOccurrences(of: "#", with: "")
        let value = UInt32(digits, radix: 16) ?? 0
        let rgb = [(value >> 16) & 255, (value >> 8) & 255, value & 255].map { CGFloat($0) / 255 }
        let high = max(rgb[0], rgb[1], rgb[2]), low = min(rgb[0], rgb[1], rgb[2])
        let saturation = high > 0 ? (high - low) / high : 0
        let boosted = high > 0.8 ? min(1, saturation * 1.22) : saturation
        let brightness = max(0, high - darkening(high))
        // Same hue: every channel keeps its relative distance from the strongest one.
        let out: [CGFloat] = rgb.map { (channel: CGFloat) -> CGFloat in high > low ? brightness * (1 - boosted * (high - channel) / (high - low)) : brightness }
        if p3 { return UIColor(displayP3Red: out[0], green: out[1], blue: out[2], alpha: 1) }
        return UIColor(red: out[0], green: out[1], blue: out[2], alpha: 1)
    }

    /// How much darker the back is, interpolated between colours sampled from the original folders.
    private static func darkening(_ brightness: CGFloat) -> CGFloat {
        let samples: [(CGFloat, CGFloat)] = [(0.118, 0.082), (0.639, 0.125), (0.867, 0.043), (0.98, 0.02)]
        var previous = samples[0]
        if brightness <= previous.0 { return previous.1 }
        for next in samples.dropFirst() {
            if brightness <= next.0 { return previous.1 + (next.1 - previous.1) * (brightness - previous.0) / (next.0 - previous.0) }
            previous = next
        }
        return previous.1
    }
}

/// The one folder drawing: 156 x 136 canvas with a 140 x 120 cover at x 8, as in the original layer art.
struct FolderArtwork: View {
    static let canvas = CGSize(width: 156, height: 136)
    static let cover = CGRect(x: 8, y: 0, width: 140, height: 120)
    let color: String
    var symbol: String? = nil

    var body: some View {
        GeometryReader { geometry in
            let scale = geometry.size.width / Self.canvas.width
            ZStack {
                artwork(scale: scale)
                if let symbol { badge(symbol, scale: scale) }
            }.frame(width: geometry.size.width, height: geometry.size.height)
        }
        .aspectRatio(Self.canvas.width / Self.canvas.height, contentMode: .fit)
        .shadow(color: .black.opacity(0.28), radius: 7, y: 6)
    }

    @ViewBuilder private func artwork(scale: CGFloat) -> some View {
        if let catalog = OriginalAssets.library, OriginalAssets.image("custom-folder/front_cover", in: catalog) != nil {
            ZStack {
                layer("custom-folder/back_shadow", catalog)
                layer("custom-folder/back_cover", catalog, tint: Color(uiColor: FolderTone.back(color)))
                layer("custom-folder/front_cover", catalog, tint: Color(hex: color))
                layer("custom-folder/front_highlight", catalog)
                layer("custom-folder/front_shadow", catalog)
            }
        } else {
            drawn(scale: scale)
        }
    }

    @ViewBuilder private func layer(_ name: String, _ catalog: Bundle, tint: Color? = nil) -> some View {
        if let tint { Image(name, bundle: catalog).renderingMode(.template).resizable().scaledToFit().foregroundStyle(tint) }
        else { Image(name, bundle: catalog).resizable().scaledToFit() }
    }

    /// Vector stand-in for builds without the catalog, in the same canvas geometry.
    private func drawn(scale: CGFloat) -> some View {
        ZStack(alignment: .top) {
            FolderBackShape().fill(Color(uiColor: FolderTone.back(color)))
                .overlay { FolderBackShape().stroke(.white.opacity(0.16), lineWidth: 0.5) }
            front(scale: scale).padding(.top, 20 * scale)
        }
        .frame(width: Self.cover.width * scale, height: Self.cover.height * scale)
        .frame(width: Self.canvas.width * scale, height: Self.canvas.height * scale, alignment: .top)
    }

    private func front(scale: CGFloat) -> some View {
        let shape = RoundedRectangle(cornerRadius: 12 * scale, style: .circular)
        let highlight: [Gradient.Stop] = [
            .init(color: .white.opacity(0.15), location: 0), .init(color: .white.opacity(0.04), location: 0.1),
            .init(color: .white.opacity(0), location: 0.2), .init(color: .white.opacity(0), location: 1),
        ]
        let shade: [Gradient.Stop] = [
            .init(color: .black.opacity(0), location: 0), .init(color: .black.opacity(0), location: 0.9),
            .init(color: .black.opacity(0.1), location: 1),
        ]
        return shape.fill(Color(hex: color))
            .overlay { shape.fill(LinearGradient(stops: highlight, startPoint: .top, endPoint: .bottom)) }
            .overlay { shape.fill(LinearGradient(stops: shade, startPoint: .top, endPoint: .bottom)) }
            .overlay { shape.strokeBorder(.white.opacity(0.16), lineWidth: 0.5) }
    }

    @ViewBuilder private func badge(_ symbol: String, scale: CGFloat) -> some View {
        if symbol.hasPrefix("folder-symbols/") {
            OriginalIcon(name: symbol, catalog: OriginalAssets.library, size: 29 * scale).foregroundStyle(.white.opacity(0.8)).offset(y: 8 * scale)
        } else {
            Image(systemName: symbol).font(.system(size: 29 * scale, weight: .light)).foregroundStyle(.white.opacity(0.8)).offset(y: 8 * scale)
        }
    }
}

/// Back flap with the tab, drawn in a 140 x 120 box.
struct FolderBackShape: Shape {
    func path(in rect: CGRect) -> Path {
        let k = rect.width / 140
        func point(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: rect.minX + x * k, y: rect.minY + y * k) }
        let radius = 12 * k, bottom = rect.height / k
        var path = Path()
        path.move(to: point(0, 12))
        path.addArc(tangent1End: point(0, 0), tangent2End: point(41, 0), radius: radius)
        path.addLine(to: point(41, 0))
        path.addCurve(to: point(68, 10), control1: point(52, 0), control2: point(56, 10))
        path.addArc(tangent1End: point(140, 10), tangent2End: point(140, bottom), radius: radius)
        path.addArc(tangent1End: point(140, bottom), tangent2End: point(0, bottom), radius: radius)
        path.addArc(tangent1End: point(0, bottom), tangent2End: point(0, 0), radius: radius)
        path.closeSubpath()
        return path
    }
}
