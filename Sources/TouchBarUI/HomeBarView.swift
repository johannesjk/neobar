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
    private let panel = NSView()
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
                guard !self.panel.isHidden else { return }
                // The figure's slot adds a little way on the right.
                let room = self.bounds.width + 60 - key.frame.minX - key.startX
                self.slider.drag(distance, span: 260, room: room)
            case .ended:
                self.closePanel(after: 2)
            }
        }
    }

    @discardableResult private func open(_ level: SystemLevel) -> Bool {
        guard level.value != nil else { return false }
        slider.level = level
        slider.refresh()
        guard panel.isHidden else { return true }
        panel.isHidden = false
        layoutSubtreeIfNeeded()
        guard window != nil, !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion, let layer = panel.layer else { return true }
        // Unfolds from the right; the layer's origin is at its left.
        let start: CGFloat = 0.45, anchor = layer.anchorPoint.x
        let shift = panel.bounds.width * (1 - start) * (1 - anchor)
        let spring = CASpringAnimation(keyPath: "transform")
        spring.fromValue = CATransform3DConcat(CATransform3DMakeScale(start, 1, 1), CATransform3DMakeTranslation(shift, 0, 0))
        spring.toValue = CATransform3DIdentity
        spring.damping = 24
        spring.stiffness = 340
        spring.duration = 0.4
        layer.add(spring, forKey: "open")
        return true
    }

    func closePanel() {
        closing?.invalidate()
        closing = nil
        guard !panel.isHidden else { return }
        panel.isHidden = true
        refreshLevels()
        (slider.level == .brightness ? brightness : volume).hop()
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
