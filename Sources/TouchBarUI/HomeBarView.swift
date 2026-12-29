import AppKit
import QuartzCore
import Shared

/// Our own bar beside the figure, without a hole in it. At the right end the large keys, then music, and in the
/// remaining space the projects Claude works on or, when nothing runs, the limits. What they leave over the music
/// takes, and without music they fill the space themselves. A slider opens in place of its key and
/// the rest moves together. While Claude is not in front, the time and the weather take the projects' place;
/// only one that waits for the user stays. The music and the chats open wide, with a way back at the left end.
/// A video opens over everything, and by itself while it fills the screen. Connected earbuds add a key of their own.
final class HomeBarView: NSView {
    /// Below this nothing fits; macOS has then taken the space away.
    static let leastWidth: CGFloat = 500
    private static let gap: CGFloat = 8
    private static let keyWidth: CGFloat = 74
    private static let cardWidth: CGFloat = 264
    /// Beside an open slider.
    /// Its sign is narrower than one with a level beside it; so the gaps between them are alike.
    private static var cameraWidth: CGFloat { Theme.isDots ? 54 : keyWidth }
    private static var budsWidth: CGFloat { Theme.isDots ? smallKeyWidth : keyWidth }
    private static let smallKeyWidth: CGFloat = 48
    private static let smallCardWidth: CGFloat = 172
    private static let sliderWidth: CGFloat = 280
    private static let backWidth: CGFloat = 72
    /// The open music or overview goes back by itself after this time without a touch.
    private static let restTime: TimeInterval = 12
    private static let leastContent: CGFloat = 150

    let card = MusicCard()
    let sessions = SessionsBarView()
    /// The limits, while no project is at work.
    private let usage = PillButton(color: .pill)
    private let meters = UsageMetersView()
    /// Time and weather, while Claude is not in front.
    let now = NowView()
    var onAppointment: ((Appointment) -> Void)?
    private let hours = HoursView()
    let video = VideoBarView()
    private(set) var isVideoOpen = false
    private var isVideo = false
    /// The video fills the screen: its view then stays until the user leaves it.
    private var isCinema = false
    private(set) var isHoursOpen = false
    private(set) var isClaudeInFront = true
    /// All chats over the whole bar, and the way into the Claude app.
    let overview = SessionsBarView(limit: 6)
    var onTouch: (() -> Void)?
    /// The slider passed one of its steps.
    var onTick: (() -> Void)?
    var onScreenshot: (() -> Void)?

    /// Only there while the buds are connected.
    private let budsKey = FaceKey(colors: BudFace.colors, label: "Pixel Buds")
    let budsView = BudsBarView()
    private var buds: BudsState?
    private(set) var isBudsOpen = false
    /// The user opened the buds: their state may be read anew.
    var onBudsOpened: (() -> Void)?
    private let brightness = FaceKey(colors: LevelSlider.keyColors(.brightness), label: "Helligkeit")
    private let volume = FaceKey(colors: LevelSlider.keyColors(.volume), label: "Lautstärke")
    private let camera = FaceKey(colors: CameraFace.colors, label: "Bildschirmfoto", pictureSize: CameraFace.size)
    private let sliders: [SystemLevel: LevelSlider] = [.brightness: LevelSlider(.brightness), .volume: LevelSlider(.volume)]
    private(set) var openLevel: SystemLevel?
    /// Counts the transitions, so that an interrupted one does not end the next.
    private var morphs = 0
    private let back = FaceKey(colors: [], label: "Zurück zur Leiste")
    private let app = FaceKey(colors: [],
                              label: "Claude öffnen")
    private let noChats = Label(14, .medium, NSColor(white: 0.75, alpha: 1))
    private(set) var isOverviewOpen = false
    /// The project whose chats the overview shows; nil for all.
    private var overviewProject: String?
    var onSession: ((String) -> Void)?
    var onApp: (() -> Void)?
    var onOverviewClosed: (() -> Void)?
    /// Closes the music or the overview when nobody touches the bar.
    private var rest: Timer?
    private var closing: Timer?
    /// Levels a finger is moving right now; their slider stays open.
    private var held: Set<SystemLevel> = []
    /// Until then a report about a level may still be the echo of the finger.
    private var echoes: [SystemLevel: TimeInterval] = [:]
    private var listening: Timer?
    private var shownSteps: [SystemLevel: Int] = [:]
    private var chips: [ClaudeSessionChip] = []
    private var chipIDs: Set<String> = []
    private var waitingIDs: Set<String> = []
    private var hasMusic = false
    private var showsUsage = false
    /// What the last layout was made for, so that only a real change of the content moves something.
    private var laid = Laid()
    private struct Laid {
        var size = NSSize.zero
        var isAway = false
        var card = NSRect.zero
        var shown: Set<ObjectIdentifier> = []
    }
    /// The content moves by other means, or comes in anew.
    private var isContentStill = false

    init() {
        super.init(frame: NSRect(x: 0, y: 0, width: 900, height: 30))
        let bars = [brightness, volume].map { $0 === brightness ? sliders[.brightness]! : sliders[.volume]! }
        ([sessions, usage, now, card, budsKey, brightness, volume, camera] + bars + [overview, noChats, app, hours, video, budsView, back]).forEach(addSubview)
        now.isHidden = true
        now.onTouch = { [weak self] in self?.onTouch?() }
        now.onTap = { [weak self] in
            guard let self else { return }
            if let appointment = self.now.appointment { self.onAppointment?(appointment) } else { self.showHours(true) }
        }
        hours.alphaValue = 0
        hours.isHidden = true
        video.alphaValue = 0
        video.isHidden = true
        budsKey.isHidden = true
        budsKey.raises = false
        budsKey.alphaValue = 0
        budsKey.onTap = { [weak self] in self?.showBuds(true) }
        budsView.alphaValue = 0
        budsView.isHidden = true
        wantsLayer = true
        [sessions, usage, overview, noChats].forEach { $0.wantsLayer = true }
        backdrop.startPoint = CGPoint(x: 0, y: 0.5)
        backdrop.endPoint = CGPoint(x: 1, y: 0.5)
        backdrop.zPosition = -1
        backdrop.isHidden = true
        layer?.addSublayer(backdrop)
        addGestureRecognizer(FingerWatch { [weak self] in self?.liquid.touch($0) })
        LiquidStage.themeChanged()
        _ = liquid

        let touched: () -> Void = { [weak self] in
            self?.onTouch?()
            self?.restLater()
        }
        back.alphaValue = 0
        back.takesTouches = false
        back.onTap = { [weak self] in self?.goBack() }
        for key in [brightness, volume, camera, budsKey, back, app] { key.onTouch = touched }
        card.onTouch = touched
        card.onTick = { [weak self] in self?.onTick?() }
        video.onTouch = touched
        video.onTick = { [weak self] in
            self?.onTick?()
            self?.restLater()
        }
        budsView.onTouch = touched
        budsView.onTick = video.onTick
        sessions.onTouch = touched
        usage.onTouch = touched
        usage.addSubview(meters)
        usage.setAccessibilityLabel("Claude-Limits, alle Chats zeigen")
        usage.isHidden = true
        usage.layer?.masksToBounds = true
        overview.onTouch = touched
        app.takesTouches = false
        app.onTap = { [weak self] in
            self?.showOverview(false)
            self?.onApp?()
        }
        noChats.stringValue = "Gerade läuft kein Chat auf diesem Mac"
        [overview, app, noChats].forEach { $0.alphaValue = 0 }
        overview.isHidden = true
        noChats.isHidden = true
        sessions.isForProjects = true
        // A project with one chat leads straight there, one with several shows them.
        sessions.onSession = { [weak self] key in
            guard let self else { return }
            let chats = self.chips.filter { SessionLook.key($0) == key }
            if chats.count == 1 { self.onSession?(chats[0].id) } else { self.showOverview(true, project: key) }
        }
        overview.onSession = { [weak self] id in
            self?.showOverview(false)
            self?.onSession?(id)
        }
        sessions.onMore = { [weak self] in self?.showOverview(true) }
        usage.onPress = { [weak self] in self?.showOverview(true) }
        for (level, slider) in sliders {
            slider.isHidden = true
            slider.onTouch = touched
            slider.onTick = { [weak self] in self?.onTick?() }
            slider.onFace = { [weak self] in self?.closeSlider() }
            slider.onUse = { [weak self] down in
                self?.hold(level, down)
                if !down, self?.openLevel != nil { self?.closeSlider(after: 4) }
            }
        }
        card.onOpen = { [weak self] in
            guard let self else { return }
            if self.isVideo { self.showVideo(true) } else { self.showMusic(true) }
        }
        card.onClose = { [weak self] in self?.showMusic(false) }
        connect(brightness, .brightness)
        connect(volume, .volume)
        camera.onTap = { [weak self] in
            self?.camera.flash()
            self?.camera.play([CameraFace.draw(open: false), CameraFace.draw(open: true)], times: [0, 0.7, 1], duration: 0.5)
            self?.onScreenshot?()
        }
        card.isHidden = true
        dress()
    }

    @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }

    // MARK: Content

    func show(chips: [ClaudeSessionChip]) {
        if chips.count == self.chips.count, zip(chips, self.chips).allSatisfy({ $0.looksLike($1) }) {
            self.chips = chips
            return
        }
        let old = inOverview
        self.chips = chips
        if isOverviewOpen {
            if old.isEmpty { overview.arrange(inOverview) } else { overview.update(inOverview) }
            noChats.isHidden = !inOverview.isEmpty
        }
        showProjects()
        chooseContent()
    }

    private func showProjects() {
        // Chips keep their places while the same projects run.
        let all = SessionLook.projects(chips)
        let waiting = Set(all.filter { $0.session.activity == .waitingForUser }.map(\.id))
        let projects = isClaudeInFront ? all : all.filter { waiting.contains($0.id) }, ids = Set(projects.map(\.id))
        if ids == chipIDs, waiting == waitingIDs { sessions.update(projects) }
        else if chipIDs.isEmpty || sessions.isHidden { sessions.arrange(projects) }
        else { sessions.rearrange(projects) }
        if Theme.isGlass { needsLayout = true }
        // The neighbours take what they leave.
        if ids != chipIDs || waiting != waitingIDs { needsLayout = true }
        waitingIDs = waiting
        chipIDs = ids
    }

    func setClaudeInFront(_ front: Bool) {
        guard front != isClaudeInFront else { return }
        let old = [sessions, usage, now].filter { !$0.isHidden }.map { ($0, $0.frame, picture(of: $0)) }
        isClaudeInFront = front
        needsLayout = true
        if front { showHours(false) }
        withoutAnimation { sessions.arrange([]) }
        chipIDs = []
        showProjects()
        chooseContent()
        isContentStill = true
        layoutSubtreeIfNeeded()
        isContentStill = false
        guard window != nil, !isAway, !card.isOpen, !isOverviewOpen, !isHoursOpen, !isVideoOpen, !isBudsOpen else { return }
        // The old content sinks away while the new one rises.
        for (_, frame, image) in old {
            guard let image, let layer else { continue }
            let ghost = CALayer()
            ghost.contents = image
            ghost.frame = frame
            layer.addSublayer(ghost)
            CATransaction.begin()
            CATransaction.setCompletionBlock { ghost.removeFromSuperlayer() }
            Motion.glide(ghost, "opacity", to: 0, .ease(0.2))
            if !Motion.isReduced { Motion.glide(ghost, "position.y", to: ghost.position.y - 12, .ease(0.24)) }
            CATransaction.commit()
        }
        for view in [sessions, usage, now] where !view.isHidden {
            guard let layer = view.layer else { continue }
            Motion.follow(layer, "opacity", by: -1, .ease(0.26), delay: 0.06)
            if !Motion.isReduced { Motion.follow(layer, "position.y", by: 14, .spring(stiffness: 210, damping: 19), delay: 0.06) }
        }
        now.play()
    }

    private func picture(of view: NSView) -> CGImage? {
        guard window != nil, let layer = view.layer, view.alphaValue > 0, view.bounds.width >= 1,
              let c = CGContext(data: nil, width: Int(view.bounds.width * 2), height: Int(view.bounds.height * 2), bitsPerComponent: 8,
                                bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        c.scaleBy(x: 2, y: 2)
        layer.render(in: c)
        return c.makeImage()
    }

    func show(_ new: Forecast?) {
        now.show(new)
        needsLayout = true
        if isHoursOpen { hours.show(new) }
    }

    func show(_ new: ClaudeUsage?) {
        if meters.show(new) { needsLayout = true }
        chooseContent()
    }

    func show(track: NowPlayingInfo?, artwork: ArtworkStyle?) {
        if let artwork { card.show(artwork); needsLayout = true }
        if let track { card.show(track) }
        if hasMusic != (track != nil) {
            hasMusic = track != nil
            if !hasMusic { showMusic(false, animated: false) }
            chooseContent()
        }
        showVideo(of: track)
    }

    private func showVideo(of track: NowPlayingInfo?) {
        isVideo = track?.video != nil
        if isVideo, let track { video.show(track) }
        let cinema = track?.video?.isFullscreen == true
        defer { isCinema = cinema }
        if !isVideo { showVideo(false) }
        else if cinema != isCinema {
            isCinema = cinema
            if cinema, isVideoOpen { turnVideo(animated: true) }
            else if cinema, !isOverviewOpen { showVideo(true) }
            else if !cinema { showVideo(false) }
            restLater()
        }
        if isVideo, card.isOpen { showMusic(false) }
    }

    private func chooseContent() {
        let hadCard = !card.isHidden
        card.isHidden = !hasMusic
        let idle = chips.allSatisfy { $0.session.activity == .sleeping }
        let turns = showsUsage != (idle && meters.count > 0)
        showsUsage = idle && meters.count > 0
        placeContent()
        if turns || hadCard != hasMusic { needsLayout = true }
        // The other content comes in softly.
        let new = showsUsage ? usage : sessions
        if turns, window != nil, !new.isHidden, new.alphaValue == 1, !isAway {
            new.layer.map { Motion.follow($0, "opacity", by: -1, .ease(0.3)) }
        }
        if !hadCard, hasMusic, window != nil, !isAway, card.alphaValue == 1 {
            card.layer.map { Motion.follow($0, "opacity", by: -1, .ease(0.3)) }
        }
    }

    private func placeContent() {
        addsUsage = canAddUsage()
        let fits = contentWidth >= Self.leastContent
        usage.isHidden = !fits || !(isClaudeInFront && showsUsage || addsUsage)
        sessions.isHidden = isClaudeInFront && showsUsage || chipIDs.isEmpty || !fits
        now.isHidden = isClaudeInFront || contentWidth < NowView.narrow
    }

    /// The places of brightness, volume and camera, one of them perhaps as a slider.
    private func keyFrames(open: SystemLevel?, beside: Bool) -> [NSRect] {
        var x = bounds.width
        let widths: [CGFloat] = open == nil ? [Self.keyWidth, Self.keyWidth, Self.cameraWidth]
            : [open == .brightness ? Self.sliderWidth : Self.smallKeyWidth, open == .volume ? Self.sliderWidth : Self.smallKeyWidth, Self.smallKeyWidth]
        if beside {
            let end = widths[2], volume = bounds.width - widths[1]
            return [NSRect(x: volume - Self.gap - widths[0], y: 0, width: widths[0], height: bounds.height),
                    NSRect(x: volume, y: 0, width: widths[1], height: bounds.height),
                    NSRect(x: bounds.width - end, y: 0, width: end, height: bounds.height)]
        }
        return widths.reversed().map { width in
            x -= width
            defer { x -= Self.gap }
            return NSRect(x: x, y: 0, width: width, height: bounds.height)
        }.reversed()
    }
    /// In the usual bar, also while a video lies over it.
    private var keysX: CGFloat { hasBudsKey ? budsPlace.minX : keyFrames(open: openLevel, beside: false)[0].minX }
    private var hasBudsKey: Bool { buds != nil && bounds.width >= 700 }
    private var budsPlace: NSRect {
        let width = openLevel == nil ? Self.budsWidth : Self.smallKeyWidth
        return NSRect(x: keyFrames(open: openLevel, beside: false)[0].minX - Self.gap - width, y: 0, width: width, height: bounds.height)
    }
    private var foldedCardWidth: CGFloat { openLevel != nil ? Self.smallCardWidth : Theme.isDots ? 216 : Self.cardWidth }
    private var cardX: CGFloat { keysX - Self.gap - foldedCardWidth }
    /// Open it reaches over the chats; the keys stay within reach.
    private func cardFrame(open: Bool) -> NSRect {
        let content = open ? Self.backWidth : contentEnd()
        let left = open ? content + Self.gap : min(cardX, content == 0 ? 0 : content + Self.gap)
        return NSRect(x: left, y: 0, width: keysX - Self.gap - left, height: bounds.height)
    }
    /// What there is at most beside the keys and the smallest card.
    private var contentWidth: CGFloat { (hasMusic ? cardX : keysX) - Self.gap }

    /// Where the weather, the limits or the projects end; the card begins there.
    private func contentEnd() -> CGFloat { contentEnd(fills: fills) }
    private func contentEnd(fills: Bool) -> CGFloat {
        let room = max(0, contentWidth)
        if !isClaudeInFront {
            guard room >= NowView.narrow else { return 0 }
            let end = nowWidth(room, fills: fills)
            return chipIDs.isEmpty || room < Self.leastContent ? end : end + Self.gap + sessions.fit(max(0, room - end - Self.gap), fills: fills)
        }
        guard room >= Self.leastContent else { return 0 }
        return showsUsage ? usageWidth(room, fills: fills) : chipIDs.isEmpty ? 0 : sessions.fit(room, fills: fills)
    }

    /// Without music the others share the room. In the dots theme they keep their widths and the limits fill the rest,
    /// if at least one of them fits there.
    private var fills: Bool { !hasMusic && !addsUsage }
    private var addsUsage = false
    private func canAddUsage() -> Bool {
        guard Theme.isCompact, !hasMusic, meters.count > 0, !(isClaudeInFront && showsUsage), contentWidth >= NowView.wide + Self.leastContent else { return false }
        let end = contentEnd(fills: false)
        return fittingMeters(contentWidth - (end > 0 ? end + Self.gap : 0)) > 0
    }

    private func nowWidth(_ room: CGFloat, fills: Bool) -> CGFloat {
        if chipIDs.isEmpty, fills { return room }
        // Beside a project that waits there may only be room for the weather.
        let least = chipIDs.isEmpty ? 0 : Self.leastContent + Self.gap
        return room >= NowView.wide + least ? NowView.wide : NowView.narrow
    }

    private static let padding: CGFloat = 12
    private func fittingMeters(_ room: CGFloat) -> Int {
        (0...meters.count).last { UsageMetersView.width($0) + 2 * Self.padding <= room } ?? 0
    }
    private func usageWidth(_ room: CGFloat, fills: Bool) -> CGFloat {
        !fills ? UsageMetersView.width(fittingMeters(room)) + 2 * Self.padding : room
    }

    override func layout() {
        super.layout()
        let height = bounds.height
        let places = keyFrames(open: openLevel, beside: hasSideKeys)
        // The open slider's key waits where it was: a finger may still be on it.
        for (key, place) in zip([brightness, volume, camera], places) where openLevel == nil || key !== self.key(openLevel!) {
            key.frame = place
        }
        budsKey.frame = budsPlace
        for (level, slider) in sliders { slider.frame = keyFrames(open: level, beside: hasSideKeys)[level == .brightness ? 0 : 1] }
        placeContent()
        let flows = window != nil && !isAway && !laid.isAway && laid.size == bounds.size && !Motion.isReduced
        layOutContent(moves: flows && !isContentStill)
        let place = cardFrame(open: card.isOpen)
        // It grows into the space the others leave, and gives it back.
        if flows, !card.isHidden, laid.shown.contains(ObjectIdentifier(card)), place != laid.card {
            card.stretch(to: place, open: card.isOpen, animated: true)
        } else if card.frame != place {
            card.stretch(to: place, open: card.isOpen, animated: false)
        }
        laid = Laid(size: bounds.size, isAway: isAway, card: place,
                    shown: Set([card, sessions, usage, now].filter { !$0.isHidden }.map(ObjectIdentifier.init)))

        let left = Self.backWidth + Self.gap
        app.frame = NSRect(x: bounds.width - Self.keyWidth, y: 0, width: Self.keyWidth, height: height)
        overview.frame = NSRect(x: left, y: 0, width: max(0, bounds.width - left - Self.keyWidth), height: height)
        hours.frame = NSRect(x: left, y: 0, width: max(0, bounds.width - left), height: height)
        video.frame = videoFrame
        budsView.frame = budsFrame
        let line = noChats.intrinsicContentSize
        noChats.frame = NSRect(x: left + 8, y: ((height - line.height) / 2).rounded(), width: line.width + 4, height: line.height)
        back.frame = NSRect(x: 0, y: 0, width: Self.backWidth, height: height)
        if isAway {
            // Everything gathers towards the figure, which is to the right.
            for view in subviews { view.frame.origin.x += (bounds.width - view.frame.midX) * 0.4 }
        }
        paintBackdrop()
    }

    private func layOutContent(moves: Bool) {
        let room = max(0, contentWidth), height = bounds.height
        let views = [sessions, usage, now], old = views.map(\.frame), oldChips = sessions.places
        var x: CGFloat = 0
        if !isClaudeInFront {
            now.frame = NSRect(x: x, y: 0, width: nowWidth(room, fills: fills), height: height)
            x = now.frame.maxX + Self.gap
        }
        sessions.frame = NSRect(x: x, y: 0, width: max(0, room - x), height: height)
        _ = sessions.fit(sessions.frame.width, fills: fills)
        let end = addsUsage ? contentEnd() : 0, left = end > 0 ? end + Self.gap : 0
        meters.visible = fittingMeters(room - left)
        usage.frame = NSRect(x: left, y: 0, width: addsUsage ? max(0, room - left) : usageWidth(room, fills: fills), height: height)
        meters.frame = NSRect(x: Self.padding, y: 0, width: max(0, usage.frame.width - 2 * Self.padding), height: height)
        guard moves else { return }
        for (view, frame) in zip(views, old) where !view.isHidden && laid.shown.contains(ObjectIdentifier(view)) && view.frame != frame {
            let pace = LevelSlider.pace(opens: view.frame.width < frame.width)
            guard view === sessions else { Motion.slide(view, from: frame, pace); continue }
            sessions.layoutSubtreeIfNeeded()
            sessions.slide(from: oldChips, pace)
            sessions.layer.map { Motion.follow($0, "position.x", by: frame.minX - sessions.frame.minX, pace) }
        }
    }

    // MARK: The large music display

    var isMusicOpen: Bool { card.isOpen }

    func showMusic(_ open: Bool, animated: Bool = true) {
        guard open != card.isOpen, hasMusic || !open else { return }
        closeSlider(animated: animated)
        if open { showOverview(false, animated: false); showHours(false, animated: false); showVideo(false, animated: false); showBuds(false, animated: false) }
        let chats = [sessions, usage, now].filter { !$0.isHidden }
        layoutSubtreeIfNeeded()
        stretchCard(open: open, animated: animated)
        needsLayout = true
        showBack(open || isOverviewOpen || isVideoOpen || isBudsOpen, animated: animated)
        restLater()
        for view in [sessions, usage, now] {
            guard !isOverviewOpen, !isVideoOpen, !isBudsOpen else { break }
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

    private func stretchCard(open: Bool, animated: Bool) {
        laid.card = cardFrame(open: open)
        card.stretch(to: laid.card, open: open, animated: animated)
    }

    /// Starts the time to rest anew, or ends it when nothing is open.
    private func restLater() {
        rest?.invalidate()
        rest = nil
        guard card.isOpen || isOverviewOpen || isHoursOpen || isBudsOpen || isVideoOpen && !isCinema else { return }
        let timer = Timer(timeInterval: Self.restTime, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                // Not under a finger or an open slider: that one closes first.
                if self.openLevel != nil || self.card.isHeld || self.video.isHeld || self.budsView.isHeld { self.restLater() } else { self.goBack() }
            }
        }
        timer.tolerance = 1
        RunLoop.main.add(timer, forMode: .common)
        rest = timer
    }

    // MARK: All chats

    private var inOverview: [ClaudeSessionChip] {
        guard let overviewProject else { return chips }
        return chips.filter { SessionLook.key($0) == overviewProject }
    }

    func showOverview(_ open: Bool, project: String? = nil, animated: Bool = true) {
        guard open != isOverviewOpen else {
            // From one project's chats to all of them.
            if open, project != overviewProject {
                overviewProject = project
                overview.arrange(inOverview)
                noChats.isHidden = !inOverview.isEmpty
                restLater()
            }
            return
        }
        if open { overviewProject = project }
        closeSlider(animated: false)
        if open { showHours(false, animated: false); showVideo(false, animated: false); showBuds(false, animated: false) }
        isOverviewOpen = open
        let projects = Dictionary(sessions.chipViews.map { ($0.id, overview.convert($0.view.frame, from: sessions)) },
                                  uniquingKeysWith: { a, _ in a })
        // Chats unfold out of their project.
        let places = Dictionary(chips.compactMap { chip in projects[SessionLook.key(chip)].map { (chip.id, $0) } },
                                uniquingKeysWith: { a, _ in a })
        let moves = animated && window != nil && !Motion.isReduced
        // The chips themselves travel only from where they can be seen.
        let travels = moves && !sessions.isHidden && !card.isOpen && !isVideoOpen && !isBudsOpen
        app.takesTouches = open
        if open {
            overview.isHidden = false
            noChats.isHidden = !inOverview.isEmpty
            layoutSubtreeIfNeeded()
            overview.arrange(inOverview)
            overview.layoutSubtreeIfNeeded()
        }
        showBack(open || card.isOpen || isVideoOpen || isBudsOpen, animated: animated)
        restLater()
        let under = self.under
        guard animated, window != nil else {
            withoutAnimation {
                for view in under { view.alphaValue = opacity(view) }
                for view in [overview, app, noChats] { view.alphaValue = open ? 1 : 0 }
            }
            endOverview()
            return
        }
        morphs += 1
        let now = morphs
        CATransaction.begin()
        CATransaction.setCompletionBlock { [weak self] in
            MainActor.assumeIsolated {
                guard let self, self.morphs == now else { return }
                self.endOverview()
            }
        }
        for view in under {
            if view.isHidden { withoutAnimation { view.alphaValue = opacity(view) } }
            else { Motion.fade(view, to: opacity(view), open ? 0.14 : 0.24, delay: open ? 0 : 0.1) }
        }
        Motion.fade(overview, to: open ? 1 : 0, open ? 0.12 : 0.18)
        Motion.fade(noChats, to: open ? 1 : 0, open ? 0.2 : 0.14)
        Motion.fade(app, to: open ? 1 : 0, open ? 0.2 : 0.14, delay: open ? 0.16 : 0)
        if moves {
            for (i, chip) in overview.chipViews.enumerated() {
                guard let layer = chip.view.layer else { continue }
                if travels, let place = places[chip.id] {
                    if open { Motion.slide(chip.view, from: place, .spring(stiffness: 210, damping: 24)) }
                } else if open {
                    Motion.grow(layer, from: 0.75, .spring(stiffness: 240, damping: 19), delay: 0.03 * Double(i))
                }
            }
            if open { app.layer.map { Motion.grow($0, from: 0.7, .spring(stiffness: 260, damping: 19), delay: 0.16) } }
            else {
                for view in under where !view.isHidden && opacity(view) > 0 {
                    view.layer.map { Motion.grow($0, from: 0.93, .spring(stiffness: 220, damping: 19), delay: 0.1) }
                }
            }
        }
        CATransaction.commit()
        if !open { onOverviewClosed?() }
    }

    /// Everything that a view over the whole bar replaces.
    private var under: [NSView] { [budsKey, brightness, volume, camera, card, sessions, usage, now] }

    // MARK: The next hours

    func showHours(_ open: Bool, animated: Bool = true) {
        guard open != isHoursOpen, !open || now.forecast != nil else { return }
        closeSlider(animated: false)
        if open { showVideo(false, animated: false); showBuds(false, animated: false) }
        isHoursOpen = open
        if open {
            hours.isHidden = false
            hours.show(now.forecast)
        }
        showBack(open || card.isOpen || isOverviewOpen || isVideoOpen || isBudsOpen, animated: animated)
        restLater()
        let moves = animated && window != nil
        for view in under {
            if !moves || view.isHidden { withoutAnimation { view.alphaValue = opacity(view) } }
            else { Motion.fade(view, to: opacity(view), open ? 0.14 : 0.24, delay: open ? 0 : 0.1) }
        }
        guard moves else {
            withoutAnimation { hours.alphaValue = open ? 1 : 0 }
            hours.isHidden = !open
            return
        }
        CATransaction.begin()
        CATransaction.setCompletionBlock { [weak self] in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.hours.isHidden = !self.isHoursOpen
            }
        }
        Motion.fade(hours, to: open ? 1 : 0, open ? 0.2 : 0.16)
        if !Motion.isReduced, let layer = hours.layer {
            // The hours roll out of the weather at the left.
            if open { Motion.follow(layer, "position.x", by: -70, .spring(stiffness: 170, damping: 21)) }
            else { Motion.follow(now.layer ?? layer, "position.x", by: 24, .spring(stiffness: 190, damping: 20), delay: 0.1) }
        }
        CATransaction.commit()
    }

    // MARK: A video

    func showVideo(_ open: Bool, animated: Bool = true) {
        guard open != isVideoOpen, isVideo || !open else { return }
        closeSlider(animated: false)
        if open {
            showMusic(false, animated: false)
            showOverview(false, animated: false)
            showHours(false, animated: false)
            showBuds(false, animated: false)
        }
        layoutSubtreeIfNeeded()
        isVideoOpen = open
        video.isLive = isLive && open
        showBack(open || card.isOpen || isOverviewOpen || isHoursOpen || isBudsOpen, animated: animated)
        restLater()
        turnVideo(animated: animated)
    }

    /// Brings the video and everything beside or under it to where `isVideoOpen` and `isCinema` say.
    private func turnVideo(animated: Bool) {
        let open = isVideoOpen, moves = animated && window != nil && !isAway
        // Over a card the two swap while they look the same; without one there is only a fade.
        let folds = moves && !card.isHidden && !Motion.isReduced
        let hadKeys = !camera.takesTouches, keys = [brightness, volume], old = keys.map(\.frame)
        camera.takesTouches = !hasSideKeys
        if open { video.isHidden = false }
        CATransaction.begin()
        CATransaction.setCompletionBlock { [weak self] in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.video.isHidden = !self.isVideoOpen
            }
        }
        video.fold(open: open, to: videoFrame, animated: moves)
        // What lies below takes its place unseen.
        laid.shown = []
        needsLayout = true
        layoutSubtreeIfNeeded()
        if moves { Motion.fade(video, to: open ? 1 : 0, open ? 0.1 : folds ? 0.12 : 0.2, delay: open || !folds ? 0 : 0.46) }
        else { withoutAnimation { video.alphaValue = open ? 1 : 0 } }
        if moves, !Motion.isReduced {
            // In step with the video's edge.
            for (key, frame) in zip(keys, old) where key.frame != frame { key.slide(from: frame, VideoBarView.pace(opens: open)) }
        }
        for view in under {
            if !moves || view.isHidden { withoutAnimation { view.alphaValue = opacity(view) }; continue }
            if view === camera, hadKeys || hasSideKeys {
                // Volume moves over its place.
                Motion.fade(view, to: opacity(view), 0.14, delay: opacity(view) > 0 ? 0.16 : 0)
                continue
            }
            let isContent = view === sessions || view === usage || view === now
            // The keys and the card lie below: the view covers them and lets them out again.
            if folds, !isContent {
                // Long enough for some frames, a shorter one may never be drawn.
                Motion.fade(view, to: opacity(view), opacity(view) > 0 ? 0.01 : 0.08, delay: opacity(view) > 0 ? 0 : 0.42)
                continue
            }
            Motion.fade(view, to: opacity(view), open ? 0.14 : 0.25, delay: open ? 0 : 0.14)
            if !open, isContent, !Motion.isReduced {
                view.layer.map { Motion.grow($0, from: 0.94, .spring(stiffness: 220, damping: 20), delay: 0.14) }
            }
        }
        CATransaction.commit()
    }

    /// Beside the cinema and the buds brightness and volume stay within reach; the camera makes room.
    private var hasSideKeys: Bool { isVideoOpen && isCinema || isBudsOpen }

    // MARK: Earbuds

    func show(_ new: BudsState?) {
        guard new != buds else { return }
        let had = hasBudsKey
        buds = new
        guard let new else {
            showBuds(false)
            showBudsKey(false, was: had)
            return
        }
        budsView.show(new)
        budsKey.show(BudFace.draw(new.mode, level: new.least?.level))
        showBudsKey(hasBudsKey, was: had)
    }

    private func showBudsKey(_ shown: Bool, was: Bool) {
        guard shown != was else { return }
        // The others take the place it leaves, or make room.
        needsLayout = true
        layoutSubtreeIfNeeded()
        guard shown else {
            withoutAnimation { budsKey.alphaValue = 0 }
            budsKey.isHidden = true
            return
        }
        budsKey.isHidden = false
        withoutAnimation { budsKey.alphaValue = 0 }
        guard window != nil, !isAway else {
            withoutAnimation { budsKey.alphaValue = opacity(budsKey) }
            return
        }
        Motion.fade(budsKey, to: opacity(budsKey), 0.2, delay: 0.12)
        if !Motion.isReduced { budsKey.layer.map { Motion.grow($0, from: 0.6, .spring(stiffness: 240, damping: 16), delay: 0.12) } }
    }

    func showBuds(_ open: Bool, animated: Bool = true) {
        guard open != isBudsOpen, hasBudsKey || !open else { return }
        closeSlider(animated: false)
        if open {
            showMusic(false, animated: false)
            showOverview(false, animated: false)
            showHours(false, animated: false)
            showVideo(false, animated: false)
        }
        layoutSubtreeIfNeeded()
        let keys = [brightness, volume], old = keys.map(\.frame)
        isBudsOpen = open
        showBack(open || card.isOpen || isOverviewOpen || isHoursOpen || isVideoOpen, animated: animated)
        restLater()
        let moves = animated && window != nil && !isAway
        camera.takesTouches = !hasSideKeys
        let folds = moves && !Motion.isReduced
        budsSwap?.invalidate()
        budsSwap = nil
        if open { budsView.isHidden = false }
        CATransaction.begin()
        if !folds {
            CATransaction.setCompletionBlock { [weak self] in
                MainActor.assumeIsolated {
                    guard let self, self.budsSwap == nil else { return }
                    self.budsView.isHidden = !self.isBudsOpen
                }
            }
        }
        budsView.fold(open: open, to: budsFrame, animated: moves)
        // What lies below takes its place unseen.
        laid.shown = []
        needsLayout = true
        layoutSubtreeIfNeeded()
        if folds {
            withoutAnimation { budsView.alphaValue = 1 }
            if !open { swapBudsLater() }
        } else if moves {
            Motion.fade(budsView, to: open ? 1 : 0, 0.1)
        } else {
            withoutAnimation { budsView.alphaValue = open ? 1 : 0 }
        }
        if moves, !Motion.isReduced {
            for (key, frame) in zip(keys, old) where key.frame != frame { key.slide(from: frame, BudsBarView.pace(opens: open)) }
        }
        for view in under {
            guard moves, !view.isHidden else { withoutAnimation { view.alphaValue = opacity(view) }; continue }
            if view === budsKey, folds {
                withoutAnimation { view.alphaValue = 0 }
                continue
            }
            Motion.fade(view, to: opacity(view), open ? 0.14 : 0.25, delay: open ? 0 : 0.14)
            if !open, view !== brightness, view !== volume, !Motion.isReduced {
                view.layer.map { Motion.grow($0, from: 0.94, .spring(stiffness: 220, damping: 20), delay: 0.14) }
            }
        }
        CATransaction.commit()
        if open { onBudsOpened?() }
    }

    /// Folded it looks like its key, so the two swap unnoticed. Not by a delayed animation: one that begins
    /// and ends between two frames of the Touch Bar is never drawn, and the key would stay invisible.
    private func swapBudsLater() {
        let timer = Timer(timeInterval: BudsBarView.restTime, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.budsSwap = nil
                withoutAnimation {
                    self.budsKey.alphaValue = self.opacity(self.budsKey)
                    self.budsView.alphaValue = 0
                    self.budsView.isHidden = true
                }
            }
        }
        RunLoop.main.add(timer, forMode: .common)
        budsSwap = timer
    }
    private var budsSwap: Timer?

    /// Folded it lies over its key.
    private var budsFrame: NSRect {
        guard isBudsOpen else { return budsPlace }
        let left = Self.backWidth + Self.gap
        return NSRect(x: left, y: 0, width: max(0, keyFrames(open: openLevel, beside: true)[0].minX - Self.gap - left), height: bounds.height)
    }

    /// Folded it lies over the card.
    private var videoFrame: NSRect {
        guard isVideoOpen else { return cardFrame(open: false) }
        let left = Self.backWidth + Self.gap, right = isCinema ? keyFrames(open: openLevel, beside: true)[0].minX - Self.gap : bounds.width
        return NSRect(x: left, y: 0, width: max(0, right - left), height: bounds.height)
    }

    /// True only while the bar is on the display and that is awake.
    var isLive = false {
        didSet {
            card.isLive = isLive
            video.isLive = isLive && isVideoOpen
        }
    }

    private func endOverview() {
        overview.isHidden = !isOverviewOpen
        noChats.isHidden = !isOverviewOpen || !inOverview.isEmpty
    }

    // MARK: Coming and going of the whole bar

    /// True from the start of leaving until the bar comes back.
    private(set) var isAway = false
    private var leaving: Timer?
    private static let leaveTime: TimeInterval = 0.24

    override func hitTest(_ point: NSPoint) -> NSView? { isAway ? nil : super.hitTest(point) }

    /// Out of the figure, the nearest keys first, or back into it. May turn round at any time.
    /// `done` comes once nothing is to be seen any more, not if the bar came back before.
    func setAway(_ away: Bool, animated: Bool, done: (() -> Void)? = nil) {
        guard away != isAway else { return }
        leaving?.invalidate()
        leaving = nil
        let isGone = (layer?.presentation()?.opacity ?? 0) < 0.05
        layoutSubtreeIfNeeded()
        let old = subviews.map(\.frame)
        isAway = away
        if away { dropTouches(); liquid.touch(nil) }
        needsLayout = true
        layoutSubtreeIfNeeded()
        guard animated, window != nil else {
            withoutAnimation { alphaValue = away ? 0 : 1 }
            done?()
            return
        }
        Motion.fade(self, to: away ? 0 : 1, away ? Self.leaveTime - 0.04 : 0.2)
        if !Motion.isReduced {
            for (view, frame) in zip(subviews, old) where !view.isHidden {
                // Further away means later on the way out of the figure.
                let far = Double((bounds.width - view.frame.midX) / max(1, bounds.width))
                let pace: Motion.Pace = away ? .ease(Self.leaveTime) : .spring(stiffness: 190, damping: 21)
                let delay = away || !isGone ? 0 : 0.14 * far
                view.layer.map { Motion.follow($0, "position.x", by: frame.minX - view.frame.minX, pace, delay: delay) }
                if !away, isGone { view.layer.map { Motion.grow($0, from: 0.7, .spring(stiffness: 230, damping: 17), delay: delay) } }
            }
        }
        guard away else { return }
        let timer = Timer(timeInterval: Self.leaveTime, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.leaving = nil
                done?()
            }
        }
        RunLoop.main.add(timer, forMode: .common)
        leaving = timer
    }

    // MARK: Theme

    /// Draws every picture anew in the theme that is now current. Nothing changes its place.
    func themeChanged() {
        if window != nil {
            let fade = CATransition()
            fade.duration = 0.35
            layer?.add(fade, forKey: "theme")
        }
        LiquidStage.themeChanged()
        dress()
        sliders.values.forEach { $0.restyle() }
        subviews.forEach { $0.dressAll() }
        needsLayout = true
    }

    private func dress() {
        withoutAnimation { usage.layer?.masksToBounds = !Theme.isLight }
        usage.tint = Look.clay
        camera.tint = Look.rgb(0x19B8A6)
        back.tint = Look.rgb(0x7A6BFF)
        app.tint = Look.clay
        budsKey.tint = BudFace.tint
        brightness.colors = LevelSlider.keyColors(.brightness)
        volume.colors = LevelSlider.keyColors(.volume)
        camera.colors = CameraFace.colors
        camera.show(CameraFace.draw(open: true))
        back.colors = Theme.hasTiles ? [CGColor(gray: 0.34, alpha: 1), CGColor(gray: 0.24, alpha: 1)] : PlainFaces.key
        back.show(symbolBitmap("chevron.left", size: 19, weight: .bold, colors: [.white]).flatMap(Self.centered))
        app.colors = Theme.isPlain ? PlainFaces.key : PlainFaces.pair((0.85, 0.47, 0.34), (0.93, 0.63, 0.42))
        app.show(Theme.isDots ? LevelFace.picture { Dots.draw($0, Dots.map("claude")!, middle: .zero, color: ClaudeMark.clay) }
                 : Theme.isPlain ? LevelFace.picture { ClaudeMark.draw($0, size: 22, color: ClaudeMark.clay) }
                 : symbolBitmap("sparkle", size: 19, weight: .bold, colors: [.white]).flatMap(Self.centered))
        budsKey.colors = BudFace.colors
        if let buds { budsKey.show(BudFace.draw(buds.mode, level: buds.least?.level)) }
        shownSteps = [:]
        refreshLevels()
    }

    // MARK: The way back

    /// One step back towards the usual bar. False if it already shows.
    @discardableResult func goBack() -> Bool {
        if openLevel != nil { closeSlider() } else if isOverviewOpen { showOverview(false) } else if isBudsOpen { showBuds(false) } else if isVideoOpen { showVideo(false) } else if isHoursOpen { showHours(false) } else if card.isOpen { showMusic(false) } else { return false }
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
        withoutAnimation {
            for (level, slider) in sliders where slider.isHidden { key(level).alphaValue = opacity(key(level)) }
        }
    }

    /// Another output or display is there, or one is gone.
    func levelsChanged() {
        if let level = openLevel, level.value == nil {
            dropTouches()
            closeSlider()
        } else if let level = openLevel, held.isEmpty {
            sliders[level]?.refresh()
        }
        refreshLevels()
    }

    /// The level moved, perhaps by headphones or Apple's keys. A finger on the bar comes first.
    func levelMoved(_ level: SystemLevel) {
        guard window != nil else { return }
        let wait = held.contains(level) ? 0.35 : (echoes[level] ?? 0) - ProcessInfo.processInfo.systemUptime
        guard wait <= 0 else {
            guard listening == nil else { return }
            let timer = Timer(timeInterval: max(0.05, wait), repeats: false) { [weak self] _ in
                MainActor.assumeIsolated {
                    guard let self else { return }
                    self.listening = nil
                    // Still held: letting go looks again.
                    for level in SystemLevel.allCases where !self.held.contains(level) { self.levelMoved(level) }
                }
            }
            RunLoop.main.add(timer, forMode: .common)
            listening = timer
            return
        }
        if let slider = sliders[level], !slider.isHidden { slider.follow() }
        drawLevels()
    }

    private func drawLevels() {
        for (key, level) in [(brightness, SystemLevel.brightness), (volume, .volume)] {
            let value = level == .volume && SystemLevel.isMuted ? 0 : level.value ?? 0
            let step = LevelFace.step(value)
            guard shownSteps[level] != step else { continue }
            shownSteps[level] = step
            key.show(LevelFace.draw(level, step: step))
            key.show(level: value, Look.color(level))
        }
    }

    private func connect(_ key: FaceKey, _ level: SystemLevel) {
        key.onTap = { [weak self] in
            guard let self else { return }
            // From a dark display one tap leads back to the light.
            if level == .brightness, level.value == 0 {
                level.set(SystemLevel.wakeLight)
                self.drawLevels()
            }
            guard self.open(level) else { return }
            self.closeSlider(after: 6)
        }
        key.onSlide = { [weak self, weak key] phase in
            guard let self, let key else { return }
            switch phase {
            case .began:
                self.hold(level, true)
                // Where the finger landed; the key itself waits under the slider.
                if self.open(level) { self.sliders[level]?.begin() }
            case .moved(let distance):
                guard self.openLevel == level else { return }
                // The figure's slot adds a little way on the right.
                let room = self.bounds.width + 60 - key.frame.minX - key.startX
                self.sliders[level]?.drag(distance, span: 260, room: room)
            case .ended:
                self.hold(level, false)
                self.closeSlider(after: 2)
            }
        }
    }

    // The slider grows out of its key and shrinks back into it, always as one piece: folded it looks
    // exactly like the key, which is hidden meanwhile. Everything else moves together and back in one go.

    private func key(_ level: SystemLevel) -> FaceKey { level == .brightness ? brightness : volume }

    private func opacity(_ view: NSView) -> CGFloat {
        let staysBeside = hasSideKeys && (view === brightness || view === volume)
        if isOverviewOpen || isHoursOpen || (isVideoOpen || isBudsOpen) && !staysBeside { return 0 }
        if view === budsKey { return hasBudsKey ? 1 : 0 }
        if card.isOpen, view === sessions || view === usage || view === now { return 0 }
        return (view === brightness && SystemLevel.brightness.value == nil) || (view === volume && SystemLevel.volume.value == nil) ? 0.35 : 1
    }

    private func place(of level: SystemLevel) -> CGRect {
        let place = keyFrames(open: openLevel, beside: hasSideKeys)[level == .brightness ? 0 : 1]
        return sliders[level]!.convert(place, from: self)
    }

    @discardableResult private func open(_ level: SystemLevel) -> Bool {
        guard level.value != nil else { return false }
        if openLevel != level { move(to: level, animated: true) } else { sliders[level]?.refresh() }
        return true
    }

    func closeSlider(animated: Bool = true) {
        closing?.invalidate()
        closing = nil
        if openLevel != nil {
            drawLevels()
            move(to: nil, animated: animated)
        } else if !animated {
            sliders.keys.forEach(settle)
        }
    }

    private func move(to new: SystemLevel?, animated: Bool) {
        layoutSubtreeIfNeeded()
        let keys: [SystemLevel: FaceKey] = [.brightness: brightness, .volume: volume]
        let faces = [budsKey, brightness, volume, camera]
        let old = faces.map(\.frame), oldChips = sessions.places, oldPlace = sessions.frame
        let wide = [now, usage], oldWide = wide.map(\.frame)
        var start: CGRect?
        if let new, let slider = sliders[new], slider.isHidden { start = slider.convert(key(new).frame, from: self) }
        openLevel = new
        let moves = animated && window != nil && !Motion.isReduced
        if isVideoOpen { video.fold(open: true, to: videoFrame, animated: animated && !isAway, pace: LevelSlider.pace(opens: new != nil)) }
        if isBudsOpen { budsView.fold(open: true, to: budsFrame, animated: animated && !isAway, pace: LevelSlider.pace(opens: new != nil)) }
        // The card takes its new place by itself, with all that is in it.
        stretchCard(open: card.isOpen, animated: animated && !card.isHidden)
        isContentStill = true
        needsLayout = true
        layoutSubtreeIfNeeded()
        isContentStill = false
        for (level, slider) in sliders {
            slider.isOpen = level == new
            if level == new {
                slider.isHidden = false
                slider.refresh()
                if let start { slider.fold(into: start, animated: false) }
                withoutAnimation { keys[level]?.alphaValue = 0 }
                slider.fold(into: nil, animated: moves)
            } else if !slider.isHidden {
                guard moves else { settle(level); continue }
                CATransaction.begin()
                CATransaction.setCompletionBlock { [weak self] in
                    MainActor.assumeIsolated {
                        guard let self, self.sliders[level]?.isSettled == true else { return }
                        self.settle(level)
                    }
                }
                slider.fold(into: place(of: level), animated: true)
                CATransaction.commit()
            }
        }
        guard moves else { return }
        let pace = LevelSlider.pace(opens: new != nil)
        for (key, frame) in zip(faces, old) where key.alphaValue > 0 { key.slide(from: frame, pace) }
        holdDrops(old: zip(faces, old).map { ($0, $1) }, pace)
        sessions.slide(from: oldChips, pace)
        if sessions.frame.minX != oldPlace.minX { sessions.layer.map { Motion.follow($0, "position.x", by: oldPlace.minX - sessions.frame.minX, pace) } }
        for (view, frame) in zip(wide, oldWide) where !view.isHidden && view.frame != frame { Motion.slide(view, from: frame, pace) }
    }

    /// The drops beside the slider still hang together with it for a moment.
    private func holdDrops(old: [(key: FaceKey, frame: NSRect)], _ pace: Motion.Pace) {
        for (level, slider) in sliders where !slider.isHidden {
            let color = Look.color(level).cgColor, place = key(level).frame, target = openLevel == level ? slider.frame : place
            for (key, frame) in old where key.alphaValue > 0 {
                let onRight = abs(key.frame.maxX + Self.gap - target.minX) < 1
                guard onRight || abs(key.frame.minX - Self.gap - target.maxX) < 1 else { continue }
                key.hold(to: color, onRight: onRight, parts: openLevel == level, more: frame.width - key.frame.width, pace)
            }
        }
    }

    // MARK: Behind the glass

    /// The colours of everything on the bar, dark and out of focus.
    private let backdrop = CAGradientLayer()
    private(set) lazy var liquid = LiquidStage(in: self)
    private static let steps = 32
    private var shownColors: [CGColor] = []

    private func paintBackdrop() {
        withoutAnimation {
            backdrop.frame = bounds
            backdrop.isHidden = Theme.current != .glass
        }
        guard !backdrop.isHidden, bounds.width > 0 else { shownColors = []; return }
        // The chips have to be in their places.
        for view in [sessions, overview] { view.layoutSubtreeIfNeeded() }
        var lights: [(x: CGFloat, color: CGColor)] = []
        func add(_ view: NSView, _ foot: Foot?) {
            guard !view.isHidden, let foot else { return }
            let place = convert(view.bounds, from: view), colors = foot.segments ?? [foot.color, foot.end ?? foot.color]
            for (i, color) in colors.enumerated() { lights.append((place.minX + place.width * (CGFloat(i) + 0.5) / CGFloat(colors.count), color)) }
        }
        func add(_ bar: SessionsBarView) { if !bar.isHidden { bar.chipViews.forEach { add($0.view, ($0.view as? PillButton)?.foot) } } }
        func keys() { for key in [brightness, volume] { add(key, key.foot) } }
        if isOverviewOpen { add(back, back.foot); add(overview); add(app, app.foot) }
        else if isHoursOpen { add(back, back.foot); add(now, now.foot) }
        else if isVideoOpen { add(back, back.foot); add(video, video.foot); if hasSideKeys { keys() } }
        else if isBudsOpen { add(back, back.foot); add(budsKey, budsKey.foot); keys() }
        else {
            if card.isOpen { add(back, back.foot) } else { add(sessions); add(usage, usage.pane); add(now, now.foot) }
            add(card, card.foot); add(budsKey, budsKey.foot); keys(); add(camera, camera.foot)
        }
        let new = (0..<Self.steps).map { i -> CGColor in
            guard i > 0, i < Self.steps - 1 else { return .black }
            let x = bounds.width * CGFloat(i) / CGFloat(Self.steps - 1)
            var sum = [CGFloat](repeating: 0, count: 3), weight: CGFloat = 0.0001
            for light in lights {
                let away = (x - light.x) / 60, w = 1 / pow(1 + away * away, 2), c = light.color.components ?? [0, 0]
                for k in 0..<3 { sum[k] += (c.count < 3 ? c[0] : c[k]) * w }
                weight += w
            }
            return CGColor(srgbRed: sum[0] / weight * 0.3, green: sum[1] / weight * 0.3, blue: sum[2] / weight * 0.3, alpha: 1)
        }
        guard new != shownColors else { return }
        let old = shownColors
        shownColors = new
        withoutAnimation { backdrop.colors = new }
        guard window != nil, !old.isEmpty else { return }
        let flow = CABasicAnimation(keyPath: "colors")
        flow.fromValue = backdrop.presentation()?.colors ?? old
        flow.duration = 0.45
        backdrop.add(flow, forKey: "colors")
    }

    /// The slider is home: its key takes over again.
    private func settle(_ level: SystemLevel) {
        guard openLevel != level, let slider = sliders[level], !slider.isHidden else { return }
        slider.isHidden = true
        withoutAnimation { key(level).alphaValue = opacity(key(level)) }
    }

    private func hold(_ level: SystemLevel, _ down: Bool) {
        if down {
            held.insert(level)
            closing?.invalidate()
        } else {
            held.remove(level)
            // Headphones may take a moment to confirm.
            echoes[level] = ProcessInfo.processInfo.systemUptime + 0.35
            levelMoved(level)
        }
    }

    private func closeSlider(after delay: TimeInterval) {
        closing?.invalidate()
        guard held.isEmpty else { return } // a second finger is still at it
        let timer = Timer(timeInterval: delay, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated { self?.closeSlider() }
        }
        timer.tolerance = delay / 5
        RunLoop.main.add(timer, forMode: .common)
        closing = timer
    }
}
