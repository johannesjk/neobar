import AppKit
import QuartzCore

/// How far the song is, in the manner of Android's media player: the played part is a wave that travels
/// while music plays, then a handle, then a straight line. Paused or under a finger the wave lies flat.
///
/// The wave is one long drawing that slides behind a window. The window server moves it, so NeoBar itself
/// does nothing for it, and it only moves while `isMoving`.
final class SongLine: NSView {
    private static let wavelength: CGFloat = 26
    private static let height: CGFloat = 3.2
    private static let thickness: CGFloat = 3.5
    private static let handle = CGSize(width: 4, height: 20)
    private static let gap: CGFloat = 5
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

    init() {
        super.init(frame: NSRect(x: 0, y: 0, width: 200, height: 30))
        wantsLayer = true
        played.masksToBounds = true
        played.anchorPoint = .zero
        wave.anchorPoint = .zero
        wave.fillColor = nil
        wave.strokeColor = NSColor(white: 1, alpha: 0.95).cgColor
        wave.lineWidth = Self.thickness
        wave.lineJoin = .round
        wave.contentsScale = 2
        played.addSublayer(wave)
        ahead.backgroundColor = NSColor(white: 1, alpha: 0.32).cgColor
        ahead.cornerRadius = Self.thickness / 2
        grip.backgroundColor = .white
        grip.cornerRadius = Self.handle.width / 2
        grip.bounds = CGRect(origin: .zero, size: Self.handle)
        [played, ahead, grip].forEach { layer?.addSublayer($0) }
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

    func setWave(wavy: Bool, moving: Bool) {
        if wavy != isWavy {
            isWavy = wavy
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
            withoutAnimation {
                wave.position = CGPoint(x: -Self.wavelength, y: 0)
                wave.path = path()
            }
        }
        place()
    }

    private func place() {
        let half = Self.handle.width / 2
        let x = half + (CGFloat(fraction) * max(0, bounds.width - 2 * half) * 2).rounded() / 2
        let start = x + half + Self.gap
        withoutAnimation {
            played.bounds = CGRect(x: 0, y: 0, width: max(0, x - half - Self.gap), height: bounds.height)
            ahead.frame = CGRect(x: start, y: bounds.midY - Self.thickness / 2,
                                 width: max(0, bounds.width - start), height: Self.thickness)
            ahead.isHidden = ahead.frame.width < Self.thickness
            grip.position = CGPoint(x: x, y: bounds.midY)
        }
    }

    /// Always the same number of points, so that the wave can bend flat.
    private func path() -> CGPath {
        let path = CGMutablePath(), height = isWavy ? Self.height : 0, step: CGFloat = 2
        for i in 0...Int((drawnWidth + 2 * Self.wavelength) / step) {
            let x = CGFloat(i) * step
            let point = CGPoint(x: x, y: bounds.midY + sin(x / Self.wavelength * 2 * .pi) * height)
            if i == 0 { path.move(to: point) } else { path.addLine(to: point) }
        }
        return path
    }
}
