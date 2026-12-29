import QuartzCore

/// The pictures of the two glass themes: drops of glass with light along their edges and coloured liquid as a level.
/// Everything is worked out once per colour and then only stretched, clipped and moved, so at rest nothing runs.
public enum Glass {
    /// Around every drop half a point stays free, so that its edge is smooth.
    private static let radius: Float = 14.5
    private static let height = 60
    /// Two round ends of 15 points and between them what stretches.
    public static let cap: CGFloat = 15
    private static let middle: CGFloat = 64
    public static var center: CGRect { CGRect(x: cap / (2 * cap + middle), y: 0, width: middle / (2 * cap + middle), height: 1) }

    private typealias Ink = SIMD3<Float>

    private static func ink(_ color: CGColor) -> Ink {
        let c = (color.components ?? [1, 1]).map(Float.init), rgb = c.count < 3 ? Ink(repeating: c[0]) : Ink(c[0], c[1], c[2])
        return rgb * Float(color.alpha)
    }
    /// The same for the shader.
    static func shaderInk(_ color: CGColor) -> SIMD4<Float> { SIMD4(ink(color), 1) }
    private static func smooth(_ a: Float, _ b: Float, _ x: Float) -> Float {
        let t = min(1, max(0, (x - a) / (b - a)))
        return t * t * (3 - 2 * t)
    }

    // MARK: One point of a drop

    /// `depth` is the way to the edge, `facing` how much the edge there looks at the light at the upper left.
    private struct Spot { var depth: Float, facing: Float, x: Float, y: Float }

    private static func spot(_ x: Float, _ y: Float, width: Float) -> Spot {
        let dx = x < 15 ? x - 15 : max(0, x - width + 15), dy = y - 15, way = (dx * dx + dy * dy).squareRoot()
        return Spot(depth: radius - way, facing: way < 0.01 ? 0 : (-0.447 * dx + 0.894 * dy) / way, x: x, y: y)
    }

    /// Light runs along the edge, a little apart for each colour.
    private static func rim(_ p: Spot) -> Ink {
        let lift = 0.16 + 0.95 * pow(abs(p.facing), 3) * (p.facing > 0 ? 1 : 0.62)
        func at(_ d: Float) -> Float { 1 - smooth(0.35, 1.5, d) }
        return Ink(at(p.depth + 0.16), at(p.depth), at(p.depth - 0.16)) * lift * 0.8 + 0.10 * pow(bend(p), 3) * max(0, p.facing)
    }
    /// 1 at the edge, 0 where the glass is flat.
    private static func bend(_ p: Spot) -> Float { min(1, max(0, 1 - p.depth / 8)) }

    private static func ground(_ color: Ink, _ p: Spot, _ t: Float) -> Ink {
        let u = bend(p), drift = 0.62 + 0.38 * cos(.pi * (t * 1.4 - p.y / 30))
        // Clear glass is dark and takes its colour only where it bends.
        return Theme.isClear ? color * drift * (0.05 + 1.05 * pow(u, 1.7)) + 0.03 : color * (0.44 * drift + 0.30 * u * u) + 0.05
    }
    private static func liquid(_ color: Ink, _ p: Spot) -> Ink { color * (0.62 + 0.30 * (1 - p.y / 30) + 0.35 * pow(bend(p), 2)) * 0.8 }

    // MARK: Pictures

    /// The glass itself. Several colours follow one another from left to right.
    public static func pane(_ colors: [CGColor]) -> CGImage? {
        let width = 2 * cap + middle
        return picture("pane", colors, width) { inks, x, y in
            let p = spot(x, y, width: Float(width)), t = min(1, max(0, (x - 4) / Float(width - 8))), place = t * Float(inks.count - 1), i = Int(place)
            let color = inks[i] + (inks[min(inks.count - 1, i + 1)] - inks[i]) * (place - Float(i))
            return (ground(color, p, t) + rim(p), smooth(-0.35, 0.35, p.depth))
        }
    }

    /// The same drop, full.
    public static func full(_ color: CGColor) -> CGImage? {
        let width = 2 * cap + middle
        return picture("full", [color], width) { inks, x, y in
            let p = spot(x, y, width: Float(width))
            return (liquid(inks[0], p) + rim(p), smooth(-0.35, 0.35, p.depth))
        }
    }

    /// Where the liquid ends: its surface curves a little. `edge` lies 3 points from the left.
    public static let surfaceWidth: CGFloat = 6
    private static func wave(_ y: Float) -> Float { 1.1 * sin(y / 30 * .pi * 1.6) }
    public static func surface(_ color: CGColor) -> CGImage? {
        picture("surface", [color], surfaceWidth) { inks, x, y in
            let p = spot(40, y, width: 80), away = x - 3 - wave(y), wet = 1 - smooth(-0.5, 0.5, away)
            let line = exp(-pow(away / 0.7, 2)) * (1 - bend(p)) * 0.6, alpha = max(wet, line) * smooth(0.8, 1.8, p.depth)
            return ((liquid(inks[0], p) * wet + Ink(repeating: line)) / max(0.01, max(wet, line)), alpha)
        }
    }

    /// The grip of a slider: a lens over the end of the liquid. The end is always below its middle, so what it shows never changes.
    public static let lensWidth: CGFloat = 46
    public static func lens(_ color: CGColor) -> CGImage? {
        picture("lens", [color], lensWidth) { inks, x, y in
            let p = spot(x, y, width: Float(lensWidth)), u = bend(p)
            let away = (x - Float(lensWidth) / 2) * (1 - 0.35 * u * u) - 1.5 * wave(y), wet = 1 - smooth(-0.6, 0.6, away)
            let inside = liquid(inks[0], p) * 1.12 * wet + (ground(inks[0], p, 0.5) + 0.05) * (1 - wet)
            return (inside + 0.05 + 0.12 * exp(-pow(away / 0.8, 2)) * (1 - u) + rim(p) * 1.15, smooth(-0.35, 0.35, p.depth))
        }
    }

    /// The handle on a song's line: a drop that lets the line shine through.
    public static let beadSize = CGSize(width: 14, height: 22)
    public static var bead: CGImage? {
        picture("bead", [], beadSize.width, beadSize.height) { _, x, y in
            let dy = y - 11, reach = max(0, abs(dy) - 4.5), way = ((x - 7) * (x - 7) + reach * reach).squareRoot(), depth = 6.5 - way
            let facing = way < 0.01 ? 0 : (-0.447 * (x - 7) + 0.894 * (dy < 0 ? -reach : reach)) / way
            let edge = (1 - smooth(0.4, 1.7, depth)) * (0.45 + 0.55 * abs(facing))
            return (Ink(repeating: 1), (0.30 + 0.70 * edge) * smooth(-0.35, 0.35, depth))
        }
    }

    /// What still holds two drops together just before they part. `gap` points lie between them, 10 more on each side below them.
    public static let neckOverlap: CGFloat = 10
    /// From firmly joined to fully apart, as single pictures: the bridge gets thin, tears and draws back into both.
    public static func necks(_ left: CGColor, _ right: CGColor, gap: CGFloat) -> [CGImage] {
        (0..<11).compactMap { neck(left, right, gap: gap, pull: 25 - 2 * $0) }
    }
    private static func neck(_ left: CGColor, _ right: CGColor, gap: CGFloat, pull: Int) -> CGImage? {
        let width = gap + 2 * neckOverlap, k = Float(pull)
        func depth(_ x: Float, _ y: Float) -> (Float, Float) {
            func round(_ at: Float) -> Float { ((x - at) * (x - at) + (y - 15) * (y - 15)).squareRoot() - radius }
            let a = round(Float(neckOverlap) - 15), b = round(Float(width - neckOverlap) + 15), h = max(0, k - abs(a - b)) / k
            return (h * h * k / 4 - min(a, b), min(a, b))
        }
        return picture("neck \(gap) \(pull)", [left, right], width) { inks, x, y in
            let (d, outside) = depth(x, y), t = smooth(0, Float(width), x), color = inks[0] + (inks[1] - inks[0]) * t
            let p = Spot(depth: d, facing: y > 15 ? 0.95 : -0.95, x: x, y: y)
            return (ground(color, p, 0.5) + rim(p), smooth(-0.35, 0.35, d) * smooth(-1.6, -0.6, outside))
        }
    }

    /// For pictures that hold several drops.
    public static func draw(_ c: CGContext, _ rect: CGRect, _ color: CGColor) {
        guard let image = pane([color]) else { return }
        let ends = Int(cap * 2), whole = image.width
        for (from, to) in [((0, ends), CGRect(x: rect.minX, y: rect.minY, width: cap, height: rect.height)),
                           ((ends, whole - 2 * ends), CGRect(x: rect.minX + cap, y: rect.minY, width: rect.width - 2 * cap, height: rect.height)),
                           ((whole - ends, ends), CGRect(x: rect.maxX - cap, y: rect.minY, width: cap, height: rect.height))] {
            if let part = image.cropping(to: CGRect(x: from.0, y: 0, width: from.1, height: image.height)) { c.draw(part, in: to) }
        }
    }

    nonisolated(unsafe) private static var known: [String: CGImage] = [:]

    private static func picture(_ name: String, _ colors: [CGColor], _ wide: CGFloat, _ high: CGFloat = 30, _ point: ([Ink], Float, Float) -> (Ink, Float)) -> CGImage? {
        let key = "\(name) \(Theme.isClear) \(colors.map { $0.components ?? [] })"
        if let image = known[key] { return image }
        // Colours of covers come and go.
        if known.count > 120 { known = [:] }
        let inks = colors.map(ink), width = Int(wide * 2), height = Int(high * 2)
        var pixels = [UInt8](repeating: 0, count: width * height * 4)
        for j in 0..<height { for i in 0..<width {
            let (color, alpha) = point(inks, (Float(i) + 0.5) / 2, Float(high) - (Float(j) + 0.5) / 2), at = (j * width + i) * 4
            guard alpha > 0 else { continue }
            let shown = color.clamped(lowerBound: Ink(repeating: 0), upperBound: Ink(repeating: 1)) * alpha * 255
            for k in 0..<3 { pixels[at + k] = UInt8(shown[k]) }
            pixels[at + 3] = UInt8(alpha * 255)
        } }
        let image = pixels.withUnsafeMutableBytes {
            CGContext(data: $0.baseAddress, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)?.makeImage()
        }
        known[key] = image
        return image
    }
}
