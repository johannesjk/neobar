import CoreGraphics
import Shared

/// The figure of the plain theme: Claude's mark with a small sign at its lower right for the state.
/// It moves with the same few frames as the pot.
@MainActor enum SparkFigure {
    enum Sign { case none, thinking, tool, alert, done, failed }

    static func draw(_ p: Pose, initials: String?, tint: CGColor?, in c: CGContext) {
        c.saveGState()
        defer { c.restoreGState() }
        c.translateBy(x: (Theme.hasFoot ? 12.5 : Theme.isGlass ? 13.5 : 14.5) + p.shift, y: 15 + p.lift + (Theme.hasFoot ? 2 : 0))
        if let initials {
            let line = UsageGauge.condensed(initials, 17, .bold, tint ?? Ink.white)
            line.draw(c, x: -line.width / 2, middle: 0)
        } else {
            c.saveGState()
            c.rotate(by: p.spin * .pi / 180)
            ClaudeMark.draw(c, size: (Theme.hasFoot ? 21 : Theme.isGlass ? 19 : 26) * p.grow, color: Ink.mix(Theme.isLight ? Ink.white : ClaudeMark.clay, Ink.ash, p.dim))
            c.restoreGState()
        }
        if p.sign != .none, p.badge > 0.05 { sign(p.sign, p.badge, c) }
    }

    private static func sign(_ sign: Sign, _ scale: CGFloat, _ c: CGContext) {
        if Theme.hasFoot || Theme.isGlass {
            // A small light at the upper right.
            let r = 2.7 * scale
            c.setFillColor(sign == .alert ? Ink.amber : sign == .done ? Ink.green : sign == .failed ? Ink.red : Ink.white)
            return c.fillEllipse(in: CGRect(x: 13.4 - r, y: 8.6 - r, width: 2 * r, height: 2 * r))
        }
        c.translateBy(x: 10.6, y: -8.2)
        c.scaleBy(x: scale, y: scale)
        // A gap all around sets it apart from the mark.
        c.setBlendMode(.clear)
        c.fillEllipse(in: CGRect(x: -7.6, y: -7.6, width: 15.2, height: 15.2))
        c.setBlendMode(.normal)
        let ground: CGColor = switch sign {
        case .alert: Ink.amber
        case .done: Ink.green
        case .failed: Ink.red
        default: Ink.white
        }
        c.setFillColor(ground)
        c.fillEllipse(in: CGRect(x: -6.2, y: -6.2, width: 12.4, height: 12.4))
        c.setFillColor(Ink.black); c.setStrokeColor(Ink.black)
        c.setLineWidth(1.9); c.setLineCap(.round); c.setLineJoin(.round)
        func line(_ points: [(CGFloat, CGFloat)]) {
            c.addLines(between: points.map { CGPoint(x: $0.0, y: $0.1) }); c.strokePath()
        }
        func dot(_ x: CGFloat, _ y: CGFloat, _ r: CGFloat) { c.fillEllipse(in: CGRect(x: x - r, y: y - r, width: 2 * r, height: 2 * r)) }
        switch sign {
        case .none: break
        case .thinking: for x in [-3.2, 0, 3.2] as [CGFloat] { dot(x, 0, 1.15) }
        case .tool: line([(-2.9, 2.4), (-0.6, 0), (-2.9, -2.4)]); line([(0.9, -2.5), (3.2, -2.5)])
        case .alert: line([(0, 3.4), (0, -0.2)]); dot(0, -3.2, 1.15)
        case .done: line([(-2.8, 0), (-0.8, -2.2), (3, 2.3)])
        case .failed: line([(-2.2, -2.2), (2.2, 2.2)]); line([(-2.2, 2.2), (2.2, -2.2)])
        }
    }
}

extension Pose {
    static func sparkRest(_ activity: ClaudeActivity) -> Pose {
        var p = Pose()
        p.badge = 1
        switch activity {
        case .sleeping: p.dim = 1; p.badge = 0; p.grow = 0.92
        case .thinking: p.sign = .thinking
        case .usingTool: p.sign = .tool
        case .waitingForUser: p.sign = .alert
        case .finished: p.sign = .done
        case .failed: p.sign = .failed; p.dim = 0.7
        }
        return p
    }

    static func sparkKeys(from old: Pose, into activity: ClaudeActivity) -> [(at: CGFloat, pose: Pose)] {
        let end = sparkRest(activity)
        func with(_ change: (inout Pose) -> Void) -> Pose { var p = end; change(&p); return p }
        switch activity {
        case .sleeping:
            return []
        case .thinking:
            return [(0, old), (0.3, with { $0.spin = 32; $0.grow = 0.86; $0.badge = 0 }),
                    (0.7, with { $0.spin = -8; $0.grow = 1.05; $0.badge = 1.1 }), (0.95, end)]
        case .usingTool:
            let small = with { $0.grow = 0.86; $0.spin = 12; $0.badge = 0.6 }, large = with { $0.grow = 1.05; $0.spin = -4 }
            return [(0, old), (0.15, small), (0.3, large), (0.45, small), (0.6, large), (0.75, end)]
        case .waitingForUser:
            let left = with { $0.spin = 16; $0.grow = 1.08; $0.badge = 1.15 }, right = with { $0.spin = -16; $0.grow = 1.08; $0.badge = 0.9 }
            return [(0, old), (0.2, left), (0.35, right), (0.5, left), (0.65, right), (0.8, left), (1, end)]
        case .finished:
            return [(0, old), (0.18, with { $0.grow = 0.76; $0.spin = -20; $0.badge = 0 }),
                    (0.4, with { $0.grow = 1.12; $0.spin = 14; $0.badge = 1.2 }), (0.6, with { $0.grow = 0.97; $0.spin = -3 }), (0.75, end)]
        case .failed:
            return [(0, old), (0.15, with { $0.shift = -1.5; $0.badge = 0.6 }), (0.25, with { $0.shift = 1.5 }),
                    (0.35, with { $0.shift = -1 }), (0.55, end)]
        }
    }
}
