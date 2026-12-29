import AppKit
import QuartzCore
import Shared

/// Music in the home bar: cover, song and artist, bars that dance, play and pause.
/// The bars dance for a few seconds when a song starts and then rest, so music costs nothing by itself.
final class MusicCard: NSView {
    var onOpen: (() -> Void)?
    var onTouch: (() -> Void)? { didSet { playPause.onTouch = onTouch } }
    let playPause = PillButton(color: .clear)

    private let artwork = ArtworkView(cornerRadius: 7)
    private let title = MusicCard.label(13, .semibold, 1)
    private let artist = MusicCard.label(11, .regular, 0.78)
    private let words = NSView()
    private let bars = (0..<5).map { _ in CALayer() }
    private var info: NowPlayingInfo?

    private static let buttonWidth: CGFloat = 46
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
        [artwork, words, playPause].forEach(addSubview)
        for bar in bars {
            bar.backgroundColor = NSColor(white: 1, alpha: 0.92).cgColor
            bar.cornerRadius = Self.barWidth / 2
            layer?.addSublayer(bar)
        }
        let click = NSClickGestureRecognizer(target: self, action: #selector(tapped))
        click.allowedTouchTypes = .direct
        addGestureRecognizer(click)
        addGestureRecognizer(TouchSensor { [weak self] in
            guard let self, !self.playPause.isHighlighted else { return }
            self.onTouch?()
        })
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

    @objc private func tapped(_ click: NSClickGestureRecognizer) {
        if click.location(in: self).x < playPause.frame.minX { onOpen?() }
    }

    func show(_ new: NowPlayingInfo) {
        let old = info
        info = new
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
        playPause.frame = NSRect(x: bounds.width - Self.buttonWidth, y: 0, width: Self.buttonWidth, height: 30)
        let end = playPause.frame.minX - 30
        words.frame = NSRect(x: 38, y: 0, width: max(0, end - 38), height: 30)
        let single = artist.stringValue.isEmpty
        title.frame = NSRect(x: 0, y: single ? 7 : 13, width: words.bounds.width, height: 16)
        artist.frame = NSRect(x: 0, y: 1, width: words.bounds.width, height: 14)
        placeBars()
    }

    private func placeBars() {
        let start = playPause.frame.minX - 26
        withoutAnimation {
            for (i, bar) in bars.enumerated() {
                bar.bounds = CGRect(x: 0, y: 0, width: Self.barWidth, height: info?.isPlaying == true ? Self.rest[i] : 4)
                bar.position = CGPoint(x: start + CGFloat(i) * 5, y: 15)
            }
        }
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
