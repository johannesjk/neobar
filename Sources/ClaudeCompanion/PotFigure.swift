import CoreGraphics
import Foundation
import Shared

/// Everything that can move. Poses are blended numerically, so an animation needs only a few key poses.
struct Pose {
    enum Eyes { case closed, dot, wide, happy, cross }
    enum Mouth { case none, open, smile, wavy }

    var lean: CGFloat = 0            // degrees, around the foot of the pot
    var lift: CGFloat = 0            // hop height in points
    var shift: CGFloat = 0
    var tip = CGPoint(x: 17, y: 22)  // end of the stem
    var bend = CGPoint(x: 17, y: 19) // control point of the stem
    var leaves: CGFloat = 8          // leaf length
    var leafAngle: CGFloat = 35      // degrees above the horizon, negative droops
    var bloom: CGFloat = 0           // 0 no flower, 1 open
    var pink: CGFloat = 0            // flower colour: 0 amber, 1 pink
    var gaze = CGPoint.zero
    var leftArm: CGFloat = 215       // degrees
    var rightArm: CGFloat = -35
    var armLength: CGFloat = 4
    var hammer: CGFloat = 0          // 0 hidden, 1 visible
    var hammerAngle: CGFloat = 6
    var wilt: CGFloat = 0            // drained colour and crack
    var snooze: CGFloat = 0
    var dots: CGFloat = 0            // 0...3 thought bubbles
    var alert: CGFloat = 0           // exclamation mark
    var eyes = Eyes.dot
    var mouth = Mouth.none
    // Only the plain theme uses these, see SparkFigure.
    var spin: CGFloat = 0            // degrees
    var grow: CGFloat = 1
    var dim: CGFloat = 0             // drained colour
    var badge: CGFloat = 0           // size of the sign
    var sign = SparkFigure.Sign.none

    func blended(to b: Pose, _ t: CGFloat) -> Pose {
        func mix(_ x: CGFloat, _ y: CGFloat) -> CGFloat { x + (y - x) * t }
        func mix(_ x: CGPoint, _ y: CGPoint) -> CGPoint { CGPoint(x: mix(x.x, y.x), y: mix(x.y, y.y)) }
        var p = t < 0.5 ? self : b   // eyes and mouth switch halfway
        p.lean = mix(lean, b.lean); p.lift = mix(lift, b.lift); p.shift = mix(shift, b.shift)
        p.tip = mix(tip, b.tip); p.bend = mix(bend, b.bend)
        p.leaves = mix(leaves, b.leaves); p.leafAngle = mix(leafAngle, b.leafAngle)
        p.bloom = mix(bloom, b.bloom); p.pink = mix(pink, b.pink); p.gaze = mix(gaze, b.gaze)
        p.leftArm = mix(leftArm, b.leftArm); p.rightArm = mix(rightArm, b.rightArm)
        p.armLength = mix(armLength, b.armLength)
        p.hammer = mix(hammer, b.hammer); p.hammerAngle = mix(hammerAngle, b.hammerAngle)
        p.wilt = mix(wilt, b.wilt); p.snooze = mix(snooze, b.snooze)
        p.dots = mix(dots, b.dots); p.alert = mix(alert, b.alert)
        p.spin = mix(spin, b.spin); p.grow = mix(grow, b.grow); p.dim = mix(dim, b.dim); p.badge = mix(badge, b.badge)
        return p
    }

    /// The still image for an activity.
    static func rest(_ activity: ClaudeActivity) -> Pose {
        guard !Theme.isPlain else { return sparkRest(activity) }
        var p = Pose()
        switch activity {
        case .sleeping:
            p.tip = CGPoint(x: 9.5, y: 20); p.bend = CGPoint(x: 17, y: 24)
            p.leaves = 6; p.leafAngle = -20; p.eyes = .closed; p.snooze = 1; p.armLength = 0
        case .thinking:
            p.lean = 6; p.tip = CGPoint(x: 20, y: 25); p.bend = CGPoint(x: 15, y: 24)
            p.leaves = 6.5; p.leafAngle = 25; p.gaze = CGPoint(x: 0.9, y: 1); p.dots = 3
            p.rightArm = 60; p.armLength = 3
        case .usingTool:
            p.lean = -3; p.leafAngle = 40; p.gaze = CGPoint(x: 0.9, y: -0.6)
            p.rightArm = 10; p.armLength = 3; p.hammer = 1
        case .waitingForUser:
            p.lean = -2; p.tip.y = 22.8; p.leaves = 0; p.bloom = 1
            p.eyes = .wide; p.mouth = .open; p.alert = 1; p.leftArm = 126; p.rightArm = 250; p.armLength = 7.6
        case .finished:
            p.tip.y = 23.8; p.bloom = 0.8; p.pink = 1; p.leafAngle = 22; p.eyes = .happy; p.mouth = .smile
            p.leftArm = 135; p.rightArm = 45; p.armLength = 6
        case .failed:
            p.tip = CGPoint(x: 26, y: 20); p.bend = CGPoint(x: 18, y: 25)
            p.leaves = 6; p.leafAngle = -70; p.wilt = 1; p.eyes = .cross; p.mouth = .wavy
            p.leftArm = 250; p.rightArm = -70
        }
        return p
    }

    /// Key poses for the one-off animation into `activity`, with the time each is reached (seconds).
    static func keys(from old: Pose, into activity: ClaudeActivity) -> [(at: CGFloat, pose: Pose)] {
        guard !Theme.isPlain else { return sparkKeys(from: old, into: activity) }
        let end = rest(activity)
        func with(_ change: (inout Pose) -> Void) -> Pose { var p = end; change(&p); return p }
        switch activity {
        case .sleeping:
            return []
        case .thinking:
            return [(0, old), (0.2, with { $0.lean = 9; $0.dots = 0 }), (0.55, end)]
        case .usingTool:
            let up = with { $0.hammerAngle = 32; $0.lean = 2 }
            let down = with { $0.hammerAngle = -18; $0.lean = -5 }
            return [(0, old), (0.15, up), (0.25, down), (0.4, up), (0.5, down), (0.65, end)]
        case .waitingForUser:
            let out = with { $0.leftArm = 152; $0.armLength = 6; $0.lean = -4 }
            let high = with { $0.leftArm = 119; $0.armLength = 9; $0.lean = 1 }
            return [(0, old), (0.2, high), (0.35, out), (0.5, high), (0.65, out), (0.8, high), (0.95, end)]
        case .finished:
            let crouch = with { $0.bloom = 0.1; $0.leftArm = 215; $0.rightArm = -35; $0.leafAngle = 0; $0.tip.y = 20; $0.armLength = 2 }
            let jump = with { $0.lift = 2.5; $0.leftArm = 115; $0.rightArm = 65; $0.tip.y = 22; $0.bloom = 0.7 }
            return [(0, old), (0.15, crouch), (0.3, jump), (0.45, end), (0.6, jump), (0.8, end)]
        case .failed:
            return [(0, old), (0.15, with { $0.shift = -1.5 }), (0.25, with { $0.shift = 1.5 }),
                    (0.35, with { $0.shift = -1 }), (0.55, end)]
        }
    }

    static func sample(_ keys: [(at: CGFloat, pose: Pose)], at time: CGFloat) -> Pose? {
        guard let first = keys.first, let last = keys.last else { return nil }
        if time <= first.at { return first.pose }
        for (a, b) in zip(keys, keys.dropFirst()) where time < b.at {
            let t = (time - a.at) / (b.at - a.at)
            return a.pose.blended(to: b.pose, t * t * (3 - 2 * t))
        }
        return last.pose
    }
}

/// An original character: a terracotta flower pot whose plant shows how things are going.
enum PotFigure {
    static let size = CGSize(width: 32, height: 30)

    /// `tint` colours the pot for a project. `initials` replace the face where there is no room for a name;
    /// plant, arms and props still show the state.
    static func draw(_ p: Pose, tint: CGColor? = nil, initials: String? = nil, in c: CGContext) {
        c.saveGState()
        c.translateBy(x: p.shift - 2, y: p.lift)
        c.saveGState()
        turn(c, CGPoint(x: 17, y: 1), p.lean)
        plant(p, c)
        body(p, tint, initials, c)
        c.restoreGState()
        extras(p, c)
        c.restoreGState()
    }

    private static func plant(_ p: Pose, _ c: CGContext) {
        let green = Ink.mix(Ink.leaf, Ink.withered, p.wilt)
        let root = CGPoint(x: 17, y: 16)
        curve(c, root, p.bend, p.tip, green, 2)
        if p.leaves > 0.5 {
            // An upright stem carries a pair of leaves; a hanging one carries a single leaf at its tip.
            if p.leafAngle >= 0 {
                let base = CGPoint(x: 17, y: 19.5)
                leaf(c, base, p.leafAngle, p.leaves, green)
                leaf(c, base, 180 - p.leafAngle, p.leaves, green)
            } else {
                leaf(c, p.tip, p.tip.x < 17 ? 180 - p.leafAngle : p.leafAngle, p.leaves, green)
            }
        }
        if p.bloom > 0.05 {
            let petal = Ink.mix(Ink.amber, Ink.pink, p.pink)
            for i in 0..<5 {
                let a = CGFloat(i) * 2 * .pi / 5 + .pi / 2
                dot(c, p.tip.x + cos(a) * 3.4 * p.bloom, p.tip.y + sin(a) * 3.4 * p.bloom, 2.6 * p.bloom, petal)
            }
            dot(c, p.tip.x, p.tip.y, 2.1 * p.bloom, Ink.mix(Ink.dark, Ink.cream, p.pink))
        }
    }

    private static func body(_ p: Pose, _ tint: CGColor?, _ initials: String?, _ c: CGContext) {
        // A project colour is only slightly drained on failure, so that it stays recognisable.
        let clay = tint.map { Ink.mix($0, Ink.dullClay, p.wilt * 0.35) } ?? Ink.mix(Ink.clay, Ink.dullClay, p.wilt)
        let rim = tint == nil ? Ink.mix(Ink.rim, Ink.dullRim, p.wilt) : Ink.mix(clay, Ink.cream, 0.4)
        if p.armLength > 0.3 {
            for (x, angle) in [(CGFloat(8), p.leftArm), (26, p.rightArm)] {
                let from = CGPoint(x: x, y: 9.5)
                line(c, [from, reach(from, angle, p.armLength)], rim, 2.8)
            }
        }
        let pot = CGMutablePath()
        pot.addLines(between: [CGPoint(x: 8.5, y: 14), CGPoint(x: 25.5, y: 14), CGPoint(x: 23, y: 1.8), CGPoint(x: 11, y: 1.8)])
        pot.closeSubpath()
        c.setFillColor(clay); c.setStrokeColor(clay); c.setLineWidth(2); c.setLineJoin(.round)
        c.addPath(pot); c.drawPath(using: .fillStroke)
        box(c, CGRect(x: 6, y: 12.7, width: 22, height: 4.6), 1.8, rim)

        if let initials {
            let line = UsageGauge.condensed(initials, 12.5, .heavy, Ink.dark)
            line.draw(c, x: 17 - line.width / 2, middle: 6.8)
        } else {
            face(p, c)
        }
        if p.wilt > 0.5 {
            line(c, [CGPoint(x: 21, y: 17), CGPoint(x: 18.6, y: 14.2), CGPoint(x: 20.4, y: 12.2)]
                 + (initials == nil ? [CGPoint(x: 17.4, y: 9.4)] : []), Ink.black, 1.3)
        }
        if p.hammer > 0.5 {
            let hand = reach(CGPoint(x: 26, y: 9.5), p.rightArm, p.armLength)
            c.saveGState()
            turn(c, hand, p.hammerAngle)
            box(c, CGRect(x: hand.x - 1, y: hand.y - 2, width: 2, height: 11), 1, Ink.wood)
            box(c, CGRect(x: hand.x - 3.6, y: hand.y + 8.5, width: 7.2, height: 4.6), 1.2, Ink.steel)
            c.restoreGState()
        }
    }

    private static func face(_ p: Pose, _ c: CGContext) {
        for x in [CGFloat(12.8), 21.2] {
            let y: CGFloat = 8
            switch p.eyes {
            case .closed: curve(c, CGPoint(x: x - 2, y: y), CGPoint(x: x, y: y - 2.6), CGPoint(x: x + 2, y: y), Ink.dark, 1.5)
            case .happy: curve(c, CGPoint(x: x - 2, y: y - 0.8), CGPoint(x: x, y: y + 3), CGPoint(x: x + 2, y: y - 0.8), Ink.dark, 1.6)
            case .cross:
                line(c, [CGPoint(x: x - 1.5, y: y - 1.5), CGPoint(x: x + 1.5, y: y + 1.5)], Ink.dark, 1.5)
                line(c, [CGPoint(x: x - 1.5, y: y + 1.5), CGPoint(x: x + 1.5, y: y - 1.5)], Ink.dark, 1.5)
            case .dot, .wide:
                let r: CGFloat = p.eyes == .wide ? 2.5 : 2
                dot(c, x + p.gaze.x, y + p.gaze.y, r, Ink.dark)
                dot(c, x + p.gaze.x + r * 0.35, y + p.gaze.y + r * 0.4, r * 0.35, Ink.cream)
            }
        }
        switch p.mouth {
        case .none: break
        case .open: dot(c, 17, 3.9, 1.5, Ink.dark)
        case .smile: curve(c, CGPoint(x: 15.3, y: 5), CGPoint(x: 17, y: 2.6), CGPoint(x: 18.7, y: 5), Ink.dark, 1.3)
        case .wavy: curve(c, CGPoint(x: 15.4, y: 3.4), CGPoint(x: 17, y: 5.6), CGPoint(x: 18.6, y: 3.4), Ink.dark, 1.3)
        }
    }

    private static func extras(_ p: Pose, _ c: CGContext) {
        if p.snooze > 0.5 {
            for (x, y, s) in [(CGFloat(22.6), CGFloat(19.6), CGFloat(3.6)), (28.6, 23.8, 4.4)] {
                line(c, [CGPoint(x: x, y: y + s), CGPoint(x: x + s, y: y + s), CGPoint(x: x, y: y), CGPoint(x: x + s, y: y)], Ink.cream, 1.6)
            }
        }
        for (i, d) in [(CGFloat(28.4), CGFloat(18.6), CGFloat(1.2)), (30.2, 22, 1.6), (31.6, 26.8, 2.3)].enumerated()
        where p.dots > CGFloat(i) + 0.5 {
            dot(c, d.0, d.1, d.2, Ink.cream)
        }
        if p.alert > 0.5 {
            box(c, CGRect(x: 29.6, y: 10.5, width: 3.6, height: 16.5), 1.8, Ink.amber)
            dot(c, 31.4, 5.6, 2, Ink.amber)
        }
    }

    // MARK: Drawing helpers

    private static func turn(_ c: CGContext, _ about: CGPoint, _ degrees: CGFloat) {
        c.translateBy(x: about.x, y: about.y)
        c.rotate(by: degrees * .pi / 180)
        c.translateBy(x: -about.x, y: -about.y)
    }
    private static func reach(_ from: CGPoint, _ degrees: CGFloat, _ length: CGFloat) -> CGPoint {
        CGPoint(x: from.x + cos(degrees * .pi / 180) * length, y: from.y + sin(degrees * .pi / 180) * length)
    }
    private static func dot(_ c: CGContext, _ x: CGFloat, _ y: CGFloat, _ r: CGFloat, _ color: CGColor) {
        c.setFillColor(color)
        c.fillEllipse(in: CGRect(x: x - r, y: y - r, width: 2 * r, height: 2 * r))
    }
    private static func line(_ c: CGContext, _ points: [CGPoint], _ color: CGColor, _ width: CGFloat) {
        c.setStrokeColor(color); c.setLineWidth(width); c.setLineCap(.round); c.setLineJoin(.round)
        c.addLines(between: points); c.strokePath()
    }
    private static func curve(_ c: CGContext, _ a: CGPoint, _ control: CGPoint, _ b: CGPoint, _ color: CGColor, _ width: CGFloat) {
        c.setStrokeColor(color); c.setLineWidth(width); c.setLineCap(.round)
        c.move(to: a); c.addQuadCurve(to: b, control: control); c.strokePath()
    }
    private static func box(_ c: CGContext, _ r: CGRect, _ radius: CGFloat, _ color: CGColor) {
        c.setFillColor(color)
        c.addPath(CGPath(roundedRect: r, cornerWidth: radius, cornerHeight: radius, transform: nil)); c.fillPath()
    }
    private static func leaf(_ c: CGContext, _ at: CGPoint, _ degrees: CGFloat, _ length: CGFloat, _ color: CGColor) {
        c.saveGState()
        turn(c, at, degrees)
        c.move(to: at)
        c.addQuadCurve(to: CGPoint(x: at.x + length, y: at.y), control: CGPoint(x: at.x + length / 2, y: at.y + length * 0.55))
        c.addQuadCurve(to: at, control: CGPoint(x: at.x + length / 2, y: at.y - length * 0.45))
        c.setFillColor(color); c.fillPath()
        c.restoreGState()
    }
}

enum Ink {
    static let clay = rgb(0xD9704A), rim = rgb(0xF0936A), dark = rgb(0x2A120B), black = rgb(0x000000)
    static let dullClay = rgb(0x9C6656), dullRim = rgb(0xB88472), withered = rgb(0xA89A7C)
    static let leaf = rgb(0x7FC86A), amber = rgb(0xFFB52E), pink = rgb(0xFF9DAE), red = rgb(0xFF5A48)
    static let cream = rgb(0xFFE9D2), wood = rgb(0xD8B08A), steel = rgb(0xDDE3EA)
    static let white = rgb(0xF5F5F5), ash = rgb(0x77716D), green = rgb(0x30D158), signal = rgb(0xFF4B33)
    static let quiet = rgb(0xA99C92), track = rgb(0x4A4039)

    static func rgb(_ hex: Int) -> CGColor {
        CGColor(srgbRed: CGFloat(hex >> 16 & 255) / 255, green: CGFloat(hex >> 8 & 255) / 255,
                blue: CGFloat(hex & 255) / 255, alpha: 1)
    }
    static func mix(_ a: CGColor, _ b: CGColor, _ t: CGFloat) -> CGColor {
        guard t > 0, let x = a.components, let y = b.components else { return a }
        guard t < 1 else { return b }
        return CGColor(srgbRed: x[0] + (y[0] - x[0]) * t, green: x[1] + (y[1] - x[1]) * t,
                       blue: x[2] + (y[2] - x[2]) * t, alpha: 1)
    }
}
