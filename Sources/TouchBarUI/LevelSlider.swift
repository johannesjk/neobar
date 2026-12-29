import AppKit
import QuartzCore
import Shared

/// A coloured slider whose knob is a little face: a sun that wakes up as the display gets brighter,
/// a speaker that sings, with more waves the louder it gets. A tap on the face closes it. Moves only with the finger; at rest nothing runs.
final class LevelSlider: NSView, FingerFollower {
    private static let knob: CGFloat = 30
    static let keyRadius: CGFloat = 10

    var level: SystemLevel { didSet { if level != oldValue { restyle() } } }
    /// A finger landed, or the slider reached one of its ends.
    var onTouch: (() -> Void)?
    /// The knob passed one of 16 steps.
    var onTick: (() -> Void)?
    /// A tap on the face.
    var onFace: (() -> Void)?
    /// While it shrinks back into its key, touches already belong to what is below.
    var isOpen = false
    /// No movement is left. Counts from the last fold.
    var isSettled: Bool { folds == 0 }
    private var folds = 0
    /// A finger is on the slider (true) or just left it (false).
    var onUse: ((Bool) -> Void)?

    private let track = CAGradientLayer()
    private let cover = CALayer()
    /// The key's colours, over the track while folded.
    private let skin = CAGradientLayer()
    private let face = CALayer()
    /// Without tiles: the level as a number and a rail beside a face that stays where it is.
    private let scale = CALayer(), number = CALayer(), rail = Foot(.slider), keyRail = Foot(.key)
    /// The visible part.
    private let pill = CALayer()
    private var folded: CGRect?
    private var shownTick: Int?
    private(set) var value: Double = 0
    private var muted = false
    private var shownFace: Int?
    private var shownPercent: Int?

    // One touch.
    private var startX: CGFloat = 0
    private var onKnob = false
    private var startValue: Double = 0
    private var startTime: TimeInterval = 0
    private var moved = false
    private var touchID: (any NSObjectProtocol)?

    init(_ level: SystemLevel) {
        self.level = level
        super.init(frame: NSRect(x: 0, y: 0, width: 200, height: 30))
        allowedTouchTypes = .direct
        wantsLayer = true
        pill.backgroundColor = .black
        pill.cornerCurve = .continuous
        pill.cornerRadius = 15
        layer?.mask = pill
        for gradient in [track, skin] {
            gradient.startPoint = CGPoint(x: 0, y: 0.5)
            gradient.endPoint = CGPoint(x: 1, y: 0.5)
        }
        skin.opacity = 0
        cover.backgroundColor = NSColor(white: 0.15, alpha: 1).cgColor
        face.contentsScale = 2
        number.contentsGravity = .left
        number.contentsScale = 2
        [rail, number].forEach { scale.addSublayer($0) }
        skin.addSublayer(keyRail)
        [track, cover, scale, skin, face].forEach { layer?.addSublayer($0) }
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

    /// Somebody else moved the level: the knob runs after it. Several moves in a row become one.
    func follow() {
        guard touchID == nil, let now = level.value else { return }
        let nowMuted = level == .volume && SystemLevel.isMuted
        guard abs(now - value) > 0.0005 || nowMuted != muted || alphaValue < 1 else { return }
        let oldFace = face.position.x, oldCover = cover.frame.width, oldTrack = track.opacity, oldPart = rail.part
        refresh()
        guard window != nil, !Motion.isReduced else { return }
        let pace = followPace(at: ProcessInfo.processInfo.systemUptime)
        guard Theme.hasTiles else {
            rail.come(part: oldPart, pace)
            return
        }
        Motion.follow(face, "position.x", by: oldFace - face.position.x, pace)
        // Its right edge stays.
        let more = oldCover - cover.frame.width
        Motion.follow(cover, "bounds.size.width", by: more, pace)
        Motion.follow(cover, "position.x", by: -more / 2, pace)
        Motion.follow(track, "opacity", by: CGFloat(oldTrack - track.opacity), .ease(0.2))
    }

    /// Headphones and keys move a level in coarse steps. Each movement lasts long enough to flow into the next one,
    /// otherwise the knob would stop at every step; a single step stays quick.
    func followPace(at now: TimeInterval) -> Motion.Pace {
        let gap = now - lastFollow
        lastFollow = now
        rhythm = gap < 0.45 ? ((rhythm ?? gap) + gap) / 2 : nil
        let speed = rhythm.map { min(16, max(8, 1.5 / $0)) } ?? 14
        return .spring(stiffness: speed * speed, damping: 2 * speed)
    }
    private var lastFollow: TimeInterval = 0
    /// The usual time between steps while they come in a row.
    private var rhythm: Double?

    // MARK: Moving, also called for a drag that began on the figure

    func begin() {
        guard refresh() else { return }
        startValue = value
    }

    /// `distance` in points since `begin`, `span` the distance for the whole range, `room` how far the
    /// finger can go to the right.
    func drag(_ distance: CGFloat, span: CGFloat, room: CGFloat = .infinity) {
        guard alphaValue == 1 else { return }
        var next = Self.value(from: startValue, distance: distance, span: span, room: room)
        if level == .brightness { next = Self.light(next, beyond: -distance - startValue * span, wasDark: value == 0) }
        guard abs(next - value) > 0.002 || (next != value && (next == 0 || next == 1)) else { return }
        level.set(next)
        muted = muted && next == 0
        value = next
        LevelDisplay.show(level, next, muted: muted)
        let before = shownTick
        place()
        if next == 0 || next == 1 {
            onTouch?()
            hop()
        } else if shownTick != before {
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

    /// The display only goes dark when the finger pulls on well past the end, never by a slip.
    static func light(_ value: Double, beyond: CGFloat, wasDark: Bool) -> Double {
        if beyond >= (wasDark ? Self.pull / 2 : Self.pull) { return 0 }
        // Started in the dark, it takes a move to the right to get out.
        return wasDark && beyond >= 0 ? 0 : max(SystemLevel.leastLight, value)
    }
    static let pull: CGFloat = 30

    private func tapped() {
        guard level == .volume, alphaValue == 1 else { return }
        SystemLevel.toggleMute()
        muted = SystemLevel.isMuted
        LevelDisplay.show(level, value, muted: muted)
        hop()
        place()
    }

    override func hitTest(_ point: NSPoint) -> NSView? { isOpen ? super.hitTest(point) : nil }

    override func viewWillMove(toWindow newWindow: NSWindow?) {
        super.viewWillMove(toWindow: newWindow)
        cancelTouch()
    }

    func dropTouch() { cancelTouch() }

    private func cancelTouch() {
        guard touchID != nil else { return }
        touchID = nil
        onUse?(false)
    }

    override func touchesBegan(with event: NSEvent) {
        if event.hasLost(touchID, in: self) { cancelTouch() }
        guard touchID == nil, let touch = event.touches(matching: .began, in: self).first else { return }
        touchID = touch.identity
        startX = touch.location(in: self).x
        startTime = event.timestamp
        moved = false
        onKnob = abs(startX - face.position.x) < 24
        onTouch?()
        onUse?(true)
        begin()
        hop()
    }

    override func touchesMoved(with event: NSEvent) {
        guard let touch = event.touches(matching: .moved, in: self).first(where: { $0.identity.isEqual(touchID) }) else { return }
        let distance = touch.location(in: self).x - startX
        if !moved, abs(distance) < 4 { return }
        moved = true
        drag(distance, span: Theme.isGlass ? bounds.width - Foot.start - Glass.lensWidth : bounds.width - Self.knob)
    }

    override func touchesEnded(with event: NSEvent) {
        guard event.touches(matching: .ended, in: self).contains(where: { $0.identity.isEqual(touchID) }) else { return }
        touchID = nil
        if !moved, event.timestamp - startTime < 0.35 {
            if onKnob {
                onFace?()
                return
            }
            tapped()
        }
        onUse?(false)
    }

    override func touchesCancelled(with event: NSEvent) {
        cancelTouch()
    }

    // MARK: Looks

    /// The key it grows out of.
    static func keyColors(_ level: SystemLevel) -> [CGColor] { Theme.isPlain ? PlainFaces.key : colors(level) }

    static func colors(_ level: SystemLevel) -> [CGColor] {
        guard !Theme.isPlain else { return PlainFaces.track(level) }
        return level == .brightness
            ? [CGColor(srgbRed: 0.98, green: 0.42, blue: 0.24, alpha: 1), CGColor(srgbRed: 1.00, green: 0.82, blue: 0.30, alpha: 1)]
            : [CGColor(srgbRed: 0.30, green: 0.45, blue: 1.00, alpha: 1), CGColor(srgbRed: 0.86, green: 0.42, blue: 0.96, alpha: 1)]
    }

    func restyle() {
        withoutAnimation {
            for tile in [track, cover] { tile.isHidden = !Theme.hasTiles }
            for part in [scale, keyRail] { part.isHidden = Theme.hasTiles }
            track.colors = Self.colors(level)
            skin.colors = Self.keyColors(level)
        }
        shownFace = nil
        shownPercent = nil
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
            face.position = CGPoint(x: folded.map { Look.face(in: $0, gauge: true).x } ?? (Theme.hasTiles ? x : 0) + Self.knob / 2, y: bounds.midY + Look.raise)
            if Theme.isGlass, folded == nil { face.position.x += 4 }
            let visible = folded ?? bounds
            for layer in [pill, skin] {
                layer.bounds = CGRect(origin: .zero, size: visible.size)
                layer.position = CGPoint(x: visible.midX, y: visible.midY)
            }
            pill.bounds.size.width += Self.reach
            pill.cornerRadius = Look.radius(folded == nil ? 15 : Self.keyRadius)
            skin.opacity = folded == nil || Theme.isGlass ? 0 : 1
            if !Theme.hasTiles { placeScale() }
        }
        shownTick = Int((value * 16).rounded())
        // Fine enough that the face changes smoothly under the finger.
        let step = muted ? 0 : LevelFace.step(value)
        if step != shownFace {
            shownFace = step
            let image = LevelFace.draw(level, step: step)
            withoutAnimation { face.contents = image }
        }
        setAccessibilityValue(muted ? "stumm" : "\(Int((value * 100).rounded())) Prozent")
    }

    private func placeScale() {
        scale.opacity = folded == nil || Theme.isGlass ? 1 : 0
        let start: CGFloat = 96, shown = muted ? 0 : value
        number.frame = CGRect(x: 38, y: Look.raise, width: 54, height: bounds.height)
        number.isHidden = Theme.isGlass
        let percent = Int((shown * 100).rounded())
        if percent != shownPercent {
            shownPercent = percent
            number.contents = Look.number(percent)
            rail.sign = Theme.isGlass ? number.contents as! CGImage? : nil
        }
        let color = Look.color(level).cgColor
        (rail.color, keyRail.color) = (color, color)
        rail.show(shown)
        rail.isFolded = folded != nil
        // Of glass, key and slider are one and the same drop.
        guard !Theme.isGlass else { return rail.place(folded ?? bounds) }
        rail.place(!Theme.isDots ? bounds.insetBy(dx: 2, dy: 0) : CGRect(x: start, y: 0, width: max(0, ((bounds.width - start) / Dots.pitch).rounded(.down) * Dots.pitch), height: bounds.height))
        keyRail.show(shown)
        if let folded {
            keyRail.place(Look.gauge(in: CGRect(origin: .zero, size: folded.size)))
            keyRail.isHidden = !Look.hasGauge(folded)
        }
    }

    // MARK: Growing out of a key and back

    static func pace(opens: Bool) -> Motion.Pace {
        opens ? .spring(stiffness: 230, damping: 25) : .spring(stiffness: 150, damping: 20.5)
    }

    /// While folded the slider looks exactly like its key. `key` is that key's place, nil unfolds.
    func fold(into key: CGRect?, animated: Bool) {
        let target = key ?? bounds, faceX = face.position.x
        let oldRail = rail.stand, oldX = rail.position.x
        folded = key
        guard animated else {
            for layer in [pill, skin, face] { layer.removeAllAnimations() }
            place()
            return
        }
        // Opening is quick to answer the finger, closing takes its time. The face lags a little and settles.
        let edge = Self.pace(opens: key == nil)
        folds += 1
        CATransaction.begin()
        CATransaction.setCompletionBlock { [weak self] in MainActor.assumeIsolated { self?.folds -= 1 } }
        defer { CATransaction.commit() }
        let friend: Motion.Pace = key == nil ? .spring(stiffness: 190, damping: 20) : .spring(stiffness: 135, damping: 16.5)
        for layer in [pill, skin] {
            Motion.glide(layer, "position.x", to: target.midX, edge)
            Motion.glide(layer, "bounds.size.width", to: target.width + (layer === pill ? Self.reach : 0), edge)
        }
        Motion.glide(pill, "cornerRadius", to: Look.radius(key == nil ? 15 : Self.keyRadius), .ease(0.25))
        if !Theme.hasTiles, !Theme.isGlass { Motion.glide(scale, "opacity", to: key == nil ? 1 : 0, .ease(key == nil ? 0.3 : 0.16), delay: key == nil ? 0.08 : 0) }
        Motion.glide(skin, "opacity", to: key == nil || Theme.isGlass ? 0 : 1, .ease(key == nil ? 0.24 : 0.3), delay: key == nil ? 0 : 0.1)
        place()
        if Theme.isGlass {
            rail.come(from: oldRail, edge)
            rail.softenGrip()
            if LiquidStage.isReady, key == nil { rail.bringWord() }
            Motion.follow(rail, "position.x", by: oldX - rail.position.x, edge)
        }
        let way = faceX - face.position.x
        Motion.follow(face, "position.x", by: way, friend)
        // It leans into the way and swells a little, more on a long way.
        let lean = max(-1, min(1, way / 120)) * 0.3
        Motion.pulse(face, "transform.rotation.z", [0, lean, -lean * 0.3, 0], times: [0, 0.3, 0.72, 1], duration: 0.62)
        Motion.pulse(face, "transform.scale", [1, 1.12, 0.97, 1], times: [0, 0.32, 0.75, 1], duration: 0.62)
    }

    /// The light of the key goes beyond it on both sides.
    private static var reach: CGFloat { Theme.isLight ? 60 : 0 }

    private func hop() {
        guard window != nil, !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else { return }
        Motion.squeeze(face, to: 0.85)
    }
}

/// The faces, 30 points at 2x.
enum LevelFace {
    static func step(_ value: Double) -> Int { Int((value * 80).rounded()) }
    static func draw(_ level: SystemLevel, step: Int) -> CGImage? { draw(level, Double(step) / 80) }

    static func draw(_ level: SystemLevel, _ value: Double) -> CGImage? {
        picture { c in
            guard !Theme.isDots else {
                let sign = level == .brightness ? value < 0.3 ? "sun.low" : "sun" : value <= 0 ? "speaker.off" : value < 0.5 ? "speaker.low" : "speaker.high"
                return Dots.draw(c, Dots.map(sign)!, middle: .zero, color: PlainFaces.white)
            }
            // Slim, as high as the camera.
            if Theme.isGlass { c.scaleBy(x: 0.8, y: 0.8) }
            switch level {
            case .brightness: Theme.isPlain ? PlainFaces.sun(c, value) : sun(c, value)
            case .volume: Theme.isPlain ? PlainFaces.speaker(c, value) : VolumeFace.draw(c, value)
            }
        }
    }

    /// 30 x 30 points at 2x, drawn around the middle.
    static func picture(_ draw: (CGContext) -> Void) -> CGImage? {
        guard let c = CGContext(data: nil, width: 60, height: 60, bitsPerComponent: 8, bytesPerRow: 0,
                                space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        c.scaleBy(x: 2, y: 2)
        c.translateBy(x: 15, y: 15)
        c.setLineCap(.round)
        draw(c)
        return c.makeImage()
    }

    private static let ink = CGColor(srgbRed: 0.20, green: 0.10, blue: 0.10, alpha: 1)

    static func sun(_ c: CGContext, _ v: Double) {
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
