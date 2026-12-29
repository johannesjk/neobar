import AppKit

extension NSColor {
    static let pill = NSColor(white: 0.20, alpha: 1)
    static let infoOnly = NSColor(white: 0.09, alpha: 1)
    static let pillStrong = NSColor(white: 0.31, alpha: 1)
    static let pillPressed = NSColor(white: 0.48, alpha: 1)
    static let stopFill = NSColor(srgbRed: 0.30, green: 0.07, blue: 0.07, alpha: 1)
    static let stopEdge = NSColor(srgbRed: 0.95, green: 0.33, blue: 0.30, alpha: 1)
    static let musicTint = NSColor(srgbRed: 1.00, green: 0.64, blue: 0.74, alpha: 1)
    static let claudeWarm = NSColor(srgbRed: 0.83, green: 0.44, blue: 0.31, alpha: 1)
}

extension CALayer {
    func roundCorners(_ radius: CGFloat) {
        cornerRadius = radius
        cornerCurve = .continuous
    }
}

/// A white SF Symbol as a bitmap. Template images came out grey when rendered inside a borderless button.
func whiteSymbol(_ name: String, size: CGFloat, weight: NSFont.Weight = .medium) -> CGImage? {
    symbolBitmap(name, size: size, weight: weight, colors: [.white])
}

func symbolBitmap(_ name: String, size: CGFloat, weight: NSFont.Weight, colors: [NSColor]) -> CGImage? {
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
final class PillButton: NSButton {
    var fillColor: NSColor { didSet { if fillColor != oldValue { updateColor() } } }
    private let symbol = SymbolLayer(nil)
    private let label = NSTextField(labelWithString: "")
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
        layer?.roundCorners(9)
        layer?.addSublayer(symbol)
        label.font = .systemFont(ofSize: 16, weight: .medium)
        label.textColor = .white
        label.alignment = .center
        label.lineBreakMode = .byTruncatingTail
        addSubview(label)
        target = self
        action = #selector(pressed)
        addGestureRecognizer(TouchSensor { [weak self] in
            guard let self, self.isEnabled else { return }
            self.onTouch?()
        })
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

    /// The label must not swallow touches.
    override func hitTest(_ point: NSPoint) -> NSView? { super.hitTest(point) == nil ? nil : self }

    override func layout() {
        super.layout()
        let height = label.intrinsicContentSize.height
        let y = ((bounds.height - height) / 2).rounded()
        guard symbol.contents != nil, !label.stringValue.isEmpty else {
            withoutAnimation { symbol.frame = bounds }
            label.frame = NSRect(x: Self.padding, y: y, width: max(0, bounds.width - 2 * Self.padding), height: height)
            return
        }
        withoutAnimation {
            symbol.frame = NSRect(x: Self.padding, y: 0, width: Self.iconWidth, height: bounds.height)
        }
        let x = Self.padding + Self.iconWidth
        label.frame = NSRect(x: x, y: y, width: max(0, bounds.width - x - Self.padding), height: height)
    }

    private static let padding: CGFloat = 4
    private static let iconWidth: CGFloat = 22

    /// Width that shows `title` in full.
    static func width(title: String, fontSize: CGFloat, icon: Bool) -> CGFloat {
        let font = NSFont.systemFont(ofSize: fontSize, weight: .medium)
        let text = (title as NSString).size(withAttributes: [.font: font]).width
        // A truncating label cell needs 8 points more than its text.
        return (text + 9).rounded(.up) + 2 * padding + (icon ? iconWidth : 0)
    }

    /// Title, symbol, or both side by side.
    func setContent(title: String, symbol name: String?, fontSize: CGFloat) {
        withoutAnimation { symbol.contents = name.flatMap { whiteSymbol($0, size: fontSize) } }
        label.font = .systemFont(ofSize: fontSize, weight: .medium)
        label.stringValue = title
        needsLayout = true
    }

    private func updateColor() {
        withoutAnimation {
            layer?.backgroundColor = (isHighlighted ? NSColor.pillPressed : fillColor).cgColor
        }
    }

    func setSymbol(_ name: String, label: String, tint: NSColor = .white) {
        withoutAnimation { symbol.contents = symbolBitmap(name, size: 15, weight: .medium, colors: [tint]) }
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

    @objc private func pressed() { onPress?() }
}

/// Artwork, or a quiet note symbol on the track's own colour while there is none.
final class ArtworkView: NSView {
    private let symbol = SymbolLayer(ArtworkView.note)

    init(cornerRadius: CGFloat) {
        super.init(frame: .zero)
        wantsLayer = true
        layer?.roundCorners(cornerRadius)
        layer?.masksToBounds = true
        layer?.addSublayer(symbol)
    }

    @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }

    private static let note = whiteSymbol("music.note", size: 13, weight: .semibold)

    override func layout() {
        super.layout()
        withoutAnimation { symbol.frame = bounds }
    }

    func show(_ style: ArtworkStyle) {
        withoutAnimation {
            layer?.contentsGravity = style.isIcon ? .resizeAspect : .resizeAspectFill
            layer?.contents = style.thumbnail
            layer?.backgroundColor = style.color.cgColor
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

/// What sits in the Control Strip slot: the Claude button, sharing the slot with
/// the artwork while there is music. macOS fixes the slot at about 56 x 30 points,
/// so the companion view gets 56 points alone and 32 beside the artwork.
/// Without Apple's own keys the slot is about 71 points wide, and the camera takes the right end.
final class StripView: NSView {
    let claude: TouchTile
    let music: TouchTile
    let camera: TouchTile
    private let cameraFace = CameraFace()
    private let artwork = ArtworkView(cornerRadius: 7)
    /// A finger drags sideways: in which half of the slot it landed, how far it is, how much
    /// further right it could have gone from there, and the phase.
    var onDrag: ((_ leftHalf: Bool, _ distance: CGFloat, _ room: CGFloat, _ phase: NSGestureRecognizer.State) -> Void)?
    private var dragStart: CGFloat = 0
    private var dragRoom: CGFloat = 0
    /// Width of the Touch Bar without the Touch ID key.
    private static let barWidth: CGFloat = 1004
    private var dragLeft = false

    init() {
        claude = TouchTile(content: SparkleView(), label: "Claude")
        music = TouchTile(content: artwork, label: "Musik")
        camera = TouchTile(content: cameraFace, label: "Bildschirmfoto")
        super.init(frame: NSRect(x: 0, y: 0, width: 56, height: 30))
        music.isHidden = true
        camera.isHidden = true
        addSubview(claude)
        addSubview(music)
        addSubview(camera)
        // Tap and long press need a resting finger, so they do not get in the way.
        let pan = NSPanGestureRecognizer(target: self, action: #selector(dragged(_:)))
        pan.allowedTouchTypes = .direct
        addGestureRecognizer(pan)
    }

    @objc private func dragged(_ pan: NSPanGestureRecognizer) {
        let x = pan.location(in: self).x
        if pan.state == .began {
            dragStart = x
            dragRoom = Self.barWidth - (window?.frame.minX ?? 0) - x
            dragLeft = x - pan.translation(in: self).x < bounds.midX
        }
        onDrag?(dragLeft, x - dragStart, dragRoom, pan.state)
    }

    @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }

    override var intrinsicContentSize: NSSize { NSSize(width: 56, height: 30) }

    override func layout() {
        super.layout()
        var left: CGFloat = 0, right = bounds.width
        if !camera.isHidden {
            // The touch area reaches over the edge of the figure, which has only its bar or text there.
            let zone = CameraFace.width + 7
            camera.frame = NSRect(x: right - zone, y: 0, width: zone, height: bounds.height)
            right -= CameraFace.width
        }
        if !music.isHidden {
            let art: CGFloat = 21
            music.frame = NSRect(x: 0, y: 0, width: art, height: bounds.height)
            left = art + min(3, max(0, right - art - 32))
        }
        claude.frame = NSRect(x: left, y: 0, width: right - left, height: bounds.height)
    }

    var showsCamera: Bool {
        get { !camera.isHidden }
        set {
            guard newValue != showsCamera else { return }
            camera.isHidden = !newValue
            needsLayout = true
        }
    }

    func snap() { cameraFace.snap() }

    /// nil gives the whole slot back to the Claude button.
    func showMusic(_ style: ArtworkStyle?) {
        if let style { artwork.show(style) }
        guard music.isHidden != (style == nil) else { return }
        music.isHidden = style == nil
        needsLayout = true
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
