import AppKit
import QuartzCore
import Shared

/// Our own bar beside the figure. At the right end the large keys, then music, and in the remaining
/// space the running chats or, in the Claude app, its actions. A slider or the music opens over all of it,
/// always with the same way back at the left end.
final class HomeBarView: NSView {
    private static let gap: CGFloat = 8
    private static let keyWidth: CGFloat = 74
    private static let cardWidth: CGFloat = 264
    private static let backWidth: CGFloat = 72
    /// The open music goes back by itself after this time without a touch.
    private static let musicTime: TimeInterval = 12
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
    private let back = FaceKey(colors: [CGColor(gray: 0.34, alpha: 1), CGColor(gray: 0.24, alpha: 1)], label: "Zurück zur Leiste")
    private var musicRest: Timer?
    private var closing: Timer?
    private var chips: [ClaudeSessionChip] = []
    private var chipIDs: Set<String> = []
    private var hasMusic = false
    private var inClaude = false

    init() {
        super.init(frame: NSRect(x: 0, y: 0, width: 900, height: 30))
        sessions.isEmbedded = true
        claude.isEmbedded = true
        panel.wantsLayer = true
        panel.addSubview(slider)
        panel.isHidden = true
        [sessions, claude, card, brightness, volume, camera, panel, back].forEach(addSubview)
        [sessions, claude].forEach { $0.wantsLayer = true }
        fillWidth(self)

        let touched: () -> Void = { [weak self] in
            self?.onTouch?()
            self?.restMusic()
        }
        back.show(symbolBitmap("chevron.left", size: 19, weight: .bold, colors: [.white]).flatMap(Self.centered))
        back.alphaValue = 0
        back.takesTouches = false
        back.onTap = { [weak self] in self?.goBack() }
        for key in [brightness, volume, camera, back] { key.onTouch = touched }
        card.onTouch = touched
        sessions.onTouch = touched
        claude.onTouch = touched
        slider.onTouch = touched
        slider.onTick = { [weak self] in self?.onTick?() }
        slider.onUse = { [weak self] down in
            self?.closing?.invalidate()
            if !down { self?.closePanel(after: 6) }
        }
        card.onOpen = { [weak self] in self?.showMusic(true) }
        card.onClose = { [weak self] in self?.showMusic(false) }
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
        self.chips = chips
        // Drawn only where it can be seen.
        if inClaude { claude.show(chips) }
        chooseContent()
    }

    func show(actions: [ClaudeAction], usage: ClaudeUsage?) {
        claude.show(actions)
        claude.show(usage)
        if !inClaude, !actions.isEmpty { claude.show(chips) }
        inClaude = !actions.isEmpty
        chooseContent()
    }

    func show(track: NowPlayingInfo?, artwork: ArtworkStyle?) {
        if let artwork { card.show(artwork) }
        if let track { card.show(track) }
        guard hasMusic != (track != nil) else { return }
        hasMusic = track != nil
        if !hasMusic { showMusic(false, animated: false) }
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
    /// Open it reaches over the chats; the keys stay within reach.
    private var cardFrame: NSRect {
        cardFrame(open: card.isOpen)
    }
    private func cardFrame(open: Bool) -> NSRect {
        let left = Self.backWidth + Self.gap
        return open ? NSRect(x: left, y: 0, width: keysX - Self.gap - left, height: bounds.height)
            : NSRect(x: cardX, y: 0, width: Self.cardWidth, height: bounds.height)
    }
    private var contentWidth: CGFloat { (hasMusic ? cardX : keysX) - 2 * Self.gap }

    override func layout() {
        super.layout()
        let height = bounds.height
        for (i, key) in [brightness, volume, camera].enumerated() {
            key.frame = NSRect(x: keysX + CGFloat(i) * (Self.keyWidth + Self.gap), y: 0, width: Self.keyWidth, height: height)
        }
        card.frame = cardFrame
        let content = NSRect(x: 0, y: 0, width: max(0, contentWidth), height: height)
        sessions.frame = content
        claude.frame = content
        let fits = content.width >= Self.leastContent
        claude.isHidden = !inClaude || !fits
        sessions.isHidden = inClaude || chipIDs.isEmpty || !fits

        panel.frame = bounds
        let left = Self.backWidth + Self.gap
        slider.frame = NSRect(x: left, y: 0, width: max(0, bounds.width - left), height: height)
        back.frame = NSRect(x: 0, y: 0, width: Self.backWidth, height: height)
    }

    // MARK: The large music display

    var isMusicOpen: Bool { card.isOpen }

    func showMusic(_ open: Bool, animated: Bool = true) {
        guard open != card.isOpen, hasMusic || !open else { return }
        closePanel(animated: false)
        let chats = [sessions, claude].filter { !$0.isHidden }
        layoutSubtreeIfNeeded()
        card.stretch(to: cardFrame(open: open), open: open, animated: animated)
        needsLayout = true
        showBack(open, animated: animated)
        restMusic()
        for view in [sessions, claude] {
            guard animated, window != nil, chats.contains(view) else {
                withoutAnimation { view.alphaValue = open ? 0 : 1 }
                continue
            }
            Motion.fade(view, to: open ? 0 : 1, open ? 0.14 : 0.25, delay: open ? 0 : 0.14)
            if !open, !Motion.isReduced {
                view.layer.map { Motion.grow($0, from: 0.94, .spring(stiffness: 220, damping: 20), delay: 0.14) }
            }
        }
    }

    /// Starts the time to rest anew, or ends it when the music is not open.
    private func restMusic() {
        musicRest?.invalidate()
        musicRest = nil
        guard card.isOpen else { return }
        let timer = Timer(timeInterval: Self.musicTime, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                // Not under an open slider: that one closes first.
                if self.panel.isOpen { self.restMusic() } else { self.showMusic(false) }
            }
        }
        timer.tolerance = 1
        RunLoop.main.add(timer, forMode: .common)
        musicRest = timer
    }

    // MARK: The way back

    /// One step back towards the usual bar. False if it already shows.
    @discardableResult func goBack() -> Bool {
        if panel.isOpen { closePanel() } else if card.isOpen { showMusic(false) } else { return false }
        return true
    }

    private func showBack(_ shown: Bool, animated: Bool) {
        guard shown != back.takesTouches else { return }
        back.takesTouches = shown
        guard animated, window != nil else {
            withoutAnimation { back.alphaValue = shown ? 1 : 0 }
            return
        }
        Motion.fade(back, to: shown ? 1 : 0, shown ? 0.2 : 0.14, delay: shown ? 0.12 : 0)
        if shown, !Motion.isReduced {
            back.layer.map { Motion.grow($0, from: 0.7, .spring(stiffness: 260, damping: 19), delay: 0.12) }
        }
    }

    /// The symbol in the middle of the key's square picture.
    private static func centered(_ image: CGImage) -> CGImage? {
        guard let c = CGContext(data: nil, width: 60, height: 60, bitsPerComponent: 8, bytesPerRow: 0,
                                space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        c.draw(image, in: CGRect(x: (60 - image.width) / 2, y: (60 - image.height) / 2, width: image.width, height: image.height))
        return c.makeImage()
    }

    // MARK: Brightness and volume

    /// Shows the present levels on the keys.
    func refreshLevels() {
        drawLevels()
        guard panel.isHidden else { return }
        withoutAnimation { for key in [brightness, volume] { key.alphaValue = opacity(key) } }
    }

    private func drawLevels() {
        for (key, level) in [(brightness, SystemLevel.brightness), (volume, .volume)] {
            let value = level == .volume && SystemLevel.isMuted ? 0 : level.value ?? 0
            key.show(LevelFace.draw(level, step: LevelFace.step(value)))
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

    // The slider grows out of its key and shrinks back into it, always as one piece: folded it looks
    // exactly like the key, which is hidden meanwhile. The neighbours make room and come back in turn.

    private func key(_ level: SystemLevel) -> FaceKey { level == .brightness ? brightness : volume }

    private func opacity(_ view: NSView) -> CGFloat {
        if card.isOpen, view === sessions || view === claude { return 0 }
        return (view === brightness && SystemLevel.brightness.value == nil) || (view === volume && SystemLevel.volume.value == nil) ? 0.35 : 1
    }

    /// What the open slider replaces.
    private var neighbours: [NSView] {
        [brightness, volume, camera, card, sessions, claude].filter { $0 !== key(slider.level) }
    }

    private func place(of level: SystemLevel) -> CGRect { slider.convert(key(level).frame, from: self) }

    @discardableResult private func open(_ level: SystemLevel) -> Bool {
        guard level.value != nil else { return false }
        if panel.isOpen {
            slider.level = level
            slider.refresh()
            return true
        }
        // Another key was tapped while the slider was still going home.
        if !panel.isHidden, slider.level != level { hidePanel() }
        let fresh = panel.isHidden
        morphs += 1
        panel.isOpen = true
        panel.isHidden = false
        slider.level = level
        layoutSubtreeIfNeeded()
        slider.refresh()
        showBack(true, animated: true)
        let key = key(level)
        guard window != nil, !Motion.isReduced else {
            slider.fold(into: nil, animated: false)
            withoutAnimation {
                key.alphaValue = 0
                neighbours.forEach { $0.alphaValue = 0 }
                panel.alphaValue = 1
            }
            if window != nil, let layer = panel.layer { Motion.follow(layer, "opacity", by: -1, .ease(0.2)) }
            return true
        }
        if fresh { slider.fold(into: place(of: level), animated: false) }
        withoutAnimation { key.alphaValue = 0 }
        slider.fold(into: nil, animated: true)
        for view in neighbours { Motion.fade(view, to: 0, 0.16) }
        return true
    }

    func closePanel(animated: Bool = true) {
        closing?.invalidate()
        closing = nil
        guard panel.isOpen || (!animated && !panel.isHidden) else { return }
        panel.isOpen = false
        showBack(card.isOpen, animated: animated)
        drawLevels()
        guard animated, window != nil else {
            hidePanel()
            return
        }
        morphs += 1
        let now = morphs
        CATransaction.begin()
        CATransaction.setCompletionBlock { [weak self] in
            MainActor.assumeIsolated {
                guard let self, self.morphs == now else { return }
                self.hidePanel()
            }
        }
        if Motion.isReduced {
            Motion.fade(panel, to: 0, 0.2)
            for view in neighbours + [key(slider.level)] {
                Motion.fade(view, to: opacity(view), 0.2)
            }
        } else {
            slider.fold(into: place(of: slider.level), animated: true)
            // The slider uncovers the far ones first.
            let home = key(slider.level).frame.midX
            let back = neighbours.filter { !$0.isHidden && $0.alphaValue < opacity($0) }
                .sorted { abs($0.frame.midX - home) > abs($1.frame.midX - home) }
            for (i, view) in back.enumerated() {
                let delay = 0.1 + 0.06 * Double(i)
                Motion.fade(view, to: opacity(view), 0.22, delay: delay)
                view.layer.map { Motion.grow($0, from: 0.88, .spring(stiffness: 220, damping: 18), delay: delay) }
            }
        }
        CATransaction.commit()
    }

    /// Everything as it is at rest.
    private func hidePanel() {
        morphs += 1
        panel.isHidden = true
        withoutAnimation {
            panel.alphaValue = 1
            for view in neighbours + [key(slider.level)] { view.alphaValue = opacity(view) }
        }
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
    override func hitTest(_ point: NSPoint) -> NSView? { isOpen ? super.hitTest(point) : nil }
}
