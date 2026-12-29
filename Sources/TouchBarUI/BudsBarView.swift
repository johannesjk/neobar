import AppKit
import QuartzCore
import Shared

/// The buds in full: the character, the batteries, the noise modes and the way to Muschel's own window.
/// It unfolds out of its key and goes back into it. At rest nothing moves.
final class BudsBarView: NSView, Themed {
    var onTouch: (() -> Void)?
    var onTick: (() -> Void)?
    var onMode: ((BudsState.Mode) -> Void)?
    var onPanel: (() -> Void)?
    private(set) var isOpen = false
    var isHeld: Bool { modes.isHeld }

    /// The key's colours, seen while folded.
    private let skin = CAGradientLayer()
    private let face = CALayer()
    /// Around the face as long as the view looks like its key.
    private let ring = CALayer()
    private let left = BudMeter(name: "L", label: "Linker Bud"), right = BudMeter(name: "R", label: "Rechter Bud")
    private let box = BudMeter(name: nil, label: "Case")
    private let modes = ModeSwitch()
    private let panel = PillButton(symbol: "slider.vertical.3", label: "Muschel-Fenster")

    private var state: BudsState?
    /// What Muschel said last. It counts again if a choice is not taken over.
    private var reported: BudsState?
    private var guess: Timer?
    /// The parts keep their open places while the view folds over them.
    private var openWidth: CGFloat = 656

    private static let gap: CGFloat = 8
    private static var small: CATransform3D { CATransform3DMakeScale(BudFace.scaleInRing, BudFace.scaleInRing, 1) }
    private var keyScale: CATransform3D { state?.least == nil ? CATransform3DIdentity : Self.small }

    /// Going back it must not swing past its small key: the face would leave its place and jump back.
    static func pace(opens: Bool) -> Motion.Pace {
        opens ? VideoBarView.pace(opens: true) : .spring(stiffness: 230, damping: 30.4)
    }
    /// When the way back has come to rest and the key takes over.
    static let restTime: TimeInterval = 0.58
    private static let faceWidth: CGFloat = 38
    /// The glass of the key, and open that of the batteries.
    private let pane = Foot(.pane)
    private var paneWidth: CGFloat { isOpen ? max(0, modes.frame.minX - Self.gap) : bounds.width }

    init() {
        super.init(frame: NSRect(x: 0, y: 0, width: 656, height: 30))
        wantsLayer = true
        layer?.roundCorners(10)
        layer?.masksToBounds = true
        skin.colors = BudFace.colors
        skin.startPoint = CGPoint(x: 0, y: 0.5)
        skin.endPoint = CGPoint(x: 1, y: 0.5)
        skin.anchorPoint = .zero
        layer?.addSublayer(skin)
        layer?.cornerRadius = Look.radius(10)
        pane.color = BudFace.tint.cgColor
        layer?.addSublayer(pane)
        parts.forEach { addSubview($0); $0.alphaValue = 0 }
        // Over everything, it travels between the key and its place.
        for picture in [ring, face] {
            picture.bounds = CGRect(x: 0, y: 0, width: 30, height: 30)
            picture.contentsScale = 2
            picture.zPosition = 1
            layer?.addSublayer(picture)
        }
        face.transform = Self.small
        modes.onTouch = { [weak self] in self?.onTouch?() }
        modes.onTick = { [weak self] in self?.onTick?() }
        modes.onChoose = { [weak self] in self?.choose($0) }
        panel.onTouch = { [weak self] in self?.onTouch?() }
        panel.onPress = { [weak self] in self?.onPanel?() }
    }

    @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }

    private var parts: [NSView] { [left, right, box, modes, panel] }

    func show(_ new: BudsState) {
        guard new != reported else { return }
        reported = new
        guess?.invalidate()
        guess = nil
        apply(new)
    }

    /// Shows the choice at once. Muschel confirms or refuses it.
    private func choose(_ mode: BudsState.Mode) {
        guard var next = state else { return }
        next.mode = mode
        apply(next)
        onMode?(mode)
        guess?.invalidate()
        let timer = Timer(timeInterval: 2.5, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.guess = nil
                if let said = self.reported { self.apply(said) }
            }
        }
        timer.tolerance = 0.5
        RunLoop.main.add(timer, forMode: .common)
        guess = timer
    }

    func themeChanged() {
        clip()
        withoutAnimation {
            skin.colors = BudFace.colors
            pane.color = BudFace.tint.cgColor
            pane.arrange()
            layer?.cornerRadius = Look.radius(10)
            if !isOpen { face.transform = keyScale }
        }
        drawFace()
    }

    private func drawFace() {
        withoutAnimation {
            face.contents = state.flatMap { BudFace.draw($0.mode, level: nil) }
            ring.contents = state.flatMap { state in state.least.flatMap { BudFace.draw(state.mode, level: $0.level, onlyRing: true) } }
        }
    }

    private func apply(_ new: BudsState) {
        let old = state, animated = window != nil && isOpen
        guard new != old else { return }
        state = new
        let frames = parts.map(\.frame), hadBox = box.alphaValue
        left.show(new.left, isAside: new.isLeftInCase, animated: animated)
        right.show(new.right, isAside: new.isRightInCase, animated: animated)
        box.show(new.box, isAside: false, animated: animated)
        modes.show(new.mode, animated: animated)
        drawFace()
        if !isOpen { withoutAnimation { face.transform = keyScale } }
        if animated, new.mode != old?.mode, !Motion.isReduced { Motion.squeeze(face, to: 0.78) }
        if (new.box == nil) != (old?.box == nil) {
            needsLayout = true
            layoutSubtreeIfNeeded()
            guard animated, !Motion.isReduced else { return }
            // The case comes or goes, the switch makes room.
            let alpha = box.alphaValue
            withoutAnimation { box.alphaValue = hadBox }
            Motion.fade(box, to: alpha, 0.2)
            for (view, frame) in zip(parts, frames) where view.frame != frame { Motion.slide(view, from: frame, .spring(stiffness: 220, damping: 22)) }
        }
    }

    // MARK: Places

    override func hitTest(_ point: NSPoint) -> NSView? {
        guard isOpen, let hit = super.hitTest(point) else { return nil }
        return parts.contains { $0.alphaValue == 0 && hit.isDescendant(of: $0) } ? self : hit
    }

    private func fits(_ view: NSView) -> Bool {
        if view === panel { return openWidth >= 560 }
        if view === box { return openWidth >= 560 && state?.box != nil }
        return true
    }

    /// The glow of the light theme reaches beyond the view, but only at rest: while it folds, its parts stick out.
    private func clip() {
        withoutAnimation { layer?.masksToBounds = !(Theme.isLight && isOpen) }
    }

    /// Takes the new frame as one piece. Open already, it only makes room.
    func fold(open: Bool, to new: NSRect, animated: Bool, pace: Motion.Pace? = nil) {
        let stays = open && isOpen, old = frame, oldFace = face.position.x, oldSkin = skin.bounds.width, oldPane = paneWidth
        let alphas = parts.map(\.alphaValue), frames = parts.map(\.frame)
        if !open { dropTouches() }
        isOpen = open
        modes.glides = stays && animated
        defer { modes.glides = false }
        withoutAnimation {
            frame = new
            needsLayout = true
            layoutSubtreeIfNeeded()
        }
        guard animated, window != nil else {
            withoutAnimation {
                skin.opacity = open ? 0 : 1
                ring.opacity = open ? 0 : 1
                face.transform = open ? CATransform3DIdentity : keyScale
            }
            clip()
            return
        }
        if !stays {
            withoutAnimation { layer?.masksToBounds = true }
            CATransaction.begin()
            CATransaction.setCompletionBlock { [weak self] in MainActor.assumeIsolated { self?.clip() } }
            defer { CATransaction.commit() }
            Motion.glide(skin, "opacity", to: open ? 0 : 1, .ease(open ? 0.28 : 0.24), delay: open ? 0.04 : 0.06)
            Motion.glide(ring, "opacity", to: open ? 0 : 1, .ease(open ? 0.12 : 0.2), delay: open ? 0 : 0.16)
            // One and the same face all the way, it only changes its size.
            Motion.glide(face, "transform.scale", to: open ? 1 : keyScale.m11, .ease(0.26), delay: open ? 0 : 0.1)
        }
        for (i, (view, alpha)) in zip(parts, alphas).enumerated() where view.alphaValue != alpha {
            let to = view.alphaValue
            withoutAnimation { view.alphaValue = alpha }
            Motion.fade(view, to: to, to > alpha ? 0.2 : 0.09, delay: to > alpha ? 0.05 + 0.035 * Double(i) : 0)
        }
        guard !Motion.isReduced else { return }
        let pace = pace ?? Self.pace(opens: open)
        Motion.slide(self, from: old, pace)
        pane.come(by: oldPane - paneWidth, pace)
        Motion.follow(skin, "bounds.size.width", by: oldSkin - skin.bounds.width, pace)
        for picture in [face, ring] { Motion.follow(picture, "position.x", by: oldFace - face.position.x, pace) }
        if stays {
            for (view, frame) in zip(parts, frames) where view.frame != frame { Motion.slide(view, from: frame, pace) }
        } else if open {
            for (i, view) in parts.enumerated() where view.alphaValue > 0 {
                view.layer.map { Motion.grow($0, from: 0.8, .spring(stiffness: 260, damping: 19), delay: 0.05 + 0.035 * Double(i)) }
            }
        }
    }

    override func layout() {
        super.layout()
        if isOpen { openWidth = bounds.width }
        let height = bounds.height
        withoutAnimation {
            skin.frame = bounds
            // On the key it sits in the middle.
            face.position = CGPoint(x: isOpen ? 17 : bounds.midX, y: height / 2)
            ring.position = face.position
        }
        var x = Self.faceWidth
        for meter in [left, right, box] {
            meter.frame = NSRect(x: x, y: 0, width: BudMeter.width, height: height)
            if fits(meter) { x += BudMeter.width }
        }
        x += Self.gap / 2
        let right = openWidth - (fits(panel) ? 44 + Self.gap : 0)
        panel.frame = NSRect(x: openWidth - 44, y: 0, width: 44, height: height)
        modes.frame = NSRect(x: x, y: 0, width: max(0, right - x), height: height)
        pane.place(CGRect(x: 0, y: 0, width: paneWidth, height: height))
        withoutAnimation {
            for view in parts {
                let alpha: CGFloat = isOpen && fits(view) ? 1 : 0
                if view.alphaValue != alpha { view.alphaValue = alpha }
            }
        }
    }
}

/// One battery: a ring with a letter in it, the case's picture or a flash while it charges, and the percentage.
final class BudMeter: NSView, Themed {
    static let width: CGFloat = 76
    private let track = CAShapeLayer(), ring = CAShapeLayer(), symbol = CALayer()
    private let letter = Label(11, .bold), percent = Label(14, .semibold, digits: true)
    private let name: String?
    private var shown: BudsState.Battery?

    init(name: String?, label: String) {
        self.name = name
        super.init(frame: NSRect(x: 0, y: 0, width: Self.width, height: 30))
        wantsLayer = true
        for shape in [track, ring] {
            shape.fillColor = nil
            shape.lineWidth = 2.6
            shape.lineCap = .round
            shape.frame = CGRect(x: 2, y: 3, width: 24, height: 24)
            shape.contentsScale = 2
            layer?.addSublayer(shape)
        }
        track.strokeColor = CGColor(gray: 1, alpha: 0.2)
        ring.strokeEnd = 0
        symbol.contentsGravity = .center
        symbol.contentsScale = 2
        symbol.frame = CGRect(x: 2, y: 3, width: 24, height: 24)
        layer?.addSublayer(symbol)
        letter.stringValue = name ?? ""
        letter.alignment = .center
        letter.frame = NSRect(x: 4, y: 8, width: 20, height: 14)
        percent.frame = NSRect(x: 28, y: 6, width: Self.width - 28, height: 18)
        [letter, percent].forEach(addSubview)
        setAccessibilityElement(true)
        setAccessibilityRole(.staticText)
        setAccessibilityLabel(label)
        draw()
    }

    @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }

    /// `isAside`: the bud lies in its case.
    func show(_ new: BudsState.Battery?, isAside: Bool, animated: Bool) {
        withoutAnimation {
            for layer in [track, ring, symbol] { layer.opacity = isAside ? 0.55 : 1 }
            for label in [letter, percent] { label.alphaValue = isAside ? 0.55 : 1 }
        }
        guard new != shown else { return }
        shown = new
        let part = CGFloat(new?.level ?? 0) / 100
        if animated, !Motion.isReduced { Motion.glide(ring, "strokeEnd", to: part, .spring(stiffness: 120, damping: 18)) }
        else { withoutAnimation { ring.strokeEnd = part } }
        draw()
    }

    func themeChanged() { draw() }

    private func draw() {
        let isLow = shown.map { $0.level <= 20 && !$0.isCharging } ?? false
        // From the top, clockwise. Of lamps it is as high as every sign.
        let radius: CGFloat = Theme.isDots ? 12.2 : 10.4, circle = CGMutablePath()
        circle.addArc(center: CGPoint(x: 12, y: 12), radius: radius, startAngle: .pi / 2, endAngle: -1.5 * .pi, clockwise: true)
        withoutAnimation {
            for shape in [track, ring] {
                shape.path = circle
                shape.lineDashPattern = Theme.isDots ? [0.001, NSNumber(value: Double(radius) * 2 * .pi / 26 - 0.001)] : nil
                shape.lineWidth = Theme.isDots ? 2.3 : 2.6
            }
            ring.strokeColor = Theme.isDots ? isLow ? Look.signal.cgColor : .white : isLow ? CGColor(srgbRed: 1, green: 0.35, blue: 0.30, alpha: 1) : CGColor(srgbRed: 0.30, green: 0.85, blue: 0.48, alpha: 1)
            // A round cap would leave a dot.
            ring.isHidden = shown == nil || shown?.level == 0
            let picture = shown?.isCharging == true ? "bolt.fill" : name == nil ? "earbuds.case.fill" : nil
            symbol.contents = picture.flatMap { whiteSymbol($0, size: 10, weight: .bold) }
            letter.isHidden = picture != nil
        }
        percent.stringValue = shown.map { "\($0.level) %" } ?? "–"
        setAccessibilityValue(shown.map { "\($0.level) Prozent\($0.isCharging ? ", lädt" : "")" } ?? "unbekannt")
    }
}
