import AppKit
import QuartzCore
import Shared

/// Music in the home bar: cover, song and artist, bars that dance, play and pause. Tapped, the same card
/// stretches over the chats and shows the rest: back, next and a line for any place in the song.
/// The bars dance for a few seconds when music starts and then rest, so music costs nothing by itself.
/// Paused they are five dots. Play and pause answer the finger at once, before the player does.
/// The line's wave travels only while the card is open.
final class MusicCard: NSView, FingerFollower, Themed, Footed {
    /// In the line theme: how far the song is, while folded.
    let foot: Foot? = Foot(.element)
    var onOpen: (() -> Void)?
    /// A tap on the cover of the open card.
    var onClose: (() -> Void)?
    var onTouch: (() -> Void)?
    /// A new place in the song, in seconds.
    var onSeek: ((Double) -> Void)?
    var onPlayPause: (() -> Void)?
    /// The finger passed a step on the line.
    var onTick: (() -> Void)?
    let playPause = PillButton(color: .clear)
    let previous = PillButton(symbol: "backward.fill", label: "Zurück", color: .clear)
    let next = PillButton(symbol: "forward.fill", label: "Weiter", color: .clear)
    private(set) var isOpen = false
    /// True only while the card is on the bar and the display is awake.
    var isLive = false { didSet { if isLive != oldValue { updateProgress(); updateWave(); scheduleTimer() } } }

    private let artwork = ArtworkView(cornerRadius: 7)
    private let title = Label(13, .semibold, open: 14.5)
    private let artist = Label(11, .regular, NSColor(white: 0.78, alpha: 1), open: 10.5)
    private let words = NSView()
    private let bars = (0..<5).map { _ in CALayer() }
    /// Holds the bars.
    private let stage = CALayer()
    private var style: ArtworkStyle?
    private let line = SongLine()
    /// Always as wide as the open card, which uncovers more of it.
    private let ground = CALayer()
    /// Where the finger holds the song, 0...1.
    private var held: Double?
    var isHeld: Bool { held != nil }
    /// What the card shows.
    private var info: NowPlayingInfo?
    /// What the player said last. It counts again once a tap has had time to arrive.
    private var reported: NowPlayingInfo?
    private var guess: Timer?
    private let mark = PlayPauseMark()
    private var timer: Timer?
    private var extras: [PillButton] { [previous, next] }
    private var buttons: [PillButton] { extras + [playPause] }

    private static var buttonWidth: CGFloat { Theme.isDots ? 40 : 46 }
    static var wordsX: CGFloat { Theme.isDots ? 36 : Theme.isLight ? 34 : Theme.isLine ? 31 : Theme.isGlass ? 36 : 38 }
    /// The cover on a folded card.
    static var coverPlace: CGRect { Theme.isDots ? CGRect(x: 0, y: Dots.foot, width: Dots.height, height: Dots.height) : Theme.hasFoot ? Theme.isLight ? CGRect(x: 4, y: 4.5, width: 22, height: 22) : CGRect(x: 0, y: 6, width: 23, height: 23) : Theme.isGlass ? CGRect(x: 6, y: 4, width: 22, height: 22) : CGRect(x: 0, y: 0, width: 30, height: 30) }
    /// On a folded card of this width.
    static func wordsWidth(_ width: CGFloat) -> CGFloat {
        max(0, width - buttonWidth - (width < 200 ? 2 : barsRoom) - wordsX)
    }
    private static var barsRoom: CGFloat { Theme.isCompact ? leastLine + 20 : 30 }
    private static let openButtonWidth: CGFloat = 50
    /// Of what is left beside the cover and the buttons.
    private var openWordsWidth: CGFloat { min(136, max(60, (bounds.width - 58 - 3 * Self.openButtonWidth) * 0.42).rounded()) }
    /// Beside an open slider there is no room for the bars.
    private var barsAlpha: Float { isOpen || isSmall || Theme.isCompact ? 0 : 1 }
    private var isSmall: Bool { bounds.width < 200 }
    /// The folded card of the dots theme shows the song itself: its line takes all the room between the words and the button.
    private var hasFoldedLine: Bool { Theme.isCompact && !isOpen && !isSmall }
    private var lineAlpha: CGFloat { isOpen || hasFoldedLine ? 1 : 0 }
    private static let leastLine: CGFloat = 45
    /// The line moves up into the open card, the light stays.
    private var footAlpha: Float { isOpen && Theme.isLine ? 0 : 1 }
    private static let barWidth: CGFloat = 3
    private static let danceTime: TimeInterval = 5
    private static let dot: CGFloat = 3
    private static func rest(_ i: Int) -> CGFloat {
        [8, 14, 10, 16, 7][i % 5]
    }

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
        ground.anchorPoint = .zero
        ground.bounds = CGRect(origin: .zero, size: CoverGround.size)
        layer?.addSublayer(ground)
        line.alphaValue = 0
        // Folded, the other buttons wait invisibly below play and pause.
        extras.forEach { $0.alphaValue = 0 }
        ([artwork, words, line] + buttons).forEach(addSubview)
        artwork.wantsLayer = true
        playPause.addSubview(mark)
        playPause.onPress = { [weak self] in self?.toggle() }
        playPause.setAccessibilityLabel("Wiedergabe")
        for bar in bars {
            bar.backgroundColor = NSColor(white: 1, alpha: 0.92).cgColor
            stage.addSublayer(bar)
        }
        stage.anchorPoint = .zero
        foot.map { layer?.insertSublayer($0, above: ground) }
        layer?.addSublayer(stage)
        themeChanged()
        setAccessibilityElement(true)
        setAccessibilityRole(.button)
    }

    @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }

    // MARK: Touches

    // The card takes every touch itself. A recognizer on the card kept its buttons from being pressed.
    private var touchID: (any NSObjectProtocol)?
    private var pressed: Spot?

    enum Spot: Equatable { case button(PillButton), cover, words, line }

    override func hitTest(_ point: NSPoint) -> NSView? { super.hitTest(point) == nil ? nil : self }

    func spot(at point: NSPoint) -> Spot? {
        guard bounds.insetBy(dx: -8, dy: -20).contains(point) else { return nil }
        for button in (isOpen ? [previous, playPause, next] : [playPause]) where point.x >= button.frame.minX && point.x < button.frame.maxX {
            return .button(button)
        }
        if isOpen, hasLine, point.x >= line.frame.minX - 8, point.x < playPause.frame.minX { return .line }
        return point.x < 44 ? .cover : point.x < playPause.frame.minX ? .words : .button(isOpen ? next : playPause)
    }

    func press(_ spot: Spot) {
        switch spot {
        case .button(let button): button.onPress?()
        case .cover: isOpen ? onClose?() : onOpen?()
        case .words: if !isOpen { onOpen?() }
        case .line: break
        }
    }

    override func viewWillMove(toWindow newWindow: NSWindow?) {
        super.viewWillMove(toWindow: newWindow)
        letGo()
    }

    override func touchesBegan(with event: NSEvent) {
        if event.hasLost(touchID, in: self) { letGo() }
        guard touchID == nil, let touch = event.touches(matching: .began, in: self).first else { return }
        touchID = touch.identity
        pressed = spot(at: touch.location(in: self))
        if case .button(let button) = pressed { button.isHighlighted = true }
        onTouch?()
        if pressed == .line { hold(at: touch.location(in: self).x) }
    }

    override func touchesMoved(with event: NSEvent) {
        guard pressed == .line, let touch = event.touches(matching: .moved, in: self).first(where: { $0.identity.isEqual(touchID) }) else { return }
        hold(at: touch.location(in: self).x)
    }

    override func touchesEnded(with event: NSEvent) {
        guard let touch = event.touches(matching: .ended, in: self).first(where: { $0.identity.isEqual(touchID) }) else { return }
        let start = pressed
        if start == .line { seek() }
        letGo()
        if let start, spot(at: touch.location(in: self)) == start { press(start) }
    }

    override func touchesCancelled(with event: NSEvent) { letGo() }

    func dropTouch() { letGo() }

    private func letGo() {
        if case .button(let button) = pressed { button.isHighlighted = false }
        touchID = nil
        pressed = nil
        guard held != nil else { return }
        held = nil
        line.setHeld(false)
        showWords()
        updateProgress()
        updateWave()
    }

    // MARK: A place in the song

    private var hasLine: Bool { (info?.duration ?? 0) > 0 && info?.elapsed != nil }

    /// The handle goes to the finger; the song follows once the finger leaves.
    func hold(at x: CGFloat) {
        guard hasLine, let duration = info?.duration else { return }
        let old = held, new = line.fraction(at: x - line.frame.minX)
        guard new != old else { return }
        held = new
        line.show(new)
        artist.stringValue = "\(Self.clock(new * duration)) / \(Self.clock(duration))"
        guard let old else {
            line.setHeld(true)
            updateWave()
            return
        }
        if new == 0 || new == 1 { onTouch?() } else if Int(old * 24) != Int(new * 24) { onTick?() }
    }

    func seek() {
        guard let held, let duration = info?.duration else { return }
        // Just before the end, or the song would be over at once.
        let place = min(held * duration, max(0, duration - 1))
        info?.elapsed = place
        info?.timestamp = Date()
        onSeek?(place)
        scheduleTimer()
    }

    private static func clock(_ seconds: Double) -> String {
        let all = Int(seconds), rest = String(format: "%02d", all % 60)
        return all < 3600 ? "\(all / 60):\(rest)" : "\(all / 3600):\(String(format: "%02d", all / 60 % 60)):\(rest)"
    }

    private func showWords() {
        title.stringValue = info?.title ?? ""
        artist.stringValue = info?.artist ?? ""
        needsLayout = true
    }

    private func updateWave() {
        let plays = info?.isPlaying == true && held == nil
        line.setWave(wavy: plays, moving: plays && isOpen && isLive && hasLine && mayMove
            && !ProcessInfo.processInfo.isLowPowerModeEnabled)
    }

    /// Shows the other state at once and asks the player for it.
    func toggle() {
        guard var next = info else { return }
        if next.elapsed != nil { next.elapsed = elapsed(of: next) }
        next.timestamp = Date()
        next.isPlaying.toggle()
        guess?.invalidate()
        let timer = Timer(timeInterval: 1.5, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.guess = nil
                if let said = self.reported { self.apply(said) }
            }
        }
        timer.tolerance = 0.3
        RunLoop.main.add(timer, forMode: .common)
        guess = timer
        apply(next)
        onPlayPause?()
    }

    func show(_ new: NowPlayingInfo) {
        guard new != reported else { return }
        reported = new
        // Old news from before the tap.
        if guess != nil, new.isPlaying != info?.isPlaying, new.title == info?.title { return }
        apply(new)
    }

    private func apply(_ new: NowPlayingInfo) {
        let old = info
        info = new
        defer { updateProgress(); updateWave(); scheduleTimer() }
        let newSong = new.title != old?.title || new.artist != old?.artist
        if (new.duration ?? 0 > 0) != (old?.duration ?? 0 > 0) || (new.elapsed == nil) != (old?.elapsed == nil) { needsLayout = true }
        if newSong {
            // The finger was on another song.
            held = nil
            line.setHeld(false)
            showWords()
            setAccessibilityLabel("Musik: \(new.title), \(new.artist)")
            needsLayout = true
            if old != nil { turnPage() }
        }
        if new.isPlaying != old?.isPlaying {
            playPause.setAccessibilityLabel(new.isPlaying ? "Pause" : "Wiedergabe")
            mark.show(pause: new.isPlaying, animated: old != nil && mayMove)
        }
        if newSong || new.isPlaying != old?.isPlaying { new.isPlaying ? dance() : settle() }
    }

    func themeChanged() {
        withoutAnimation {
            layer?.cornerRadius = Look.radius(10)
            layer?.backgroundColor = Theme.hasTiles ? style?.color.cgColor : nil
            ground.contents = Theme.hasTiles ? style?.ground : nil
            let glow = Look.glow(style?.color ?? .gray).cgColor
            foot?.color = glow
            foot?.end = Look.next(Look.glow(style?.color ?? .gray), by: 0.1).cgColor
            foot?.opacity = footAlpha
            layer?.masksToBounds = !Theme.isLight
            foot?.arrange()
            line.tint = glow
            for button in buttons { button.tint = Look.glow(style?.color ?? .gray) }
            for button in buttons { button.paneGap = 3 }
            playPause.pane.opacity = isOpen ? 1 : 0
            line.alphaValue = lineAlpha
            stage.opacity = barsAlpha
            for bar in bars {
                bar.anchorPoint = CGPoint(x: 0.5, y: 0.5)
                bar.cornerRadius = Self.barWidth / 2
                bar.removeAnimation(forKey: "bars")
            }
        }
        needsLayout = true
        scheduleTimer()
    }

    func show(_ new: ArtworkStyle) {
        style = new
        artwork.show(new)
        themeChanged()
        guard mayMove else { return }
        let fade = CATransition()
        fade.duration = 0.5
        ground.add(fade, forKey: "song")
    }

    override func layout() {
        super.layout()
        artwork.frame = Self.coverPlace
        foot?.place(CGRect(x: 0, y: 0, width: footWidth, height: 30))
        let button = isOpen ? Self.openButtonWidth : Self.buttonWidth
        func slot(_ fromRight: Int) -> NSRect {
            NSRect(x: bounds.width - CGFloat(fromRight) * button, y: 0, width: button, height: 30)
        }
        playPause.frame = slot(isOpen ? 2 : 1)
        previous.frame = slot(isOpen ? 3 : 1)
        next.frame = slot(1)
        mark.setFrameOrigin(NSPoint(x: ((button - mark.frame.width) / 2).rounded(), y: (30 - mark.frame.height) / 2 - Look.raise))
        let splits = isOpen && hasLine
        words.frame = NSRect(x: Self.wordsX, y: 0, width: splits ? openWordsWidth : isOpen ? max(0, barsX - 6 - Self.wordsX) : foldedWords, height: 30)
        let lineX = hasFoldedLine ? words.frame.maxX + 5 : 38 + openWordsWidth + 12
        // Folding, it fades out as it is.
        if isOpen || hasFoldedLine || line.frame.width == 0 {
            let width = hasFoldedLine ? max(0, playPause.frame.minX - 8 - lineX) : max(60, bounds.width - 3 * Self.openButtonWidth - 8 - lineX)
            // No half lamp at its end.
            line.frame = NSRect(x: lineX, y: 0, width: Theme.isDots ? (width / Dots.pitch).rounded(.down) * Dots.pitch : width, height: 30)
        }
        line.isHidden = !hasLine && !hasFoldedLine
        let single = artist.stringValue.isEmpty
        title.frame = NSRect(x: 0, y: (single ? 7 : 13 + Look.spread) + Look.raise, width: words.bounds.width, height: 17)
        artist.frame = NSRect(x: 0, y: 1 - Look.spread + Look.raiseLower, width: words.bounds.width, height: 14)
        placeBars()
        updateProgress()
    }

    /// In the dots theme no wider than what they say, so that the line begins right behind them.
    private var foldedWords: CGFloat {
        let most = Self.wordsWidth(bounds.width)
        return Theme.isCompact ? min(most, max(title.intrinsicContentSize.width, artist.intrinsicContentSize.width).rounded(.up) + 8) : most
    }

    /// Open, the buttons are drops of their own.
    private var footWidth: CGFloat {
        max(0, bounds.width - (Theme.isLight ? 0 : !Theme.isGlass ? 8 : isOpen ? 3 * Self.openButtonWidth + 2 : 0))
    }

    private var barsX: CGFloat { (isOpen ? previous : playPause).frame.minX + 6 - Self.barsRoom }

    private func placeBars() {
        withoutAnimation {
            stage.position = CGPoint(x: barsX, y: 0)
            for (i, bar) in bars.enumerated() {
                bar.bounds = CGRect(x: 0, y: 0, width: Self.barWidth, height: info?.isPlaying == true ? Self.rest(i) : Self.dot)
                bar.position = CGPoint(x: CGFloat(i) * 5, y: 15 + Look.raise)
            }
        }
    }

    // MARK: Stretching

    /// Takes the new frame as one piece: the cover leads, the words trail a little, and the
    /// buttons unfold from play and pause.
    func stretch(to new: NSRect, open: Bool, animated: Bool) {
        let views: [NSView] = [words, line] + buttons
        let opens = open && !isOpen, wasOpen = isOpen, hadLine = lineAlpha == 1, marks = line.marks
        let old = frame, oldFrames = views.map(\.frame), oldBars = stage.position.x, oldFoot = footWidth
        isOpen = open
        // The line under the finger is about to go.
        if !open, held != nil { letGo() }
        withoutAnimation {
            frame = new
            needsLayout = true
            layoutSubtreeIfNeeded()
        }
        scheduleTimer()
        guard animated, window != nil else {
            withoutAnimation {
                playPause.pane.opacity = open ? 1 : 0
                extras.forEach { $0.alphaValue = open ? 1 : 0 }
                line.alphaValue = lineAlpha
                stage.opacity = barsAlpha
                foot?.opacity = footAlpha
            }
            updateWave()
            return
        }
        for (i, view) in [next, previous].enumerated() {
            Motion.fade(view, to: open ? 1 : 0, open ? 0.2 : 0.12, delay: open ? 0.1 + 0.05 * Double(i) : 0)
        }
        updateWave()
        Motion.fade(line, to: lineAlpha, lineAlpha == 1 ? 0.3 : 0.1, delay: open ? 0.12 : 0)
        Motion.glide(stage, "opacity", to: CGFloat(barsAlpha), .ease(open ? 0.1 : 0.2), delay: open ? 0 : 0.12)
        foot.map { Motion.glide($0, "opacity", to: CGFloat(footAlpha), .ease(open ? 0.12 : 0.25), delay: open ? 0 : 0.1) }
        Motion.glide(playPause.pane, "opacity", to: open ? 1 : 0, .ease(open ? 0.25 : 0.3))
        guard !Motion.isReduced else { return }
        let edge: Motion.Pace = open == wasOpen ? LevelSlider.pace(opens: new.width < old.width)
            : open ? .spring(stiffness: 210, damping: 25) : .spring(stiffness: 150, damping: 20.5)
        Motion.slide(self, from: old, edge)
        if Theme.isGlass { foot?.come(by: oldFoot - footWidth - old.width + new.width, edge) }
        // Only a line that could be seen has a place to come from.
        let moves = open && wasOpen || Theme.isCompact && hadLine && lineAlpha == 1
        for (view, frame) in zip(views, oldFrames) where view !== line || moves { Motion.slide(view, from: frame, edge) }
        if moves { line.follow(marks, edge) }
        Motion.follow(stage, "position.x", by: oldBars - stage.position.x, edge)
        guard opens else { return }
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
    }

    // MARK: Progress

    /// Wakes up only while a song runs: at most once per second while the card is open, and every ten seconds
    /// at most for the line of a folded one.
    private func scheduleTimer() {
        timer?.invalidate()
        timer = nil
        guard isLive, isOpen || Theme.isLine || hasFoldedLine, let info, info.isPlaying, let duration = info.duration, duration > 0,
              info.elapsed != nil, elapsed(of: info) < duration else { return }
        let interval = max(isOpen ? 1 : 10, duration / Double(max(line.bounds.width, 100)) / SongLine.fineness)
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
        return max(0, info.isPlaying ? base + Date().timeIntervalSince(info.timestamp) * info.rate : base)
    }

    private func updateProgress() {
        guard hasLine, let info, let duration = info.duration else { foot?.show(1); line.show(1); return }
        if Theme.isLine { foot?.show(elapsed(of: info) / duration) }
        guard isOpen || hasFoldedLine, held == nil else { return }
        line.show(elapsed(of: info) / duration)
    }

    // MARK: Animations, each ends by itself

    private var mayMove: Bool { window != nil && !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion }

    /// Both leave from the heights the bars have right now, so they may follow each other at any moment.
    private func heights() -> [CGFloat] { bars.map { ($0.presentation() ?? $0).bounds.height } }

    /// The bars rise one after the other, dance and come to rest.
    func dance() {
        let start = heights()
        bars.forEach { $0.removeAnimation(forKey: "bars") }
        placeBars()
        guard mayMove, !isOpen else { return }
        let time = ProcessInfo.processInfo.isLowPowerModeEnabled ? 0.8 : Self.danceTime
        // There the song itself runs for a while.
        guard !Theme.isCompact else { return hasFoldedLine ? line.run(for: time) : () }
        let steps = Int(time * 5)
        for (i, bar) in bars.enumerated() {
            let film = CAKeyframeAnimation(keyPath: "bounds.size.height")
            film.values = (0...steps).map { step -> CGFloat in
                let now = Double(step) * time / Double(steps)
                let wave = 5 + CGFloat(abs(sin(Double(step) * 1.52 + Double(i) * 1.3) * cos(Double(step) * 0.56 + Double(i * i)))) * 17
                let rise = Self.smooth((now - 0.07 * Double(i)) / 0.35), end = Self.smooth((time - now) / 0.8)
                return start[i] + (Self.rest(i) + (wave - Self.rest(i)) * end - start[i]) * rise
            }
            film.calculationMode = .cubic
            film.duration = time
            // 20 pictures a second look just as lively at this size.
            film.preferredFrameRateRange = CAFrameRateRange(minimum: 15, maximum: 30, preferred: 24)
            bar.add(film, forKey: "bars")
        }
    }

    /// The bars sink into dots, one after the other.
    private func settle() {
        let start = heights()
        bars.forEach { $0.removeAnimation(forKey: "bars") }
        placeBars()
        guard mayMove, !isOpen, !Theme.isCompact else { return }
        for (i, bar) in bars.enumerated() {
            let sink = CABasicAnimation(keyPath: "bounds.size.height")
            sink.fromValue = start[i]
            sink.toValue = Self.dot
            sink.duration = 0.42
            sink.timingFunction = CAMediaTimingFunction(controlPoints: 0.35, 0, 0.15, 1)
            sink.beginTime = bar.convertTime(CACurrentMediaTime(), from: nil) + 0.045 * Double(i)
            sink.fillMode = .backwards
            bar.add(sink, forKey: "bars")
        }
    }

    private static func smooth(_ x: Double) -> CGFloat {
        let x = CGFloat(min(1, max(0, x)))
        return x * x * (3 - 2 * x)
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
