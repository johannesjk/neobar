import AppKit
import QuartzCore
import Shared

/// A YouTube video over the whole bar: its picture, title or chapter, the line, what is left of it and when
/// it ends, ten seconds back and on, subtitles and speed. Under a finger the picture shows that place.
/// In full screen the ground is black and it stays. Nothing in here moves by itself.
final class VideoBarView: NSView {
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

    private let picture = CALayer()
    private let title = VideoBarView.label(13, .semibold, 1), detail = VideoBarView.label(11, .regular, 0.74)
    private let left = VideoBarView.label(12, .semibold, 1), end = VideoBarView.label(11, .regular, 0.74)
    private let line = VideoLine()
    private let back = PillButton(symbol: "gobackward.10", label: "10 Sekunden zurück")
    private let forward = PillButton(symbol: "goforward.10", label: "10 Sekunden vor")
    private let playPause = PillButton(color: .pillStrong)
    private let mark = PlayPauseMark()
    private let captions = PillButton(symbol: "captions.bubble", label: "Untertitel")
    private let speed = PillButton(color: .pill)

    private var info: NowPlayingInfo?
    /// What the player said last. It counts again once a tap has had time to arrive.
    private var reported: NowPlayingInfo?
    private var guess: Timer?
    private var details = VideoDetails()
    private var artwork: CGImage?
    private var color = NSColor.pill
    private var timer: Timer?
    private var heldStep = 0
    private var heldChapter: Int?
    private var asked: Int?

    static let rates = [1, 1.25, 1.5, 2]
    private static let pictureSize = CGSize(width: 53, height: 30)
    private static let button: CGFloat = 46
    private static let gap: CGFloat = 6

    init() {
        super.init(frame: NSRect(x: 0, y: 0, width: 820, height: 30))
        wantsLayer = true
        layer?.roundCorners(10)
        layer?.masksToBounds = true
        picture.contentsGravity = .resizeAspectFill
        picture.masksToBounds = true
        picture.roundCorners(7)
        layer?.addSublayer(picture)
        [title, detail, left, end, line, back, playPause, forward, captions, speed].forEach(addSubview)
        left.alignment = .right
        end.alignment = .right
        playPause.addSubview(mark)
        for button in [back, playPause, forward, captions, speed] { button.onTouch = { [weak self] in self?.onTouch?() } }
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
        line.onHold = { [weak self] in self?.hold($0) }
        line.onLeave = { [weak self] in self?.leave(lifted: $0) }
    }

    @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }

    private static func label(_ size: CGFloat, _ weight: NSFont.Weight, _ alpha: CGFloat) -> NSTextField {
        let label = NSTextField(labelWithString: "")
        label.font = .monospacedDigitSystemFont(ofSize: size, weight: weight)
        label.textColor = NSColor(white: 1, alpha: alpha)
        label.lineBreakMode = .byTruncatingTail
        return label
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

    func show(artwork new: CGImage?, color: NSColor) {
        artwork = new
        self.color = color
        paint()
        if !isHeld { setPicture(new) }
    }

    /// The picture of a place under the finger.
    func show(preview: CGImage) {
        if isHeld { setPicture(preview, fades: false) }
    }

    private func setPicture(_ image: CGImage?, fades: Bool = true) {
        withoutAnimation {
            picture.contents = image
            picture.backgroundColor = image == nil ? NSColor.pill.cgColor : nil
        }
        guard fades, window != nil, !Motion.isReduced else { return }
        let fade = CATransition()
        fade.duration = 0.25
        picture.add(fade, forKey: "picture")
    }

    /// Black in the dark of a cinema, otherwise a shade of the picture.
    private func paint() {
        let ground = info?.video?.isFullscreen == true ? NSColor.black : color.blended(withFraction: 0.45, of: .black) ?? color
        withoutAnimation { layer?.backgroundColor = ground.cgColor }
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
            captions.setAvailable(on != nil)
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
        line.isHidden = !hasLine
        back.setAvailable(hasLine)
        forward.setAvailable(hasLine)
        guard hasLine, let duration = info.duration, let position = info.position(at: Date()) else {
            write(info.title, info.artist)
            left.stringValue = info.video?.isLive == true ? "LIVE" : ""
            end.stringValue = ""
            return
        }
        line.show(details, duration: duration)
        guard !isHeld else { return }
        line.show(position / duration)
        if let i = chapter(at: position), !details.chapters[i].title.isEmpty { write(details.chapters[i].title, info.title) }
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
        setPicture(artwork)
        if lifted, let duration = info?.duration { go(to: line.fraction * duration) } else { refresh() }
    }

    // MARK: Places

    /// The hill rises and the keys come in one after the other.
    func unfold() {
        guard window != nil, !Motion.isReduced else { return }
        line.rise()
        for (i, button) in [back, playPause, forward, captions, speed].enumerated() {
            button.layer.map { Motion.grow($0, from: 0.6, .spring(stiffness: 260, damping: 18), delay: 0.04 * Double(i)) }
        }
    }

    override func layout() {
        super.layout()
        let height = bounds.height
        withoutAnimation { picture.frame = CGRect(origin: .zero, size: Self.pictureSize) }
        var x = bounds.width
        for button in [speed, captions, forward, playPause, back] {
            x -= Self.button
            button.frame = NSRect(x: x, y: 0, width: Self.button, height: height)
            x -= Self.gap
        }
        mark.setFrameOrigin(NSPoint(x: ((Self.button - mark.frame.width) / 2).rounded(), y: (height - mark.frame.height) / 2))
        let time: CGFloat = 102, start = Self.pictureSize.width + 8
        x -= time
        left.frame = NSRect(x: x, y: 13, width: time - 2, height: 16)
        end.frame = NSRect(x: x, y: 1, width: time - 2, height: 14)
        x -= 10
        // Without a line the words get its place.
        let words = hasLine ? min(150, ((x - start) * 0.34).rounded()) : max(0, x - start)
        let single = detail.stringValue.isEmpty
        title.frame = NSRect(x: start, y: single ? 7 : 13, width: words, height: 16)
        detail.frame = NSRect(x: start, y: 1, width: words, height: 14)
        line.frame = NSRect(x: start + words + 10, y: 0, width: max(40, x - start - words - 10), height: height)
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
