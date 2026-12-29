import AppKit
import Shared

/// The pictures of the plain theme: white shapes without faces, in the same places and with the same moving
/// parts as the characters they stand in for.
enum PlainFaces {
    static let white = CGColor(gray: 0.96, alpha: 1)
    private static let faint = CGColor(gray: 1, alpha: 0.26)
    /// The keys. The same grey as the projects.
    static var key: [CGColor] { Array(repeating: Theme.hasTiles ? CGColor(gray: 0.20, alpha: 1) : .clear, count: 2) }

    static func track(_ level: SystemLevel) -> [CGColor] {
        level == .brightness ? pair((0.40, 0.28, 0.12), (0.80, 0.58, 0.24)) : pair((0.15, 0.26, 0.42), (0.28, 0.50, 0.80))
    }

    static func pair(_ a: (CGFloat, CGFloat, CGFloat), _ b: (CGFloat, CGFloat, CGFloat)) -> [CGColor] {
        [CGColor(srgbRed: a.0, green: a.1, blue: a.2, alpha: 1), CGColor(srgbRed: b.0, green: b.1, blue: b.2, alpha: 1)]
    }

    // MARK: Around the middle of 30 x 30 points

    static func sun(_ c: CGContext, _ v: Double, color: CGColor = white) {
        let v = CGFloat(v)
        c.saveGState()
        defer { c.restoreGState() }
        c.scaleBy(x: 1.12, y: 1.12)
        c.setLineCap(.round)
        c.setStrokeColor(color); c.setFillColor(color)
        c.fillEllipse(in: CGRect(x: -4.8, y: -4.8, width: 9.6, height: 9.6))
        c.setLineWidth(2)
        for i in 0..<8 {
            let a = CGFloat(i) * .pi / 4 + v * .pi / 4, to = 7.9 + 3.1 * v
            c.move(to: CGPoint(x: cos(a) * 7.8, y: sin(a) * 7.8))
            c.addLine(to: CGPoint(x: cos(a) * to, y: sin(a) * to))
        }
        c.strokePath()
    }

    static func speaker(_ c: CGContext, _ v: Double) {
        let v = CGFloat(v)
        c.saveGState()
        defer { c.restoreGState() }
        c.scaleBy(x: 1.15, y: 1.15)
        c.setLineCap(.round); c.setLineJoin(.round)
        let shape = CGMutablePath()
        shape.addLines(between: [CGPoint(x: -1.8, y: -6.8), CGPoint(x: -6.4, y: -2.7), CGPoint(x: -10, y: -2.7),
                                 CGPoint(x: -10, y: 2.7), CGPoint(x: -6.4, y: 2.7), CGPoint(x: -1.8, y: 6.8)])
        shape.closeSubpath()
        c.addPath(shape)
        c.setFillColor(white); c.setStrokeColor(white); c.setLineWidth(2)
        c.drawPath(using: .fillStroke)
        c.setLineWidth(2)
        guard v > 0 else {
            c.move(to: CGPoint(x: 4, y: 3.2)); c.addLine(to: CGPoint(x: 10.4, y: -3.2))
            c.move(to: CGPoint(x: 4, y: -3.2)); c.addLine(to: CGPoint(x: 10.4, y: 3.2))
            c.strokePath()
            return
        }
        for i in 0..<3 {
            func arc(_ part: CGFloat, _ color: CGColor) {
                c.setStrokeColor(color)
                c.addArc(center: CGPoint(x: -1.6, y: 0), radius: 5 + 3.8 * CGFloat(i), startAngle: -0.72 * part, endAngle: 0.72 * part, clockwise: false)
                c.strokePath()
            }
            let part = min(1, v * 3 - CGFloat(i))
            arc(1, faint)
            if part > 0 { arc(max(0.08, part), white) }
        }
    }

    /// An earbud with its tip, and the sign of the noise mode on it. Darker while nobody wears it.
    @MainActor static func bud(_ c: CGContext, _ mode: BudsState.Mode?) {
        c.saveGState()
        c.rotate(by: -.pi / 4)
        c.setFillColor(CGColor(gray: 0.62, alpha: 1))
        c.addPath(CGPath(roundedRect: CGRect(x: 6, y: -4.6, width: 7.2, height: 9.2), cornerWidth: 3.2, cornerHeight: 3.2, transform: nil))
        c.fillPath()
        c.restoreGState()
        c.setFillColor(mode == nil ? CGColor(gray: 0.78, alpha: 1) : white)
        c.fillEllipse(in: CGRect(x: -11, y: -9.8, width: 20.8, height: 20.8))
        guard let sign = mode.flatMap({ symbolBitmap($0.symbol, size: 11, weight: .bold, colors: [NSColor(white: 0.12, alpha: 1)]) }) else { return }
        let size = CGSize(width: CGFloat(sign.width) / 2, height: CGFloat(sign.height) / 2)
        c.draw(sign, in: CGRect(x: -0.6 - size.width / 2, y: 0.6 - size.height / 2, width: size.width, height: size.height))
    }

    // MARK: 40 x 30 points

    static func camera(_ c: CGContext, open: Bool) {
        c.saveGState()
        defer { c.restoreGState() }
        c.translateBy(x: 20, y: 15); c.scaleBy(x: 1.1, y: 1.1); c.translateBy(x: -20, y: -15)
        c.setFillColor(white)
        let body = CGMutablePath()
        body.addRoundedRect(in: CGRect(x: 8, y: 5.5, width: 24, height: 16.5), cornerWidth: 3.6, cornerHeight: 3.6)
        body.addRoundedRect(in: CGRect(x: 15, y: 18, width: 10, height: 7), cornerWidth: 2.4, cornerHeight: 2.4)
        c.addPath(body)
        c.fillPath(using: .winding)
        // The lens is cut out, so the key's colour shows.
        c.setBlendMode(.clear)
        c.fillEllipse(in: CGRect(x: 14.6, y: 8.4, width: 10.8, height: 10.8))
        c.setBlendMode(.normal)
        let r: CGFloat = open ? 3.5 : 1.1
        c.fillEllipse(in: CGRect(x: 20 - r, y: 13.8 - r, width: 2 * r, height: 2 * r))
    }

    // MARK: Weather, 34 x 30 points

    static func ground(_ sky: Sky, day: Bool) -> [CGColor] {
        guard Theme.hasTiles else { return key }
        guard day else { return sky.isWet ? pair((0.11, 0.14, 0.21), (0.15, 0.19, 0.28)) : pair((0.11, 0.12, 0.20), (0.17, 0.18, 0.30)) }
        switch sky {
        case .clear, .fair: return pair((0.15, 0.26, 0.42), (0.21, 0.36, 0.55))
        case .snow: return pair((0.25, 0.31, 0.39), (0.33, 0.40, 0.49))
        case .cloudy, .fog: return pair((0.19, 0.22, 0.27), (0.26, 0.29, 0.35))
        default: return pair((0.14, 0.20, 0.29), (0.20, 0.28, 0.39))
        }
    }

    static func moon(_ c: CGContext) {
        let r: CGFloat = 9, from = CGFloat.pi * 0.36, to = -CGFloat.pi * 0.36
        let shape = CGMutablePath()
        shape.addArc(center: .zero, radius: r, startAngle: from, endAngle: to, clockwise: false)
        shape.addQuadCurve(to: CGPoint(x: cos(from) * r, y: sin(from) * r), control: CGPoint(x: -5, y: 0))
        shape.closeSubpath()
        c.addPath(shape)
        c.setFillColor(moonlight)
        c.fillPath()
    }

    static let moonlight = CGColor(srgbRed: 0.93, green: 0.90, blue: 0.78, alpha: 1)
    static let sunlight = CGColor(srgbRed: 1, green: 0.80, blue: 0.36, alpha: 1)

    static func calendar(_ c: CGContext) {
        c.setStrokeColor(white); c.setFillColor(white); c.setLineWidth(1.9); c.setLineCap(.round)
        c.addPath(CGPath(roundedRect: CGRect(x: 8, y: 5, width: 18, height: 17), cornerWidth: 3.6, cornerHeight: 3.6, transform: nil))
        c.strokePath()
        c.fill(CGRect(x: 8, y: 16.6, width: 18, height: 3))
        for x in [12.8, 21.2] { c.move(to: CGPoint(x: x, y: 21.5)); c.addLine(to: CGPoint(x: x, y: 25)) }
        c.strokePath()
        for (x, y) in [(13, 12.6), (17, 12.6), (21, 12.6), (13, 8.8), (17, 8.8)] as [(CGFloat, CGFloat)] {
            c.fillEllipse(in: CGRect(x: x - 1.1, y: y - 1.1, width: 2.2, height: 2.2))
        }
    }
}
