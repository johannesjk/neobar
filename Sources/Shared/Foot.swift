import QuartzCore

/// What stands in for a tile in the themes without them: it belongs to one element, lies at its foot and tells its
/// state or its level. Thin and glowing in the line theme, a field of lamps in
/// the dots theme, and in the light theme a glow that reaches a little beyond the element, into that of the next.
/// In the glass themes it is the whole drop the element lies in, with its level as a liquid.
/// It is made of pictures that stretch, so a change of width or level draws nothing anew.
public final class Foot: CALayer {
    public enum Kind {
        case element, key, slider
        /// Only there in the glass themes.
        case pane
    }

    public private(set) var part: CGFloat = 1
    public var color = CGColor(gray: 1, alpha: 1) { didSet { if color != oldValue { turn(); arrange() } } }
    /// In the light theme it goes over into this one on the way to the right.
    public var end: CGColor? { didSet { if end != oldValue { arrange() } } }
    /// Several colours side by side in place of one.
    public var segments: [CGColor]? { didSet { if segments != oldValue { arrange() } } }
    private let kind: Kind
    /// Of glass: something else draws the drop now, and only the word on the lens is still shown here.
    public var isFlowing = false { didSet { if isFlowing != oldValue { grip.removeAnimation(forKey: kCATransition); arrange() } } }
    /// Lies on another drop instead of beside it.
    public var isOnTop = false
    /// Told when a drop of glass changes in any way.
    nonisolated(unsafe) public static var onChange: (() -> Void)?
    private var told = Told()
    private struct Told: Equatable { var size = CGSize.zero, place = CGPoint.zero, reach: CGFloat = 0, inks: [CGColor] = [], isHidden = true, isLens = false }
    private let track = CALayer(), lit = CALayer(), grip = CALayer()
    /// Of glass: the full drop, of which `lit` shows as much as the level says, and a word on the lens.
    private let wet = CALayer(), word = CALayer()
    /// Of glass: something that is switched on is full.
    public var isFull = false { didSet { if isFull != oldValue { arrange() } } }
    /// Of glass: a slider that still looks like its key.
    public var isFolded = false { didSet { if isFolded != oldValue { arrange() } } }
    /// Where the way of a glass slider begins; before it is the place of the face.
    public static let start: CGFloat = 34
    public var sign: CGImage? { didSet { showSign() } }
    /// What the present pictures were made for.
    private var drawn = Drawn()
    private struct Drawn: Equatable { var theme: Theme?, size = CGSize.zero, segments: [CGColor]? }

    public init(_ kind: Kind) {
        self.kind = kind
        super.init()
        anchorPoint = .zero
        for layer in [track, lit, grip] {
            layer.anchorPoint = .zero
            layer.contentsScale = 2
            addSublayer(layer)
        }
        wet.anchorPoint = .zero
        wet.contentsScale = 2
        wet.contentsCenter = Glass.center
        lit.addSublayer(wet)
        word.contentsScale = 2
        word.contentsGravity = .center
        grip.addSublayer(word)
        track.backgroundColor = CGColor(gray: 1, alpha: 0.17)
        grip.backgroundColor = .white
        grip.cornerRadius = 1.5
        arrange()
    }
    public override init(layer: Any) {
        kind = (layer as? Foot)?.kind ?? .element
        super.init(layer: layer)
    }
    @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }

    public func show(_ new: Double) {
        let new = CGFloat(min(1, max(0, new)))
        guard new != part else { return }
        part = new
        arrange()
    }

    public func place(_ new: CGRect) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        bounds = CGRect(origin: .zero, size: new.size)
        position = new.origin
        CATransaction.commit()
        arrange()
    }

    /// How far the parts are from where they were with another width and level.
    public func offsets(width: CGFloat, part old: CGFloat) -> [(layer: CALayer, path: String, by: CGFloat)] {
        if Theme.isLight, kind != .slider {
            let old = Self.spill(width), new = Self.spill(bounds.width)
            return [(lit, "bounds.size.width", width + 2 * old - bounds.width - 2 * new), (lit, "position.x", new - old)]
        }
        if Theme.isGlass {
            let by = reach(width, old) - reach(bounds.width, part), more = width - bounds.width
            return [(track, "bounds.size.width", more), (wet, "bounds.size.width", more), (lit, "bounds.size.width", by), (grip, "position.x", by)]
        }
        guard Theme.hasFoot else { return [(lit, "bounds.size.width", reach(width, old) - reach(bounds.width, part))] }
        let by = reach(width, old) - reach(bounds.width, part)
        return [(track, "bounds.size.width", width - bounds.width), (lit, "bounds.size.width", by), (grip, "position.x", by)]
    }

    /// Everything the parts of a glass drop stand on, to come from it after a change.
    public var stand: (width: CGFloat, reach: CGFloat) { (bounds.width, reach(bounds.width, part)) }
    public func offsets(from old: (width: CGFloat, reach: CGFloat)) -> [(layer: CALayer, path: String, by: CGFloat)] {
        let by = old.reach - stand.reach, more = old.width - bounds.width
        return [(track, "bounds.size.width", more), (wet, "bounds.size.width", more), (lit, "bounds.size.width", by), (grip, "position.x", by)]
    }

    private func reach(_ width: CGFloat, _ part: CGFloat) -> CGFloat {
        if Theme.isGlass, kind == .slider, !isFolded {
            let half = Glass.lensWidth / 2
            return ((Self.start + half + max(0, width - Self.start - 2 * half) * part) * 2).rounded() / 2
        }
        return Theme.isDots ? (width * part / Dots.pitch).rounded() * Dots.pitch : (width * part * 2).rounded() / 2
    }

    // MARK: Looks

    private static let blur: CGFloat = 7

    public func arrange() {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }
        defer { tell() }
        if !Theme.isGlass { (track.opacity, isFlowing) = (1, false) }
        isHidden = Theme.hasTiles || Theme.isDots && kind == .element || kind == .pane && !Theme.isGlass
        guard !isHidden else { return }
        let new = Drawn(theme: Theme.current, size: bounds.size, segments: segments), isNew = new != drawn
        drawn = new
        let reach = reach(bounds.width, part)
        for layer in [wet, word] { layer.isHidden = !Theme.isGlass }
        lit.masksToBounds = Theme.isGlass
        track.contents = nil
        track.backgroundColor = Theme.isGlass ? nil : CGColor(gray: 1, alpha: 0.17)
        grip.opacity = 1
        if Theme.isGlass { return pour(reach) }
        if Theme.isDots {
            contents = nil
            [track, grip].forEach { $0.isHidden = true }
            lit.isHidden = false
            lit.contents = nil
            lit.opacity = 1
            lit.contentsCenter = CGRect(x: 0, y: 0, width: 1, height: 1)
            lit.backgroundColor = .white
            lit.position = .zero
            lit.bounds = CGRect(x: 0, y: 0, width: reach, height: bounds.height)
            guard isNew else { return }
            backgroundColor = CGColor(gray: 1, alpha: 0.2)
            let count = Int(bounds.width / Dots.pitch), mask = CALayer()
            mask.anchorPoint = .zero
            mask.contentsScale = 2
            mask.contents = Dots.waves(count) { _ in count < 12 ? 1 : 3 }
            mask.bounds = CGRect(x: 0, y: 0, width: CGFloat(count) * Dots.pitch, height: 30)
            self.mask = mask
            return
        }
        backgroundColor = nil
        mask = nil
        lit.backgroundColor = nil
        lit.opacity = 1
        grip.contents = nil
        grip.backgroundColor = .white
        if Theme.isLight { return shine(reach) }
        let thickness: CGFloat = kind == .slider ? 3 : 2, blur = Self.blur
        if isNew { contents = segments.flatMap { Self.row($0, bounds.size) }; contentsScale = 2 }
        track.isHidden = segments != nil
        track.position = CGPoint(x: 0, y: 0.5)
        track.bounds = CGRect(x: 0, y: 0, width: bounds.width, height: thickness)
        track.cornerRadius = thickness / 2
        lit.isHidden = segments != nil || reach < thickness
        lit.contents = Self.line(color, thickness)
        // Only the middle stretches.
        lit.contentsCenter = CGRect(x: 0.5 - 0.02, y: 0, width: 0.04, height: 1)
        lit.position = CGPoint(x: -blur, y: 0.5 - blur)
        lit.bounds = CGRect(x: 0, y: 0, width: reach + 2 * blur, height: thickness + 2 * blur)
        grip.isHidden = kind != .slider
        grip.bounds = CGRect(x: 0, y: 0, width: 4, height: 15)
        grip.cornerRadius = 2
        grip.position = CGPoint(x: min(max(0, reach - 2), bounds.width - 4), y: 0)
    }

    // MARK: Glass

    private func tell() {
        guard Theme.isGlass, let onChange = Self.onChange else { return }
        let new = Told(size: bounds.size, place: position, reach: part, inks: segments ?? [color, end ?? color], isHidden: isHidden, isLens: kind == .slider && !isFolded)
        guard new != told else { return }
        told = new
        onChange()
    }

    /// A drop at this moment, with everything that moves on its way.
    public struct Liquid {
        public var rect: CGRect
        /// How much of it is there while it comes or goes, and how well it is seen at rest.
        public var grow: CGFloat, opacity: CGFloat
        public var inks: [SIMD4<Float>]
        public var reach: CGFloat
        public var hasLiquid: Bool, hasSurface: Bool, hasLens: Bool, isSlider: Bool, isOnTop: Bool
    }

    /// Nil if there is nothing to be seen. `ground` is the layer whose points count.
    public func liquid(in ground: CALayer) -> Liquid? {
        guard !isHidden, bounds.width > 1 else { return nil }
        let there = ground.presentation() ?? ground, glass = track.presentation() ?? track
        var rect = glass.convert(glass.bounds, to: there), seen: CGFloat = 1, meant: CGFloat = 1
        var layer: CALayer? = self
        while let one = layer, one !== ground {
            guard !one.isHidden else { return nil }
            let shown = one.presentation() ?? one
            seen *= CGFloat(shown.opacity)
            meant *= CGFloat(one.opacity)
            if one.masksToBounds { rect = rect.intersection(shown.convert(shown.bounds, to: there)) }
            if let mask = one.mask, !(mask.sublayers?.isEmpty ?? true) || mask.backgroundColor != nil {
                let cut = mask.presentation() ?? mask
                rect = rect.intersection(shown.convert(cut.frame, to: there))
            }
            layer = one.superlayer
        }
        guard layer != nil, seen > 0.01, !rect.isNull, rect.width > 1 else { return nil }
        let isLens = kind == .slider && !isFolded, hasLevel = kind == .key || kind == .slider
        let end = grip.isHidden ? (lit.presentation() ?? lit).bounds.width : (grip.presentation() ?? grip).position.x + grip.bounds.width / 2
        let colors = segments ?? [color, self.end ?? color]
        return Liquid(rect: rect, grow: meant > 0.01 ? min(1, seen / meant) : seen, opacity: meant > 0.01 ? meant : 1,
                      inks: colors.prefix(6).map(Glass.shaderInk), reach: glass.convert(CGPoint(x: isFull ? bounds.width + 40 : end, y: 0), to: there).x,
                      hasLiquid: hasLevel && part > 0 || isFull, hasSurface: !grip.isHidden && !isLens, hasLens: isLens, isSlider: kind == .slider, isOnTop: isOnTop)
    }

    private func pour(_ reach: CGFloat) {
        (contents, mask, backgroundColor) = (nil, nil, nil)
        let size = bounds.size, hasLevel = kind == .key || kind == .slider
        track.isHidden = false
        track.contents = Glass.pane(segments ?? [color, end ?? color])
        track.contentsCenter = Glass.center
        track.cornerRadius = 0
        track.position = .zero
        track.bounds = CGRect(origin: .zero, size: size)
        lit.isHidden = !(hasLevel && part > 0 || isFull)
        lit.contents = nil
        lit.backgroundColor = nil
        lit.opacity = 1
        lit.position = .zero
        wet.contents = lit.isHidden ? nil : Glass.full(color)
        wet.position = .zero
        wet.bounds = CGRect(origin: .zero, size: size)
        let isLens = kind == .slider && !isFolded
        // In a round end the surface would stick out.
        let hasSurface = !isLens && !lit.isHidden && !isFull && reach > 9 && reach < size.width - 9
        lit.bounds = CGRect(x: 0, y: 0, width: isFull ? size.width : isLens || !hasSurface ? reach : reach - 2, height: size.height)
        grip.isHidden = !isLens && !hasSurface
        grip.backgroundColor = nil
        grip.cornerRadius = 0
        let width = isLens ? Glass.lensWidth : Glass.surfaceWidth
        grip.contents = grip.isHidden ? nil : isLens ? Glass.lens(color) : Glass.surface(color)
        grip.bounds = CGRect(x: 0, y: 0, width: width, height: 30)
        grip.position = CGPoint(x: reach - width / 2, y: 0)
        word.isHidden = !isLens
        word.frame = grip.bounds
        track.opacity = isFlowing ? 0 : 1
        guard isFlowing else { return }
        lit.opacity = 0
        grip.contents = nil
    }

    /// The surface becomes the lens, or the lens the surface.
    public func softenGrip() {
        // The liquid does that by itself.
        guard !isFlowing else { return }
        let fade = CATransition()
        fade.duration = 0.25
        grip.add(fade, forKey: kCATransition)
    }

    /// The lens itself swells, only its word fades in.
    public func bringWord() {
        let fade = CABasicAnimation(keyPath: "opacity")
        fade.fromValue = 0
        fade.duration = 0.3
        fade.timingFunction = CAMediaTimingFunction(name: .easeIn)
        word.add(fade, forKey: "opacity")
    }

    private func showSign() {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        word.contents = sign
        CATransaction.commit()
    }

    // MARK: Light

    /// The colour of a state.
    public static func light(_ activity: ClaudeActivity) -> CGColor {
        switch activity {
        case .waitingForUser: CGColor(srgbRed: 1, green: 0.48, blue: 0.24, alpha: 1)
        case .failed: CGColor(srgbRed: 1, green: 0.24, blue: 0.31, alpha: 1)
        case .finished: CGColor(srgbRed: 0.15, green: 0.79, blue: 0.63, alpha: 1)
        case .thinking, .usingTool: CGColor(srgbRed: 0.44, green: 0.49, blue: 1, alpha: 1)
        case .sleeping: CGColor(srgbRed: 0.35, green: 0.35, blue: 0.35, alpha: 1)
        }
    }

    /// How far the glow reaches beyond its element.
    private static func spill(_ width: CGFloat) -> CGFloat { min(30, width * 0.35) }

    private func turn() {
        guard Theme.isLight, !isHidden else { return }
        let fade = CATransition()
        fade.duration = 0.35
        lit.add(fade, forKey: "colour")
    }

    private func shine(_ reach: CGFloat) {
        contents = nil
        lit.isHidden = false
        lit.contentsCenter = CGRect(x: 0, y: 0, width: 1, height: 1)
        track.isHidden = kind != .slider
        grip.isHidden = kind != .slider
        guard kind == .slider else {
            let spill = Self.spill(bounds.width)
            lit.contents = Self.glow(segments ?? [color, end ?? color])
            lit.position = CGPoint(x: -spill, y: 0)
            lit.bounds = CGRect(x: 0, y: 0, width: bounds.width + 2 * spill, height: 30)
            lit.opacity = kind == .key ? Float(0.45 + 0.5 * part) : 1
            return
        }
        // It grows brighter up to the level and ends there.
        track.position = .zero
        track.bounds = CGRect(x: 0, y: 0, width: bounds.width, height: 1.5)
        track.cornerRadius = 0.75
        lit.contents = Self.glow([color], .ramp)
        lit.position = .zero
        lit.bounds = CGRect(x: 0, y: 0, width: reach, height: 30)
        grip.contents = Self.edge(color)
        grip.backgroundColor = nil
        grip.cornerRadius = 0
        grip.bounds = CGRect(x: 0, y: 0, width: 48, height: 30)
        grip.position = CGPoint(x: reach - 10, y: 0)
    }

    private static func smooth(_ x: Double) -> Double { let t = min(1, max(0, x)); return t * t * (3 - 2 * t) }

    private enum Profile: String { case bell, ramp, end }

    /// Light over a horizon: a bright rim at the foot, a glow above it and darkness at the top.
    /// 128 x 30 points, to be stretched to any width.
    private static func glow(_ colors: [CGColor], _ profile: Profile = .bell) -> CGImage? {
        let key = "\(profile) \(colors.map { $0.components ?? [] })"
        if let image = known[key] { return image }
        if known.count > 40 { known = [:] }
        let width = 128, height = 60
        let linear = colors.map { color -> [Double] in
            let parts = (color.components ?? [1, 1, 1, 1]).map(Double.init), rgb = parts.count < 3 ? [parts[0], parts[0], parts[0]] : Array(parts[0..<3])
            return rgb.map { pow($0, 2.2) * Double(color.alpha) }
        }
        var pixels = [UInt8](repeating: 0, count: width * height * 4)
        for i in 0..<width {
            let x = (Double(i) + 0.5) / Double(width), d = abs(2 * x - 1)
            let strength = switch profile {
            // Seen by the eye these run out evenly, so no edge shows where the picture ends.
            case .bell: pow(smooth((1 - d) / 0.62), 2.2)
            case .ramp: (0.3 + 0.7 * exp((x - 1) * 2.4)) * pow(smooth(x / 0.2), 2.2)
            case .end: pow(exp(-x * 2) * smooth(1 - x), 2.2)
            }
            let place = max(0, min(1, (x - 0.12) / 0.76)) * Double(linear.count - 1), left = min(linear.count - 1, Int(place))
            let right = min(linear.count - 1, left + 1), part = place - Double(left)
            for j in 0..<height {
                let y = (Double(height - 1 - j) + 0.5) / 2
                let light = 0.8 * exp(-pow(y / 11, 1.55)) + 1.4 * exp(-pow(y / 1.6, 2))
                var most: UInt8 = 0
                for k in 0..<3 {
                    let value = (linear[left][k] * (1 - part) + linear[right][k] * part) * strength * light * 1.5
                    let shown = UInt8(255 * pow(1 - exp(-value), 1 / 2.2))
                    pixels[(j * width + i) * 4 + k] = shown
                    most = max(most, shown)
                }
                // It adds to what lies below instead of covering it.
                pixels[(j * width + i) * 4 + 3] = most
            }
        }
        let image = pixels.withUnsafeMutableBytes {
            CGContext(data: $0.baseAddress, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)?.makeImage()
        }
        known[key] = image
        return image
    }

    /// The level: a white bar 10 points from the left, and beyond it the light ends.
    private static func edge(_ color: CGColor) -> CGImage? {
        let key = "edge \(color.components ?? [])"
        if let image = known[key] { return image }
        let image = Dots.picture(CGSize(width: 48, height: 30)) { c in
            if let fall = glow([color], .end) { c.draw(fall, in: CGRect(x: 10, y: 0, width: 38, height: 30)) }
            stroke(c, CGRect(x: 8.5, y: 3, width: 3, height: 24), .white)
        }
        known[key] = image
        return image
    }

    /// For pictures that hold several elements.
    public static func glow(_ c: CGContext, _ rect: CGRect, _ color: CGColor) {
        if let image = glow([color]) { c.draw(image, in: rect) }
    }

    nonisolated(unsafe) private static var known: [String: CGImage] = [:]

    /// A short glowing line with room around it.
    private static func line(_ color: CGColor, _ thickness: CGFloat) -> CGImage? {
        let key = "\(color.components ?? []) \(thickness)"
        if let image = known[key] { return image }
        // Colours of covers come and go.
        if known.count > 40 { known = [:] }
        let size = CGSize(width: 12 + 2 * blur, height: thickness + 2 * blur)
        let image = Dots.picture(size) { stroke($0, CGRect(x: blur, y: blur, width: 12, height: thickness), color) }
        known[key] = image
        return image
    }

    private static func row(_ colors: [CGColor], _ size: CGSize) -> CGImage? {
        let cell = size.width / CGFloat(max(1, colors.count))
        return Dots.picture(size) { c in
            for (i, color) in colors.enumerated() { stroke(c, CGRect(x: CGFloat(i) * cell, y: 0.5, width: cell - 2.5, height: 2), color) }
        }
    }

    public static func stroke(_ c: CGContext, _ line: CGRect, _ color: CGColor, glows: Bool = true) {
        c.saveGState()
        // Shadows ignore the scale of the context.
        if glows { c.setShadow(offset: .zero, blur: 9, color: color.copy(alpha: color.alpha * 0.8)) }
        c.setFillColor(color)
        let radius = min(line.width, line.height) / 2
        c.addPath(CGPath(roundedRect: line, cornerWidth: radius, cornerHeight: radius, transform: nil))
        c.fillPath()
        c.restoreGState()
    }
}
