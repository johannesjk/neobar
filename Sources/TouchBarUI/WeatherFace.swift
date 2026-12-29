import AppKit
import QuartzCore
import Shared

/// The weather as little characters in the style of the sun on the brightness key, 30 points at 2x.
/// In parts, so that they can move on their own.
enum WeatherFace {
    static let size = CGSize(width: 34, height: 30)

    static func name(_ sky: Sky) -> String {
        switch sky {
        case .clear: "Klar"
        case .fair: "Leicht bewölkt"
        case .cloudy: "Bewölkt"
        case .fog: "Nebel"
        case .drizzle: "Niesel"
        case .rain: "Regen"
        case .showers: "Schauer"
        case .snow: "Schnee"
        case .storm: "Gewitter"
        }
    }

    static func colors(_ sky: Sky, day: Bool) -> [CGColor] {
        guard !Theme.isPlain else { return PlainFaces.ground(sky, day: day) }
        func pair(_ a: (CGFloat, CGFloat, CGFloat), _ b: (CGFloat, CGFloat, CGFloat)) -> [CGColor] {
            [CGColor(srgbRed: a.0, green: a.1, blue: a.2, alpha: 1), CGColor(srgbRed: b.0, green: b.1, blue: b.2, alpha: 1)]
        }
        guard day else { return sky.isWet ? pair((0.13, 0.16, 0.30), (0.20, 0.28, 0.44)) : pair((0.12, 0.11, 0.32), (0.27, 0.22, 0.52)) }
        switch sky {
        case .clear, .fair: return pair((0.13, 0.44, 0.86), (0.30, 0.65, 0.95))
        case .snow: return pair((0.32, 0.46, 0.64), (0.50, 0.63, 0.78))
        case .cloudy, .fog: return pair((0.28, 0.37, 0.49), (0.42, 0.50, 0.61))
        default: return pair((0.16, 0.28, 0.44), (0.27, 0.42, 0.60))
        }
    }

    static func hasOrb(_ sky: Sky) -> Bool { [.clear, .fair, .showers].contains(sky) }
    static func hasCloud(_ sky: Sky) -> Bool { sky != .clear }

    static func picture(_ draw: (CGContext) -> Void) -> CGImage? {
        guard let c = CGContext(data: nil, width: Int(size.width) * 2, height: Int(size.height) * 2, bitsPerComponent: 8, bytesPerRow: 0,
                                space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        c.scaleBy(x: 2, y: 2)
        c.setLineCap(.round)
        draw(c)
        return c.makeImage()
    }

    /// Everything at once, for a still picture.
    static func draw(_ c: CGContext, _ sky: Sky, day: Bool) {
        if hasOrb(sky) { orb(c, sky, day: day) }
        if hasCloud(sky) { cloud(c, sky) }
        for i in 0..<3 { drop(c, sky, i) }
    }

    /// Lamps of one common grid, 11 columns and 10 rows: `x` and `y` count from the upper left.
    private static func lamps(_ c: CGContext, _ name: String, _ x: Int, _ y: Int, _ color: CGColor) {
        guard let map = Dots.map(name) else { return }
        let middle = CGPoint(x: 0.5 + (CGFloat(x) + CGFloat(map[0].count) / 2) * Dots.pitch, y: 30 - (CGFloat(y) + CGFloat(map.count) / 2) * Dots.pitch)
        Dots.draw(c, map, middle: middle, color: color)
    }

    static func orb(_ c: CGContext, _ sky: Sky, day: Bool) {
        guard !Theme.isDots else {
            guard hasCloud(sky) else { return day ? lamps(c, "sun", 1, 1, PlainFaces.sunlight) : lamps(c, "moon", 1, 1, PlainFaces.moonlight) }
            return lamps(c, day ? "sun.small" : "moon.small", sky == .showers ? 0 : 1, 1, day ? PlainFaces.sunlight : PlainFaces.moonlight)
        }
        c.saveGState()
        defer { c.restoreGState() }
        // Behind a cloud it looks out at the upper left.
        if hasCloud(sky) { c.translateBy(x: 12, y: 19); c.scaleBy(x: 0.68, y: 0.68) } else { c.translateBy(x: 17, y: 15) }
        guard !Theme.isPlain else {
            return day ? PlainFaces.sun(c, 1, color: PlainFaces.sunlight) : PlainFaces.moon(c)
        }
        guard !day else { return LevelFace.sun(c, 0.85) }
        let r: CGFloat = 10
        let moon = CGMutablePath()
        moon.addArc(center: .zero, radius: r, startAngle: .pi * 0.36, endAngle: -.pi * 0.5 + .pi * 0.14, clockwise: false)
        moon.addQuadCurve(to: CGPoint(x: cos(.pi * 0.36) * r, y: sin(.pi * 0.36) * r), control: CGPoint(x: -3.5, y: -1))
        moon.closeSubpath()
        c.addPath(moon)
        c.setFillColor(CGColor(srgbRed: 1, green: 0.90, blue: 0.62, alpha: 1))
        c.fillPath()
        c.setStrokeColor(ink); c.setLineWidth(1.3)
        for x in [-7.2, -3.2] {
            c.move(to: CGPoint(x: x - 1.2, y: 0.4))
            c.addQuadCurve(to: CGPoint(x: x + 1.2, y: 0.4), control: CGPoint(x: x, y: -1))
        }
        c.strokePath()
        guard !hasCloud(sky) else { return }
        c.setFillColor(CGColor(gray: 1, alpha: 0.9))
        for (x, y, s) in [(8.0, 6.0, 1.1), (11.5, -1.0, 0.8), (6.5, -0.5, 0.7)] as [(CGFloat, CGFloat, CGFloat)] {
            c.fillEllipse(in: CGRect(x: x - s, y: y - s, width: 2 * s, height: 2 * s))
        }
    }

    static func cloud(_ c: CGContext, _ sky: Sky) {
        guard !Theme.isDots else {
            let (name, y) = sky == .fog ? ("cloud.flat", 1) : sky == .showers ? ("cloud", 2) : sky.isWet ? ("cloud", 1) : hasOrb(sky) ? ("cloud", 4) : ("cloud.big", 2)
            return lamps(c, name, 1, y, CGColor(gray: sky == .storm ? 0.55 : 0.9, alpha: 1))
        }
        let falls = sky.isWet || sky == .fog, y: CGFloat = falls ? 11 : hasOrb(sky) ? 5 : 7.5
        let shape = CGMutablePath()
        shape.addRoundedRect(in: CGRect(x: 6, y: y, width: 24, height: 10), cornerWidth: 5, cornerHeight: 5)
        shape.addEllipse(in: CGRect(x: 10, y: y + 2.5, width: 11, height: 11))
        shape.addEllipse(in: CGRect(x: 17.5, y: y + 2, width: 8.5, height: 8.5))
        let light: CGFloat = sky == .storm ? 0.62 : falls ? 0.82 : 0.96
        c.setFillColor(CGColor(srgbRed: light, green: light + 0.02, blue: light + 0.04, alpha: 1))
        c.addPath(shape)
        c.fillPath(using: .winding)
        guard !Theme.isPlain else { return }
        c.setFillColor(ink); c.setStrokeColor(ink); c.setLineWidth(1.2)
        for x in [14.2, 20.8] { c.fillEllipse(in: CGRect(x: x - 1.1, y: y + 5, width: 2.2, height: 2.2)) }
        c.move(to: CGPoint(x: 15.8, y: y + 3.6))
        // Rain spoils the mood a little.
        c.addQuadCurve(to: CGPoint(x: 19.2, y: y + 3.6), control: CGPoint(x: 17.5, y: y + (sky == .storm ? 5 : 2.2)))
        c.strokePath()
    }

    /// One of three things below the cloud.
    static func drop(_ c: CGContext, _ sky: Sky, _ i: Int) {
        guard !Theme.isDots else {
            let blue = CGColor(srgbRed: 0.45, green: 0.80, blue: 1, alpha: 1), x = [2, 5, 8][i]
            switch sky {
            case .drizzle: lamps(c, "lamp", x, i == 1 ? 8 : 7, blue)
            case .rain, .showers: lamps(c, "drop", x - 1, 7, blue)
            case .snow: lamps(c, "lamp", x, i == 1 ? 8 : 7, .white); lamps(c, "lamp", x - 1, i == 1 ? 7 : 8, .white)
            case .storm: if i == 1 { lamps(c, "bolt.small", 4, 4, PlainFaces.sunlight) }
            case .fog: if i < 2 { lamps(c, "line", 1 + i, i == 0 ? 6 : 8, CGColor(gray: 1, alpha: 0.6)) }
            case .clear, .fair, .cloudy: break
            }
            return
        }
        let x: CGFloat = [11.5, 18, 24.5][i], y: CGFloat = [5, 3.5, 5][i]
        switch sky {
        case .drizzle, .rain, .showers:
            c.setStrokeColor(CGColor(srgbRed: 0.45, green: 0.80, blue: 1, alpha: 1))
            c.setLineWidth(sky == .drizzle ? 1.5 : 2.2)
            let half: CGFloat = sky == .drizzle ? 1 : 2
            c.move(to: CGPoint(x: x + half * 0.4, y: y + half)); c.addLine(to: CGPoint(x: x - half * 0.4, y: y - half))
            c.strokePath()
        case .snow:
            c.setStrokeColor(.white); c.setLineWidth(1.2)
            for a in [0, CGFloat.pi / 3, CGFloat.pi * 2 / 3] {
                c.move(to: CGPoint(x: x + cos(a) * 2.4, y: y + sin(a) * 2.4)); c.addLine(to: CGPoint(x: x - cos(a) * 2.4, y: y - sin(a) * 2.4))
            }
            c.strokePath()
        case .storm:
            guard i == 1 else { return }
            c.setFillColor(CGColor(srgbRed: 1, green: 0.84, blue: 0.25, alpha: 1))
            c.addLines(between: [.init(x: 19.5, y: 11), .init(x: 14.5, y: 5.2), .init(x: 17.6, y: 5.2), .init(x: 16, y: 0.5), .init(x: 21.8, y: 7), .init(x: 18.6, y: 7)])
            c.fillPath()
        case .fog:
            guard i < 2 else { return }
            c.setStrokeColor(CGColor(gray: 1, alpha: 0.75)); c.setLineWidth(2)
            let line: CGFloat = i == 0 ? 7 : 3
            c.move(to: CGPoint(x: 8 + CGFloat(i) * 3, y: line)); c.addLine(to: CGPoint(x: 25 + CGFloat(i) * 3, y: line))
            c.strokePath()
        case .clear, .fair, .cloudy: break
        }
    }

    /// A calendar sheet in the same style.
    static func calendar(_ c: CGContext) {
        guard !Theme.isDots else { return lamps(c, "calendar", 1, 1, PlainFaces.white) }
        guard !Theme.isPlain else { return PlainFaces.calendar(c) }
        let sheet = CGRect(x: 7, y: 4, width: 20, height: 20)
        c.saveGState()
        c.addPath(CGPath(roundedRect: sheet, cornerWidth: 5, cornerHeight: 5, transform: nil))
        c.clip()
        c.setFillColor(CGColor(gray: 0.98, alpha: 1)); c.fill(sheet)
        c.setFillColor(CGColor(srgbRed: 1, green: 0.42, blue: 0.36, alpha: 1)); c.fill(CGRect(x: 7, y: 18, width: 20, height: 6))
        c.restoreGState()
        c.setStrokeColor(CGColor(gray: 0.98, alpha: 1)); c.setLineWidth(2)
        for x in [12.5, 21.5] { c.move(to: CGPoint(x: x, y: 21.5)); c.addLine(to: CGPoint(x: x, y: 26)) }
        c.strokePath()
        c.setFillColor(ink); c.setStrokeColor(ink); c.setLineWidth(1.3)
        for x in [13.6, 20.4] { c.fillEllipse(in: CGRect(x: x - 1.2, y: 11.6, width: 2.4, height: 2.4)) }
        c.move(to: CGPoint(x: 15, y: 9.6))
        c.addQuadCurve(to: CGPoint(x: 19, y: 9.6), control: CGPoint(x: 17, y: 7.4))
        c.strokePath()
    }

    private static let ink = CGColor(srgbRed: 0.16, green: 0.16, blue: 0.24, alpha: 1)
}

/// The parts of the present weather. They come alive for a few seconds when asked and then rest.
final class WeatherIcon: CALayer {
    private let orb = CALayer(), cloud = CALayer(), drops = (0..<3).map { _ in CALayer() }
    private var sky = Sky.clear

    override init() {
        super.init()
        for part in [orb, cloud] + drops {
            part.frame = CGRect(origin: .zero, size: WeatherFace.size)
            part.contentsScale = 2
            addSublayer(part)
        }
        // Rain falls out of the cloud, not over it.
        insertSublayer(cloud, above: drops[2])
    }
    override init(layer: Any) { super.init(layer: layer) }
    @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }

    func show(_ new: Sky, day: Bool) {
        sky = new
        withoutAnimation {
            orb.contents = WeatherFace.hasOrb(new) ? WeatherFace.picture { WeatherFace.orb($0, new, day: day) } : nil
            cloud.contents = WeatherFace.hasCloud(new) ? WeatherFace.picture { WeatherFace.cloud($0, new) } : nil
            for (i, drop) in drops.enumerated() { drop.contents = WeatherFace.picture { WeatherFace.drop($0, new, i) } }
        }
    }

    @MainActor func play() {
        guard !Motion.isReduced else { return }
        if WeatherFace.hasOrb(sky) {
            Motion.follow(orb, "position.y", by: -9, .spring(stiffness: 120, damping: 11))
            Motion.follow(orb, "transform.rotation.z", by: 0.7, .spring(stiffness: 60, damping: 9))
        }
        if WeatherFace.hasCloud(sky) { Motion.follow(cloud, "position.x", by: 9, .spring(stiffness: 70, damping: 9)) }
        for (i, drop) in drops.enumerated() where sky.isWet || sky == .fog {
            let film: CAKeyframeAnimation
            switch sky {
            case .storm:
                film = CAKeyframeAnimation(keyPath: "opacity")
                film.values = [0, 1, 0.2, 1, 1, 0, 1]
                film.duration = 1.6
            case .fog:
                film = CAKeyframeAnimation(keyPath: "position.x")
                film.values = [0, i == 0 ? 4 : -4, 0]
                film.isAdditive = true
                film.duration = 3
            default:
                film = CAKeyframeAnimation(keyPath: "position.y")
                film.values = [7, -7]
                film.isAdditive = true
                film.duration = sky == .snow ? 1.5 : 0.7
                film.repeatCount = sky == .snow ? 2 : 4
                film.timeOffset = film.duration / 3 * Double(i)
                Motion.follow(drop, "opacity", by: -1, .ease(0.4))
            }
            film.preferredFrameRateRange = CAFrameRateRange(minimum: 15, maximum: 30, preferred: 30)
            drop.add(film, forKey: "fall")
        }
    }
}
