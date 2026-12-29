import AppKit
import QuartzCore
import Shared

/// How far the song is, in the manner of Android's media player: the played part is a wave that travels
/// while music plays, then a handle, then a straight line. Paused or under a finger the wave lies flat.
///
/// The wave is one long drawing that slides behind a window. The window server moves it, so NeoBar itself
/// does nothing for it, and it only moves while `isMoving`.
final class SongLine: NSView, Themed {
    private static let wavelength: CGFloat = 26
    private static var height: CGFloat { Theme.isLine ? 2 : 3.2 }
    private static var thickness: CGFloat { Theme.isLine ? 2.5 : 3.5 }
    private static var handle: CGSize { Theme.isGlass ? Glass.beadSize : CGSize(width: 4, height: Theme.isLine ? 13 : 20) }
    /// At the foot of the bar or in its middle.
    private var level: CGFloat { Theme.isLine ? 4 : bounds.midY }
    /// Of the played part, in the line theme.
    var tint = CGColor(gray: 1, alpha: 0.95) { didSet { paint() } }
    private func paint() { withoutAnimation { wave.strokeColor = Theme.isLine ? tint : CGColor(gray: 1, alpha: 0.95) } }
    private static var gap: CGFloat { Theme.isGlass ? 1 : 5 }
    /// Seconds per wavelength.
    private static let pace: TimeInterval = 1.7

    private(set) var fraction: Double = 0
    private var isWavy = false
    private var isMoving = false
    private var drawnWidth: CGFloat = 0

    /// Shows the played part only.
    private let played = CALayer()
    private let wave = CAShapeLayer()
    private let ahead = CALayer()
    private let grip = CALayer()
    /// The dots theme: both parts are plain fields behind a relief of lamps, and it is the relief that travels.
    private let lamps = CALayer(), relief = CALayer(), floor = CALayer()
    private let field = CALayer()
    private static let period = 40
    /// Steps per point that can be told apart.
    static var fineness: Double { Theme.isDots ? 1 / Double(Dots.pitch) : 2 }

    init() {
        super.init(frame: NSRect(x: 0, y: 0, width: 200, height: 30))
        wantsLayer = true
        played.masksToBounds = true
        played.anchorPoint = .zero
        wave.anchorPoint = .zero
        wave.fillColor = nil
        wave.lineJoin = .round
        wave.contentsScale = 2
        played.addSublayer(wave)
        ahead.backgroundColor = NSColor(white: 1, alpha: 0.32).cgColor
        ahead.cornerRadius = Self.thickness / 2
        grip.backgroundColor = .white
        [played, ahead].forEach { field.addSublayer($0) }
        [field, grip].forEach { layer?.addSublayer($0) }
        for layer in [relief, floor] {
            layer.anchorPoint = .zero
            layer.contentsScale = 2
            lamps.addSublayer(layer)
        }
        themeChanged()
    }

    @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }

    /// Where a finger at `x` points to.
    func fraction(at x: CGFloat) -> Double {
        let half = Self.handle.width / 2
        return min(1, max(0, Double((x - half) / max(1, bounds.width - 2 * half))))
    }

    /// Half points are the finest the bar can show.
    func show(_ new: Double) {
        fraction = min(1, max(0, new))
        place()
    }

    func themeChanged() {
        let isDots = Theme.isDots
        withoutAnimation {
            wave.lineWidth = Self.thickness
            grip.bounds = CGRect(origin: .zero, size: Self.handle)
            grip.cornerRadius = Theme.isGlass ? 0 : Self.handle.width / 2
            field.mask = isDots ? lamps : nil
            wave.isHidden = isDots
            played.backgroundColor = isDots ? CGColor(gray: 1, alpha: 0.95) : nil
            ahead.backgroundColor = CGColor(gray: 1, alpha: isDots ? 0.22 : 0.32)
            ahead.cornerRadius = isDots ? 0 : Self.thickness / 2
            grip.opacity = isDots ? 0 : 1
            grip.contentsScale = 2
            grip.contents = Theme.isGlass ? Glass.bead : nil
            grip.backgroundColor = Theme.isGlass ? nil : .white
        }
        paint()
        drawnWidth = 0
        wave.removeAllAnimations()
        relief.removeAllAnimations()
        let moves = isMoving
        isMoving = false
        setWave(wavy: isWavy, moving: moves)
        needsLayout = true
    }

    private func setRelief(moving: Bool) {
        let way = CGFloat(Self.period) * Dots.pitch
        guard moving else {
            // It stands still where it is.
            let now = relief.presentation()?.position.x ?? relief.position.x
            relief.removeAnimation(forKey: "travel")
            withoutAnimation { relief.position.x = (now / Dots.pitch).rounded() * Dots.pitch }
            return
        }
        let start = relief.position.x
        let travel = CAKeyframeAnimation(keyPath: "position.x")
        travel.values = (0..<Self.period).map { step -> CGFloat in
            let x = start + CGFloat(step) * Dots.pitch
            return x > 0 ? x - way : x
        }
        // From lamp to lamp: five pictures a second.
        travel.calculationMode = .discrete
        travel.duration = Double(Self.period) * 0.2
        travel.repeatCount = .infinity
        relief.add(travel, forKey: "travel")
    }

    /// The wave travels for a moment and stays where it arrives.
    func run(for time: TimeInterval) {
        guard !isMoving else { return }
        guard Theme.isDots else {
            // Whole waves, so it ends as it began. The path is only one wave longer than the line: after each it jumps back.
            let waves = max(1, Int((time / Self.pace).rounded())), parts = 4, steps = waves * parts
            let travel = CAKeyframeAnimation(keyPath: "position.x")
            var places: [CGFloat] = [], times: [NSNumber] = []
            for step in 0..<steps {
                for (part, done) in [(step % parts, step), (step % parts + 1, step + 1)] {
                    places.append(Self.wavelength * (CGFloat(part) / CGFloat(parts) - 1))
                    // It slows down.
                    times.append(NSNumber(value: 1 - (1 - Double(done) / Double(steps)).squareRoot()))
                }
            }
            travel.values = places
            travel.keyTimes = times
            travel.isAdditive = true
            travel.duration = Double(waves) * Self.pace
            travel.preferredFrameRateRange = CAFrameRateRange(minimum: 15, maximum: 30, preferred: 24)
            return wave.add(travel, forKey: "run")
        }
        let way = CGFloat(Self.period) * Dots.pitch, start = ((relief.presentation() ?? relief).position.x / Dots.pitch).rounded() * Dots.pitch
        let places = (0...max(1, Int(time * 5))).map { step -> CGFloat in
            let x = (start + CGFloat(step) * Dots.pitch).truncatingRemainder(dividingBy: way)
            return x > 0 ? x - way : x
        }
        withoutAnimation { relief.position.x = places.last! }
        let travel = CAKeyframeAnimation(keyPath: "position.x")
        travel.values = places
        travel.calculationMode = .discrete
        travel.duration = Double(places.count) * 0.2
        relief.add(travel, forKey: "travel")
    }

    func setWave(wavy: Bool, moving: Bool) {
        if wavy != isWavy {
            isWavy = wavy
            if Theme.isDots { Motion.glide(relief, "position.y", to: wavy ? 0 : -30, .ease(0.45)) }
            let old = wave.presentation()?.path ?? wave.path
            withoutAnimation { wave.path = path() }
            if window != nil, !Motion.isReduced, let old {
                let bend = CABasicAnimation(keyPath: "path")
                bend.fromValue = old
                bend.duration = 0.55
                bend.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
                wave.add(bend, forKey: "bend")
            }
        }
        guard moving != isMoving else { return }
        isMoving = moving
        guard !Theme.isDots else { return setRelief(moving: moving) }
        if moving {
            // Tapped again while it runs out: on from there.
            let from = ((wave.presentation()?.position.x ?? wave.position.x) - wave.position.x)
            wave.removeAnimation(forKey: "out")
            let travel = CABasicAnimation(keyPath: "position.x")
            travel.fromValue = from
            travel.toValue = from + Self.wavelength
            travel.isAdditive = true
            travel.duration = Self.pace
            travel.repeatCount = .infinity
            travel.preferredFrameRateRange = CAFrameRateRange(minimum: 24, maximum: 30, preferred: 30)
            wave.add(travel, forKey: "travel")
        } else {
            // It runs out in its own direction, up to the next place where the drawing looks as at rest.
            let ahead = ((wave.presentation()?.position.x ?? wave.position.x) - wave.position.x)
                .truncatingRemainder(dividingBy: Self.wavelength)
            wave.removeAnimation(forKey: "travel")
            let way = ahead > 0 ? Self.wavelength - ahead : -ahead
            let out = CABasicAnimation(keyPath: "position.x")
            out.fromValue = -way
            out.toValue = 0
            out.isAdditive = true
            out.duration = max(0.6, Double(way / Self.wavelength) * Self.pace * 1.4)
            out.timingFunction = CAMediaTimingFunction(name: .easeOut)
            wave.add(out, forKey: "out")
        }
    }

    /// The handle under a finger.
    func setHeld(_ held: Bool) {
        if Theme.isDots { Motion.glide(grip, "opacity", to: held ? 1 : 0, .ease(0.15)) }
        Motion.glide(grip, "transform.scale.y", to: held ? 1.25 : 1, .spring(stiffness: 420, damping: 22))
        Motion.glide(grip, "transform.scale.x", to: held ? 1.5 : 1, .spring(stiffness: 420, damping: 22))
    }

    /// Edges of the parts, for `follow`.
    var marks: [CGFloat] { [played.bounds.width, grip.position.x, ahead.frame.minX, ahead.frame.maxX] }

    /// After a change of width the parts come from their old places.
    func follow(_ old: [CGFloat], _ pace: Motion.Pace) {
        let new = marks, by = zip(old, new).map { $0 - $1 }
        Motion.follow(played, "bounds.size.width", by: by[0], pace)
        Motion.follow(grip, "position.x", by: by[1], pace)
        Motion.follow(ahead, "position.x", by: (by[2] + by[3]) / 2, pace)
        Motion.follow(ahead, "bounds.size.width", by: by[3] - by[2], pace)
    }

    override func layout() {
        super.layout()
        if bounds.width != drawnWidth {
            drawnWidth = bounds.width
            if Theme.isDots { drawRelief() }
            withoutAnimation {
                wave.position = CGPoint(x: -Self.wavelength, y: 0)
                wave.path = path()
            }
        }
        place()
    }

    private func drawRelief() {
        let count = Int(bounds.width / Dots.pitch)
        withoutAnimation {
            relief.contents = Dots.waves(count + Self.period, Dots.song)
            relief.bounds = CGRect(x: 0, y: 0, width: CGFloat(count + Self.period) * Dots.pitch, height: 30)
            relief.position = CGPoint(x: min(0, relief.position.x), y: isWavy ? 0 : -30)
            floor.contents = Dots.waves(count) { _ in 1 }
            floor.bounds = CGRect(x: 0, y: 0, width: CGFloat(count) * Dots.pitch, height: 30)
        }
    }

    private func place() {
        withoutAnimation { field.frame = bounds; lamps.frame = bounds }
        guard !Theme.isDots else {
            let x = (CGFloat(fraction) * bounds.width / Dots.pitch).rounded() * Dots.pitch
            return withoutAnimation {
                played.bounds = CGRect(x: 0, y: 0, width: x, height: bounds.height)
                ahead.frame = CGRect(x: x, y: 0, width: max(0, bounds.width - x), height: bounds.height)
                ahead.isHidden = false
                grip.position = CGPoint(x: x, y: bounds.midY)
            }
        }
        let half = Self.handle.width / 2
        let x = half + (CGFloat(fraction) * max(0, bounds.width - 2 * half) * 2).rounded() / 2
        let start = x + half + Self.gap
        withoutAnimation {
            played.bounds = CGRect(x: 0, y: 0, width: max(0, x - half - Self.gap), height: bounds.height)
            ahead.frame = CGRect(x: start, y: level - Self.thickness / 2,
                                 width: max(0, bounds.width - start), height: Self.thickness)
            ahead.isHidden = ahead.frame.width < Self.thickness
            grip.position = CGPoint(x: x, y: Theme.isLine ? Self.handle.height / 2 : bounds.midY)
        }
    }

    /// Always the same number of points, so that the wave can bend flat.
    private func path() -> CGPath {
        let path = CGMutablePath(), height = isWavy ? Self.height : 0, step: CGFloat = 2
        for i in 0...Int((drawnWidth + 2 * Self.wavelength) / step) {
            let x = CGFloat(i) * step
            let point = CGPoint(x: x, y: level + sin(x / Self.wavelength * 2 * .pi) * height)
            if i == 0 { path.move(to: point) } else { path.addLine(to: point) }
        }
        return path
    }
}
