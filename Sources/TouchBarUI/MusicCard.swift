import AppKit
import QuartzCore
import Shared

/// Music in the home bar: cover, song and artist, bars that dance, play and pause. Tapped, the same card
/// stretches over the chats and shows the rest: back, next and how far the song is.
/// The bars dance for a few seconds when a song starts and then rest, so music costs nothing by itself.
final class MusicCard: NSView {
    var onOpen: (() -> Void)?
    /// A tap on the cover of the open card.
    var onClose: (() -> Void)?
    var onTouch: (() -> Void)?
    let playPause = PillButton(color: .clear)
    let previous = PillButton(symbol: "backward.fill", label: "Zurück", color: .clear)
    let next = PillButton(symbol: "forward.fill", label: "Weiter", color: .clear)
    private(set) var isOpen = false
    /// True only while the card is on the bar and the display is awake.
    var isLive = false { didSet { if isLive != oldValue { updateProgress(); scheduleTimer() } } }

    private let artwork = ArtworkView(cornerRadius: 7)
    private let title = MusicCard.label(13, .semibold, 1)
    private let artist = MusicCard.label(11, .regular, 0.78)
    private let words = NSView()
    private let bars = (0..<5).map { _ in CALayer() }
    /// The part of the song that has been played, a light wash over the whole height.
    private let played = CALayer()
    private var info: NowPlayingInfo?
    private var timer: Timer?
    private var extras: [PillButton] { [previous, next] }
    private var buttons: [PillButton] { extras + [playPause] }

    private static let buttonWidth: CGFloat = 46
    private static let openButtonWidth: CGFloat = 60
    private static let barWidth: CGFloat = 3
    private static let danceTime: TimeInterval = 5
    private static let rest: [CGFloat] = [8, 14, 10, 16, 7]

    init() {
        super.init(frame: NSRect(x: 0, y: 0, width: 260, height: 30))
        allowedTouchTypes = .direct
        wantsLayer = true
        layer?.roundCorners(10)
        layer?.masksToBounds = true
        words.wantsLayer = true
        words.layer?.masksToBounds = true
        words.addSubview(title)
        words.addSubview(artist)
        played.backgroundColor = NSColor(white: 1, alpha: 0.13).cgColor
        played.opacity = 0
        layer?.addSublayer(played)
        // Folded, the other buttons wait invisibly below play and pause.
        extras.forEach { $0.alphaValue = 0 }
        ([artwork, words] + buttons).forEach(addSubview)
        artwork.wantsLayer = true
        for bar in bars {
            bar.backgroundColor = NSColor(white: 1, alpha: 0.92).cgColor
            bar.cornerRadius = Self.barWidth / 2
            layer?.addSublayer(bar)
        }
        setAccessibilityElement(true)
        setAccessibilityRole(.button)
    }

    @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }

    private static func label(_ size: CGFloat, _ weight: NSFont.Weight, _ white: CGFloat) -> NSTextField {
        let label = NSTextField(labelWithString: "")
        label.font = .systemFont(ofSize: size, weight: weight)
        label.textColor = NSColor(white: white, alpha: 1)
        label.lineBreakMode = .byTruncatingTail
        return label
    }

    // MARK: Touches

    // The card takes every touch itself. A recognizer on the card kept its buttons from being pressed.
    private var touchID: (any NSObjectProtocol)?
    private var pressed: Spot?

    enum Spot: Equatable { case button(PillButton), cover, words }

    override func hitTest(_ point: NSPoint) -> NSView? { super.hitTest(point) == nil ? nil : self }

    func spot(at point: NSPoint) -> Spot? {
        guard bounds.insetBy(dx: -8, dy: -20).contains(point) else { return nil }
        for button in (isOpen ? [previous, playPause, next] : [playPause]) where point.x >= button.frame.minX && point.x < button.frame.maxX {
            return .button(button)
        }
        return point.x < 44 ? .cover : point.x < playPause.frame.minX ? .words : .button(isOpen ? next : playPause)
    }

    func press(_ spot: Spot) {
        switch spot {
        case .button(let button): button.onPress?()
        case .cover: isOpen ? onClose?() : onOpen?()
        case .words: if !isOpen { onOpen?() }
        }
    }

    override func touchesBegan(with event: NSEvent) {
        guard touchID == nil, let touch = event.touches(matching: .began, in: self).first else { return }
        touchID = touch.identity
        pressed = spot(at: touch.location(in: self))
        if case .button(let button) = pressed { button.isHighlighted = true }
        onTouch?()
    }

    override func touchesEnded(with event: NSEvent) {
        guard let touch = event.touches(matching: .ended, in: self).first(where: { $0.identity.isEqual(touchID) }) else { return }
        let start = pressed
        letGo()
        if let start, spot(at: touch.location(in: self)) == start { press(start) }
    }

    override func touchesCancelled(with event: NSEvent) { letGo() }

    private func letGo() {
        if case .button(let button) = pressed { button.isHighlighted = false }
        touchID = nil
        pressed = nil
    }

    func show(_ new: NowPlayingInfo) {
        let old = info
        info = new
        defer { updateProgress(); scheduleTimer() }
        let newSong = new.title != old?.title || new.artist != old?.artist
        if newSong {
            title.stringValue = new.title
            artist.stringValue = new.artist
            setAccessibilityLabel("Musik: \(new.title), \(new.artist)")
            needsLayout = true
            if old != nil { turnPage() }
        }
        if new.isPlaying != old?.isPlaying {
            playPause.setSymbol(new.isPlaying ? "pause.fill" : "play.fill", label: new.isPlaying ? "Pause" : "Wiedergabe")
            placeBars()
        }
        if new.isPlaying, newSong || old?.isPlaying != true { dance() }
        if !new.isPlaying { bars.forEach { $0.removeAllAnimations() } }
    }

    func show(_ style: ArtworkStyle) {
        artwork.show(style)
        withoutAnimation { layer?.backgroundColor = style.color.cgColor }
    }

    override func layout() {
        super.layout()
        artwork.frame = NSRect(x: 0, y: 0, width: 30, height: 30)
        let button = isOpen ? Self.openButtonWidth : Self.buttonWidth
        func slot(_ fromRight: Int) -> NSRect {
            NSRect(x: bounds.width - CGFloat(fromRight) * button, y: 0, width: button, height: 30)
        }
        playPause.frame = slot(isOpen ? 2 : 1)
        previous.frame = slot(isOpen ? 3 : 1)
        next.frame = slot(1)
        let end = barsX - 6
        words.frame = NSRect(x: 38, y: 0, width: max(0, end - 38), height: 30)
        let single = artist.stringValue.isEmpty
        title.frame = NSRect(x: 0, y: single ? 7 : 13, width: words.bounds.width, height: 16)
        artist.frame = NSRect(x: 0, y: 1, width: words.bounds.width, height: 14)
        placeBars()
        updateProgress()
    }

    private var barsX: CGFloat { (isOpen ? previous : playPause).frame.minX - 24 }

    private func placeBars() {
        let start = barsX
        withoutAnimation {
            for (i, bar) in bars.enumerated() {
                bar.bounds = CGRect(x: 0, y: 0, width: Self.barWidth, height: info?.isPlaying == true ? Self.rest[i] : 4)
                bar.position = CGPoint(x: start + CGFloat(i) * 5, y: 15)
            }
        }
    }

    // MARK: Stretching

    /// Takes the new frame as one piece: the cover leads, the words trail a little, and the
    /// buttons unfold from play and pause.
    func stretch(to new: NSRect, open: Bool, animated: Bool) {
        let views: [NSView] = [words] + buttons
        let old = frame, oldFrames = views.map(\.frame), oldBars = bars.map(\.position.x)
        isOpen = open
        withoutAnimation {
            frame = new
            needsLayout = true
            layoutSubtreeIfNeeded()
        }
        scheduleTimer()
        guard animated, window != nil else {
            withoutAnimation {
                extras.forEach { $0.alphaValue = open ? 1 : 0 }
                played.opacity = open ? 1 : 0
            }
            return
        }
        for (i, view) in [next, previous].enumerated() {
            Motion.fade(view, to: open ? 1 : 0, open ? 0.2 : 0.12, delay: open ? 0.1 + 0.05 * Double(i) : 0)
        }
        Motion.glide(played, "opacity", to: open ? 1 : 0, .ease(open ? 0.35 : 0.15), delay: open ? 0.2 : 0)
        guard !Motion.isReduced else { return }
        let edge: Motion.Pace = open ? .spring(stiffness: 210, damping: 25) : .spring(stiffness: 150, damping: 20.5)
        Motion.slide(self, from: old, edge)
        for (view, frame) in zip(views, oldFrames) { Motion.slide(view, from: frame, edge) }
        for (bar, x) in zip(bars, oldBars) { Motion.follow(bar, "position.x", by: x - bar.position.x, edge) }
        guard open else { return }
        // Inertia, only where there is room behind them.
        let way = old.minX - new.minX
        for (view, stiffness) in [(artwork as NSView, CGFloat(185)), (words, 160)] {
            guard let layer = view.layer else { continue }
            Motion.follow(layer, "position.x", by: way, .spring(stiffness: stiffness, damping: 1.76 * stiffness.squareRoot()))
            Motion.follow(layer, "position.x", by: -way, edge)
        }
        for (i, view) in [next, previous].enumerated() {
            view.layer.map { Motion.grow($0, from: 0.6, .spring(stiffness: 260, damping: 18), delay: 0.1 + 0.05 * Double(i)) }
        }
        if info?.isPlaying == true { dance() }
    }

    // MARK: Progress

    /// Wakes up only while the card is open and a song runs, at most once per second.
    private func scheduleTimer() {
        timer?.invalidate()
        timer = nil
        guard isLive, isOpen, let info, info.isPlaying, let duration = info.duration, duration > 0,
              info.elapsed != nil, elapsed(of: info) < duration else { return }
        let interval = max(1, duration / Double(max(bounds.width, 100) * 2))
        let timer = Timer(timeInterval: interval, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.tick() }
        }
        timer.tolerance = interval * 0.3
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    private func tick() {
        updateProgress()
        // Song over and no news from the player: stop waking up.
        if let info, let duration = info.duration, elapsed(of: info) >= duration { scheduleTimer() }
    }

    private func elapsed(of info: NowPlayingInfo) -> Double {
        let base = info.elapsed ?? 0
        return max(0, info.isPlaying ? base + Date().timeIntervalSince(info.timestamp) : base)
    }

    private func updateProgress() {
        guard isOpen else { return }
        var width: CGFloat = 0
        if let info, let duration = info.duration, duration > 0, info.elapsed != nil {
            width = (bounds.width * min(1, elapsed(of: info) / duration) * 2).rounded() / 2
        }
        let frame = CGRect(x: 0, y: 0, width: width, height: bounds.height)
        if played.frame != frame { withoutAnimation { played.frame = frame } }
    }

    // MARK: Animations, each ends by itself

    private var mayMove: Bool { window != nil && !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion }

    func dance() {
        guard mayMove, !ProcessInfo.processInfo.isLowPowerModeEnabled else { return }
        for (i, bar) in bars.enumerated() {
            let steps = 20
            let film = CAKeyframeAnimation(keyPath: "bounds.size.height")
            film.values = (0...steps).map { step -> CGFloat in
                if step == steps { return Self.rest[i] }
                let wave = sin(Double(step) * 1.9 + Double(i) * 1.3) * cos(Double(step) * 0.7 + Double(i * i))
                return 5 + CGFloat(abs(wave)) * 17
            }
            film.duration = Self.danceTime
            // 20 pictures a second look just as lively at this size.
            film.preferredFrameRateRange = CAFrameRateRange(minimum: 15, maximum: 30, preferred: 20)
            bar.add(film, forKey: "dance")
        }
    }

    private func turnPage() {
        guard mayMove else { return }
        let push = CATransition()
        push.type = .push
        push.subtype = .fromTop
        push.duration = 0.35
        push.timingFunction = CAMediaTimingFunction(name: .easeOut)
        words.layer?.add(push, forKey: "page")
        artwork.layer?.add(push, forKey: "page")
    }
}
