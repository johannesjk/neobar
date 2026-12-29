import CoreGraphics
import Shared

/// The figure of the dots theme: eight rays of lamps. Its colour and shape tell the state, and it moves with the
/// frames of the plain theme: turning it lights other lamps, growing it lights them from the middle outwards.
enum DotFigure {
    @MainActor static func draw(_ p: Pose, initials: String?, tint: CGColor?, in c: CGContext) {
        c.saveGState()
        defer { c.restoreGState() }
        c.translateBy(x: 15 + p.shift, y: 15)
        if let initials {
            let line = UsageGauge.condensed(initials, 17, .bold, tint ?? Ink.white)
            return line.draw(c, x: -line.width / 2, middle: 0)
        }
        let color: CGColor = switch p.sign {
        case .alert, .failed: Ink.signal
        case .done: Ink.green
        default: Ink.mix(ClaudeMark.clay, Ink.ash, p.dim)
        }
        if p.sign == .failed, p.badge > 0.8 { return Dots.draw(c, Dots.map("xmark.octagon.fill")!, middle: .zero, color: color) }
        // At rest exactly on the lamps; the sign says which of them.
        let reach = 5.1 * min(1.08, max(0.25, 1 - (1 - p.grow) * 2.6)), turn = Double(p.spin) * .pi / 180
        c.setFillColor(color)
        for row in -4...3 { for column in -4...3 {
            // Eight by eight lamps like every sign: the middle lies between them.
            let x = Double(column) + 0.5, y = Double(row) + 0.5, far = hypot(x, y)
            guard far <= Double(reach) else { continue }
            let eighth = Double.pi / 4, angle = atan2(y, x) - turn
            let off = abs(angle - (angle / eighth).rounded() * eighth) * far
            guard far < 1 || off < 0.55 else { continue }
            // Working, the middle is open; thinking, only the tips and the middle are lit.
            if p.sign == .tool, far < 1 { continue }
            if p.sign == .thinking, far > 1, far < 2.9 { continue }
            Dots.lamp(c, CGFloat(x) * Dots.pitch, CGFloat(y) * Dots.pitch)
        } }
        c.fillPath()
    }

    /// The number and below it both limits, together as high as the figure.
    static func draw(_ face: UsageFace, in c: CGContext) {
        let tint: CGColor = switch face.level {
        case .calm: Ink.white
        case .warm: Ink.amber
        case .critical: Ink.signal
        }
        let map = Dots.digits(face.percent.map(String.init) ?? "–", small: true), width = CGFloat(map[0].count)
        let pitch = min(Dots.pitch, 22 / width)
        Dots.draw(c, map, middle: CGPoint(x: 21.5 - width * pitch / 2, y: 19.5), color: tint, pitch: pitch)
        func row(_ y: CGFloat, _ percent: Int?, _ color: CGColor) {
            let lit = percent.map { Int((Double($0) / 100 * 7).rounded(.up)) } ?? 0
            for (color, range) in [(color, 0..<min(7, lit)), (Ink.track, min(7, lit)..<7)] {
                c.setFillColor(color)
                for i in range { Dots.lamp(c, 2 + CGFloat(i) * Dots.pitch, y) }
                c.fillPath()
            }
        }
        row(face.otherFirst ? 4.5 : 7.5, face.percent, tint)
        row(face.otherFirst ? 7.5 : 4.5, face.other, Ink.quiet)
    }
}
