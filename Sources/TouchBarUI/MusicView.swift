import AppKit
import Shared

/// The large music display: close, artwork with title, artist and progress, three controls.
final class MusicView: NSStackView {
    let close = PillButton(symbol: "xmark", label: "Schließen", color: .pillStrong)
    let previous = PillButton(symbol: "backward.fill", label: "Zurück")
    let playPause = PillButton(symbol: "play.fill", label: "Wiedergabe")
    let next = PillButton(symbol: "forward.fill", label: "Weiter")

    private let card = NSView()
    private let artwork = ArtworkView(cornerRadius: 7)
    private let titleLabel = MusicView.label(size: 13, weight: .semibold, white: 1)
    private let artistLabel = MusicView.label(size: 11, weight: .regular, white: 0.78)
    private let track = CALayer()
    private let fill = CALayer()

    private var info: NowPlayingInfo?
    private var timer: Timer?
    /// Set by the presenter: true only while this view is on the bar and the display is awake.
    var isLive = false { didSet { if isLive != oldValue { updateProgress(); scheduleTimer() } } }

    init() {
        super.init(frame: .zero)
        orientation = .horizontal
        distribution = .fill
        spacing = 6

        card.wantsLayer = true
        card.layer?.roundCorners(9)
        card.layer?.masksToBounds = true
        track.backgroundColor = NSColor(white: 1, alpha: 0.22).cgColor
        fill.backgroundColor = NSColor(white: 1, alpha: 0.9).cgColor
        card.layer?.addSublayer(track)
        card.layer?.addSublayer(fill)

        let text = NSStackView(views: [titleLabel, artistLabel])
        text.orientation = .horizontal
        text.alignment = .firstBaseline
        text.spacing = 8
        for view in [artwork, text] {
            view.translatesAutoresizingMaskIntoConstraints = false
            card.addSubview(view)
        }
        for button in [close, previous, playPause, next] {
            button.widthAnchor.constraint(equalToConstant: button === close ? 40 : 52).isActive = true
            button.setContentHuggingPriority(.required, for: .horizontal)
        }
        titleLabel.setContentCompressionResistancePriority(.init(3), for: .horizontal)
        artistLabel.setContentCompressionResistancePriority(.init(2), for: .horizontal)
        NSLayoutConstraint.activate([
            card.heightAnchor.constraint(equalToConstant: 30),
            artwork.leadingAnchor.constraint(equalTo: card.leadingAnchor),
            artwork.topAnchor.constraint(equalTo: card.topAnchor),
            artwork.bottomAnchor.constraint(equalTo: card.bottomAnchor),
            artwork.widthAnchor.constraint(equalToConstant: 30),
            text.leadingAnchor.constraint(equalTo: artwork.trailingAnchor, constant: 10),
            text.trailingAnchor.constraint(lessThanOrEqualTo: card.trailingAnchor, constant: -10),
            text.centerYAnchor.constraint(equalTo: card.centerYAnchor, constant: -1),
        ])
        [close, card, ButtonGroup([previous, playPause, next])].forEach(addArrangedSubview)
        fillWidth(self)
    }

    @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }

    private static func label(size: CGFloat, weight: NSFont.Weight, white: CGFloat) -> NSTextField {
        let label = NSTextField(labelWithString: "")
        label.font = .systemFont(ofSize: size, weight: weight)
        label.textColor = NSColor(white: white, alpha: 1)
        label.lineBreakMode = .byTruncatingTail
        return label
    }

    func show(_ new: NowPlayingInfo) {
        guard new != info else { return }
        if new.title != info?.title { titleLabel.stringValue = new.title }
        if new.artist != info?.artist { artistLabel.stringValue = new.artist }
        if new.isPlaying != info?.isPlaying {
            playPause.setSymbol(new.isPlaying ? "pause.fill" : "play.fill",
                                label: new.isPlaying ? "Pause" : "Wiedergabe")
        }
        info = new
        updateProgress()
        scheduleTimer()
    }

    func show(_ style: ArtworkStyle) {
        artwork.show(style)
        withoutAnimation { card.layer?.backgroundColor = style.color.cgColor }
    }

    override func layout() {
        super.layout()
        updateProgress()
    }

    // MARK: Progress

    private var barWidth: CGFloat { max(0, card.bounds.width - 40 - 10) }

    private func scheduleTimer() {
        timer?.invalidate()
        timer = nil
        guard isLive, let info, info.isPlaying, let duration = info.duration, duration > 0,
              info.elapsed != nil, elapsed(of: info) < duration else { return }
        // At most once per second, and less often when a second would not move the line by half a point.
        let interval = max(1, duration / Double(max(barWidth, 100) * 2))
        let timer = Timer(timeInterval: interval, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.tick() }
        }
        timer.tolerance = interval * 0.3
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    private func tick() {
        updateProgress()
        // Track over and no news from the player: stop waking up.
        if let info, let duration = info.duration, elapsed(of: info) >= duration { scheduleTimer() }
    }

    private func elapsed(of info: NowPlayingInfo) -> Double {
        let base = info.elapsed ?? 0
        return max(0, info.isPlaying ? base + Date().timeIntervalSince(info.timestamp) : base)
    }

    private func updateProgress() {
        let known = (info?.duration ?? 0) > 0 && info?.elapsed != nil
        var width: CGFloat = 0
        if known, let info, let duration = info.duration {
            width = (barWidth * min(1, elapsed(of: info) / duration) * 2).rounded() / 2
        }
        let trackFrame = CGRect(x: 40, y: 2, width: barWidth, height: 2)
        let fillFrame = CGRect(x: 40, y: 2, width: width, height: 2)
        guard track.frame != trackFrame || fill.frame != fillFrame || track.isHidden == known else { return }
        withoutAnimation {
            track.isHidden = !known
            fill.isHidden = !known
            track.frame = trackFrame
            fill.frame = fillFrame
        }
    }
}
