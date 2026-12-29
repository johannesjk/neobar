import AppKit
import QuartzCore
import Shared

/// The pot figure with the usage display. The layout follows the width of the view, see `CompanionForm`.
///
/// Everything on screen is a finished bitmap in one of two layers. An activity change plays a few
/// pre-drawn frames once; after that there is nothing left to run.
@MainActor public final class ClaudeCompanion: ClaudeCompanionRendering {
    public var view: NSView { companionView }

    /// Age from which the numbers are dimmed.
    public var staleAfter: TimeInterval = 15 * 60 { didSet { refreshUsage() } }

    static let framesPerSecond: CGFloat = 15
    /// Claude can switch between thinking and tools every second; those changes then swap the still only.
    private static let quietInterval: CFTimeInterval = 4
    private static let blinkInterval: CFTimeInterval = 90
    private static let noticeDuration: TimeInterval = 5

    private let companionView = CompanionView()
    private var activity = ClaudeActivity.sleeping
    private var usage: ClaudeUsage?
    private var stills: [ClaudeActivity: CGImage] = [:]
    private var lastMotion: CFTimeInterval = 0
    private var expiry: Timer?
    private var notice: ClaudeNotice?
    private var noticeEnd: Timer?
    /// What the figure layer shows, and the animation that led there.
    private var shown: (activity: ClaudeActivity, tag: NoticeTag?)?
    private var motion: (keys: [(at: CGFloat, pose: Pose)], start: CFTimeInterval)?
    private var shownText: Text?
    private struct Text: Equatable { var face: UsageFace, tag: NoticeTag?, activity: ClaudeActivity? }

    public init() {
        redraw()
        companionView.onFormChange = { [weak self] in self?.redraw() }
        companionView.onAppear = { [weak self] in self?.refreshUsage() }
    }

    deinit { MainActor.assumeIsolated { expiry?.invalidate(); noticeEnd?.invalidate() } }

    public func setActivity(_ new: ClaudeActivity) {
        let repeated = new == activity
        activity = new
        if repeated, notice == nil, new == .thinking || new == .usingTool,
           CACurrentMediaTime() - lastMotion > Self.blinkInterval, mayMove(into: new) {
            var shut = Pose.rest(new)
            shut.eyes = .closed
            shut.grow = 0.88
            shut.spin = 14
            play(Theme.isPlain ? [(0, .rest(new)), (0.2, shut), (0.5, .rest(new))] : [(0, shut), (0.13, shut), (0.2, .rest(new))])
        }
        refreshFigure()
        refreshUsage()
    }

    /// Announces which project the figure reacts to. While it is up, its activity decides the pose, so the
    /// order of `setActivity` and `setNotice` does not matter; afterwards the last activity shows again.
    public func setNotice(_ new: ClaudeNotice?) {
        noticeEnd?.invalidate()
        noticeEnd = nil
        notice = new
        if let new, !new.staysVisible {
            let timer = Timer(timeInterval: Self.noticeDuration, repeats: false) { [weak self] _ in
                MainActor.assumeIsolated { self?.setNotice(nil) }
            }
            timer.tolerance = 0.5
            RunLoop.main.add(timer, forMode: .common)
            noticeEnd = timer
        }
        refreshFigure()
        refreshUsage()
    }

    public func setUsage(_ new: ClaudeUsage?) {
        usage = new
        refreshUsage()
    }

    /// Draws everything anew in the theme that is now current.
    public func themeChanged() {
        companionView.soften()
        redraw()
    }

    private func redraw() {
        stills = [:]
        shown = nil
        motion = nil
        shownText = nil
        refreshFigure()
        refreshUsage()
    }

    // MARK: Figure

    private func mayMove(into new: ClaudeActivity) -> Bool {
        guard companionView.window != nil, !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else { return false }
        switch new {
        case .sleeping: return false
        case .waitingForUser, .finished, .failed: return true
        case .thinking, .usingTool:
            return !ProcessInfo.processInfo.isLowPowerModeEnabled
                && CACurrentMediaTime() - lastMotion > Self.quietInterval
        }
    }

    private func refreshFigure() {
        let next = (activity: notice?.activity ?? activity, tag: notice.map(NoticeTag.init))
        guard let old = shown else {
            shown = next
            setStill()
            return
        }
        guard next.activity != old.activity || next.tag != old.tag else { return }
        shown = next
        let running = motion.map { CACurrentMediaTime() - $0.start < Double($0.keys.last?.at ?? 0) } ?? false
        if next.activity != old.activity {
            // The end of a notice is no event: it only swaps the still.
            let leaving = old.tag != nil && next.tag == nil
            play(!leaving && mayMove(into: next.activity) ? Pose.keys(from: .rest(old.activity), into: next.activity) : [])
        } else if running {
            render()                       // same movement, now in the project's colour
        } else if next.tag != nil, mayMove(into: next.activity) {
            play(Pose.keys(from: .rest(next.activity), into: next.activity))   // another project reacts
        } else {
            play([])
        }
    }

    private func play(_ keys: [(at: CGFloat, pose: Pose)]) {
        motion = keys.isEmpty ? nil : (keys, CACurrentMediaTime())
        if motion != nil { lastMotion = CACurrentMediaTime() }
        render()
    }

    private func setStill() {
        guard let shown else { return }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        companionView.figure.contents = still(shown.activity, shown.tag)
        CATransaction.commit()
    }

    /// Sets the still and, on top, what is left of the current movement.
    private func render() {
        let layer = companionView.figure
        layer.removeAnimation(forKey: "pose")
        setStill()
        guard let motion, let shown else { return }
        let elapsed = CGFloat(CACurrentMediaTime() - motion.start)
        let frames = Self.frames(motion.keys, from: elapsed, form: companionView.form, tag: shown.tag)
        guard !frames.isEmpty else { return }
        let animation = CAKeyframeAnimation(keyPath: "contents")
        animation.values = frames
        animation.calculationMode = .discrete
        animation.keyTimes = (0...frames.count).map { NSNumber(value: Double($0) / Double(frames.count)) }
        animation.duration = Double(frames.count) / Double(Self.framesPerSecond)
        let rate = Float(Self.framesPerSecond)
        animation.preferredFrameRateRange = CAFrameRateRange(minimum: rate, maximum: rate * 2, preferred: rate)
        layer.add(animation, forKey: "pose")
        // Core Animation may report the end seconds late, so the frames are freed here, once.
        let start = motion.start
        DispatchQueue.main.asyncAfter(deadline: .now() + animation.duration + 0.1) { [weak self] in
            guard let self, self.motion?.start == start else { return }
            self.motion = nil
            self.companionView.figure.removeAnimation(forKey: "pose")
        }
    }

    private func still(_ activity: ClaudeActivity, _ tag: NoticeTag?) -> CGImage? {
        if tag == nil, let image = stills[activity] { return image }
        let image = Self.image(.rest(activity), form: companionView.form, tag: tag)
        if tag == nil { stills[activity] = image }
        return image
    }

    static func frames(_ keys: [(at: CGFloat, pose: Pose)], from elapsed: CGFloat = 0, form: CompanionForm,
                       tag: NoticeTag? = nil) -> [CGImage] {
        guard let end = keys.last?.at, elapsed < end else { return [] }
        // The first frame already moves; the last one is the end pose, which the still then holds.
        return (1...max(1, Int(((end - elapsed) * framesPerSecond).rounded(.up)))).compactMap {
            Pose.sample(keys, at: elapsed + CGFloat($0) / framesPerSecond).flatMap { image($0, form: form, tag: tag) }
        }
    }

    static func image(_ pose: Pose, form: CompanionForm, tag: NoticeTag? = nil) -> CGImage? {
        bitmap(PotFigure.size) {
            if form == .small {   // leave room for the bar below
                $0.translateBy(x: 2.4, y: 4.5)
                $0.scaleBy(x: 0.85, y: 0.85)
            } else if form == .main, tag != nil {   // leave room for the name
                $0.translateBy(x: 0, y: 4.5)
                $0.scaleBy(x: 0.7, y: 0.7)
            }
            let initials = form == .small ? tag?.initials : nil
            if Theme.isDots {
                DotFigure.draw(pose, initials: initials, tint: tag?.color, in: $0)
            } else if Theme.isPlain {
                SparkFigure.draw(pose, initials: initials, tint: tag?.color, in: $0)
            } else {
                PotFigure.draw(pose, tint: tag?.color, initials: initials, in: $0)
            }
        }
    }

    // MARK: Usage

    private func refreshUsage() {
        let now = Date(), form = companionView.form
        let face = UsageFace(usage, form: form, now: now, staleAfter: staleAfter)
        let text = Text(face: face, tag: notice.map(NoticeTag.init), activity: notice?.activity)
        companionView.showFoot(text.face, notice?.activity ?? activity)
        if text != shownText {
            shownText = text
            companionView.noticed = text.tag != nil
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            companionView.usage.contents = Self.image(text.face, form: form, tag: text.tag, activity: text.activity)
            CATransaction.commit()
        }
        describe(face)
        scheduleExpiry(now)
    }

    static func image(_ face: UsageFace, form: CompanionForm, tag: NoticeTag? = nil, activity: ClaudeActivity? = nil) -> CGImage? {
        bitmap(form.textSize(noticed: tag != nil)) {
            if let tag, let activity {
                UsageGauge.draw(tag, activity, over: face, form: form, in: $0)
            } else {
                UsageGauge.draw(face, form: form, in: $0)
            }
        }
    }

    /// One timer for the next moment at which the shown numbers stop being true: they become stale,
    /// or a limit resets. These moments are finite, so without new data the timer ends by itself.
    private func scheduleExpiry(_ now: Date) {
        let moments = usage.map { [$0.measuredAt.addingTimeInterval(staleAfter)] + $0.limits.compactMap(\.resetsAt) } ?? []
        let next = moments.filter { $0 > now }.min()
        if let expiry, expiry.isValid, expiry.fireDate == next { return }
        expiry?.invalidate()
        expiry = nil
        guard let next else { return }
        let timer = Timer(fire: next, interval: 0, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated { self?.refreshUsage() }
        }
        timer.tolerance = 120
        RunLoop.main.add(timer, forMode: .common)
        expiry = timer
    }

    private func describe(_ face: UsageFace) {
        let state = switch notice?.activity ?? activity {
        case .sleeping: "schläft"
        case .thinking: "denkt nach"
        case .usingTool: "arbeitet"
        case .waitingForUser: "wartet auf dich"
        case .finished: "ist fertig"
        case .failed: "hat einen Fehler"
        }
        let used = face.percent.map { "\($0) Prozent verbraucht" + (face.stale ? ", veraltet" : "") }
        let label = "Claude \(state), " + (notice.map { "Projekt \($0.project), " } ?? "") + (used ?? "Verbrauch unbekannt")
        if companionView.accessibilityLabel() != label { companionView.setAccessibilityLabel(label) }
    }

    /// The Touch Bar is always 2x.
    private static func bitmap(_ size: CGSize, _ draw: (CGContext) -> Void) -> CGImage? {
        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
              let c = CGContext(data: nil, width: Int(size.width * 2), height: Int(size.height * 2), bitsPerComponent: 8,
                                bytesPerRow: 0, space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        else { return nil }
        c.scaleBy(x: 2, y: 2)
        draw(c)
        return c.makeImage()
    }
}

/// Two bitmap layers, centred in the bounds. Never draws itself.
@MainActor final class CompanionView: NSView {
    let figure = CALayer()
    let usage = CALayer()
    /// The tighter limit, in the themes that keep such things at the foot.
    private let foot = Foot(.element)
    private(set) var form = CompanionForm.main
    var noticed = false { didSet { if noticed != oldValue { placeLayers() } } }
    var onFormChange: (() -> Void)?
    var onAppear: (() -> Void)?

    init() {
        super.init(frame: CGRect(x: 0, y: 0, width: CompanionForm.main.width, height: PotFigure.size.height))
        wantsLayer = true
        layerContentsRedrawPolicy = .never
        layer?.addSublayer(foot)
        for sublayer in [figure, usage] {
            sublayer.contentsScale = 2
            layer?.addSublayer(sublayer)
        }
        // The host decides the width, also below the intrinsic one.
        setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        setContentHuggingPriority(.defaultLow, for: .horizontal)
        setAccessibilityElement(true)
        setAccessibilityRole(.image)
    }

    required init?(coder: NSCoder) { nil }

    override var intrinsicContentSize: NSSize {
        NSSize(width: CompanionForm.main.width, height: PotFigure.size.height)
    }

    override func layout() {
        super.layout()
        let new = CompanionForm(width: bounds.width)
        if new != form {
            form = new
            onFormChange?()
        }
        placeLayers()
    }

    private func placeLayers() {
        // Whole points keep the bitmaps sharp.
        let origin = CGPoint(x: ((bounds.width - form.width) / 2).rounded(), y: ((bounds.height - PotFigure.size.height) / 2).rounded())
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        figure.frame = CGRect(origin: origin, size: PotFigure.size)
        usage.frame = CGRect(origin: CGPoint(x: origin.x + form.textX(noticed: noticed), y: origin.y), size: form.textSize(noticed: noticed))
        // The light runs out over the end of the bar.
        foot.place(Theme.isGlass ? bounds : CGRect(x: origin.x + (Theme.isLight ? 20 : 1), y: 0, width: form.width - 1, height: bounds.height))
        foot.isHidden = foot.isHidden || form != .main
        CATransaction.commit()
    }

    func showFoot(_ face: UsageFace, _ activity: ClaudeActivity) {
        if Theme.isVivid {
            foot.color = switch activity {
            case .waitingForUser, .finished, .failed: Foot.light(activity)
            case .sleeping: ClaudeMark.clay.copy(alpha: 0.35)!
            case .thinking, .usingTool: ClaudeMark.clay
            }
            foot.opacity = 1
            return placeLayers()
        }
        foot.color = switch face.level {
        case .calm: ClaudeMark.clay
        case .warm: Ink.amber
        case .critical: Ink.red
        }
        foot.show(Double(face.percent ?? 0) / 100)
        foot.opacity = face.stale ? 0.5 : 1
        placeLayers()
    }

    /// What comes next fades in over what is there.
    func soften() {
        guard window != nil else { return }
        let fade = CATransition()
        fade.duration = 0.35
        layer?.add(fade, forKey: "theme")
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window != nil { onAppear?() }
    }
}
