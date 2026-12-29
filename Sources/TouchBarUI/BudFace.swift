import AppKit
import Shared

/// The buds character, 30 x 30 points at 2x: a round earbud with its ear tip. It shuts its eyes when it keeps the
/// noise out, looks about when it lets the world in, winks when it decides by itself, and sleeps when nobody wears it.
@MainActor enum BudFace {
    static let tint = Look.rgb(0xF0588C)
    static var colors: [CGColor] { Theme.isPlain ? PlainFaces.key : PlainFaces.pair((0.93, 0.30, 0.52), (1, 0.60, 0.55)) }
    /// Behind the chosen noise mode.
    static var choice: [CGColor] { Theme.isPlain ? PlainFaces.track(.volume) : colors }
    private static func rgb(_ r: CGFloat, _ g: CGFloat, _ b: CGFloat, _ a: CGFloat = 1) -> CGColor { CGColor(srgbRed: r, green: g, blue: b, alpha: a) }
    private static let ink = rgb(0.30, 0.08, 0.20), cream = rgb(1, 0.97, 0.91), blush = rgb(1, 0.66, 0.62)
    private static let tip = rgb(0.45, 0.13, 0.30), low = rgb(1, 0.86, 0.25)
    private static var drawn: [String: CGImage] = [:]

    /// How much the face shrinks to leave room for the ring.
    static var scaleInRing: CGFloat { Theme.isDots ? 0.65 : Theme.isGlass ? 0.64 : 0.82 }
    /// In the dots theme as high as every sign, and made of lamps.
    private static var radius: CGFloat { Theme.isDots ? 12.2 : Theme.isGlass ? 10.8 : 13.4 }

    /// With a `level` a ring around it shows the battery.
    static func draw(_ mode: BudsState.Mode?, level: Int?, onlyRing: Bool = false) -> CGImage? {
        // The ring needs no finer steps than its pixels.
        let step = level.map { ($0 + 2) / 4 }
        let key = "\(Theme.current) \(mode?.rawValue ?? "-") \(step ?? -1) \(level.map { $0 <= 20 } ?? false) \(onlyRing)"
        if let known = drawn[key] { return known }
        guard let c = CGContext(data: nil, width: 60, height: 60, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        c.scaleBy(x: 2, y: 2)
        c.translateBy(x: 15, y: 15)
        c.setLineCap(.round)
        if let step, let level {
            c.setLineWidth(2.2)
            if Theme.isDots { c.setLineDash(phase: 0, lengths: [0.001, radius * 2 * .pi / 26 - 0.001]) }
            c.setStrokeColor(rgb(1, 1, 1, 0.28))
            c.strokeEllipse(in: CGRect(x: -radius, y: -radius, width: 2 * radius, height: 2 * radius))
            c.setStrokeColor(level <= 20 ? low : cream)
            c.addArc(center: .zero, radius: radius, startAngle: .pi / 2, endAngle: .pi / 2 - 2 * .pi * max(0.02, min(1, CGFloat(step) / 25)), clockwise: true)
            c.strokePath()
            c.setLineDash(phase: 0, lengths: [])
            c.scaleBy(x: scaleInRing, y: scaleInRing)
        }
        if !onlyRing {
            if Theme.isDots { lamps(c, mode) } else if Theme.isPlain { PlainFaces.bud(c, mode) } else {
                bud(c)
                face(c, mode)
            }
        }
        let image = c.makeImage()
        if drawn.count > 60 { drawn = [:] }
        drawn[key] = image
        return image
    }

    /// The mode shows in the middle: shut, open, half or crossed out.
    private static func lamps(_ c: CGContext, _ mode: BudsState.Mode?) {
        c.setFillColor(mode == nil ? CGColor(gray: 0.55, alpha: 1) : PlainFaces.white)
        for (r, row) in Dots.map("bud")!.enumerated() { for (i, lamp) in row.enumerated() where lamp == "#" {
            let x = CGFloat(i) - 4, y = 4 - CGFloat(r), isMiddle = abs(x) <= 2 && abs(y) <= 2 && abs(x) + abs(y) < 4
            let isDark = switch mode {
            case .transparency: isMiddle
            case .adaptive: isMiddle && x > 0
            case .off: x == y && isMiddle
            default: false
            }
            if !isDark { Dots.lamp(c, x * Dots.pitch, y * Dots.pitch) }
        } }
        c.fillPath()
    }

    private static func bud(_ c: CGContext) {
        // The ear tip peeks out at the lower right.
        c.saveGState()
        c.rotate(by: -.pi / 4)
        c.setFillColor(tip)
        c.addPath(CGPath(roundedRect: CGRect(x: 6, y: -5, width: 7.6, height: 10), cornerWidth: 3.6, cornerHeight: 3.6, transform: nil))
        c.fillPath()
        c.restoreGState()
        disc(c, 10.6, -0.6, 0.6, cream)
        disc(c, 1.6, -7, -2.2, blush)
        disc(c, 1.6, 5.8, -2.2, blush)
    }

    private static func face(_ c: CGContext, _ mode: BudsState.Mode?) {
        c.setStrokeColor(ink)
        c.setLineWidth(1.6)
        let left = CGPoint(x: -4.4, y: 1.8), right = CGPoint(x: 3.2, y: 1.8)
        func shut(_ p: CGPoint, up: Bool) {
            c.move(to: CGPoint(x: p.x - 1.9, y: p.y))
            c.addQuadCurve(to: CGPoint(x: p.x + 1.9, y: p.y), control: CGPoint(x: p.x, y: p.y + (up ? 2.8 : -2.2)))
            c.strokePath()
        }
        func smile(_ width: CGFloat, _ depth: CGFloat) {
            c.move(to: CGPoint(x: -0.6 - width, y: -3))
            c.addQuadCurve(to: CGPoint(x: -0.6 + width, y: -3), control: CGPoint(x: -0.6, y: -3 - depth))
            c.strokePath()
        }
        switch mode {
        case .cancelling:
            shut(left, up: false); shut(right, up: false); smile(2.6, 2.6)
        case .transparency:
            for p in [left, right] { disc(c, 2.3, p.x, p.y + 0.4, ink); disc(c, 0.8, p.x + 0.7, p.y + 1.2, cream) }
            disc(c, 1.7, -0.6, -3.8, ink)
        case .adaptive:
            disc(c, 1.7, left.x, left.y, ink); shut(right, up: true); smile(2.8, 3)
        case .off:
            disc(c, 1.6, left.x, left.y, ink); disc(c, 1.6, right.x, right.y, ink); smile(2, 0.8)
        case nil:
            for p in [left, right] { c.move(to: CGPoint(x: p.x - 1.6, y: p.y)); c.addLine(to: CGPoint(x: p.x + 1.6, y: p.y)) }
            c.strokePath()
            disc(c, 1, -0.6, -3.6, ink)
        }
    }

    private static func disc(_ c: CGContext, _ r: CGFloat, _ x: CGFloat, _ y: CGFloat, _ color: CGColor) {
        c.setFillColor(color)
        c.fillEllipse(in: CGRect(x: x - r, y: y - r, width: 2 * r, height: 2 * r))
    }
}

extension BudsState.Mode {
    var title: String {
        switch self {
        case .off: "Aus"
        case .transparency: "Transparenz"
        case .adaptive: "Adaptiv"
        case .cancelling: "Unterdrückung"
        }
    }
    var symbol: String {
        switch self {
        case .off: "slash.circle"
        case .transparency: "person.wave.2.fill"
        case .adaptive: "circle.lefthalf.filled"
        case .cancelling: "waveform.slash"
        }
    }
}
