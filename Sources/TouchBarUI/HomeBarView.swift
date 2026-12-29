import AppKit
import QuartzCore
import Shared

/// Our own bar beside the figure. At the right end the large keys, then music, and in the remaining
/// space the running chats or, in the Claude app, its actions. A slider opens on top of the keys.
final class HomeBarView: NSView {
    private static let gap: CGFloat = 8
    private static let keyWidth: CGFloat = 74
    private static let cardWidth: CGFloat = 264
    private static let panelWidth: CGFloat = 470
    private static let leastContent: CGFloat = 150

    let card = MusicCard()
    let sessions = SessionsBarView()
    let claude = ClaudeBarView()
    var onTouch: (() -> Void)?
    /// The slider passed one of its steps.
    var onTick: (() -> Void)?
    var onScreenshot: (() -> Void)?

    private let brightness = FaceKey(colors: LevelSlider.colors(.brightness), label: "Helligkeit")
    private let volume = FaceKey(colors: LevelSlider.colors(.volume), label: "Lautstärke")
    private let camera = FaceKey(colors: CameraFace.colors, label: "Bildschirmfoto", pictureSize: CameraFace.size)
    private let panel = SliderPanel()
    /// Counts the transitions, so that an interrupted one does not end the next.
    private var morphs = 0
    private let slider = LevelSlider(.volume)
    private let close = PillButton(symbol: "xmark", label: "Schließen", color: .pillStrong)
    private var closing: Timer?
    private var chipIDs: Set<String> = []
    private var hasMusic = false
    private var inClaude = false

    init() {
        super.init(frame: NSRect(x: 0, y: 0, width: 900, height: 30))
        sessions.isEmbedded = true
        claude.isEmbedded = true
        panel.wantsLayer = true
        panel.layer?.backgroundColor = .black
        panel.addSubview(slider)
        panel.addSubview(close)
        panel.isHidden = true
        [sessions, claude, card, brightness, volume, camera, panel].forEach(addSubview)
        fillWidth(self)

        let touched: () -> Void = { [weak self] in self?.onTouch?() }
        for key in [brightness, volume, camera] { key.onTouch = touched }
        card.onTouch = touched
        sessions.onTouch = touched
        claude.onTouch = touched
        close.onTouch = touched
        slider.onTouch = touched
        slider.onTick = { [weak self] in self?.onTick?() }
        slider.onUse = { [weak self] down in
            self?.closing?.invalidate()
            if !down { self?.closePanel(after: 6) }
        }
        close.onPress = { [weak self] in self?.closePanel() }
        connect(brightness, .brightness)
        connect(volume, .volume)
        camera.show(CameraFace.draw(open: true))
        camera.onTap = { [weak self] in
            self?.camera.flash()
            self?.camera.play([CameraFace.draw(open: false), CameraFace.draw(open: true)], times: [0, 0.7, 1], duration: 0.5)
            self?.onScreenshot?()
        }
        card.isHidden = true
        claude.isHidden = true
        refreshLevels()
    }

    @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }

    override var intrinsicContentSize: NSSize { NSSize(width: NSView.noIntrinsicMetric, height: 30) }

    // MARK: Content

    func show(chips: [ClaudeSessionChip]) {
        // Chips keep their places while the same chats run.
        let ids = Set(chips.map(\.id))
        if ids == chipIDs { sessions.update(chips) } else { sessions.arrange(chips) }
        chipIDs = ids
        claude.show(chips)
        chooseContent()
    }

    func show(actions: [ClaudeAction], usage: ClaudeUsage?) {
        claude.show(actions)
        claude.show(usage)
        inClaude = !actions.isEmpty
        chooseContent()
    }

    func show(track: NowPlayingInfo?, artwork: ArtworkStyle?) {
        if let artwork { card.show(artwork) }
        if let track { card.show(track) }
        guard hasMusic != (track != nil) else { return }
        hasMusic = track != nil
        chooseContent()
    }

    private func chooseContent() {
        card.isHidden = !hasMusic
        let fits = contentWidth >= Self.leastContent
        claude.isHidden = !inClaude || !fits
        sessions.isHidden = inClaude || chipIDs.isEmpty || !fits
        needsLayout = true
    }

    private var keysX: CGFloat { bounds.width - 3 * Self.keyWidth - 2 * Self.gap }
    private var cardX: CGFloat { keysX - Self.gap - Self.cardWidth }
    private var contentWidth: CGFloat { (hasMusic ? cardX : keysX) - 2 * Self.gap }

    override func layout() {
        super.layout()
        let height = bounds.height
        for (i, key) in [brightness, volume, camera].enumerated() {
            key.frame = NSRect(x: keysX + CGFloat(i) * (Self.keyWidth + Self.gap), y: 0, width: Self.keyWidth, height: height)
        }
        card.frame = NSRect(x: cardX, y: 0, width: Self.cardWidth, height: height)
        let content = NSRect(x: 0, y: 0, width: max(0, contentWidth), height: height)
        sessions.frame = content
        claude.frame = content
        let fits = content.width >= Self.leastContent
        claude.isHidden = !inClaude || !fits
        sessions.isHidden = inClaude || chipIDs.isEmpty || !fits

        let width = min(bounds.width, Self.panelWidth)
        panel.frame = NSRect(x: bounds.width - width, y: 0, width: width, height: height)
        slider.frame = NSRect(x: 8, y: 0, width: width - 8 - 8 - 52, height: height)
        close.frame = NSRect(x: width - 52, y: 0, width: 52, height: height)
    }

    // MARK: Brightness and volume

    /// Shows the present levels on the keys.
    func refreshLevels() {
        for (key, level) in [(brightness, SystemLevel.brightness), (volume, .volume)] {
            let value = level == .volume && SystemLevel.isMuted ? 0 : level.value
            key.alphaValue = value == nil ? 0.35 : 1
            key.show(LevelFace.draw(level, value ?? 0))
        }
    }

    private func connect(_ key: FaceKey, _ level: SystemLevel) {
        key.onTap = { [weak self] in
            guard let self, self.open(level) else { return }
            self.closePanel(after: 8)
        }
        key.onSlide = { [weak self, weak key] phase in
            guard let self, let key else { return }
            switch phase {
            case .began:
                self.closing?.invalidate()
                if self.open(level) { self.slider.begin() }
            case .moved(let distance):
                guard self.panel.isOpen else { return }
                // The figure's slot adds a little way on the right.
                let room = self.bounds.width + 60 - key.frame.minX - key.startX
                self.slider.drag(distance, span: 260, room: room)
            case .ended:
                self.closePanel(after: 2)
            }
        }
    }

    // The slider grows out of its key and shrinks back into it; the little face travels along.
    private static let openTime: TimeInterval = 0.42, closeTime: TimeInterval = 0.55
    private static let openTiming = CAMediaTimingFunction(controlPoints: 0.16, 1, 0.3, 1)
    private static let closeTiming = CAMediaTimingFunction(controlPoints: 0.45, 0, 0.15, 1)

    private func key(_ level: SystemLevel) -> FaceKey { level == .brightness ? brightness : volume }
    private var mayMove: Bool { window != nil && !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion }

    @discardableResult private func open(_ level: SystemLevel) -> Bool {
        guard level.value != nil else { return false }
        let wasOpen = panel.isOpen
        slider.level = level
        slider.refresh()
        guard !wasOpen else { return true }
        let closingNow = !panel.isHidden
        panel.isOpen = true
        panel.isHidden = false
        slider.endTravel()
        layoutSubtreeIfNeeded()
        morph(from: closingNow ? nil : panel.convert(key(level).frame, from: self), to: panel.bounds,
              opacity: (closingNow ? nil : 0, 1), fade: (0, 0.1), duration: Self.openTime, timing: Self.openTiming)
        if mayMove {
            slider.travel(slider.convert(NSPoint(x: key(level).frame.midX, y: 0), from: self).x,
                          home: false, duration: Self.openTime, timing: Self.openTiming)
        }
        return true
    }

    func closePanel(animated: Bool = true) {
        closing?.invalidate()
        closing = nil
        guard panel.isOpen || (!animated && !panel.isHidden) else { return }
        panel.isOpen = false
        refreshLevels()
        guard animated, window != nil else {
            hidePanel()
            return
        }
        let key = key(slider.level)
        morph(from: nil, to: panel.convert(key.frame, from: self), opacity: (nil, 0), fade: (0.6, 0.4),
              duration: Self.closeTime, timing: Self.closeTiming)
        if mayMove {
            slider.travel(slider.convert(NSPoint(x: key.frame.midX, y: 0), from: self).x,
                          home: true, duration: Self.closeTime, timing: Self.closeTiming)
        }
    }

    private func hidePanel() {
        morphs += 1
        panel.isHidden = true
        panel.layer?.mask = nil
        panel.layer?.removeAllAnimations()
        withoutAnimation { panel.layer?.opacity = 1 }
        slider.endTravel()
    }

    /// Moves the visible part of the panel. A nil start continues from what is on the bar right now.
    /// `fade` is when the change of opacity begins and how long it takes, as parts of the duration.
    private func morph(from: CGRect?, to: CGRect, opacity: (Float?, Float), fade: (Double, Double),
                       duration: TimeInterval, timing: CAMediaTimingFunction) {
        morphs += 1
        let now = morphs
        guard window != nil, let layer = panel.layer else { return }
        let startOpacity = opacity.0 ?? layer.presentation()?.opacity ?? layer.opacity
        let window = panel.opening
        let start = from ?? (layer.mask == nil ? panel.bounds : window.presentation()?.frame ?? window.frame)
        CATransaction.begin()
        CATransaction.setCompletionBlock { [weak self] in
            MainActor.assumeIsolated {
                guard let self, self.morphs == now else { return }
                if self.panel.isOpen { self.panel.layer?.mask = nil } else { self.hidePanel() }
            }
        }
        withoutAnimation {
            window.frame = mayMove ? to : panel.bounds
            layer.mask = window
            layer.opacity = opacity.1
        }
        if mayMove {
            for (path, a, b) in [("position.x", start.midX, to.midX), ("bounds.size.width", start.width, to.width)] {
                let move = CABasicAnimation(keyPath: path)
                move.fromValue = a
                move.toValue = b
                move.duration = duration
                move.timingFunction = timing
                window.add(move, forKey: path)
            }
        }
        let blend = CABasicAnimation(keyPath: "opacity")
        blend.fromValue = startOpacity
        blend.toValue = opacity.1
        blend.beginTime = layer.convertTime(CACurrentMediaTime(), from: nil) + duration * fade.0
        blend.duration = duration * fade.1
        blend.fillMode = .backwards
        layer.add(blend, forKey: "blend")
        CATransaction.commit()
    }

    private func closePanel(after delay: TimeInterval) {
        closing?.invalidate()
        let timer = Timer(timeInterval: delay, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated { self?.closePanel() }
        }
        timer.tolerance = delay / 5
        RunLoop.main.add(timer, forMode: .common)
        closing = timer
    }
}

/// The slider's ground. While it shrinks back into its key, touches already belong to what is below.
private final class SliderPanel: NSView {
    var isOpen = false
    /// The visible part during a transition.
    let opening: CALayer = {
        let layer = CALayer()
        layer.backgroundColor = .black
        layer.cornerRadius = 12
        return layer
    }()

    override func hitTest(_ point: NSPoint) -> NSView? { isOpen ? super.hitTest(point) : nil }
}
