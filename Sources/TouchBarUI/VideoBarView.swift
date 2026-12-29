import AppKit
import QuartzCore
import Shared

/// A YouTube video over the whole bar: its picture, title or chapter, the line, what is left of it and when
/// it ends, ten seconds back and on, subtitles and speed. Under a finger the picture shows that place.
/// In full screen the ground is black and it stays. Nothing in here moves by itself.
/// Folded it lies exactly over the music card and looks like it, so opening and closing are one movement.
final class VideoBarView: NSView, Themed, Footed {
    var onTouch: (() -> Void)?
    /// The finger passed a step on the line; a new chapter counts as a touch.
    var onTick: (() -> Void)?
    var onPlayPause: (() -> Void)?
    /// A new place in the video, in seconds.
    var onSeek: ((Double) -> Void)?
    /// Asks for the picture of a place, in seconds.
    var onPreview: ((Double) -> Void)?
    var onCaptions: (() -> Void)?
    var onRate: ((Double) -> Void)?
    /// True only while it is on the bar and the display is awake.
    var isLive = false { didSet { if isLive != oldValue { refresh() } } }
    private(set) var isHeld = false
    private(set) var isOpen = false
    /// The parts keep their open places while the view folds over them.
    private var openWidth: CGFloat = 820
    private var extras: [NSView] { [line, left, end, back, forward, captions, speed] }

    /// The card's own ground, seen while folded, so that the two can swap unnoticed.
    /// Behind everything in the light theme.
    private let light = Foot(.element)
    var foot: Foot? { Theme.isVivid ? light : nil }
    private let cardGround = CALayer(), cover = CALayer(), mirrored = CALayer()
    private let picture = CALayer()
    private let title = VideoBarView.label(13, .semibold, 1, open: 14.5), detail = VideoBarView.label(11, .regular, 0.74, open: 10.5)
    private let left = VideoBarView.label(12, .semibold, 1), end = VideoBarView.label(11, .regular, 0.74)
    private let line = VideoLine()
    private let back = PillButton(symbol: "gobackward.10", label: "10 Sekunden zurück")
    private let forward = PillButton(symbol: "goforward.10", label: "10 Sekunden vor")
    private let playPause = PillButton(color: .clear)
    private let mark = PlayPauseMark()
    private let captions = PillButton(symbol: "captions.bubble", label: "Untertitel")
    private let speed = PillButton(color: .pill)

    private var info: NowPlayingInfo?
    /// What the player said last. It counts again once a tap has had time to arrive.
    private var reported: NowPlayingInfo?
    private var guess: Timer?
    private var details = VideoDetails()
    private var artwork: CGImage?, cardPicture: CGImage?, shown: CGImage?
    private var color = NSColor.pill
    private var timer: Timer?
    private var heldStep = 0
    private var heldChapter: Int?
    private var asked: Int?

    static let rates = [1, 1.25, 1.5, 2]
    private static var pictureSize: CGSize { Theme.isDots ? CGSize(width: 16 * Dots.pitch, height: Dots.height) : Theme.isGlass ? CGSize(width: 39, height: 22) : CGSize(width: 53, height: 30) }
    private static var pictureOrigin: CGPoint { Theme.isDots ? CGPoint(x: 0, y: Dots.foot) : Theme.isGlass ? CGPoint(x: 6, y: 4) : .zero }
    private static let button: CGFloat = 46
    private static let gap: CGFloat = 6

    init() {
        super.init(frame: NSRect(x: 0, y: 0, width: 820, height: 30))
        wantsLayer = true
        layer?.roundCorners(10)
        layer?.masksToBounds = true
        cardGround.anchorPoint = .zero
        cardGround.bounds = CGRect(x: 0, y: 0, width: 1010, height: 30)
        cover.anchorPoint = .zero
        cover.bounds = CGRect(origin: .zero, size: CoverGround.size)
        cardGround.addSublayer(cover)
        // The cover ends before the open width does; its mirror image goes on without an edge.
        mirrored.anchorPoint = .zero
        mirrored.bounds = cover.bounds
        mirrored.position = CGPoint(x: 2 * CoverGround.size.width, y: 0)
        mirrored.transform = CATransform3DMakeScale(-1, 1, 1)
        cardGround.addSublayer(mirrored)
        layer?.addSublayer(cardGround)
        light.isHidden = !Theme.isVivid
        layer?.addSublayer(light)
        picture.contentsGravity = .resizeAspectFill
        picture.masksToBounds = true
        picture.roundCorners(7)
        layer?.addSublayer(picture)
        [title, detail, left, end, line, back, playPause, forward, captions, speed].forEach(addSubview)
        left.alignment = .right
        end.alignment = .right
        playPause.addSubview(mark)
        for button in [back, playPause, forward, captions, speed] { button.onTouch = { [weak self] in self?.onTouch?() }; button.isBare = true }
        playPause.onPress = { [weak self] in self?.toggle() }
        back.onPress = { [weak self] in self?.skip(-10) }
        forward.onPress = { [weak self] in self?.skip(10) }
        captions.onPress = { [weak self] in
            guard let self, var next = self.info, let on = next.video?.captions else { return }
            next.video?.captions = !on
            self.expect(next)
            self.onCaptions?()
        }
        speed.onPress = { [weak self] in
            guard let self, var next = self.info else { return }
            let rate = Self.rates.first { $0 > next.rate + 0.01 } ?? Self.rates[0]
            let now = Date()
            next.elapsed = next.position(at: now)
            next.timestamp = now
            next.rate = rate
            self.expect(next)
            self.onRate?(rate)
        }
        extras.forEach { $0.alphaValue = 0 }
        line.onHold = { [weak self] in self?.hold($0) }
        line.onLeave = { [weak self] in self?.leave(lifted: $0) }
    }

    @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }

    private static func label(_ size: CGFloat, _ weight: NSFont.Weight, _ alpha: CGFloat, open: CGFloat? = nil) -> NSTextField {
        Label(size, weight, NSColor(white: 1, alpha: alpha), digits: true, open: open)
    }

    // MARK: Content

    func show(_ new: NowPlayingInfo) {
        guard new != reported else { return }
        reported = new
        // Old news from before the tap.
        if guess != nil, new.title == info?.title, !NowPlayingInfo.agrees(new, info) { return }
        guess?.invalidate()
        guess = nil
        apply(new)
    }

    func show(_ new: VideoDetails?) {
        details = new ?? VideoDetails()
        refresh()
    }

    func themeChanged() {
        paint()
        setPicture(shown, fades: false, isPreview: isHeld)
        needsLayout = true
    }

    func show(artwork new: CGImage?, ground: CGImage? = nil, color: NSColor) {
        artwork = new
        cardPicture = ground
        self.color = color
        paint()
        if !isHeld { setPicture(new) }
    }

    /// The picture of a place under the finger.
    func show(preview: CGImage) {
        if isHeld { setPicture(preview, fades: false, isPreview: true) }
    }

    private func setPicture(_ image: CGImage?, fades: Bool = true, isPreview: Bool = false) {
        shown = image
        // A place under the finger has to be recognised, so it stays sharp.
        let isDots = Theme.isDots && !isPreview && image != nil
        withoutAnimation {
            picture.contents = isDots ? image.flatMap { Dots.coarse($0, Self.pictureSize) } : image
            picture.magnificationFilter = isDots ? .nearest : .linear
            picture.mask = isDots ? Dots.mask(foot: 0) : nil
            picture.cornerRadius = isDots ? 0 : Theme.hasFoot ? 4 : 7
            picture.backgroundColor = image == nil ? NSColor.pill.cgColor : nil
        }
        guard fades, window != nil, !Motion.isReduced else { return }
        let fade = CATransition()
        fade.duration = 0.25
        picture.add(fade, forKey: "picture")
    }

    /// Black in the dark of a cinema, otherwise a shade of the picture.
    private func paint() {
        withoutAnimation {
            layer?.cornerRadius = Look.radius(10)
            layer?.masksToBounds = !Theme.isLight
            light.color = Look.glow(color).cgColor
            light.end = Look.next(Look.glow(color), by: 0.1).cgColor
            light.arrange()
            light.isHidden = !Theme.isVivid
            for layer in [cover, mirrored] { layer.contents = Theme.hasTiles ? cardPicture : nil }
            cardGround.backgroundColor = Theme.hasTiles ? color.cgColor : .black
        }
        let ground = info?.video?.isFullscreen == true || !Theme.hasTiles ? NSColor.black : color.blended(withFraction: 0.45, of: .black) ?? color
        // Black would cut off the light of the key beside it.
        withoutAnimation { layer?.backgroundColor = Theme.isVivid ? nil : ground.cgColor }
    }

    /// Shows at once what a tap will bring; if the player does not follow, its own word counts again.
    private func expect(_ next: NowPlayingInfo) {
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
    }

    private func apply(_ new: NowPlayingInfo) {
        let old = info
        info = new
        // The finger was on another video.
        if new.title != old?.title, isHeld { line.dropTouch() }
        if new.isPlaying != old?.isPlaying {
            mark.show(pause: new.isPlaying, animated: old != nil && window != nil && !Motion.isReduced)
            playPause.setAccessibilityLabel(new.isPlaying ? "Pause" : "Wiedergabe")
        }
        if new.video != old?.video || old == nil {
            let on = new.video?.captions
            captions.setSymbol("captions.bubble", label: on == true ? "Untertitel aus" : "Untertitel an")
            captions.fillColor = on == true ? .pillPressed : .pill
            enable(captions, on != nil)
            paint()
        }
        if new.rate != old?.rate {
            let text = new.rate == 1 ? "1×" : new.rate.formatted(.number.precision(.fractionLength(0...2)).locale(Locale(identifier: "de_DE"))) + "×"
            speed.setContent(title: text, symbol: nil, fontSize: 13)
            speed.setAccessibilityLabel("Tempo \(text)")
            speed.fillColor = new.rate == 1 ? .pill : .pillPressed
        }
        if (new.duration == nil) != (old?.duration == nil) { needsLayout = true }
        refresh()
    }

    private var hasLine: Bool { (info?.duration ?? 0) > 0 && info?.elapsed != nil }

    private func chapter(at seconds: Double) -> Int? { details.chapters.lastIndex { $0.start <= seconds + 0.05 } }

    /// The line, the words and the time that is left.
    private func refresh() {
        timer?.invalidate()
        timer = nil
        guard let info else { return }
        if line.isHidden == hasLine { needsLayout = true }
        line.isHidden = !hasLine
        enable(back, hasLine)
        enable(forward, hasLine)
        guard hasLine, let duration = info.duration, let position = info.position(at: Date()) else {
            write(info.title, info.artist)
            left.stringValue = info.video?.isLive == true ? "LIVE" : ""
            end.stringValue = ""
            return
        }
        line.show(details, duration: duration)
        guard !isHeld else { return }
        line.show(position / duration)
        if isOpen, let i = chapter(at: position), !details.chapters[i].title.isEmpty { write(details.chapters[i].title, info.title) }
        else { write(info.title, info.artist) }
        let rest = max(0, duration - position) / info.rate
        left.stringValue = Self.left(rest)
        end.stringValue = info.isPlaying ? "bis \(NowView.clock(Date() + rest))" : "Pause"
        schedule(rest: rest, duration: duration, position: position)
    }

    private func write(_ first: String, _ second: String) {
        if title.stringValue != first { title.stringValue = first }
        if detail.stringValue != second { detail.stringValue = second; needsLayout = true }
    }

    static func left(_ seconds: Double) -> String {
        let minutes = Int((seconds / 60).rounded(.up))
        if minutes < 60 { return "noch \(max(1, minutes)) Min." }
        return "noch \(minutes / 60):\(String(format: "%02d", minutes % 60)) Std."
    }

    static func clock(_ seconds: Double) -> String {
        let all = Int(seconds), rest = String(format: "%02d", all % 60)
        return all < 3600 ? "\(all / 60):\(rest)" : "\(all / 3600):\(String(format: "%02d", all / 60 % 60)):\(rest)"
    }

    /// Wakes up only when something would look different: the handle by a point, the next minute or chapter.
    private func schedule(rest: Double, duration: Double, position: Double) {
        guard isLive, info?.isPlaying == true, rest > 0, let rate = info?.rate else { return }
        var wait = max(2, duration / rate / Double(max(line.bounds.width, 100)))
        wait = min(wait, max(1, rest.truncatingRemainder(dividingBy: 60)))
        if let next = details.chapters.first(where: { $0.start > position + 0.05 }) { wait = min(wait, max(0.5, (next.start - position) / rate)) }
        let timer = Timer(timeInterval: wait, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated { self?.refresh() }
        }
        timer.tolerance = wait * 0.2
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    // MARK: Taps

    private func toggle() {
        guard var next = info else { return }
        let now = Date()
        next.elapsed = next.position(at: now)
        next.timestamp = now
        next.isPlaying.toggle()
        expect(next)
        onPlayPause?()
    }

    /// Several taps in a row add up.
    private func skip(_ seconds: Double) {
        guard let position = info?.position(at: Date()) else { return }
        go(to: position + seconds)
        let button = seconds < 0 ? back : forward
        if window != nil, !Motion.isReduced { button.layer.map { Motion.follow($0, "position.x", by: seconds < 0 ? -5 : 5, .spring(stiffness: 420, damping: 14)) } }
    }

    private func go(to place: Double) {
        guard var next = info, let duration = next.duration else { return }
        // Just before the end, or the next video would start.
        let place = min(max(0, place), max(0, duration - 1))
        next.elapsed = place
        next.timestamp = Date()
        expect(next)
        onSeek?(place)
    }

    // MARK: A finger on the line

    private func hold(_ fraction: Double) {
        guard let duration = info?.duration else { return }
        let place = fraction * duration, chapter = chapter(at: place), step = Int(fraction * 24)
        if !isHeld {
            isHeld = true
            timer?.invalidate()
            timer = nil
            swapWords()
            onTouch?()
        } else if chapter != heldChapter { onTouch?() } else if step != heldStep { onTick?() }
        heldChapter = chapter
        heldStep = step
        let name = chapter.map { details.chapters[$0].title } ?? ""
        write(Self.clock(place), name.isEmpty ? "von \(Self.clock(duration))" : name)
        // One request per point of the line at most.
        let point = Int(fraction * Double(max(1, line.bounds.width)))
        if point != asked { asked = point; onPreview?(place) }
    }

    private func leave(lifted: Bool) {
        guard isHeld else { return }
        isHeld = false
        asked = nil
        swapWords()
        setPicture(artwork)
        if lifted, let duration = info?.duration { go(to: line.fraction * duration) } else { refresh() }
    }

    // MARK: Places

    override func hitTest(_ point: NSPoint) -> NSView? {
        guard isOpen, let hit = super.hitTest(point) else { return nil }
        return fading.contains { $0.alphaValue == 0 && hit.isDescendant(of: $0) } ? self : hit
    }

    private var fading: [NSView] { [title, detail, playPause] + extras }

    /// Takes the new frame as one piece: picture, words and pause travel between their places here and on the
    /// card, and the other keys come out of pause and go back under it. Open already, it only makes room.
    func fold(open: Bool, to new: NSRect, animated: Bool, pace: Motion.Pace? = nil) {
        let stays = open && isOpen
        let buttons = [back, forward, captions, speed], times = [left, end]
        let travellers: [NSView] = [title, detail, playPause] + buttons + (stays ? times : [])
        let old = frame, oldFrames = travellers.map(\.frame), oldPicture = picture.frame, oldLine = line.frame
        let alphas = fading.map(\.alphaValue)
        if !open { dropTouches() }
        isOpen = open
        withoutAnimation {
            frame = new
            refresh()
            needsLayout = true
            layoutSubtreeIfNeeded()
        }
        guard animated, window != nil else {
            if !stays { withoutAnimation { cardGround.opacity = open ? 0 : 1 } }
            return
        }
        if !stays { Motion.glide(cardGround, "opacity", to: open ? 0 : 1, .ease(open ? 0.3 : 0.24), delay: open ? 0.04 : 0.02) }
        for (view, alpha) in zip(fading, alphas) where view.alphaValue != alpha {
            let shows = view.alphaValue > alpha
            withoutAnimation { view.alphaValue = alpha }
            let turn = buttons.firstIndex { $0 === view }.map { 0.06 + 0.03 * Double($0) } ?? 0.1
            Motion.fade(view, to: shownAlpha(view), shows ? 0.22 : 0.08, delay: shows ? turn : 0)
        }
        guard !Motion.isReduced else { return }
        let pace = pace ?? Self.pace(opens: open)
        Motion.slide(self, from: old, pace)
        for (view, frame) in zip(travellers, oldFrames) where view.frame != frame { Motion.slide(view, from: frame, pace) }
        let more = oldPicture.width - picture.frame.width
        Motion.follow(picture, "bounds.size.height", by: oldPicture.height - picture.frame.height, pace)
        Motion.follow(picture, "position.y", by: oldPicture.midY - picture.frame.midY, pace)
        Motion.follow(picture, "bounds.size.width", by: more, pace)
        Motion.follow(picture, "position.x", by: more / 2, pace)
        if stays, let layer = line.layer, line.frame.width > 1 {
            // Drawn anew for its width, so it starts stretched or squeezed.
            Motion.follow(layer, "position.x", by: oldLine.minX - line.frame.minX, pace)
            Motion.follow(layer, "transform.scale.x", by: oldLine.width / line.frame.width - 1, pace)
        }
        guard open, !stays else { return }
        line.rise()
        for (i, view) in buttons.enumerated() where view.alphaValue > 0 {
            view.layer.map { Motion.grow($0, from: 0.6, .spring(stiffness: 260, damping: 18), delay: 0.06 + 0.03 * Double(i)) }
        }
    }

    static func pace(opens: Bool) -> Motion.Pace {
        opens ? .spring(stiffness: 210, damping: 25) : .spring(stiffness: 150, damping: 20.5)
    }

    // What fits. Beside brightness and volume the words give way to the line; under a finger
    // they take the place of the keys.
    private var isNarrow: Bool { openWidth < 760 }
    private var wordsAreAside: Bool { isNarrow && hasLine }
    private var wordsCoverKeys: Bool { wordsAreAside && isHeld }

    private func fits(_ view: NSView) -> Bool {
        if view === speed || view === captions { return openWidth >= 560 }
        if view === left || view === end { return openWidth >= 430 }
        if view === back || view === forward { return openWidth >= 200 }
        return view !== line || openWidth >= 240
    }

    private func shownAlpha(_ view: NSView) -> CGFloat {
        if view === title || view === detail { return isOpen && wordsAreAside && !isHeld ? 0 : 1 }
        if view === playPause { return wordsCoverKeys ? 0 : 1 }
        guard isOpen, fits(view), view === line || !wordsCoverKeys else { return 0 }
        return (view as? PillButton)?.isEnabled == false ? 0.35 : 1
    }

    /// The finger comes or goes: words and keys change places.
    private func swapWords() {
        guard wordsAreAside else { return }
        let alphas = fading.map(\.alphaValue)
        withoutAnimation {
            needsLayout = true
            layoutSubtreeIfNeeded()
        }
        guard window != nil else { return }
        // The words leave at once, or they would lie over the line.
        for (view, alpha) in zip(fading, alphas) where view.alphaValue > alpha {
            withoutAnimation { view.alphaValue = alpha }
            Motion.fade(view, to: shownAlpha(view), 0.14)
        }
    }

    /// Like `setAvailable`, but a folded key stays invisible.
    private func enable(_ button: PillButton, _ on: Bool) {
        guard button.isEnabled != on else { return }
        button.isEnabled = on
        button.alphaValue = shownAlpha(button)
    }

    override func layout() {
        super.layout()
        foot?.place(bounds)
        let height = bounds.height
        if isOpen { openWidth = bounds.width }
        withoutAnimation { picture.frame = isOpen ? CGRect(origin: Self.pictureOrigin, size: Self.pictureSize) : MusicCard.coverPlace }
        let width: CGFloat = isNarrow ? 40 : Self.button
        var x = openWidth
        for button in [speed, captions, forward, playPause, back] {
            // Without room it waits under its neighbour.
            guard button === playPause || fits(button) else { button.frame = NSRect(x: x - width, y: 0, width: width, height: height); continue }
            x -= width
            button.frame = NSRect(x: x, y: 0, width: width, height: height)
            x -= Self.gap
        }
        let time: CGFloat = 102, start = Self.pictureOrigin.x + Self.pictureSize.width + 8
        if fits(left) { x -= time }
        left.frame = NSRect(x: x, y: 13 + Look.raise, width: time - 2, height: 16)
        end.frame = NSRect(x: x, y: 1 + Look.raiseLower, width: time - 2, height: 14)
        x -= 10
        // Without a line the words get its place.
        let words = hasLine ? min(150, ((x - start) * 0.34).rounded()) : max(0, x - start)
        let lineX = wordsAreAside ? start : start + words + 10
        line.frame = NSRect(x: lineX, y: 0, width: max(40, x - lineX), height: height)
        let single = detail.stringValue.isEmpty
        var place = NSRect(x: start, y: 0, width: words, height: 0)
        if !isOpen {
            // Folded: the places on the card.
            place = NSRect(x: MusicCard.wordsX, y: 0, width: MusicCard.wordsWidth(bounds.width), height: 0)
            for button in [speed, captions, forward, playPause, back] {
                button.frame = NSRect(x: bounds.width - Self.button, y: 0, width: Self.button, height: height)
            }
        } else if wordsCoverKeys {
            place = NSRect(x: line.frame.maxX + 12, y: 0, width: max(0, openWidth - line.frame.maxX - 20), height: 0)
        }
        title.frame = NSRect(x: place.minX, y: (single ? 7 : 13) + Look.raise, width: place.width, height: 17)
        detail.frame = NSRect(x: place.minX, y: 1 + Look.raiseLower, width: place.width, height: 14)
        mark.setFrameOrigin(NSPoint(x: ((playPause.frame.width - mark.frame.width) / 2).rounded(), y: (height - mark.frame.height) / 2 - Look.raise))
        withoutAnimation {
            for view in fading where view.alphaValue != shownAlpha(view) { view.alphaValue = shownAlpha(view) }
        }
    }
}

private extension NowPlayingInfo {
    /// The player has done what a tap asked for.
    static func agrees(_ a: NowPlayingInfo, _ b: NowPlayingInfo?) -> Bool {
        guard let b, a.isPlaying == b.isPlaying, a.rate == b.rate, a.video?.captions == b.video?.captions,
              a.duration == b.duration else { return false }
        guard let x = a.position(at: a.timestamp), let y = b.position(at: a.timestamp) else { return a.elapsed == b.elapsed }
        return abs(x - y) < 2
    }
}
