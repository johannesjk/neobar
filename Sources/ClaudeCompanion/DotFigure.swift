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
        let reach = 4.7 * min(1.08, max(0.25, 1 - (1 - p.grow) * 2.6)), turn = Double(p.spin) * .pi / 180
        c.setFillColor(color)
        for row in -4...4 { for column in -4...4 {
            let far = hypot(Double(column), Double(row))
            guard far <= Double(reach) else { continue }
            let eighth = Double.pi / 4, angle = atan2(Double(row), Double(column)) - turn
            let off = abs(angle - (angle / eighth).rounded() * eighth) * far
            // The shorter rays between the four long ones.
            let isShort = Int((angle / eighth).rounded()) % 2 != 0
            guard far == 0 || off < 0.5, !isShort || far < 4.4 else { continue }
            // Working, the middle is open; thinking, only the tips and the middle are lit.
            if p.sign == .tool, far < 1.5 { continue }
            if p.sign == .thinking, far > 1.5, far < 2.9 { continue }
            Dots.lamp(c, CGFloat(column) * Dots.pitch, CGFloat(row) * Dots.pitch)
        } }
        c.fillPath()
    }

    /// The number and both limits, with finer lamps.
    static func draw(_ face: UsageFace, in c: CGContext) {
        let tint: CGColor = switch face.level {
        case .calm: Ink.white
        case .warm: Ink.amber
        case .critical: Ink.signal
        }
        let map = Dots.digits(face.percent.map(String.init) ?? "–", small: true), width = CGFloat(map[0].count)
        let pitch = min(2, 22 / width)
        Dots.draw(c, map, middle: CGPoint(x: 11, y: 21), color: tint, pitch: pitch)
        func row(_ y: CGFloat, _ percent: Int?, _ color: CGColor) {
            let lit = percent.map { Int((Double($0) / 100 * 11).rounded(.up)) } ?? 0
            for (color, range) in [(color, 0..<lit), (Ink.track, lit..<11)] {
                c.setFillColor(color)
                for i in range { Dots.lamp(c, 1 + CGFloat(i) * 2, y, 2) }
                c.fillPath()
            }
        }
        row(face.otherFirst ? 3 : 7, face.percent, tint)
        row(face.otherFirst ? 7 : 3, face.other, Ink.quiet)
    }
}
