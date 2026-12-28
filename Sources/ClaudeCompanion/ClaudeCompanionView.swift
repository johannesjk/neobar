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

    private let companionView = CompanionView()
    private var activity = ClaudeActivity.sleeping
    private var usage: ClaudeUsage?
    private var shownFace: UsageFace?
    private var stills: [ClaudeActivity: CGImage] = [:]
    private var lastMotion: CFTimeInterval = 0
    private var expiry: Timer?

    public init() {
        redraw()
        companionView.onFormChange = { [weak self] in self?.redraw() }
        companionView.onAppear = { [weak self] in self?.refreshUsage() }
    }

    deinit { MainActor.assumeIsolated { expiry?.invalidate() } }

    public func setActivity(_ new: ClaudeActivity) {
        let old = activity
        activity = new
        if new != old {
            let keys = mayMove(into: new) ? Pose.keys(from: .rest(old), into: new) : []
            show(still(new), frames: Self.frames(keys, form: companionView.form))
        } else if new == .thinking || new == .usingTool,
                  CACurrentMediaTime() - lastMotion > Self.blinkInterval, mayMove(into: new) {
            var shut = Pose.rest(new)
            shut.eyes = .closed
            show(still(new), frames: [.rest(new), shut, shut].compactMap { Self.image($0, form: companionView.form) })
        }
        refreshUsage()
    }

    public func setUsage(_ new: ClaudeUsage?) {
        usage = new
        refreshUsage()
    }

    private func redraw() {
        stills = [:]
        shownFace = nil
        show(still(activity), frames: [])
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

    private func show(_ still: CGImage?, frames: [CGImage]) {
        let layer = companionView.figure
        layer.removeAnimation(forKey: "pose")
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        layer.contents = still
        CATransaction.commit()
        guard !frames.isEmpty else { return }
        lastMotion = CACurrentMediaTime()
        let animation = CAKeyframeAnimation(keyPath: "contents")
        animation.values = frames
        animation.calculationMode = .discrete
        animation.keyTimes = (0...frames.count).map { NSNumber(value: Double($0) / Double(frames.count)) }
        animation.duration = Double(frames.count) / Double(Self.framesPerSecond)
        let rate = Float(Self.framesPerSecond)
        animation.preferredFrameRateRange = CAFrameRateRange(minimum: rate, maximum: rate * 2, preferred: rate)
        // Removed on completion by default, which also frees the frames.
        layer.add(animation, forKey: "pose")
    }

    private func still(_ activity: ClaudeActivity) -> CGImage? {
        if let image = stills[activity] { return image }
        let image = Self.image(.rest(activity), form: companionView.form)
        stills[activity] = image
        return image
    }

    static func frames(_ keys: [(at: CGFloat, pose: Pose)], form: CompanionForm) -> [CGImage] {
        guard let end = keys.last?.at else { return [] }
        // The first frame already moves; the last one is the end pose, which the still then holds.
        return (1...max(1, Int((end * framesPerSecond).rounded(.up)))).compactMap {
            Pose.sample(keys, at: CGFloat($0) / framesPerSecond).flatMap { image($0, form: form) }
        }
    }

    static func image(_ pose: Pose, form: CompanionForm) -> CGImage? {
        bitmap(PotFigure.size) {
            if form == .small {   // leave room for the bar below
                $0.translateBy(x: 2.4, y: 4.5)
                $0.scaleBy(x: 0.85, y: 0.85)
            }
            PotFigure.draw(pose, in: $0)
        }
    }

    // MARK: Usage

    private func refreshUsage() {
        let now = Date(), form = companionView.form
        let face = UsageFace(usage, form: form, now: now, staleAfter: staleAfter)
        if face != shownFace {
            shownFace = face
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            companionView.usage.contents = Self.image(face, form: form)
            CATransaction.commit()
        }
        describe(face)
        scheduleExpiry(now)
    }

    static func image(_ face: UsageFace, form: CompanionForm) -> CGImage? {
        bitmap(form.usageSize) { UsageGauge.draw(face, form: form, in: $0) }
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
        let state = switch activity {
        case .sleeping: "schläft"
        case .thinking: "denkt nach"
        case .usingTool: "arbeitet"
        case .waitingForUser: "wartet auf dich"
        case .finished: "ist fertig"
        case .failed: "hat einen Fehler"
        }
        let used = face.percent.map { "\($0) Prozent verbraucht" + (face.stale ? ", veraltet" : "") }
        let label = "Claude \(state), " + (used ?? "Verbrauch unbekannt")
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
    private(set) var form = CompanionForm.main
    var onFormChange: (() -> Void)?
    var onAppear: (() -> Void)?

    init() {
        super.init(frame: CGRect(x: 0, y: 0, width: CompanionForm.main.width, height: PotFigure.size.height))
        wantsLayer = true
        layerContentsRedrawPolicy = .never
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
        // Whole points keep the bitmaps sharp.
        let origin = CGPoint(x: ((bounds.width - form.width) / 2).rounded(), y: ((bounds.height - PotFigure.size.height) / 2).rounded())
        let usageX = form == .small ? 0 : PotFigure.size.width + form.gap
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        figure.frame = CGRect(origin: origin, size: PotFigure.size)
        usage.frame = CGRect(origin: CGPoint(x: origin.x + usageX, y: origin.y), size: form.usageSize)
        CATransaction.commit()
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window != nil { onAppear?() }
    }
}
