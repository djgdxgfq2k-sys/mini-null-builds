import PencilKit
import UIKit

struct InkSample {
    var point: CGPoint
    var time: TimeInterval
    var force: CGFloat = 0.5
    var altitude: CGFloat = .pi / 2
    var azimuth: CGFloat = 0
    var roll: CGFloat = 0
    var estimateID: Int?
    var awaitingUpdate = false
    /// nil for generated/legacy samples, whose neutral force is the missing-data sentinel.
    var measuredPressure: Bool?
}

/// Local writing behavior. This is not the proprietary Goodnotes stroke engine.
enum InkBuilder {
    private struct Point {
        var sample: InkSample
        var width: CGFloat
        var opacity: CGFloat = 1
        func interpolated(to other: Point, fraction t: CGFloat) -> Point {
            let mix: (CGFloat, CGFloat) -> CGFloat = { $0 + ($1 - $0) * t }
            func angle(_ a: CGFloat, _ b: CGFloat) -> CGFloat { a + atan2(sin(b - a), cos(b - a)) * t }
            return Point(sample: InkSample(point: CGPoint(x: mix(sample.point.x, other.sample.point.x), y: mix(sample.point.y, other.sample.point.y)), time: sample.time + (other.sample.time - sample.time) * Double(t), force: mix(sample.force, other.sample.force), altitude: mix(sample.altitude, other.sample.altitude), azimuth: angle(sample.azimuth, other.sample.azimuth), roll: angle(sample.roll, other.sample.roll)), width: mix(width, other.width), opacity: mix(opacity, other.opacity))
        }
    }
    static func strokes(_ input: [InkSample], settings: ToolSettings, creationDate: Date, seed: UInt32, recognizedShape: RecognizedShape? = nil) -> [PKStroke] {
        if settings.tool == .marker && settings.tape { return TapeInk.strokes(input, settings: settings, creationDate: creationDate) }
        if let shape = recognizedShape {
            let arrows: [[CGPoint]] = GeometricInk.arrowheads(shape.points, tips: shape.arrowTips, width: settings.width)
            if settings.tool == .shapes {
                return GeometricInk.strokes(points: shape.points, settings: settings, closed: shape.closed)
                    + arrows.map { StrokeFactory.stroke(points: GeometricInk.densified($0), color: UIColor(hex: settings.color), width: max(0.1, settings.width)) }
            }
            let force = input.reduce(CGFloat(0)) { $0 + $1.force } / CGFloat(max(1, input.count))
            var clean = settings; clean.stabilization = 0; clean.highlighterStabilization = 0; clean.straightHighlighter = false
            func inked(_ outline: [CGPoint], _ style: ToolSettings) -> [PKStroke] {
                let samples = GeometricInk.densified(outline).enumerated().map { i, point in InkSample(point: point, time: (input.first?.time ?? 0) + Double(i) / 120, force: force, altitude: input.first?.altitude ?? .pi / 2, azimuth: input.first?.azimuth ?? 0, roll: input.first?.roll ?? 0) }
                return strokes(samples, settings: style, creationDate: creationDate, seed: seed)
            }
            var head = clean; head.strokePattern = .solid
            return inked(shape.points, clean) + arrows.flatMap { inked($0, head) }
        }
        guard [.pen, .pencil, .marker, .shapes].contains(settings.tool) else { return [] }
        var samples = input.filter { $0.point.x.isFinite && $0.point.y.isFinite && $0.time.isFinite }
        for i in samples.indices {
            if !samples[i].force.isFinite || settings.pressureMode == .unavailable {
                samples[i].force = 0.5
                samples[i].measuredPressure = false
            }
            if !samples[i].altitude.isFinite { samples[i].altitude = .pi / 2 }
            if !samples[i].azimuth.isFinite { samples[i].azimuth = 0 }
            if !samples[i].roll.isFinite { samples[i].roll = 0 }
        }
        guard !samples.isEmpty else { return [] }
        if samples.count == 2 && [.pen, .shapes].contains(settings.tool) && settings.penStyle != .ballpoint {
            let a = samples[0], b = samples[1]
            let mid = InkSample(point: CGPoint(x: (a.point.x + b.point.x) / 2, y: (a.point.y + b.point.y) / 2), time: (a.time + b.time) / 2, force: (a.force + b.force) / 2, altitude: (a.altitude + b.altitude) / 2, azimuth: (a.azimuth + b.azimuth) / 2, roll: (a.roll + b.roll) / 2)
            samples.insert(mid, at: 1)
        }
        let strength = CGFloat(settings.tool == .marker ? settings.highlighterStabilization : settings.stabilization)
        var smooth = stabilized(samples, strength: min(1, max(0, strength)))
        if settings.tool == .marker && settings.straightHighlighter, let start = smooth.first?.point, var end = smooth.last?.point {
            // Snap nearly horizontal or vertical highlight passes cleanly to the axis (within ~5°), like Goodnotes.
            let rawDX = end.x - start.x, rawDY = end.y - start.y
            let rawLen = hypot(rawDX, rawDY)
            if rawLen > 8 {
                let slopeThreshold: CGFloat = 0.09 // ~5.1 degrees
                if abs(rawDY) < abs(rawDX) * slopeThreshold { end.y = start.y }
                else if abs(rawDX) < abs(rawDY) * slopeThreshold { end.x = start.x }
            }
            let dx = end.x - start.x, dy = end.y - start.y, length = dx * dx + dy * dy
            if length > 0.01 {
                for i in smooth.indices {
                    let t = min(1, max(0, ((smooth[i].point.x - start.x) * dx + (smooth[i].point.y - start.y) * dy) / length))
                    smooth[i].point = CGPoint(x: start.x + dx * t, y: start.y + dy * t)
                }
            }
        }
        // A Pencil without a pressure sensor (USB-C Apple Pencil, passive styluses, fingers) reports one
        // constant force. Fountain and brush pens then swell and thin with writing speed instead, like a
        // real nib: slow strokes lay down more ink, quick flicks come out thin.
        let flatPressure = Self.hasFlatPressure(smooth)
        let flatNib = [.pen, .shapes].contains(settings.tool) && settings.penStyle != .ballpoint && flatPressure
        if flatNib { Self.applySpeedPressure(&smooth) }
        else if !flatPressure { smoothPressure(&smooth) }
        let type: PKInk.InkType
        switch settings.tool {
        case .marker: type = .marker
        case .pencil: type = .pencil
        default: type = settings.penStyle == .fountain ? .fountainPen : .pen
        }
        // Never thinner than PencilKit draws the live line: a 0.05 mm pen showed while writing and then
        // vanished, because the finished stroke was a fraction of a pixel wide.
        let base = max(Self.minimumWidth(type), min(100, settings.width))
        var distances = [CGFloat](repeating: 0, count: smooth.count)
        for i in smooth.indices.dropFirst() { distances[i] = distances[i - 1] + hypot(smooth[i].point.x - smooth[i - 1].point.x, smooth[i].point.y - smooth[i - 1].point.y) }
        let total = distances.last ?? 0
        let points = smooth.enumerated().map { index, sample -> Point in
            var width = settings.tool == .marker ? PenWidthModel.markerWidth(base) : base
            if settings.tool == .pencil {
                // Graphite: pressure darkens the line and widens it a little; tilting the Pencil
                // shades with the side of the lead, a much wider and lighter stroke.
                let force = min(1, max(0, sample.force))
                let tilt = min(1, max(0, 1 - sample.altitude / (.pi / 2) * 1.35))
                let pressureScale: CGFloat = 0.8 + 0.4 * force, tiltScale: CGFloat = 1 + tilt * 3
                width = PenWidthModel.pencilWidth(width) * pressureScale * tiltScale
                var opacity = (0.35 + 0.65 * pow(force, 0.8)) * (1 - tilt * 0.45)
                // No pressure data: a semi transparent graphite line with grain instead of a flat opaque one.
                if flatPressure { opacity = PenWidthModel.flatPencilOpacity(index: index) * (1 - tilt * 0.45) }
                return Point(sample: sample, width: width, opacity: max(0.12, min(1, opacity)))
            }
            if [.pen, .shapes].contains(settings.tool) && settings.penStyle != .ballpoint {
                let minimum: CGFloat = settings.penStyle == .brush && settings.tool != .pencil ? 0.3 : 0.15
                let sensitivity = minimum + (1 - minimum) * CGFloat(settings.pressure)
                if flatNib {
                    // A passive nib derives force from speed even when speed response is off.
                    width *= PenWidthModel.flatPressureFactor(style: settings.penStyle, force: sample.force)
                } else {
                    width *= max(0.08, 1 + sensitivity * (min(1, max(0, sample.force)) * 2 - 1))
                }
                if settings.reactToSpeed, index > 0 {
                    let before = smooth[index - 1], elapsed = max(0.001, sample.time - before.time)
                    let speed = hypot(sample.point.x - before.point.x, sample.point.y - before.point.y) / CGFloat(elapsed)
                    width *= min(1.3, max(0.3, 1.3 - speed / 1600))
                }
                if [.pen, .shapes].contains(settings.tool) && total > 0.1 && settings.sharpness > 0 {
                    let endDistance = min(distances[index], total - distances[index])
                    let radius = min(total / 2, max(1, base * 2) * CGFloat(settings.sharpness))
                    let minimum = 1 - CGFloat(settings.sharpness) * 0.88
                    let t = min(1, endDistance / max(0.01, radius))
                    width *= minimum + (1 - minimum) * t * t * (3 - 2 * t)
                }
            }
            if settings.customNib {
                let t = min(1, max(0, sample.force))
                let curved = pow(t, CGFloat(min(3, max(0.35, settings.pressureExponent))))
                width *= max(0.2, 1 + (curved - t) * 1.6)
                let distance = distances[index]
                let grain = (sin(distance * 1.79) + sin(distance * 0.77) + 2) / 4
                let amount = CGFloat(min(1, max(0, settings.textureAmount))) * grain
                return Point(sample: sample, width: width * (1 - 0.35 * amount), opacity: 1 - 0.75 * amount)
            }
            return Point(sample: sample, width: width)
        }
        let color = UIColor(hex: settings.color)
        let ink = PKInk(type, color: settings.tool == .marker ? color.withAlphaComponent(0.35) : color)
        let segments = patterned(points, pattern: settings.strokePattern, width: settings.tool == .marker ? PenWidthModel.markerWidth(base) : base)
        let startTime = samples[0].time
        return segments.enumerated().map { index, segment in
            var controls = segment.map { point -> PKStrokePoint in
                let angle = point.sample.azimuth + (settings.barrelRoll ? point.sample.roll : 0)
                let aspect: CGFloat = [.pen, .shapes].contains(settings.tool) && settings.penStyle == .fountain ? 0.2 + CGFloat(settings.tipRoundness) * 0.8 : 1
                // Apply the visibility floor after combining pressure, nib aspect and taper.
                let width = max(0.32, point.width)
                return PKStrokePoint(location: point.sample.point, timeOffset: max(0, point.sample.time - startTime), size: CGSize(width: width, height: max(0.2, width * aspect)), opacity: point.opacity, force: max(0, point.sample.force), azimuth: angle, altitude: point.sample.altitude)
            }
            if controls.count == 1, let point = segment.first {
                controls.append(PKStrokePoint(location: CGPoint(x: point.sample.point.x + 0.01, y: point.sample.point.y), timeOffset: max(0, point.sample.time - startTime) + 0.001, size: controls[0].size, opacity: point.opacity, force: max(0, point.sample.force), azimuth: controls[0].azimuth, altitude: point.sample.altitude))
            }
            return PKStroke(ink: ink, path: PKStrokePath(controlPoints: controls, creationDate: creationDate), randomSeed: seed &+ UInt32(index))
        }
    }
    /// Tools whose finished stroke differs from PencilKit's wet ink, so it is shown while writing instead.
    /// Pencil patterns are left out: a vector preview cannot show graphite.
    static func showsFinalLookLive(_ settings: ToolSettings) -> Bool {
        if settings.readOnly || (settings.appleInk && !settings.tape) { return false }
        switch settings.tool {
        case .marker: return settings.tape || settings.straightHighlighter || settings.strokePattern != .solid
        case .pen:
            // Keep native monoline. Variable nibs need the same pressure and taper
            // model while moving as on lift, including input without a force sensor.
            return settings.customNib || settings.penStyle != .ballpoint || settings.strokePattern != .solid || settings.barrelRoll ||
                abs(settings.stabilization - PenWidthModel.defaultStabilization) > 0.0005
        case .shapes: return settings.strokePattern != .solid && settings.holdForShapes
        default: return false
        }
    }
    static func finalLookSettings(_ settings: ToolSettings) -> ToolSettings {
        var result = settings
        // Never shift what was already seen sideways by stabilizing it afterwards.
        result.stabilization = 0
        if !settings.straightHighlighter { result.highlighterStabilization = 0 }
        return result
    }
    /// Our fountain samples already contain the pressure curve and the nib axes.
    /// Bake the cross-section into round pen points so PencilKit doesn't apply a
    /// second fountain nib when the vector preview hands off to the page.
    static func renderedStrokes(_ samples: [InkSample], settings: ToolSettings, creationDate: Date,
                                seed: UInt32, recognizedShape: RecognizedShape? = nil, vectorPreview: Bool = false) -> [PKStroke] {
        let made = strokes(samples, settings: settings, creationDate: creationDate, seed: seed, recognizedShape: recognizedShape)
        guard settings.tool == .pen, settings.penStyle != .ballpoint else { return made }
        // Light Pencil contact must still lay down ink at the selected preset.
        // Leave the pressure curve and taper free above this lower bound.
        let minimum = max(0.6, min(1, settings.width * 0.8))
        return made.map { stroke in
            guard stroke.ink.inkType == .fountainPen || stroke.ink.inkType == .pen else { return stroke }
            let path = stroke.path
            let controls = path.indices.map { i -> PKStrokePoint in
                let p = path[i]
                let a = path[max(0, i - 1)].location
                let b = path[min(path.count - 1, i + 1)].location
                let angle = atan2(b.y - a.y, b.x - a.x) - p.azimuth
                let projected = hypot(p.size.width * sin(angle), p.size.height * cos(angle))
                // Blend light contact into the visibility floor. A hard clamp
                // made the lower end of the pressure range feel unresponsive.
                let visible = projected >= 2 * minimum ? projected : minimum + projected * projected / (4 * minimum)
                let width = vectorPreview ? visible : PenRasterWidth.controlSize(for: visible)
                return PKStrokePoint(location: p.location, timeOffset: p.timeOffset,
                                     size: CGSize(width: width, height: width), opacity: p.opacity,
                                     force: p.force, azimuth: p.azimuth, altitude: p.altitude)
            }
            return PKStroke(ink: PKInk(.pen, color: stroke.ink.color),
                            path: PKStrokePath(controlPoints: controls, creationDate: path.creationDate),
                            transform: stroke.transform, mask: stroke.mask, randomSeed: stroke.randomSeed)
        }
    }

    /// The strokes of a live preview; the same call produces what is committed on lift.
    static func liveStrokes(_ samples: [InkSample], settings: ToolSettings, creationDate: Date, seed: UInt32) -> [PKStroke] {
        let style = settings.tool == .pen ? settings : finalLookSettings(settings)
        return renderedStrokes(samples, settings: style, creationDate: creationDate, seed: seed, vectorPreview: true).map { $0.densified() }
    }
    /// CALayer draws the visible diameter. PencilKit needs its brush footprint instead.
    static func forCanvas(_ preview: [PKStroke], settings: ToolSettings) -> [PKStroke] {
        guard settings.tool == .pen, settings.penStyle != .ballpoint else { return preview }
        return preview.map { stroke in
            guard stroke.ink.inkType == .pen else { return stroke }
            let controls = stroke.path.map { p -> PKStrokePoint in
                let diameter = PenRasterWidth.controlSize(for: p.size.width)
                return PKStrokePoint(location: p.location, timeOffset: p.timeOffset,
                                     size: CGSize(width: diameter, height: diameter), opacity: p.opacity,
                                     force: p.force, azimuth: p.azimuth, altitude: p.altitude)
            }
            return PKStroke(ink: stroke.ink, path: PKStrokePath(controlPoints: controls, creationDate: stroke.path.creationDate),
                            transform: stroke.transform, mask: stroke.mask, randomSeed: stroke.randomSeed)
        }
    }

    /// A stroke PencilKit wrote. It comes back untouched at the default tip settings; moved fountain or brush
    /// sliders scale each point's width relative to the default, keeping points, ink and timing.
    static func adjustedNative(_ stroke: PKStroke, settings: ToolSettings) -> PKStroke {
        let points = Array(stroke.path)
        let broken = points.contains { !($0.location.x.isFinite && $0.location.y.isFinite && $0.size.width.isFinite && $0.size.height.isFinite) }
        let factors = widthFactors(points, settings: settings)
        guard broken || factors != nil else { return stroke }
        let fallback = points.map(\.size.width).first { $0.isFinite && $0 > 0 } ?? max(minimumWidth(stroke.ink.inkType), settings.width)
        let defaults = ToolSettings()
        let aspect: CGFloat = settings.penStyle == .fountain ? (0.2 + CGFloat(settings.tipRoundness) * 0.8) / (0.2 + CGFloat(defaults.tipRoundness) * 0.8) : 1
        var controls: [PKStrokePoint] = []
        for (i, p) in points.enumerated() where p.location.x.isFinite && p.location.y.isFinite {
            let factor: CGFloat = factors?[i] ?? 1
            let width = max(0.32, (p.size.width.isFinite ? p.size.width : fallback) * factor)
            let height = max(0.2, (p.size.height.isFinite ? p.size.height : fallback) * factor * (factors == nil ? 1 : aspect))
            controls.append(PKStrokePoint(location: p.location, timeOffset: p.timeOffset, size: CGSize(width: width, height: height), opacity: p.opacity, force: p.force, azimuth: p.azimuth, altitude: p.altitude))
        }
        guard !controls.isEmpty else { return stroke }
        return PKStroke(ink: stroke.ink, path: PKStrokePath(controlPoints: controls, creationDate: stroke.path.creationDate), transform: stroke.transform, mask: stroke.mask, randomSeed: stroke.randomSeed)
    }
    /// Nil when nothing differs from the defaults (the sliders only exist for fountain and brush pens).
    private static func widthFactors(_ points: [PKStrokePoint], settings: ToolSettings) -> [CGFloat]? {
        guard [.pen, .shapes].contains(settings.tool), settings.penStyle != .ballpoint, !points.isEmpty else { return nil }
        let defaults = ToolSettings()
        let pressureMoved = abs(settings.pressure - defaults.pressure) > 0.001
        let sharpnessMoved = abs(settings.sharpness - defaults.sharpness) > 0.001
        let roundnessMoved = settings.penStyle == .fountain && abs(settings.tipRoundness - defaults.tipRoundness) > 0.001
        guard pressureMoved || sharpnessMoved || roundnessMoved || settings.reactToSpeed else { return nil }
        let forces: [CGFloat] = points.map { $0.force.isFinite ? $0.force : 0 }
        let maximum: CGFloat = forces.max() ?? 0
        let flat = forces.allSatisfy { abs($0 - forces[0]) < 0.0001 }
        let pressureUsable = settings.pressureMode != .unavailable && maximum > 0.0001 && !(flat && settings.pressureMode == .automatic)
        var distances = [CGFloat](repeating: 0, count: points.count)
        for i in points.indices.dropFirst() {
            let step = hypot(points[i].location.x - points[i - 1].location.x, points[i].location.y - points[i - 1].location.y)
            distances[i] = distances[i - 1] + (step.isFinite ? step : 0)
        }
        let total: CGFloat = distances.last ?? 0
        let base: CGFloat = max(minimumWidth(.pen), min(100, settings.width))
        let lowest: CGFloat = settings.penStyle == .brush ? 0.3 : 0.15
        func bounded(_ value: CGFloat, _ low: CGFloat, _ high: CGFloat) -> CGFloat { min(high, max(low, value)) }
        func taper(_ sharpness: CGFloat, _ end: CGFloat) -> CGFloat {
            guard sharpness > 0, total > 0.1 else { return 1 }
            let radius: CGFloat = min(total / 2, max(1, base * 2) * sharpness)
            let thin: CGFloat = 1 - sharpness * 0.88
            return thin + (1 - thin) * min(1, end / max(0.01, radius))
        }
        var speed: CGFloat = 0
        return points.indices.map { i -> CGFloat in
            var factor: CGFloat = 1
            if pressureMoved && pressureUsable {
                let force: CGFloat = bounded(maximum > 1 ? forces[i] / 4.1667 : forces[i], 0, 1) * 2 - 1
                let chosen: CGFloat = lowest + (1 - lowest) * CGFloat(settings.pressure)
                let usual: CGFloat = lowest + (1 - lowest) * CGFloat(defaults.pressure)
                factor *= bounded(max(0.08, 1 + chosen * force) / max(0.08, 1 + usual * force), 0.5, 1.6)
            }
            if sharpnessMoved {
                let end: CGFloat = max(0, min(distances[i], total - distances[i]))
                factor *= bounded(taper(CGFloat(settings.sharpness), end) / taper(CGFloat(defaults.sharpness), end), 0.3, 1.8)
            }
            if roundnessMoved {
                let a = points[max(0, i - 1)].location, b = points[min(points.count - 1, i + 1)].location
                let angle: CGFloat = atan2(b.y - a.y, b.x - a.x) - (points[i].azimuth.isFinite ? points[i].azimuth : 0)
                let chosen: CGFloat = hypot(cos(angle), (0.2 + CGFloat(settings.tipRoundness) * 0.8) * sin(angle))
                let usual: CGFloat = hypot(cos(angle), (0.2 + CGFloat(defaults.tipRoundness) * 0.8) * sin(angle))
                if chosen.isFinite && usual > 0.01 { factor *= chosen / usual }
            }
            if settings.reactToSpeed && i > 0 {
                let elapsed: CGFloat = CGFloat(max(0.001, points[i].timeOffset - points[i - 1].timeOffset))
                let current: CGFloat = (distances[i] - distances[i - 1]) / elapsed
                speed = i == 1 ? current : speed + (current - speed) * 0.25
                factor *= bounded(1.15 - speed / 2400, 0.6, 1.15)
            }
            return factor.isFinite ? bounded(factor, 0.35, 2.2) : 1
        }
    }
    /// The thinnest line PencilKit draws for this ink.
    static func minimumWidth(_ type: PKInk.InkType) -> CGFloat { max(0.1, type.validWidthRange.lowerBound) }
    static func hasFlatPressure(_ samples: [InkSample]) -> Bool {
        !samples.isEmpty && samples.allSatisfy { !($0.measuredPressure ?? (abs($0.force - 0.5) >= 0.001)) }
    }

    /// Time-based filter avoids pressure steps at both 120 and 240 Hz. Missing
    /// readings inside a pressure stroke retain the last measured force.
    private static func smoothPressure(_ samples: inout [InkSample]) {
        guard let first = samples.first else { return }
        var previous = first.force
        for i in samples.indices.dropFirst() {
            let dt = max(0.001, samples[i].time - samples[i - 1].time)
            let alpha = CGFloat(1 - exp(-dt / 0.009))
            if samples[i].measuredPressure != false {
                previous += alpha * (samples[i].force - previous)
            }
            samples[i].force = previous
        }
    }
    /// Replaces a constant force with one derived from smoothed writing speed (0.2 fast … 0.85 slow).
    static func applySpeedPressure(_ samples: inout [InkSample]) {
        var speed: CGFloat = 0
        for i in samples.indices {
            if i > 0 {
                let dt = max(1.0 / 240, samples[i].time - samples[i - 1].time)
                let current = hypot(samples[i].point.x - samples[i - 1].point.x, samples[i].point.y - samples[i - 1].point.y) / CGFloat(dt)
                // Smooth over a few samples so the line breathes instead of flickering.
                speed = i == 1 ? current : speed + (current - speed) * 0.25
            }
            let fast = min(1, max(0, (speed - 60) / 900))
            samples[i].force = 0.85 - 0.65 * pow(fast, 0.7)
        }
        if samples.count > 1 { samples[0].force = samples[1].force }
    }
    /// Builds a smooth quadratic Bezier path through `points` using midpoint interpolation
    /// for crisp, anti-aliased rendering (e.g., laser pointer trails and live vector previews).
    static func smoothPath(points: [CGPoint]) -> UIBezierPath {
        let path = UIBezierPath()
        path.lineCapStyle = .round
        path.lineJoinStyle = .round
        guard let first = points.first else { return path }
        path.move(to: first)
        if points.count == 1 {
            path.addLine(to: CGPoint(x: first.x + 0.01, y: first.y))
            return path
        }
        if points.count == 2 {
            path.addLine(to: points[1])
            return path
        }
        for i in 1 ..< (points.count - 1) {
            let current = points[i]
            let next = points[i + 1]
            let mid = CGPoint(x: (current.x + next.x) * 0.5, y: (current.y + next.y) * 0.5)
            path.addQuadCurve(to: mid, controlPoint: current)
        }
        if let last = points.last {
            path.addLine(to: last)
        }
        return path
    }
    /// A symmetric, one-neighbour filter. Extending a loop can only change its
    /// previous endpoint. Wider sample spacing reduces smoothing for fast flicks.
    private static func stabilized(_ samples: [InkSample], strength: CGFloat) -> [InkSample] {
        guard strength > 0, samples.count > 2 else { return samples }
        var result = samples
        for i in 1 ..< (samples.count - 1) {
            let a = samples[i - 1].point, p = samples[i].point, b = samples[i + 1].point
            let left = hypot(p.x - a.x, p.y - a.y)
            let right = hypot(b.x - p.x, b.y - p.y)
            let span = left + right
            guard span > 0 else { continue }
            let t = left / span
            let weight = 0.5 * strength * min(1, 16 / span)
            result[i].point.x += (a.x + (b.x - a.x) * t - p.x) * weight
            result[i].point.y += (a.y + (b.y - a.y) * t - p.y) * weight
        }
        return result
    }
    private static func patterned(_ points: [Point], pattern: StrokePattern, width: CGFloat) -> [[Point]] {
        guard let first = points.first else { return [] }
        guard pattern != .solid, points.count > 1 else { return [points] }
        let on: CGFloat = pattern == .dotted ? 0 : max(2, width * 4)
        let off = pattern == .dotted ? max(3, width * 3) : max(2, width * 2)
        var output: [[Point]] = [], segment = [first], drawing = true, remaining = on
        if pattern == .dotted { output.append([first]); drawing = false; remaining = off }
        for i in 1..<points.count {
            let a = points[i - 1], b = points[i], length = hypot(b.sample.point.x - a.sample.point.x, b.sample.point.y - a.sample.point.y)
            guard length > 0.0001 else { continue }
            var walked: CGFloat = 0
            while walked < length - 0.0001 {
                let step = min(length - walked, remaining); walked += step; remaining -= step
                let current = a.interpolated(to: b, fraction: walked / length)
                if drawing { segment.append(current) }
                if remaining < 0.0001 {
                    if pattern == .dotted { output.append([current]); remaining = off }
                    else if drawing { output.append(segment); segment = []; drawing = false; remaining = off }
                    else { segment = [current]; drawing = true; remaining = on }
                }
            }
        }
        if drawing && !segment.isEmpty { output.append(segment) }
        return output
    }
}

/// A PencilKit pen point includes the transparent border of its brush. Measure
/// actual coverage once on this OS, including sub-point strokes that render blank.
enum PenRasterWidth {
    private static let table: [CGFloat] = {
        let count = 48, spacing = 20, height = 48
        let width = count * spacing
        var lines: [PKStroke] = []
        for i in 0..<count {
            let x = CGFloat(i * spacing + spacing / 2)
            let points = (0...20).map { CGPoint(x: x, y: CGFloat(4 + 2 * $0)) }
            lines.append(StrokeFactory.stroke(points: points, color: .black, width: CGFloat(i + 1) / 4))
        }
        let rect = CGRect(x: 0, y: 0, width: width, height: height)
        guard let image = PKDrawing(strokes: lines).paperImage(from: rect, scale: 1).cgImage,
              let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8,
                                      bytesPerRow: width * 4, space: CGColorSpaceCreateDeviceRGB(),
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue),
              let data = context.data else { return [] }
        context.clear(rect)
        context.draw(image, in: rect)
        defer { withExtendedLifetime(context) {} }
        let bytes = data.assumingMemoryBound(to: UInt8.self)
        var widths: [CGFloat] = []
        for i in 0..<count {
            var sum = 0
            for y in 16..<32 {
                for x in (i * spacing)..<((i + 1) * spacing) {
                    sum += Int(bytes[4 * (y * width + x) + 3])
                }
            }
            widths.append(max(widths.last ?? 0, CGFloat(sum) / (16 * 255)))
        }
        return widths
    }()

    static func visibleWidth(for control: CGFloat) -> CGFloat {
        guard control.isFinite, control > 0 else { return 0 }
        guard let last = table.last, last > 1 else { return max(0, control - 2) }
        let position = control * 4
        if position >= CGFloat(table.count) { return last + control - CGFloat(table.count) / 4 }
        let index = Int(position)
        let lower = index == 0 ? 0 : table[index - 1]
        return lower + (table[index] - lower) * (position - CGFloat(index))
    }

    static func controlSize(for visible: CGFloat) -> CGFloat {
        guard let last = table.last, last > 1 else { return visible + 2 }
        var lo = 0, hi = table.count
        while lo < hi {
            let mid = (lo + hi) / 2
            if table[mid] < visible { lo = mid + 1 } else { hi = mid }
        }
        if lo == table.count { return CGFloat(lo) / 4 + visible - last }
        let below = lo == 0 ? 0 : table[lo - 1]
        let fraction = (visible - below) / max(0.001, table[lo] - below)
        return (CGFloat(lo) + fraction) / 4
    }
}
