import AppKit
import QuartzCore
import Shared

/// A large coloured key with a little character on it. Tells a tap from a slide: a finger that rests
/// for a moment or moves sideways slides, and may then leave the key.
final class FaceKey: NSView, FingerFollower, Footed {
    enum Slide { case began, moved(CGFloat), ended }

    var onTouch: (() -> Void)?
    var onTap: (() -> Void)?
    /// Set for keys that can slide. Distances count from where the finger landed.
    var onSlide: ((Slide) -> Void)?

    /// Off, touches go to what is below.
    var takesTouches = true

    private let ground = CAGradientLayer()
    private let picture = CALayer()
    private let light = CALayer()
    private let pictureSize: CGSize
    /// The level beside the picture, where the theme shows one.
    private var gauge: Foot?
    /// The glass of a key without a level.
    private let pane = Foot(.pane)
    var foot: Foot? { gauge ?? pane }
    /// Of that glass.
    var tint = NSColor(white: 0.6, alpha: 1) { didSet { pane.color = tint.cgColor } }
    private var level: Double?
    /// Off for a picture as high as the bar.
    var raises = true

    private var touchID: (any NSObjectProtocol)?
    private(set) var startX: CGFloat = 0
    private var sliding = false
    private var hold: Timer?

    private static let holdTime: TimeInterval = 0.22
    private static let slop: CGFloat = 5

    init(colors: [CGColor], label: String, pictureSize: CGSize = CGSize(width: 30, height: 30)) {
        self.pictureSize = pictureSize
        super.init(frame: NSRect(x: 0, y: 0, width: 72, height: 30))
        allowedTouchTypes = .direct
        wantsLayer = true
        layer?.roundCorners(10)
        layer?.masksToBounds = true
        ground.colors = colors
        ground.startPoint = CGPoint(x: 0, y: 0.5)
        ground.endPoint = CGPoint(x: 1, y: 0.5)
        picture.contentsScale = 2
        light.backgroundColor = .white
        light.opacity = 0
        [ground, pane, picture, light].forEach { layer?.addSublayer($0) }
        setAccessibilityElement(true)
        setAccessibilityRole(.button)
        setAccessibilityLabel(label)
    }

    @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }

    var colors: [CGColor] {
        get { ground.colors as? [CGColor] ?? [] }
        set {
            withoutAnimation { ground.colors = newValue }
            needsLayout = true // Another theme may have another place for the picture.
        }
    }

    func show(_ image: CGImage?) { withoutAnimation { picture.contents = image } }

    func show(level new: Double, _ color: NSColor) {
        if gauge == nil {
            pane.removeFromSuperlayer()
            let new = Foot(.key)
            layer?.insertSublayer(new, below: picture)
            gauge = new
        }
        if level == nil { needsLayout = true } // The picture makes room.
        level = new
        gauge?.color = color.cgColor
        gauge?.show(new)
        placeFoot()
    }

    private func placeFoot() {
        withoutAnimation {
            layer?.masksToBounds = !Theme.isVivid
            light.cornerRadius = Look.radius(0)
        }
        guard let foot, !Theme.hasTiles else { foot?.arrange(); return }
        foot.place(Look.gauge(in: bounds))
        withoutAnimation { foot.isHidden = foot.isHidden || !Look.hasGauge(bounds) }
    }

    override func layout() {
        super.layout()
        placeFoot()
        withoutAnimation {
            ground.frame = bounds
            light.frame = bounds
            picture.bounds = CGRect(origin: .zero, size: pictureSize)
            picture.position = Look.face(in: bounds, gauge: level != nil)
            if !raises { picture.position.y = bounds.midY }
        }
    }

    /// Already in its new frame, it comes from `old`, with the ground and the face.
    func slide(from old: NSRect, _ pace: Motion.Pace) {
        Motion.slide(self, from: old, pace)
        let more = old.width - frame.width
        for layer in [ground, light] {
            Motion.follow(layer, "bounds.size.width", by: more, pace)
            Motion.follow(layer, "position.x", by: more / 2, pace)
        }
        let place = Look.face(in: CGRect(origin: .zero, size: old.size), gauge: level != nil).x
        Motion.follow(picture, "position.x", by: place - picture.position.x, pace)
        if level != nil, Look.hasGauge(bounds), !Look.hasGauge(CGRect(origin: .zero, size: old.size)) { Motion.follow(foot ?? picture, "opacity", by: -1, .ease(0.3), delay: 0.1) }
    }

    /// Two drops of glass part or meet: for a moment something still holds this key and its neighbour together.
    func hold(to color: CGColor, onRight: Bool, parts: Bool, more: CGFloat, _ pace: Motion.Pace) {
        guard Theme.isGlass, !LiquidStage.isReady, mayMove, let own = foot?.color, let layer else { return }
        let gap: CGFloat = 8, neck = CALayer()
        withoutAnimation {
            neck.contentsScale = 2
            neck.bounds = CGRect(x: 0, y: 0, width: gap + 2 * Glass.neckOverlap, height: 30)
            neck.position = CGPoint(x: onRight ? bounds.width + gap / 2 : -gap / 2, y: 15)
            layer.addSublayer(neck)
        }
        let tears = onRight ? Glass.necks(own, color, gap: gap) : Glass.necks(color, own, gap: gap)
        CATransaction.begin()
        CATransaction.setCompletionBlock { MainActor.assumeIsolated { neck.removeFromSuperlayer() } }
        if onRight { Motion.follow(neck, "position.x", by: more, pace) }
        let film = CAKeyframeAnimation(keyPath: "contents")
        film.values = parts ? tears : tears.reversed() + tears
        film.calculationMode = .discrete
        film.duration = parts ? 0.36 : 0.5
        neck.add(film, forKey: "tear")
        CATransaction.commit()
    }

    // MARK: Touches

    override func hitTest(_ point: NSPoint) -> NSView? { takesTouches ? super.hitTest(point) : nil }

    override func viewWillMove(toWindow newWindow: NSWindow?) {
        super.viewWillMove(toWindow: newWindow)
        finish(tap: false)
    }

    override func touchesBegan(with event: NSEvent) {
        if event.hasLost(touchID, in: self) { finish(tap: false) }
        guard touchID == nil, let touch = event.touches(matching: .began, in: self).first else { return }
        touchID = touch.identity
        startX = touch.location(in: self).x
        sliding = false
        onTouch?()
        // Liquid glass answers by itself.
        withoutAnimation { light.opacity = LiquidStage.isReady ? 0 : 0.22 }
        guard onSlide != nil else { return }
        let timer = Timer(timeInterval: Self.holdTime, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated { self?.beginSlide() }
        }
        RunLoop.main.add(timer, forMode: .common)
        hold = timer
    }

    override func touchesMoved(with event: NSEvent) {
        guard let touch = event.touches(matching: .moved, in: self).first(where: { $0.identity.isEqual(touchID) }) else { return }
        let distance = touch.location(in: self).x - startX
        if !sliding, onSlide != nil, abs(distance) > Self.slop { beginSlide() }
        if sliding { onSlide?(.moved(distance)) }
    }

    override func touchesEnded(with event: NSEvent) {
        guard event.touches(matching: .ended, in: self).contains(where: { $0.identity.isEqual(touchID) }) else { return }
        finish(tap: true)
    }

    override func touchesCancelled(with event: NSEvent) { finish(tap: false) }

    func dropTouch() { finish(tap: false) }

    private func beginSlide() {
        guard touchID != nil, !sliding else { return }
        sliding = true
        hold?.invalidate()
        onSlide?(.began)
    }

    private func finish(tap: Bool) {
        guard touchID != nil else { return }
        touchID = nil
        hold?.invalidate()
        hold = nil
        withoutAnimation { light.opacity = 0 }
        if sliding {
            sliding = false
            onSlide?(.ended)
        } else if tap {
            hop()
            onTap?()
        }
    }

    // MARK: Short animations, each plays once

    private var mayMove: Bool { window != nil && !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion }

    func hop() {
        guard mayMove else { return }
        Motion.squeeze(picture, to: 0.82)
    }

    /// The camera's flash.
    func flash() {
        guard mayMove else { return }
        let fade = CABasicAnimation(keyPath: "opacity")
        fade.fromValue = 1
        fade.toValue = 0
        fade.duration = 0.4
        fade.timingFunction = CAMediaTimingFunction(name: .easeOut)
        light.add(fade, forKey: "flash")
    }

    func play(_ images: [CGImage?], times: [NSNumber], duration: TimeInterval) {
        guard mayMove else { return }
        let film = CAKeyframeAnimation(keyPath: "contents")
        film.values = images.compactMap { $0 }
        film.keyTimes = times
        film.calculationMode = .discrete
        film.duration = duration
        picture.add(film, forKey: "film")
    }
}

/// The camera character, 40 x 30 points at 2x.
enum CameraFace {
    static let size = CGSize(width: 40, height: 30)
    static var colors: [CGColor] {
        Theme.isPlain ? PlainFaces.key : PlainFaces.pair((0.10, 0.62, 0.66), (0.36, 0.84, 0.62))
    }

    static func draw(open: Bool) -> CGImage? {
        guard let c = CGContext(data: nil, width: 80, height: 60, bitsPerComponent: 8, bytesPerRow: 0,
                                space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        c.scaleBy(x: 2, y: 2)
        c.setLineCap(.round)
        guard !Theme.isDots else {
            Dots.draw(c, Dots.map(open ? "camera" : "camera.shut")!, middle: CGPoint(x: 20, y: 15), color: PlainFaces.white)
            return c.makeImage()
        }
        guard !Theme.isPlain else {
            if Theme.isGlass { c.translateBy(x: 4, y: 3); c.scaleBy(x: 0.8, y: 0.8) }
            PlainFaces.camera(c, open: open)
            return c.makeImage()
        }
        func rgb(_ r: CGFloat, _ g: CGFloat, _ b: CGFloat) -> CGColor { CGColor(srgbRed: r, green: g, blue: b, alpha: 1) }
        func box(_ rect: CGRect, _ radius: CGFloat, _ color: CGColor) {
            c.setFillColor(color)
            c.addPath(CGPath(roundedRect: rect, cornerWidth: radius, cornerHeight: radius, transform: nil))
            c.fillPath()
        }
        func disc(_ r: CGFloat, _ x: CGFloat, _ y: CGFloat, _ color: CGColor) {
            c.setFillColor(color)
            c.fillEllipse(in: CGRect(x: x - r, y: y - r, width: 2 * r, height: 2 * r))
        }
        let ink = rgb(0.07, 0.17, 0.22)
        box(CGRect(x: 7, y: 22, width: 8, height: 6), 2, rgb(1, 0.80, 0.32))
        box(CGRect(x: 2, y: 2, width: 36, height: 23), 6, rgb(1, 0.97, 0.91))
        disc(1.8, 33, 20, rgb(1, 0.45, 0.42))
        c.setStrokeColor(ink)
        if open {
            disc(8, 20, 14.5, ink)
            disc(5.4, 20, 14.5, rgb(0.20, 0.55, 0.72))
            disc(3, 20, 14.5, ink)
            disc(1.7, 22, 16.8, rgb(1, 1, 1))
        } else {
            c.setLineWidth(2.4)
            c.move(to: CGPoint(x: 13.5, y: 15))
            c.addQuadCurve(to: CGPoint(x: 26.5, y: 15), control: CGPoint(x: 20, y: 9))
            c.strokePath()
        }
        // Cheeks.
        disc(1.9, 7.5, 9, rgb(1, 0.68, 0.62))
        disc(1.9, 32.5, 9, rgb(1, 0.68, 0.62))
        return c.makeImage()
    }
}
