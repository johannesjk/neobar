import AppKit
import QuartzCore
import Shared

/// How glass moves. While something on the bar moves or a finger lies on it, this draws all drops of the bar as one
/// liquid and the still drops are hidden. The aims are the places Core Animation gives them, so every movement of the
/// bar works as in the other themes; inertia, necks, waves and light come on top. When all has come to rest the still
/// drops take over again and nothing runs any more.
@MainActor final class LiquidStage {
    /// One movement of a mass on a spring.
    struct Spring {
        var x: CGFloat = 0, v: CGFloat = 0
        mutating func pull(to aim: CGFloat, moving speed: CGFloat = 0, _ w: CGFloat, _ damping: CGFloat, _ dt: CGFloat) {
            v += (w * w * (aim - x) + 2 * damping * w * (speed - v)) * dt
            x += v * dt
        }
        func rests(at aim: CGFloat, _ way: CGFloat, _ speed: CGFloat) -> Bool { abs(x - aim) < way && abs(v) < speed }
    }

    /// What a drop remembers from picture to picture.
    private struct Body {
        var aim: Foot.Liquid
        var speed = (left: CGFloat(0), right: CGFloat(0), reach: CGFloat(0))
        var left: Spring, right: Spring, lensLeft: Spring, lensRight: Spring
        var press = Spring(), flat = Spring(), sway = Spring(), slosh = Spring(), lens = Spring()
        /// How much it sticks to its neighbours on either side.
        var pull = (left: CGFloat(0), right: CGFloat(0))
        var inks: [SIMD4<Float>]

        init(_ aim: Foot.Liquid) {
            self.aim = aim
            left = Spring(x: aim.rect.minX)
            right = Spring(x: aim.rect.maxX)
            lensLeft = Spring(x: aim.reach - Glass.lensWidth / 2)
            lensRight = Spring(x: aim.reach + Glass.lensWidth / 2)
            // One that just begins to open or close still has the other shape.
            lens = Spring(x: aim.isSlider ? max(0, min(1, (aim.rect.width - 100) / 80)) : 0)
            inks = aim.inks
        }
    }

    /// How long after the last sign of a movement one may still begin; some start with a delay.
    private static let patience: TimeInterval = 0.6
    private static var all: [Weak] = []
    private struct Weak { weak var stage: LiquidStage? }
    private static var renderer: LiquidRenderer?
    private static var isWaiting = false
    /// For tests: pictures drawn so far.
    private(set) static var drawn = 0

    /// True if glass moves by itself, so that nothing else has to pretend it.
    static var isReady: Bool { Theme.isGlass && renderer != nil && !Motion.isReduced }

    private unowned let view: NSView
    let layer = CALayer()
    private var feet: [Foot] = [], bodies: [ObjectIdentifier: Body] = [:]
    private var link: CADisplayLink?, clock: Timer?, lastBeat: TimeInterval = 0
    private var lastTime: TimeInterval = 0, lastSign: TimeInterval = 0, lastChange: TimeInterval = 0
    private var finger: CGFloat?, lastFinger: CGFloat = 0
    /// Drawings that are still on their way.
    private var pending = 0
    /// Counts the times it began, so that a late picture of an earlier one is not shown.
    private var turn = 0
    private(set) var isFlowing = false
    var isRunning: Bool { link != nil || clock != nil }

    init(in view: NSView) {
        self.view = view
        layer.anchorPoint = .zero
        layer.contentsScale = 2
        layer.zPosition = -0.5
        layer.isHidden = true
        view.layer?.addSublayer(layer)
        Self.all.removeAll { $0.stage == nil }
        Self.all.append(Weak(stage: self))
        Foot.onChange = { MainActor.assumeIsolated { LiquidStage.stir() } }
    }

    /// Something may move from now on.
    static func stir() {
        guard isReady else { return }
        for item in all { item.stage?.wake() }
    }

    /// The shader is only there while a glass theme is chosen.
    static func themeChanged() {
        guard Theme.isGlass else {
            for item in all { item.stage?.stop() }
            renderer = nil
            return
        }
        guard renderer == nil, !isWaiting else { return }
        isWaiting = true
        LiquidRenderer.make {
            isWaiting = false
            if Theme.isGlass { renderer = $0 }
        }
    }

    // MARK: Running

    func wake() {
        guard Self.isReady, let window = view.window, window.isVisible, !view.isHidden else {
            if isFlowing { stop() }
            return
        }
        lastSign = CACurrentMediaTime()
        needsFeet = true
        guard !isRunning else { return }
        lastTime = 0
        lastBeat = lastSign
        start()
    }
    private var needsFeet = true

    private func start() {
        let new = view.displayLink(target: self, selector: #selector(beat))
        new.add(to: .main, forMode: .common)
        link = new
        // Should the bar's display not send any beats, a clock does.
        let watch = Timer(timeInterval: 0.05, repeats: true) { [weak self] _ in MainActor.assumeIsolated { self?.watch() } }
        RunLoop.main.add(watch, forMode: .common)
        clock = watch
    }

    private func watch() {
        guard link != nil, CACurrentMediaTime() - lastBeat > 0.1 else { return }
        halt()
        let new = Timer(timeInterval: 1 / 60, repeats: true) { [weak self] _ in MainActor.assumeIsolated { self?.beat() } }
        RunLoop.main.add(new, forMode: .common)
        clock = new
    }

    private func halt() {
        link?.invalidate()
        clock?.invalidate()
        (link, clock) = (nil, nil)
    }

    /// The still drops take over at once.
    func stop() {
        halt()
        finger = nil
        settle()
    }

    private func settle() {
        turn += 1
        pending = 0
        isFlowing = false
        withoutAnimation {
            layer.isHidden = true
            layer.contents = nil
            for foot in feet { foot.isFlowing = false }
        }
        bodies = [:]
        feet = []
        needsFeet = true
    }

    /// Where a finger lies, in the view.
    func touch(_ x: CGFloat?) {
        guard x != finger else { return }
        finger = x
        if let x { lastFinger = x }
        wake()
    }

    private func gather() {
        needsFeet = false
        var found: [Foot] = []
        func look(_ layer: CALayer) {
            if let foot = layer as? Foot { return found.append(foot) }
            layer.sublayers?.forEach(look)
        }
        view.layer.map(look)
        for foot in feet where !found.contains(where: { $0 === foot }) { foot.isFlowing = false }
        feet = found
        if isFlowing { feet.forEach { $0.isFlowing = true } }
    }

    @objc private func beat() {
        let now = CACurrentMediaTime()
        lastBeat = now
        guard Self.isReady, let window = view.window, window.isVisible, let ground = view.layer else { return stop() }
        // Still waiting for the GPU: better a picture less than a queue.
        guard pending < 2 else { return }
        if needsFeet { gather() }
        let dt = lastTime == 0 ? 1 / 60 : min(1 / 20, max(1 / 240, now - lastTime))
        lastTime = now
        var isStill = true, seen: Set<ObjectIdentifier> = []
        for foot in feet {
            let id = ObjectIdentifier(foot)
            guard let aim = foot.liquid(in: ground) else { continue }
            seen.insert(id)
            var body = bodies[id] ?? Body(aim)
            if !step(&body, to: aim, CGFloat(dt)) { isStill = false }
            bodies[id] = body
        }
        if bodies.count != seen.count { bodies = bodies.filter { seen.contains($0.key) } }
        if !isStill { lastChange = now }
        guard isFlowing || !isStill else {
            if now - lastSign > Self.patience { halt(); bodies = [:] }
            return
        }
        if isStill, isFlowing {
            // A finger that lies still leaves the last picture as it is.
            if finger != nil { if now - lastSign > Self.patience { halt() }; return }
            if now - lastChange > 0.05 {
                settle()
                if now - lastSign > Self.patience { halt() }
                return
            }
        }
        draw()
    }

    // MARK: One moment

    /// Moves a drop on by `dt`. True if it rests.
    private func step(_ body: inout Body, to aim: Foot.Liquid, _ dt: CGFloat) -> Bool {
        let old = body.aim, before = body.speed
        body.aim = aim
        // Core Animation's places come in steps of a picture, so their speed is smoothed.
        func speed(_ new: CGFloat, _ old: CGFloat, _ last: CGFloat) -> CGFloat { last * 0.4 + (new - old) / dt * 0.6 }
        body.speed = (speed(aim.rect.minX, old.rect.minX, before.left), speed(aim.rect.maxX, old.rect.maxX, before.right), speed(aim.reach, old.reach, before.reach))
        let fast = max(abs(body.speed.left), abs(body.speed.right)), along = (body.speed.left + body.speed.right) / 2
        let push = body.speed.reach - before.reach
        let isTouched = finger.map { $0 >= aim.rect.minX - 4 && $0 < aim.rect.maxX + 4 } ?? false
        let grows = abs(aim.grow - old.grow) > 0.0005 && aim.grow < 1

        // It sticks to its neighbours while it moves; the slower it gets, the thinner the necks.
        func stick(_ pull: inout CGFloat, _ speed: CGFloat) {
            let hold = max(grows ? 20 : 0, min(1, abs(speed) / 330) * 23)
            pull += (hold - pull) * (1 - exp(-dt / (hold > pull ? 0.025 : 0.11)))
        }
        stick(&body.pull.left, body.speed.left)
        stick(&body.pull.right, body.speed.right)
        let sun = max(-1, min(1, -along / 520)) + (isTouched ? 0.9 * max(-1, min(1, (lastFinger - aim.rect.midX) / max(40, aim.rect.width / 2))) : 0)

        let steps = max(1, Int((dt * 240).rounded(.up))), h = dt / CGFloat(steps)
        for _ in 0..<steps {
            body.left.pull(to: aim.rect.minX, moving: body.speed.left, 40, 0.36, h)
            body.right.pull(to: aim.rect.maxX, moving: body.speed.right, 40, 0.36, h)
            body.press.pull(to: isTouched ? 1 : 0, 26, 0.36, h)
            body.flat.pull(to: min(3.5, abs(body.speed.right - body.speed.left) / 420 + abs(along) / 900), 34, 0.36, h)
            body.sway.pull(to: sun, 13, 0.5, h)
            body.slosh.pull(to: 0, 17, 0.2, h)
            body.lens.pull(to: aim.hasLens ? 1 : 0, 24, 0.5, h)
            // The front of the lens runs ahead, its back is drawn after it.
            let ahead = body.speed.reach > 0
            body.lensLeft.pull(to: aim.reach - Glass.lensWidth / 2, moving: ahead ? body.speed.reach * 0.5 : body.speed.reach, ahead ? 22 : 42, 0.5, h)
            body.lensRight.pull(to: aim.reach + Glass.lensWidth / 2, moving: ahead ? body.speed.reach : body.speed.reach * 0.5, ahead ? 42 : 22, 0.5, h)
        }
        body.slosh.v -= push * 0.055 + (along - (before.left + before.right) / 2) * 0.02
        body.slosh.x = max(-1, min(1, body.slosh.x))
        func near(_ spring: inout Spring, _ aim: CGFloat, _ most: CGFloat) {
            guard abs(spring.x - aim) > most else { return }
            spring.x = aim + (spring.x > aim ? most : -most)
        }
        near(&body.left, aim.rect.minX, 5)
        near(&body.right, aim.rect.maxX, 5)
        // The number stays inside.
        near(&body.lensLeft, aim.reach - Glass.lensWidth / 2, body.lensLeft.x < aim.reach - Glass.lensWidth / 2 ? 18 : 5)
        near(&body.lensRight, aim.reach + Glass.lensWidth / 2, body.lensRight.x > aim.reach + Glass.lensWidth / 2 ? 18 : 5)
        if !aim.hasLens, body.lens.x < 0.02 { (body.lensLeft, body.lensRight) = (Spring(x: aim.reach - 23), Spring(x: aim.reach + 23)) }

        let count = aim.inks.count, blend = Float(1 - exp(-dt / 0.09))
        if body.inks.count != count { body.inks = (0..<count).map { body.inks[min($0, body.inks.count - 1)] } }
        var paints = true
        for i in 0..<count {
            let way = aim.inks[i] - body.inks[i]
            if (way * way).sum() < 0.00002 { body.inks[i] = aim.inks[i] } else { body.inks[i] += way * blend; paints = false }
        }
        return paints && fast < 1.5 && !grows && abs(body.speed.reach) < 1.5 && max(body.pull.left, body.pull.right) < 0.4
            && body.left.rests(at: aim.rect.minX, 0.08, 3) && body.right.rests(at: aim.rect.maxX, 0.08, 3)
            && body.press.rests(at: isTouched ? 1 : 0, 0.02, 0.4) && body.flat.rests(at: 0, 0.06, 1.5) && body.sway.rests(at: sun, 0.02, 0.2)
            && body.slosh.rests(at: 0, 0.025, 0.4) && body.lens.rests(at: aim.hasLens ? 1 : 0, 0.02, 0.4)
            && (!aim.hasLens || body.lensLeft.rests(at: aim.reach - Glass.lensWidth / 2, 0.1, 3) && body.lensRight.rests(at: aim.reach + Glass.lensWidth / 2, 0.1, 3))
    }

    /// A drop that nothing moves.
    static func still(_ aim: Foot.Liquid, width: CGFloat) -> LiquidDrop { drop(Body(aim), finger: 0, width: width) }

    private static func drop(_ body: Body, finger: CGFloat, width: CGFloat) -> LiquidDrop {
        let aim = body.aim, middle = aim.rect.midY, press = body.press.x
        // What comes or goes swells out of a thread or runs dry.
        let dry = 1 - aim.grow, inset = dry * min(40, aim.rect.width * 0.3)
        let left = max(min(0, aim.rect.minX), body.left.x - 2.5 * press) + inset, right = min(max(width, aim.rect.maxX), body.right.x + 2.5 * press) - inset
        // Words need nearly all of the height.
        let isWide = aim.rect.width > 100, flat = max(0, body.flat.x) * (isWide ? 0.4 : 1)
        let high = max(0.6, min(15, aim.rect.height / 2) * (1 - dry * dry * (isWide ? 0.4 : 1)) - flat)
        var new = LiquidDrop()
        let energy = min(1, max(body.pull.left, body.pull.right) / 16 + abs(press) + abs(body.sway.x) * 0.5)
        new.box = SIMD4(Float(left), Float(max(left + 1, right)), Float(middle), Float(high))
        new.state = SIMD4(Float(body.pull.left + 9 * max(0, press)), Float(aim.opacity * min(1, aim.grow * (isWide ? 1.4 : 3))), Float(body.inks.count), Float(energy))
        new.level = SIMD4(Float(aim.reach), aim.hasLiquid ? 1 : 0, aim.hasSurface || aim.hasLens ? 1 : 0, Float(body.slosh.x))
        new.light = SIMD4(Float(body.sway.x), Float(press), Float(finger), aim.isOnTop ? 1 : 0)
        new.more.x = Float(body.pull.right + 9 * max(0, press))
        let grown = max(0, body.lens.x)
        if grown > 0.01 {
            let half = (body.lensRight.x - body.lensLeft.x) / 2 * grown, x = (body.lensLeft.x + body.lensRight.x) / 2
            // Drawn out it gets flatter.
            let stretch = max(0, body.lensRight.x - body.lensLeft.x - Glass.lensWidth)
            new.lens = SIMD4(Float(max(left, x - half)), Float(min(right, x + half)), Float(max(1, min(high, 15 * min(1, grown) - stretch * 0.16))), Float(grown))
        }
        withUnsafeMutableBytes(of: &new.inks) {
            let inks = $0.bindMemory(to: SIMD4<Float>.self)
            for (i, ink) in body.inks.enumerated() { inks[i] = ink }
        }
        return new
    }

    private func draw() {
        let drops = feet.compactMap { bodies[ObjectIdentifier($0)] }.sorted { $0.aim.rect.minX < $1.aim.rect.minX }.map { Self.drop($0, finger: lastFinger, width: view.bounds.width) }, turn = turn
        guard let renderer = Self.renderer else { return stop() }
        let isDrawing = renderer.draw(drops, points: view.bounds.size, clear: Theme.isClear) { [weak self] picture in
            guard let self, self.turn == turn else { return }
            self.pending -= 1
            withoutAnimation {
                self.layer.frame = self.view.bounds
                self.layer.contents = picture
                guard !self.isFlowing else { return }
                self.isFlowing = true
                self.layer.isHidden = false
                self.feet.forEach { $0.isFlowing = true }
            }
        }
        if isDrawing { pending += 1; Self.drawn += 1 } else if isFlowing { settle() }
    }
}

/// Tells where a finger lies and leaves the touch to the views.
final class FingerWatch: NSGestureRecognizer {
    private let onFinger: (CGFloat?) -> Void

    init(onFinger: @escaping (CGFloat?) -> Void) {
        self.onFinger = onFinger
        super.init(target: nil, action: nil)
        allowedTouchTypes = .direct
    }

    @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }

    private func look(_ event: NSEvent) {
        guard let view else { return }
        onFinger(event.touches(matching: .touching, in: view).first?.location(in: view).x)
    }

    override func touchesBegan(with event: NSEvent) { look(event) }
    override func touchesMoved(with event: NSEvent) { look(event) }
    override func touchesEnded(with event: NSEvent) { finish(event) }
    override func touchesCancelled(with event: NSEvent) { finish(event) }

    private func finish(_ event: NSEvent) {
        look(event)
        if view.map({ event.touches(matching: .touching, in: $0).isEmpty }) ?? true { state = .failed }
    }

    override func reset() {
        super.reset()
        onFinger(nil)
    }

    override func canPrevent(_ other: NSGestureRecognizer) -> Bool { false }
    override func canBePrevented(by other: NSGestureRecognizer) -> Bool { false }
}
