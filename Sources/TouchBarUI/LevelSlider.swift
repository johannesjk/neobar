import AppKit
import QuartzCore

/// A coloured slider whose knob is a little face: a sun that wakes up as the display gets brighter,
/// a singer whose mouth opens with the volume. Moves only with the finger; at rest nothing runs.
final class LevelSlider: NSView {
    private static let knob: CGFloat = 30

    var level: SystemLevel { didSet { if level != oldValue { restyle() } } }
    /// A finger landed, or the slider reached one of its ends.
    var onTouch: (() -> Void)?
    /// The knob passed one of 16 steps.
    var onTick: (() -> Void)?
    /// A finger is on the slider (true) or just left it (false).
    var onUse: ((Bool) -> Void)?

    private let track = CAGradientLayer()
    private let cover = CALayer()
    private let face = CALayer()
    private(set) var value: Double = 0
    private var muted = false
    private var shownFace: Int?

    // One touch.
    private var startX: CGFloat = 0
    private var startValue: Double = 0
    private var startTime: TimeInterval = 0
    private var moved = false
    private var touchID: (any NSObjectProtocol)?

    init(_ level: SystemLevel) {
        self.level = level
        super.init(frame: NSRect(x: 0, y: 0, width: 200, height: 30))
        allowedTouchTypes = .direct
        wantsLayer = true
        layer?.roundCorners(15)
        layer?.masksToBounds = true
        track.startPoint = CGPoint(x: 0, y: 0.5)
        track.endPoint = CGPoint(x: 1, y: 0.5)
        cover.backgroundColor = NSColor(white: 0.15, alpha: 1).cgColor
        face.contentsScale = 2
        [track, cover, face].forEach { layer?.addSublayer($0) }
        setAccessibilityElement(true)
        setAccessibilityRole(.slider)
        restyle()
    }

    @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }

    override var intrinsicContentSize: NSSize { NSSize(width: NSView.noIntrinsicMetric, height: 30) }

    /// Reads the current level. False if there is nothing to control.
    @discardableResult func refresh() -> Bool {
        guard let now = level.value else {
            alphaValue = 0.35
            return false
        }
        alphaValue = 1
        muted = level == .volume && SystemLevel.isMuted
        value = now
        place()
        return true
    }

    // MARK: Moving, also called for a drag that began on the figure

    func begin() {
        guard refresh() else { return }
        startValue = value
        hop(from: 0.72)
    }

    /// `distance` in points since `begin`, `span` the distance for the whole range, `room` how far the
    /// finger can go to the right.
    func drag(_ distance: CGFloat, span: CGFloat, room: CGFloat = .infinity) {
        guard alphaValue == 1 else { return }
        let next = Self.value(from: startValue, distance: distance, span: span, room: room)
        guard abs(next - value) > 0.002 || (next != value && (next == 0 || next == 1)) else { return }
        level.set(next)
        muted = muted && next == 0
        value = next
        LevelDisplay.show(level, next, muted: muted)
        let before = shownFace
        place()
        if next == 0 || next == 1 {
            onTouch?()
            hop(from: 0.8)
        } else if shownFace != before {
            onTick?()
        }
    }

    /// Normally even. Near the right end of the bar the way up is short: there it starts just as fine and
    /// speeds up, so that the end of the bar is always the full level.
    static func value(from start: Double, distance: CGFloat, span: CGFloat, room: CGFloat) -> Double {
        let even = start + Double(distance / max(1, span))
        let reach = Double(max(20, room - 8))
        guard distance > 0, start + reach / Double(span) < 1 else { return min(1, max(0, even)) }
        let t = min(1, Double(distance) / reach)
        let missing = 1 - start - reach / Double(span)
        return min(1, even + missing * t * t)
    }

    private func tapped() {
        guard level == .volume, alphaValue == 1 else { return }
        SystemLevel.toggleMute()
        muted = SystemLevel.isMuted
        LevelDisplay.show(level, value, muted: muted)
        hop(from: 0.72)
        place()
    }

    override func touchesBegan(with event: NSEvent) {
        guard touchID == nil, let touch = event.touches(matching: .began, in: self).first else { return }
        touchID = touch.identity
        startX = touch.location(in: self).x
        startTime = event.timestamp
        moved = false
        onTouch?()
        onUse?(true)
        begin()
    }

    override func touchesMoved(with event: NSEvent) {
        guard let touch = event.touches(matching: .moved, in: self).first(where: { $0.identity.isEqual(touchID) }) else { return }
        let distance = touch.location(in: self).x - startX
        if !moved, abs(distance) < 4 { return }
        moved = true
        drag(distance, span: bounds.width - Self.knob)
    }

    override func touchesEnded(with event: NSEvent) {
        guard event.touches(matching: .ended, in: self).contains(where: { $0.identity.isEqual(touchID) }) else { return }
        touchID = nil
        if !moved, event.timestamp - startTime < 0.35 { tapped() }
        onUse?(false)
    }

    override func touchesCancelled(with event: NSEvent) {
        touchID = nil
        onUse?(false)
    }

    // MARK: Looks

    static func colors(_ level: SystemLevel) -> [CGColor] {
        level == .brightness
            ? [CGColor(srgbRed: 0.98, green: 0.42, blue: 0.24, alpha: 1), CGColor(srgbRed: 1.00, green: 0.82, blue: 0.30, alpha: 1)]
            : [CGColor(srgbRed: 0.30, green: 0.45, blue: 1.00, alpha: 1), CGColor(srgbRed: 0.86, green: 0.42, blue: 0.96, alpha: 1)]
    }

    private func restyle() {
        withoutAnimation {
            track.colors = Self.colors(level)
        }
        shownFace = nil
        setAccessibilityLabel(level == .brightness ? "Helligkeit" : "Lautstärke")
        refresh()
    }

    override func layout() {
        super.layout()
        place()
    }

    private func place() {
        let x = (CGFloat(value) * max(0, bounds.width - Self.knob) * 2).rounded() / 2
        withoutAnimation {
            track.frame = bounds
            track.opacity = muted ? 0.35 : 1
            // The gradient belongs to the whole track, so it is uncovered rather than stretched.
            cover.frame = CGRect(x: x + Self.knob / 2, y: 0, width: max(0, bounds.width - x - Self.knob / 2), height: bounds.height)
            face.bounds = CGRect(x: 0, y: 0, width: Self.knob, height: Self.knob)
            face.position = CGPoint(x: x + Self.knob / 2, y: bounds.midY)
        }
        // A new picture only every few percent.
        let step = muted ? -1 : Int((value * 16).rounded())
        if step != shownFace {
            shownFace = step
            let image = LevelFace.draw(level, muted ? 0 : Double(step) / 16)
            withoutAnimation { face.contents = image }
        }
        setAccessibilityValue(muted ? "stumm" : "\(Int((value * 100).rounded())) Prozent")
    }

    /// The face travels from (or to) a place in the slider while the finger may already move it.
    func travel(_ x: CGFloat, home: Bool, duration: TimeInterval, timing: CAMediaTimingFunction) {
        let way = CABasicAnimation(keyPath: "position.x")
        way.isAdditive = true
        way.fromValue = home ? 0 : x - face.position.x
        way.toValue = home ? x - face.position.x : 0
        way.duration = duration
        way.timingFunction = timing
        way.fillMode = .forwards
        way.isRemovedOnCompletion = !home
        face.add(way, forKey: "travel")
    }

    func endTravel() { face.removeAnimation(forKey: "travel") }

    /// One short bounce. Core Animation removes it at the end.
    private func hop(from scale: CGFloat) {
        guard window != nil, !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else { return }
        face.add(bounce(from: scale), forKey: "hop")
    }
}

/// The faces, 30 points at 2x.
enum LevelFace {
    static func draw(_ level: SystemLevel, _ value: Double) -> CGImage? {
        guard let c = CGContext(data: nil, width: 60, height: 60, bitsPerComponent: 8, bytesPerRow: 0,
                                space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        c.scaleBy(x: 2, y: 2)
        c.translateBy(x: 15, y: 15)
        c.setLineCap(.round)
        level == .brightness ? sun(c, value) : singer(c, value)
        return c.makeImage()
    }

    private static let ink = CGColor(srgbRed: 0.20, green: 0.10, blue: 0.10, alpha: 1)

    private static func sun(_ c: CGContext, _ v: Double) {
        let radius: CGFloat = 8.5
        // Rays grow, and turn a little as they do.
        c.setStrokeColor(CGColor(srgbRed: 1, green: 0.95, blue: 0.70, alpha: 1))
        c.setLineWidth(2.2)
        for i in 0..<8 where v > 0.04 {
            let a = CGFloat(i) * .pi / 4 + CGFloat(v) * .pi / 2
            let from = radius + 2, to = from + 0.4 + 2.8 * CGFloat(v)
            c.move(to: CGPoint(x: cos(a) * from, y: sin(a) * from))
            c.addLine(to: CGPoint(x: cos(a) * to, y: sin(a) * to))
        }
        c.strokePath()
        c.setFillColor(CGColor(srgbRed: 1, green: 0.72 + 0.20 * v, blue: 0.30 + 0.25 * v, alpha: 1))
        c.fillEllipse(in: CGRect(x: -radius, y: -radius, width: 2 * radius, height: 2 * radius))
        eyes(c, open: v > 0.12, wide: v > 0.9)
        smile(c, width: 2.2 + 1.6 * v, depth: 1 + 2 * v)
    }

    private static func singer(_ c: CGContext, _ v: Double) {
        let radius: CGFloat = 10.5
        c.setFillColor(CGColor(srgbRed: 0.94, green: 0.92, blue: 1, alpha: 1))
        c.fillEllipse(in: CGRect(x: -radius, y: -radius, width: 2 * radius, height: 2 * radius))
        // Headphones.
        c.setStrokeColor(CGColor(srgbRed: 0.24, green: 0.18, blue: 0.48, alpha: 1))
        c.setLineWidth(2)
        c.addArc(center: .zero, radius: radius + 0.6, startAngle: 0.1, endAngle: .pi - 0.1, clockwise: false)
        c.strokePath()
        c.setFillColor(CGColor(srgbRed: 0.24, green: 0.18, blue: 0.48, alpha: 1))
        for side in [-1.0, 1.0] {
            c.addPath(CGPath(roundedRect: CGRect(x: side * radius - 2.3, y: -4, width: 4.6, height: 8),
                             cornerWidth: 2.2, cornerHeight: 2.2, transform: nil))
        }
        c.fillPath()
        eyes(c, open: v > 0.03, wide: false)
        if v <= 0.03 {
            c.setStrokeColor(ink); c.setLineWidth(1.5)
            c.move(to: CGPoint(x: -2, y: -4)); c.addLine(to: CGPoint(x: 2, y: -4)); c.strokePath()
        } else {
            let w = 2.6 + 3.4 * v, h = 1.6 + 5.2 * v
            c.setFillColor(ink)
            c.fillEllipse(in: CGRect(x: -w / 2, y: -4 - h / 2, width: w, height: h))
        }
    }

    private static func eyes(_ c: CGContext, open: Bool, wide: Bool) {
        c.setFillColor(ink); c.setStrokeColor(ink); c.setLineWidth(1.4)
        for x in [-3.4, 3.4] {
            if open {
                let r = wide ? 1.7 : 1.35
                c.fillEllipse(in: CGRect(x: x - r, y: 1.6 - r, width: 2 * r, height: 2 * r))
            } else {
                c.move(to: CGPoint(x: x - 1.6, y: 1.8))
                c.addQuadCurve(to: CGPoint(x: x + 1.6, y: 1.8), control: CGPoint(x: x, y: 0.2))
                c.strokePath()
            }
        }
    }

    private static func smile(_ c: CGContext, width: CGFloat, depth: CGFloat) {
        c.setStrokeColor(ink); c.setLineWidth(1.4)
        c.move(to: CGPoint(x: -width, y: -2.4))
        c.addQuadCurve(to: CGPoint(x: width, y: -2.4), control: CGPoint(x: 0, y: -2.4 - 1.6 * depth))
        c.strokePath()
    }
}
