import AppKit
import QuartzCore
import Shared

/// The four noise modes in one row. The chosen one is wide and carries its name; its coloured ground runs to
/// wherever the finger is, and only lifting the finger chooses.
final class ModeSwitch: NSView, FingerFollower, Themed {
    var onTouch: (() -> Void)?
    /// The finger passed on to another mode.
    var onTick: (() -> Void)?
    var onChoose: ((BudsState.Mode) -> Void)?

    private static let modes = BudsState.Mode.allCases
    private(set) var mode: BudsState.Mode?
    /// Under the finger, not chosen yet.
    private var aimed: BudsState.Mode?
    /// Set while the view around it changes its width, so that the ground glides along.
    var glides = false
    private var touchID: (any NSObjectProtocol)?

    private let ground = CAGradientLayer(), light = Foot(.element), pane = Foot(.pane)
    private var icons: [CALayer] = [], names: [CATextLayer] = [], nameWidths: [CGFloat] = []
    private let hint = Label(13, .medium, NSColor(white: 1, alpha: 0.6))

    init() {
        super.init(frame: NSRect(x: 0, y: 0, width: 360, height: 30))
        allowedTouchTypes = .direct
        wantsLayer = true
        layer?.roundCorners(10)
        layer?.masksToBounds = true
        ground.startPoint = CGPoint(x: 0, y: 0.5)
        ground.endPoint = CGPoint(x: 1, y: 0.5)
        ground.roundCorners(10)
        ground.opacity = 0
        layer?.addSublayer(pane)
        ground.addSublayer(light)
        light.isFull = true
        light.isOnTop = true
        pane.color = CGColor(gray: 0.45, alpha: 1)
        light.color = Look.rgb(0x4B9BFF).cgColor
        light.end = Look.rgb(0x7A6BFF).cgColor
        layer?.addSublayer(ground)
        for mode in Self.modes {
            let icon = CALayer(), name = CATextLayer()
            name.string = mode.title
            name.fontSize = 14
            name.contentsScale = 2
            name.foregroundColor = .white
            name.opacity = 0
            icons.append(icon)
            names.append(name)
            layer?.addSublayer(icon)
            layer?.addSublayer(name)
        }
        hint.stringValue = "Bud einsetzen, um den Modus zu ändern"
        hint.alignment = .center
        addSubview(hint)
        themeChanged()
        setAccessibilityElement(true)
        setAccessibilityRole(.radioGroup)
        setAccessibilityLabel("Geräuschmodus")
    }

    @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }

    func show(_ new: BudsState.Mode?, animated: Bool) {
        guard new != mode else { return }
        mode = new
        if new == nil { letGo(choose: false) }
        setAccessibilityValue(new?.title ?? "nicht verfügbar")
        if touchID == nil { place(animated: animated) }
    }

    func themeChanged() {
        let font = Look.font(14, .semibold)
        nameWidths = Self.modes.map { ($0.title as NSString).size(withAttributes: [.font: font]).width.rounded(.up) + 2 }
        withoutAnimation {
            layer?.cornerRadius = Look.radius(10)
            ground.cornerRadius = Look.radius(10)
            layer?.backgroundColor = Look.fill(.pill).cgColor
            ground.colors = BudFace.choice
            ground.mask = nil
            layer?.masksToBounds = !Theme.isLight
            [light, pane].forEach { $0.arrange() }
            light.isHidden = !Theme.isVivid
            if Theme.isVivid { ground.colors = nil }
            if Theme.isDots {
                // Like every key that is switched on.
                let on = Look.fill(.pillPressed).cgColor
                ground.colors = [on, on]
                ground.cornerRadius = 10
            }
            if Theme.isLine {
                ground.colors = [Look.blue.cgColor, Look.blue.cgColor]
                let line = CALayer()
                line.backgroundColor = .white
                line.frame = CGRect(x: 0, y: 0.5, width: 1020, height: 2)
                ground.mask = line
            }
            for (i, mode) in Self.modes.enumerated() {
                let image = whiteSymbol(mode.symbol, size: 15, weight: .semibold)
                icons[i].contents = image
                icons[i].bounds = CGRect(x: 0, y: 0, width: CGFloat(image?.width ?? 0) / 2, height: CGFloat(image?.height ?? 0) / 2)
                names[i].font = font
                names[i].fontSize = font.pointSize
            }
        }
        place(animated: false)
    }

    override func layout() {
        super.layout()
        pane.place(bounds)
        hint.frame = NSRect(x: 8, y: 7, width: max(0, bounds.width - 16), height: 16)
        place(animated: glides)
    }

    /// The places of all four, with `wide` as the one with its name.
    private func places(_ wide: BudsState.Mode?) -> [CGRect] {
        let count = CGFloat(Self.modes.count)
        let small = wide == nil ? bounds.width / count : max(30, min(62, (bounds.width - (Theme.isDots ? 172 : 142)) / (count - 1)))
        var x: CGFloat = 0
        return Self.modes.map { mode in
            let width = mode == wide ? bounds.width - small * (count - 1) : small
            defer { x += width }
            return CGRect(x: x, y: 0, width: width, height: bounds.height)
        }
    }

    private func place(animated: Bool) {
        let shown = aimed ?? mode, places = places(shown)
        let moves = animated && window != nil && !Motion.isReduced
        let pace = Motion.Pace.spring(stiffness: 260, damping: 22)
        func set(_ layer: CALayer, _ path: String, _ value: CGFloat) {
            if moves { Motion.glide(layer, path, to: value, pace) } else { withoutAnimation { layer.setValue(value, forKeyPath: path) } }
        }
        func fade(_ layer: CALayer, _ value: CGFloat, delay: TimeInterval = 0) {
            guard CGFloat(layer.opacity) != value else { return }
            if animated, window != nil { Motion.glide(layer, "opacity", to: value, .ease(value > 0 ? 0.18 : 0.1), delay: delay) }
            else { withoutAnimation { layer.opacity = Float(value) } }
        }
        hint.isHidden = mode != nil
        for (i, mode) in Self.modes.enumerated() {
            let rect = places[i], icon = icons[i], name = names[i], isWide = mode == shown
            let width = icon.bounds.width + 6 + nameWidths[i]
            let iconX = isWide ? rect.midX - width / 2 + icon.bounds.width / 2 : rect.midX
            withoutAnimation {
                icon.position.y = rect.midY + Look.raise
                name.bounds = CGRect(x: 0, y: 0, width: nameWidths[i], height: 18)
                name.position.y = rect.midY + Look.raise
            }
            set(icon, "position.x", iconX)
            set(name, "position.x", iconX + icon.bounds.width / 2 + 6 + nameWidths[i] / 2)
            fade(name, isWide ? 1 : 0, delay: isWide ? 0.06 : 0)
            fade(icon, self.mode == nil ? 0 : isWide ? 1 : 0.62)
            guard isWide else { continue }
            withoutAnimation { ground.position.y = rect.midY; ground.bounds.size.height = rect.height }
            // A ground that was not there does not run in from somewhere.
            if ground.opacity == 0 { withoutAnimation { ground.position.x = rect.midX; ground.bounds.size.width = rect.width } }
            if Theme.isVivid {
                let more = ground.bounds.width - rect.width
                light.place(CGRect(origin: .zero, size: rect.size))
                if moves { light.come(by: more, pace) }
            }
            set(ground, "position.x", rect.midX)
            set(ground, "bounds.size.width", rect.width)
        }
        fade(ground, shown == nil ? 0 : 1)
    }

    // MARK: The finger

    override func hitTest(_ point: NSPoint) -> NSView? { super.hitTest(point) == nil ? nil : self }

    override func viewWillMove(toWindow newWindow: NSWindow?) {
        super.viewWillMove(toWindow: newWindow)
        letGo(choose: false)
    }

    override func touchesBegan(with event: NSEvent) {
        if event.hasLost(touchID, in: self) { letGo(choose: false) }
        guard mode != nil, touchID == nil, let touch = event.touches(matching: .began, in: self).first else { return }
        touchID = touch.identity
        onTouch?()
        aim(at: touch.location(in: self).x)
    }

    override func touchesMoved(with event: NSEvent) {
        guard let touch = event.touches(matching: .moved, in: self).first(where: { $0.identity.isEqual(touchID) }) else { return }
        if aim(at: touch.location(in: self).x) { onTick?() }
    }

    override func touchesEnded(with event: NSEvent) {
        guard event.touches(matching: .ended, in: self).contains(where: { $0.identity.isEqual(touchID) }) else { return }
        letGo(choose: true)
    }

    override func touchesCancelled(with event: NSEvent) { letGo(choose: false) }
    func dropTouch() { letGo(choose: false) }
    var isHeld: Bool { touchID != nil }

    @discardableResult func aim(at x: CGFloat) -> Bool {
        let places = places(aimed ?? mode)
        let new = Self.modes[places.firstIndex { x < $0.maxX } ?? places.count - 1]
        guard new != aimed ?? mode else { return false }
        aimed = new
        place(animated: true)
        return true
    }

    func letGo(choose: Bool) {
        guard touchID != nil || aimed != nil else { return }
        touchID = nil
        let new = aimed
        aimed = nil
        if choose, let new, new != mode, mode != nil { onChoose?(new) }
        place(animated: true)
    }
}
