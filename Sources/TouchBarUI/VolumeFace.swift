import CoreGraphics

/// The volume character: the speaker everybody knows, with a face. Yellow waves leave it one after the
/// other as it gets louder and its mouth opens with them. Silent, it sleeps beside a small cross.
/// Drawn around the middle of 30 x 30 points.
enum VolumeFace {
    private static func rgb(_ r: CGFloat, _ g: CGFloat, _ b: CGFloat) -> CGColor { CGColor(srgbRed: r, green: g, blue: b, alpha: 1) }
    private static let ink = rgb(0.17, 0.12, 0.36)
    private static let cream = rgb(1, 0.97, 0.91)
    private static let yellow = rgb(1, 0.85, 0.30)
    private static let blush = rgb(1, 0.68, 0.62)

    static func draw(_ c: CGContext, _ v: Double) {
        let silent = v <= 0
        c.setLineCap(.round)
        c.setLineJoin(.round)
        body(c)
        face(c, CGFloat(v), silent: silent)
        silent ? cross(c) : waves(c, CGFloat(v))
    }

    private static func body(_ c: CGContext) {
        // The outline is stroked in the same colour, which rounds the corners.
        let shape = CGMutablePath()
        shape.addLines(between: [CGPoint(x: 0.2, y: -10.8), CGPoint(x: -7.4, y: -3.4), CGPoint(x: -11.8, y: -3.4),
                                 CGPoint(x: -11.8, y: 3.4), CGPoint(x: -7.4, y: 3.4), CGPoint(x: 0.2, y: 10.8)])
        shape.addQuadCurve(to: CGPoint(x: 0.2, y: -10.8), control: CGPoint(x: 2.4, y: 0))
        shape.closeSubpath()
        c.addPath(shape)
        c.setFillColor(cream)
        c.setStrokeColor(cream)
        c.setLineWidth(4)
        c.drawPath(using: .fillStroke)
    }

    private static func face(_ c: CGContext, _ v: CGFloat, silent: Bool) {
        let middle: CGFloat = -4.2
        c.setFillColor(blush)
        for x in [middle - 4.6, middle + 4.6] { disc(c, 1.3, x, -1.4) }
        c.setFillColor(ink)
        c.setStrokeColor(ink)
        c.setLineWidth(1.4)
        for x in [middle - 3.1, middle + 3.1] {
            if silent {
                c.move(to: CGPoint(x: x - 1.5, y: 2.4))
                c.addQuadCurve(to: CGPoint(x: x + 1.5, y: 2.4), control: CGPoint(x: x, y: 0.8))
                c.strokePath()
            } else {
                disc(c, 1.5, x, 2.2)
            }
        }
        if silent {
            c.move(to: CGPoint(x: middle - 1.3, y: -3))
            c.addLine(to: CGPoint(x: middle + 1.3, y: -3))
            c.strokePath()
        } else {
            let w = 2.6 + 2.4 * v, h = 1.5 + 4.3 * v
            c.fillEllipse(in: CGRect(x: middle - w / 2, y: -3.2 - h / 2, width: w, height: h))
        }
    }

    /// Three arcs, each growing out of its middle during its third of the way.
    private static func waves(_ c: CGContext, _ v: CGFloat) {
        c.setStrokeColor(yellow)
        c.setLineWidth(2.3)
        for i in 0..<3 {
            let part = min(1, v * 3 - CGFloat(i))
            guard part > 0 else { break }
            let angle = 0.12 + 0.68 * part
            c.addArc(center: CGPoint(x: -1, y: 0), radius: 7.6 + 3.5 * CGFloat(i),
                     startAngle: -angle, endAngle: angle, clockwise: false)
            c.strokePath()
        }
    }

    private static func cross(_ c: CGContext) {
        c.setStrokeColor(cream)
        c.setLineWidth(2.5)
        c.move(to: CGPoint(x: 7.4, y: 2.9)); c.addLine(to: CGPoint(x: 13.0, y: -2.9))
        c.move(to: CGPoint(x: 7.4, y: -2.9)); c.addLine(to: CGPoint(x: 13.0, y: 2.9))
        c.strokePath()
    }

    private static func disc(_ c: CGContext, _ r: CGFloat, _ x: CGFloat, _ y: CGFloat) {
        c.fillEllipse(in: CGRect(x: x - r, y: y - r, width: 2 * r, height: 2 * r))
    }
}
