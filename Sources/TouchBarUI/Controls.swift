import AppKit
import Shared

extension NSColor {
    static let pill = NSColor(white: 0.20, alpha: 1)
    static let infoOnly = NSColor(white: 0.09, alpha: 1)
    static let pillStrong = NSColor(white: 0.31, alpha: 1)
    static let pillPressed = NSColor(white: 0.48, alpha: 1)
    static let stopFill = NSColor(srgbRed: 0.30, green: 0.07, blue: 0.07, alpha: 1)
    static let stopEdge = NSColor(srgbRed: 0.95, green: 0.33, blue: 0.30, alpha: 1)
    static let claudeWarm = NSColor(srgbRed: 0.83, green: 0.44, blue: 0.31, alpha: 1)
}

extension CALayer {
    func roundCorners(_ radius: CGFloat) {
        cornerRadius = radius
        cornerCurve = .continuous
    }
}

/// A white SF Symbol as a bitmap. Template images came out grey when rendered inside a borderless button.
@MainActor func whiteSymbol(_ name: String, size: CGFloat, weight: NSFont.Weight = .medium) -> CGImage? {
    symbolBitmap(name, size: size, weight: weight, colors: [.white])
}

@MainActor func symbolBitmap(_ name: String, size: CGFloat, weight: NSFont.Weight, colors: [NSColor]) -> CGImage? {
    // Drawing a symbol is the most expensive part of building a chip, and there are only a few of them.
    let key = "\(Theme.isDots) \(name) \(size) \(weight.rawValue) \(colors.map(\.description))"
    if let known = SymbolCache.images[key] { return known }
    let image = drawSymbol(name, size: size, weight: weight, colors: colors)
    SymbolCache.images[key] = image
    return image
}

@MainActor private enum SymbolCache { static var images: [String: CGImage] = [:] }

private func drawSymbol(_ name: String, size: CGFloat, weight: NSFont.Weight, colors: [NSColor]) -> CGImage? {
    if Theme.isDots, let map = Dots.map(name), let color = colors.last {
        return Dots.image(map, color: color.cgColor, pitch: size < 12 ? 2 : Dots.pitch)
    }
    let config = NSImage.SymbolConfiguration(pointSize: size, weight: weight)
        .applying(.init(paletteColors: colors))
    return NSImage(systemSymbolName: name, accessibilityDescription: nil)?
        .withSymbolConfiguration(config)?
        .cgImage(forProposedRect: nil, context: nil,
                 hints: [.ctm: NSAffineTransform(transform: AffineTransform(scale: 2))])
}

/// Shows one white symbol in the middle.
final class SymbolLayer: CALayer {
    init(_ image: CGImage?) {
        super.init()
        contentsGravity = .center
        contentsScale = 2
        contents = image
    }
    override init(layer: Any) { super.init(layer: layer) }
    @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }
}

/// Reports the moment a finger lands, once per touch. It never recognises anything, so it
/// does not compete with the button's own tracking or with other recognizers.
extension NSEvent {
    /// True when a finger is noted that is no longer there: macOS does not report the end of a touch
    /// whose bar was taken away. Without this check the key would wait for it forever.
    func hasLost(_ id: (any NSObjectProtocol)?, in view: NSView) -> Bool {
        guard let id else { return false }
        return !touches(matching: .touching, in: view).contains { $0.identity.isEqual(id) }
    }
}

/// A view that follows a finger by itself.
protocol FingerFollower: NSView {
    /// Forgets the finger without doing anything, as if it had been cancelled.
    func dropTouch()
}

extension NSView {
    /// For a bar that leaves the display: macOS may never report how its touches ended.
    func dropTouches() {
        (self as? FingerFollower)?.dropTouch()
        subviews.forEach { $0.dropTouches() }
    }
}

final class TouchSensor: NSGestureRecognizer {
    private let onLand: () -> Void
    private var touching = false

    init(onLand: @escaping () -> Void) {
        self.onLand = onLand
        super.init(target: nil, action: nil)
        allowedTouchTypes = .direct
    }

    @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }

    override func touchesBegan(with event: NSEvent) {
        guard !touching else { return } // a second finger on the same button
        touching = true
        onLand()
    }

    override func touchesEnded(with event: NSEvent) { finish() }
    override func touchesCancelled(with event: NSEvent) { finish() }

    override func reset() {
        super.reset()
        touching = false
    }

    private func finish() {
        touching = false
        state = .failed
    }

    override func canPrevent(_ other: NSGestureRecognizer) -> Bool { false }
    override func canBePrevented(by other: NSGestureRecognizer) -> Bool { false }
}

/// Flat rounded button. Its size never depends on its content, so a new title
/// redraws only this button and moves nothing.
final class PillButton: NSButton, FingerFollower, Themed, Footed {
    /// Belongs to what is shown inside, which also places it.
    weak var foot: Foot? { didSet { placePane() } }
    /// The glass of a button that stands for itself.
    let pane = Foot(.pane)
    /// Lies in the glass of something larger.
    var isBare = false { didSet { placePane() } }
    var tint = NSColor(white: 0.5, alpha: 1) { didSet { pane.color = tint.cgColor } }
    var fillColor: NSColor { didSet { if fillColor != oldValue { updateColor() } } }
    private let symbol = SymbolLayer(nil)
    private let label = NSTextField(labelWithString: "")
    /// What the symbol was made of, for another theme.
    private var sign: (name: String, size: CGFloat, tint: NSColor)?
    private var fontSize: CGFloat = 16
    var onPress: (() -> Void)?
    /// A finger landed on the button while it was enabled.
    var onTouch: (() -> Void)?

    init(color: NSColor) {
        fillColor = color
        super.init(frame: .zero)
        title = ""
        isBordered = false
        setButtonType(.momentaryChange)
        wantsLayer = true
        layer?.roundCorners(Theme.isGlass ? 15 : 9)
        pane.color = tint.cgColor
        layer?.addSublayer(pane)
        layer?.addSublayer(symbol)
        label.font = Look.font(fontSize, .medium)
        label.textColor = .white
        label.alignment = .center
        label.lineBreakMode = .byTruncatingTail
        addSubview(label)
        allowedTouchTypes = .direct
        updateColor()
    }

    convenience init(symbol: String, label: String, color: NSColor = .pill) {
        self.init(color: color)
        setSymbol(symbol, label: label)
    }

    @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }

    override var intrinsicContentSize: NSSize { NSSize(width: NSView.noIntrinsicMetric, height: 30) }
    override var alignmentRectInsets: NSEdgeInsets { NSEdgeInsetsZero }
    override var isHighlighted: Bool { didSet { updateColor() } }

    // MARK: Touches, taken directly: the button's own tracking missed taps on chips.

    private var touchID: (any NSObjectProtocol)?

    override func touchesBegan(with event: NSEvent) {
        if event.hasLost(touchID, in: self) { letGoTouch() }
        guard isEnabled, touchID == nil, let touch = event.touches(matching: .began, in: self).first else { return }
        touchID = touch.identity
        isHighlighted = true
        onTouch?()
    }

    override func touchesMoved(with event: NSEvent) {
        guard let touch = event.touches(matching: .moved, in: self).first(where: { $0.identity.isEqual(touchID) }) else { return }
        let inside = isInside(touch)
        if inside != isHighlighted { isHighlighted = inside }
    }

    override func touchesEnded(with event: NSEvent) {
        guard let touch = event.touches(matching: .ended, in: self).first(where: { $0.identity.isEqual(touchID) }) else { return }
        touchID = nil
        isHighlighted = false
        if isEnabled, isInside(touch) { onPress?() }
    }

    override func touchesCancelled(with event: NSEvent) { letGoTouch() }

    override func viewWillMove(toWindow newWindow: NSWindow?) {
        super.viewWillMove(toWindow: newWindow)
        if touchID != nil { letGoTouch() }
    }

    func dropTouch() { letGoTouch() }

    private func letGoTouch() {
        touchID = nil
        isHighlighted = false
    }

    private func isInside(_ touch: NSTouch) -> Bool { bounds.insetBy(dx: -10, dy: -30).contains(touch.location(in: self)) }

    override func accessibilityPerformPress() -> Bool {
        guard isEnabled, let onPress else { return false }
        onPress()
        return true
    }

    /// The label must not swallow touches.
    override func hitTest(_ point: NSPoint) -> NSView? { super.hitTest(point) == nil ? nil : self }

    private func placePane() {
        pane.place(bounds.insetBy(dx: paneGap, dy: 0))
        withoutAnimation { pane.isHidden = pane.isHidden || isBare || foot != nil || fillColor == .clear && paneGap == 0 }
    }
    /// Buttons that touch each other leave some room between their glass.
    var paneGap: CGFloat = 0 { didSet { placePane() } }

    // The view is flipped: up is less.
    override func layout() {
        super.layout()
        placePane()
        let height = label.intrinsicContentSize.height
        let y = ((bounds.height - height) / 2).rounded() - Look.raise
        guard symbol.contents != nil, !label.stringValue.isEmpty else {
            withoutAnimation { symbol.frame = bounds.offsetBy(dx: 0, dy: -Look.raise) }
            label.frame = NSRect(x: Self.padding, y: y, width: max(0, bounds.width - 2 * Self.padding), height: height)
            return
        }
        withoutAnimation {
            symbol.frame = NSRect(x: Self.padding, y: -Look.raise, width: Self.iconWidth, height: bounds.height)
        }
        let x = Self.padding + Self.iconWidth
        label.frame = NSRect(x: x, y: y, width: max(0, bounds.width - x - Self.padding), height: height)
    }

    private static let padding: CGFloat = 4
    private static let iconWidth: CGFloat = 22

    /// Width that shows `title` in full.
    static func width(title: String, fontSize: CGFloat, icon: Bool) -> CGFloat {
        let font = Look.font(fontSize, .medium)
        let text = (title as NSString).size(withAttributes: [.font: font]).width
        // A truncating label cell needs 8 points more than its text.
        return (text + 9).rounded(.up) + 2 * padding + (icon ? iconWidth : 0)
    }

    /// Title, symbol, or both side by side.
    func setContent(title: String, symbol name: String?, fontSize: CGFloat) {
        sign = name.map { ($0, fontSize, .white) }
        self.fontSize = fontSize
        label.stringValue = title
        themeChanged()
    }

    func themeChanged() {
        withoutAnimation { symbol.contents = sign.flatMap { symbolBitmap($0.name, size: $0.size, weight: .medium, colors: [$0.tint]) } }
        label.font = Look.font(fontSize, .medium)
        updateColor()
        // A new radius makes the button clip again, which cuts off what glows beyond it.
        let clips = layer?.masksToBounds ?? false
        withoutAnimation {
            layer?.cornerRadius = Theme.isGlass ? 15 : 9
            layer?.masksToBounds = clips
        }
        placePane()
        needsLayout = true
    }

    private func updateColor() {
        withoutAnimation {
            layer?.backgroundColor = Look.fill(isHighlighted ? .pillPressed : fillColor).cgColor
        }
    }

    func setSymbol(_ name: String, label: String, tint: NSColor = .white) {
        sign = (name, 15, tint)
        themeChanged()
        setAccessibilityLabel(label)
    }

    func setOutline(_ color: NSColor?) {
        withoutAnimation {
            layer?.borderWidth = color == nil ? 0 : 1.5
            layer?.borderColor = color?.cgColor
        }
    }

    func setAvailable(_ available: Bool) {
        isEnabled = available
        alphaValue = available ? 1 : 0.35
    }

    /// nil empties the slot but keeps its place, so the other words do not jump.
    func setWord(_ word: String?) {
        let text = word ?? ""
        guard label.stringValue != text || isEnabled != (word != nil) else { return }
        label.stringValue = text
        isEnabled = word != nil
        alphaValue = word == nil ? 0 : 1
        setAccessibilityLabel(word)
    }

}

/// Artwork, or a quiet note symbol on the track's own colour while there is none.
final class ArtworkView: NSView, Themed {
    private let symbol = SymbolLayer(nil), radius: CGFloat
    private var style: ArtworkStyle?

    init(cornerRadius: CGFloat) {
        radius = cornerRadius
        super.init(frame: .zero)
        wantsLayer = true
        layer?.roundCorners(cornerRadius)
        layer?.masksToBounds = true
        layer?.addSublayer(symbol)
    }

    @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }

    override func layout() {
        super.layout()
        withoutAnimation { symbol.frame = bounds }
    }

    func show(_ new: ArtworkStyle) {
        style = new
        themeChanged()
    }

    func themeChanged() {
        guard let style else { return }
        let isDots = Theme.isDots
        withoutAnimation {
            layer?.contentsGravity = isDots ? .resize : style.isIcon ? .resizeAspect : .resizeAspectFill
            layer?.magnificationFilter = isDots ? .nearest : .linear
            layer?.contents = isDots ? style.thumbnail.flatMap { Dots.coarse($0, CGSize(width: Dots.height, height: Dots.height)) } : style.thumbnail
            layer?.backgroundColor = Theme.hasTiles ? style.color.cgColor : nil
            layer?.mask = isDots && style.thumbnail != nil ? Dots.mask(foot: 0) : nil
            layer?.cornerRadius = isDots ? 0 : Theme.hasFoot ? 4 : radius
            symbol.contents = whiteSymbol("music.note", size: 13, weight: .semibold)
            symbol.isHidden = style.thumbnail != nil
        }
    }
}

func withoutAnimation(_ body: () -> Void) {
    CATransaction.begin()
    CATransaction.setDisableActions(true)
    body()
    CATransaction.commit()
}

/// A tile that tells tap and long press apart.
final class TouchTile: NSView {
    var onTap: (() -> Void)?
    var onTouch: (() -> Void)?
    var onLongPress: (() -> Void)?

    var content: NSView {
        didSet {
            guard content !== oldValue else { return }
            oldValue.removeFromSuperview()
            embed()
        }
    }

    private func embed() {
        content.translatesAutoresizingMaskIntoConstraints = true
        content.frame = bounds
        content.autoresizingMask = [.width, .height]
        addSubview(content)
    }

    init(content: NSView, label: String) {
        self.content = content
        super.init(frame: .zero)
        allowedTouchTypes = .direct
        clipsToBounds = true
        embed()

        let press = NSPressGestureRecognizer(target: self, action: #selector(pressed(_:)))
        press.allowedTouchTypes = .direct
        press.minimumPressDuration = 0.45
        let click = NSClickGestureRecognizer(target: self, action: #selector(tapped(_:)))
        click.allowedTouchTypes = .direct
        addGestureRecognizer(TouchSensor { [weak self] in self?.onTouch?() })
        addGestureRecognizer(press)
        addGestureRecognizer(click)

        setAccessibilityElement(true)
        setAccessibilityRole(.button)
        setAccessibilityLabel(label)
    }

    @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }

    @objc private func tapped(_ g: NSGestureRecognizer) {
        if g.state == .ended { onTap?() }
    }

    @objc private func pressed(_ g: NSGestureRecognizer) {
        if g.state == .began { onLongPress?() }
    }
}

/// The plain Claude button face, used until a companion view is set. Our own neutral mark.
final class SparkleView: NSView {
    private let symbol = SymbolLayer(whiteSymbol("sparkle", size: 16, weight: .semibold))

    init() {
        super.init(frame: .zero)
        wantsLayer = true
        layer?.backgroundColor = NSColor.claudeWarm.cgColor
        layer?.roundCorners(7)
        layer?.addSublayer(symbol)
    }

    @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }

    override func layout() {
        super.layout()
        withoutAnimation { symbol.frame = bounds }
    }
}

/// What sits in the Control Strip slot: the Claude button, all of it, so that it is easy to hit.
/// macOS gives the slot 56 to 71 points, whatever is asked for.
final class StripView: NSView {
    let claude = TouchTile(content: SparkleView(), label: "Claude")

    init() {
        super.init(frame: NSRect(x: 0, y: 0, width: 56, height: 30))
        addSubview(claude)
    }

    @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }

    override var intrinsicContentSize: NSSize { NSSize(width: 56, height: 30) }

    override func layout() {
        super.layout()
        claude.frame = bounds
    }
}

/// Fills the width the bar offers.
func fillWidth(_ view: NSView) {
    let wide = view.widthAnchor.constraint(equalToConstant: 2000)
    wide.priority = .fittingSizeCompression
    wide.isActive = true
    view.setContentHuggingPriority(.init(1), for: .horizontal)
}

/// Buttons that belong together, joined into one rounded shape.
final class ButtonGroup: NSStackView {
    let buttons: [PillButton]

    init(_ buttons: [PillButton]) {
        self.buttons = buttons
        super.init(frame: .zero)
        orientation = .horizontal
        distribution = .fillEqually
        spacing = 1
        wantsLayer = true
        layer?.roundCorners(9)
        layer?.masksToBounds = true
        for button in buttons {
            button.layer?.cornerRadius = 0
            addArrangedSubview(button)
        }
    }

    @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }
}

/// Equal-width row that takes whatever width the bar offers.
func makeRow(_ views: [NSView], spacing: CGFloat) -> NSStackView {
    let row = NSStackView(views: views)
    row.orientation = .horizontal
    row.distribution = .fillEqually
    row.spacing = spacing
    fillWidth(row)
    return row
}
