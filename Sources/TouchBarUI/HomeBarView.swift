import AppKit
import QuartzCore
import Shared

/// Our own bar beside the figure. At the right end the large keys, then music, and in the remaining
/// space the projects Claude works on or, when nothing runs, the limits. A slider or the music opens over all
/// of it, always with the same way back at the left end.
final class HomeBarView: NSView {
    private static let gap: CGFloat = 8
    private static let keyWidth: CGFloat = 74
    private static let cardWidth: CGFloat = 264
    private static let backWidth: CGFloat = 72
    /// The open music or overview goes back by itself after this time without a touch.
    private static let restTime: TimeInterval = 12
    private static let leastContent: CGFloat = 150

    let card = MusicCard()
    let sessions = SessionsBarView()
    /// The limits, while no project is at work.
    private let usage = PillButton(color: .pill)
    private let meters = UsageMetersView()
    /// All chats over the whole bar, and the way into the Claude app.
    let overview = SessionsBarView(limit: 6)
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
    private let app = FaceKey(colors: [CGColor(srgbRed: 0.85, green: 0.47, blue: 0.34, alpha: 1), CGColor(srgbRed: 0.93, green: 0.63, blue: 0.42, alpha: 1)],
                              label: "Claude öffnen")
    private let noChats = NSTextField(labelWithString: "Gerade läuft kein Chat auf diesem Mac")
    private(set) var isOverviewOpen = false
    /// The project whose chats the overview shows; nil for all.
    private var overviewProject: String?
    var onSession: ((String) -> Void)?
    var onApp: (() -> Void)?
    var onOverviewClosed: (() -> Void)?
    /// Closes the music or the overview when nobody touches the bar.
    private var rest: Timer?
    private var closing: Timer?
    private var chips: [ClaudeSessionChip] = []
    private var chipIDs: Set<String> = []
    private var waitingIDs: Set<String> = []
    private var hasMusic = false
    private var showsUsage = false

    init() {
        super.init(frame: NSRect(x: 0, y: 0, width: 900, height: 30))
        panel.wantsLayer = true
        panel.addSubview(slider)
        panel.isHidden = true
        [sessions, usage, card, brightness, volume, camera, panel, overview, noChats, app, back].forEach(addSubview)
        wantsLayer = true
        [sessions, usage, overview, noChats].forEach { $0.wantsLayer = true }
        fillWidth(self)

        let touched: () -> Void = { [weak self] in
            self?.onTouch?()
            self?.restLater()
        }
        back.show(symbolBitmap("chevron.left", size: 19, weight: .bold, colors: [.white]).flatMap(Self.centered))
        back.alphaValue = 0
        back.takesTouches = false
        back.onTap = { [weak self] in self?.goBack() }
        for key in [brightness, volume, camera, back, app] { key.onTouch = touched }
        card.onTouch = touched
        card.onTick = { [weak self] in self?.onTick?() }
        sessions.onTouch = touched
        usage.onTouch = touched
        usage.addSubview(meters)
        usage.setAccessibilityLabel("Claude-Limits, alle Chats zeigen")
        usage.isHidden = true
        overview.onTouch = touched
        app.show(symbolBitmap("sparkle", size: 19, weight: .bold, colors: [.white]).flatMap(Self.centered))
        app.takesTouches = false
        app.onTap = { [weak self] in
            self?.showOverview(false)
            self?.onApp?()
        }
        noChats.font = .systemFont(ofSize: 14, weight: .medium)
        noChats.textColor = NSColor(white: 0.75, alpha: 1)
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
        refreshLevels()
    }

    @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }

    override var intrinsicContentSize: NSSize { NSSize(width: NSView.noIntrinsicMetric, height: 30) }

    // MARK: Content

    func show(chips: [ClaudeSessionChip]) {
        // Chips keep their places while the same projects run.
        let projects = SessionLook.projects(chips), ids = Set(projects.map(\.id))
        let waiting = Set(projects.filter { $0.session.activity == .waitingForUser }.map(\.id))
        if ids == chipIDs, waiting == waitingIDs { sessions.update(projects) }
        else if chipIDs.isEmpty || sessions.isHidden { sessions.arrange(projects) }
        else { sessions.rearrange(projects) }
        waitingIDs = waiting
        chipIDs = ids
        if isOverviewOpen {
            let old = inOverview
            self.chips = chips
            if old.isEmpty { overview.arrange(inOverview) } else { overview.update(inOverview) }
            noChats.isHidden = !inOverview.isEmpty
        }
        self.chips = chips
        chooseContent()
    }

    func show(_ new: ClaudeUsage?) {
        _ = meters.show(new)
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
        let idle = chips.allSatisfy { $0.session.activity == .sleeping }
        let turns = showsUsage != (idle && meters.count > 0)
        showsUsage = idle && meters.count > 0
        placeContent()
        // The other content comes in softly.
        let new = showsUsage ? usage : sessions
        if turns, window != nil, !new.isHidden, new.alphaValue == 1, !isAway {
            new.layer.map { Motion.follow($0, "opacity", by: -1, .ease(0.3)) }
        }
        needsLayout = true
    }

    private func placeContent() {
        let fits = contentWidth >= Self.leastContent
        usage.isHidden = !showsUsage || !fits
        sessions.isHidden = showsUsage || chipIDs.isEmpty || !fits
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
        let padding: CGFloat = 12
        meters.visible = (0...meters.count).last { UsageMetersView.width($0) + 2 * padding <= content.width } ?? 0
        let wide = UsageMetersView.width(meters.visible)
        usage.frame = NSRect(x: 0, y: 0, width: wide + 2 * padding, height: height)
        meters.frame = NSRect(x: padding, y: 0, width: wide, height: height)
        placeContent()

        panel.frame = bounds
        let left = Self.backWidth + Self.gap
        slider.frame = NSRect(x: left, y: 0, width: max(0, bounds.width - left), height: height)
        app.frame = NSRect(x: bounds.width - Self.keyWidth, y: 0, width: Self.keyWidth, height: height)
        overview.frame = NSRect(x: left, y: 0, width: max(0, bounds.width - left - Self.keyWidth), height: height)
        let line = noChats.intrinsicContentSize
        noChats.frame = NSRect(x: left + 8, y: ((height - line.height) / 2).rounded(), width: line.width + 4, height: line.height)
        back.frame = NSRect(x: 0, y: 0, width: Self.backWidth, height: height)
        if isAway {
            // Everything gathers towards the figure, which is to the right.
            for view in subviews { view.frame.origin.x += (bounds.width - view.frame.midX) * 0.4 }
        }
    }

    // MARK: The large music display

    var isMusicOpen: Bool { card.isOpen }

    func showMusic(_ open: Bool, animated: Bool = true) {
        guard open != card.isOpen, hasMusic || !open else { return }
        closePanel(animated: false)
        if open { showOverview(false, animated: false) }
        let chats = [sessions, usage].filter { !$0.isHidden }
        layoutSubtreeIfNeeded()
        card.stretch(to: cardFrame(open: open), open: open, animated: animated)
        needsLayout = true
        showBack(open || isOverviewOpen, animated: animated)
        restLater()
        for view in [sessions, usage] {
            guard !isOverviewOpen else { break }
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

    /// Starts the time to rest anew, or ends it when nothing is open.
    private func restLater() {
        rest?.invalidate()
        rest = nil
        guard card.isOpen || isOverviewOpen else { return }
        let timer = Timer(timeInterval: Self.restTime, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                // Not under a finger or an open slider: that one closes first.
                if self.panel.isOpen || self.card.isHeld { self.restLater() } else { self.goBack() }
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
        closePanel(animated: false)
        isOverviewOpen = open
        let projects = Dictionary(sessions.chipViews.map { ($0.id, overview.convert($0.view.frame, from: sessions)) },
                                  uniquingKeysWith: { a, _ in a })
        // Chats unfold out of their project.
        let places = Dictionary(chips.compactMap { chip in projects[SessionLook.key(chip)].map { (chip.id, $0) } },
                                uniquingKeysWith: { a, _ in a })
        let moves = animated && window != nil && !Motion.isReduced
        // The chips themselves travel only from where they can be seen.
        let travels = moves && !sessions.isHidden && !card.isOpen
        app.takesTouches = open
        if open {
            overview.isHidden = false
            noChats.isHidden = !inOverview.isEmpty
            layoutSubtreeIfNeeded()
            overview.arrange(inOverview)
            overview.layoutSubtreeIfNeeded()
        }
        showBack(open || card.isOpen, animated: animated)
        restLater()
        let under: [NSView] = [brightness, volume, camera, card, sessions, usage]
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

    // MARK: The way back

    /// One step back towards the usual bar. False if it already shows.
    @discardableResult func goBack() -> Bool {
        if panel.isOpen { closePanel() } else if isOverviewOpen { showOverview(false) } else if card.isOpen { showMusic(false) } else { return false }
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
        if isOverviewOpen { return 0 }
        if card.isOpen, view === sessions || view === usage { return 0 }
        return (view === brightness && SystemLevel.brightness.value == nil) || (view === volume && SystemLevel.volume.value == nil) ? 0.35 : 1
    }

    /// What the open slider replaces.
    private var neighbours: [NSView] {
        [brightness, volume, camera, card, sessions, usage].filter { $0 !== key(slider.level) }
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
        showBack(card.isOpen || isOverviewOpen, animated: animated)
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
