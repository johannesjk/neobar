import AppKit
import Shared
import TouchBarBridge

public enum TouchFeedback: Sendable {
    /// A finger landed on one of our enabled buttons.
    case press
    /// A long press on the figure was recognised. Follows the `.press` of the same touch.
    case longPress
    /// A slider passed one of its steps.
    case tick
}

@MainActor public final class TouchBarPresenter: TouchBarPresenting, NowPlayingPresenting {
    public var onClaude: (() -> Void)?
    public var onPick: ((String) -> Void)?
    public var onPlayPause: (() -> Void)?
    public var onNext: (() -> Void)?
    public var onPrevious: (() -> Void)?
    public var onSeek: ((Double) -> Void)?
    public var onCaptions: (() -> Void)?
    public var onRate: ((Double) -> Void)?
    /// The finger is at this second of the video; the answer goes to `showPreview`.
    public var onPreview: ((Double) -> Void)?
    public var onBudsMode: ((BudsState.Mode) -> Void)?
    public var onBudsOpened: (() -> Void)?
    public var onBudsPanel: (() -> Void)?
    /// Gets the id of the tapped session. Only sessions with a host session can be tapped.
    public var onSession: ((String) -> Void)?
    /// For haptic feedback. Only real touches cause it, never updates.
    public var onTouch: ((TouchFeedback) -> Void)?

    /// A tap on the figure while our bar or the front app's keys show: the user wants the other one.
    public var onToggleHome: (() -> Void)?
    /// Leaves the space to the front app.
    public var homeHidden = false { didSet { if homeHidden != oldValue { refresh() } } }

    /// Without Claude in front, time and weather take the place of the projects.
    public var isClaudeInFront = true { didSet { if isClaudeInFront != oldValue { homeView?.setClaudeInFront(isClaudeInFront); updateLive() } } }
    public var onAppointment: ((Appointment) -> Void)?
    /// Every minute while the weather can be seen.
    public var onWeatherSeen: (() -> Void)?

    /// False when this macOS version lacks a private call the add-on needs. Nothing is shown then.
    public static var isSupported: Bool { TBBridge.isSupported }
    public var isSupported: Bool { Self.isSupported }

    enum Bar { case suggestions, home }

    private static let trayID = NSTouchBarItem.Identifier("io.github.johannesjk.neobar.claude")
    /// Must not equal trayID, see TBBridge.present.
    private static let modalID = NSTouchBarItem.Identifier("io.github.johannesjk.neobar.bar")
    private static let coverID = NSTouchBarItem.Identifier("io.github.johannesjk.neobar.whole")
    private static let slots = 3

    // State
    private var words: [String] = []
    /// Runs while the suggestions bar stays up without words.
    private var hold: Timer?
    private var chips: [ClaudeSessionChip] = []
    private var usage: ClaudeUsage?
    private var track: NowPlayingInfo?
    private var artwork: ArtworkStyle?
    /// The whole picture, which only a video shows.
    private var picture: CGImage?
    private var videoDetails: VideoDetails?
    private var forecast: Forecast?
    private var battery: LowBattery?
    private var buds: BudsState?
    private var appointment: Appointment?
    /// Player whose icon stands in for missing artwork; nil while real artwork shows.
    private var iconBundleID: String?
    private var companion: NSView?
    private var displayAsleep = false

    // What is on the bar. At most one of our bars at a time.
    private var trayItem: NSCustomTouchBarItem?
    private var slotKeeper: SlotKeeper?
    private var stripWatcher: StripWatcher?
    private(set) var strip: StripView?
    private var presented: Bar?
    /// Lies over everything while our usual bar shows, see CoverStage.
    private var cover: NSTouchBar?
    private(set) var isCovered = false
    private var waitsForPassword = false
    private(set) var stage: BarStage?
    let coverStage = CoverStage()
    /// Project names have no place on a locked screen.
    private var isLocked = false
    private var levelWatcher: LevelWatcher?
    /// Replaced in tests.
    var asksForPassword = TouchBarPresenter.isAskingForPassword

    // Built when first needed, then reused.
    private var bars: [Bar: NSTouchBar] = [:]
    private var suggestionButtons: [PillButton] = []
    private(set) var homeView: HomeBarView?

    public init() {}

    // MARK: Install

    public func install() {
        guard isSupported, trayItem == nil else { return }
        let view = StripView()
        view.claude.onTap = { [weak self] in self?.figureTapped() }
        view.claude.onLongPress = { [weak self] in self?.longPressed() }
        view.claude.onTouch = { [weak self] in self?.onTouch?(.press) }
        let item = NSCustomTouchBarItem(identifier: Self.trayID)
        item.view = view
        guard TBBridge.addTrayItem(item) else { return }
        trayItem = item
        strip = view
        let keeper = SlotKeeper { [weak self] in
            guard let item = self?.trayItem else { return }
            _ = TBBridge.reclaimSlot(forTrayItem: item)
        }
        keeper.start()
        slotKeeper = keeper
        let watcher = StripWatcher { [weak self] in
            guard let self, let item = self.trayItem else { return }
            // The new ControlStrip does not know our item, so register it from scratch.
            _ = TBBridge.removeTrayItem(item)
            _ = TBBridge.addTrayItem(item)
            self.slotKeeper?.claimSoon()
        }
        watcher.start()
        stripWatcher = watcher
        let levels = LevelWatcher(changed: { [weak self] in self?.homeView?.levelsChanged() },
                                  moved: { [weak self] in self?.homeView?.levelMoved($0) })
        levels.start()
        levelWatcher = levels
        let center = NSWorkspace.shared.notificationCenter
        center.addObserver(self, selector: #selector(displaySleeps),
                           name: NSWorkspace.screensDidSleepNotification, object: nil)
        center.addObserver(self, selector: #selector(displayWakes),
                           name: NSWorkspace.screensDidWakeNotification, object: nil)
        coverStage.claude.onTap = view.claude.onTap
        coverStage.claude.onLongPress = view.claude.onLongPress
        coverStage.claude.onTouch = view.claude.onTouch
        NotificationCenter.default.addObserver(self, selector: #selector(windowResized),
                                               name: NSWindow.didResizeNotification, object: nil)
        isLocked = (CGSessionCopyCurrentDictionary() as? [String: Any])?["CGSSessionScreenIsLocked"] as? Bool ?? false
        let session = DistributedNotificationCenter.default()
        session.addObserver(self, selector: #selector(screenLocked), name: .init("com.apple.screenIsLocked"), object: nil)
        session.addObserver(self, selector: #selector(screenUnlocked), name: .init("com.apple.screenIsUnlocked"), object: nil)
        if let companion { view.claude.content = companion }
        refresh()
    }

    /// Puts `view` into the Claude button in place of the plain icon. Works before and after install().
    /// The view is resized to the button, 56 to 71 x 30 points.
    /// `Theme.current` is another one now.
    public func themeChanged() { homeView?.themeChanged() }

    public func setCompanionView(_ view: NSView) {
        companion = view
        (isCovered ? coverStage.claude : strip?.claude)?.content = view
    }

    public func uninstall() {
        NSWorkspace.shared.notificationCenter.removeObserver(self)
        NotificationCenter.default.removeObserver(self)
        DistributedNotificationCenter.default().removeObserver(self)
        uncover()
        if let cover { _ = TBBridge.dismiss(cover) }
        displayAsleep = false
        endHold()
        words = []
        homeView?.closeSlider(animated: false)
        slotKeeper?.stop()
        slotKeeper = nil
        stripWatcher?.stop()
        stripWatcher = nil
        levelWatcher?.stop()
        levelWatcher = nil
        let item = trayItem
        trayItem = nil
        refresh() // without a tray item no bar is wanted
        if let item { _ = TBBridge.removeTrayItem(item) }
        strip = nil
        bars = [:]
        suggestionButtons = []
        homeView = nil
        stage = nil
        cover = nil
    }

    // MARK: Suggestions

    public func showSuggestions(_ words: [String]) {
        let next = Array(words.filter { !$0.isEmpty }.prefix(Self.slots))
        guard next != self.words || hold != nil else { return }
        endHold()
        self.words = next
        refresh()
    }

    /// No words right now, but the user is still typing: blanks the slots and closes the bar only
    /// after a second. Taking a bar down and up again for every other letter flickers and costs power.
    public func holdSuggestions() {
        guard presented == .suggestions else { return showSuggestions([]) }
        words = []
        hold?.invalidate()
        let timer = Timer(timeInterval: 1, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated { self?.showSuggestions([]) }
        }
        timer.tolerance = 0.2
        RunLoop.main.add(timer, forMode: .common)
        hold = timer
        refresh()
    }

    private func endHold() {
        hold?.invalidate()
        hold = nil
    }

    private func longPressed() {
        onTouch?(.longPress)
        // The second one leads back to where the first came from.
        if let homeView, homeView.isOverviewOpen {
            homeView.showOverview(false)
            return
        }
        // Also while the front app's own keys show: the overview then comes for as long as it is open.
        _ = bar(for: .home)
        homeView?.show(chips: chips)
        homeView?.showOverview(true, animated: presented == .home)
        refresh()
    }

    // MARK: Music

    public func showNowPlaying(_ info: NowPlayingInfo?) {
        guard info != track else { return }
        track = info
        reclaimSlot() // Apple's Now Playing item wants the same slot when music starts
        if let info {
            // Real artwork stays until setArtwork replaces it; the icon follows the player.
            if artwork == nil || (iconBundleID != nil && iconBundleID != info.bundleID) { usePlayerIcon(info.bundleID) }
        } else {
            artwork = nil
            picture = nil
            iconBundleID = nil
        }
        refresh()
    }

    public func setArtwork(_ image: NSImage?) {
        guard let track else { return }
        if let image {
            artwork = ArtworkStyle(image: image)
            picture = image.cgImage(forProposedRect: nil, context: nil, hints: nil)
            iconBundleID = nil
            applyArtwork()
        } else if iconBundleID != track.bundleID {
            usePlayerIcon(track.bundleID)
        }
    }

    private func usePlayerIcon(_ bundleID: String) {
        artwork = ArtworkStyle(playerBundleID: bundleID)
        picture = nil
        iconBundleID = bundleID
        applyArtwork()
    }

    private func applyArtwork() {
        if let artwork {
            homeView?.video.show(artwork: picture, ground: artwork.ground, color: artwork.color)
            refresh()
        }
    }

    // MARK: Video

    public func showVideoDetails(_ new: VideoDetails?) {
        videoDetails = new
        homeView?.video.show(new)
    }

    public func showPreview(_ image: CGImage) { homeView?.video.show(preview: image) }

    // MARK: Earbuds

    /// nil while none are connected.
    public func showBuds(_ new: BudsState?) {
        buds = new
        homeView?.show(new)
    }

    // MARK: Time and weather

    /// Whether a place for the weather has been chosen.
    public var hasWeatherPlace = false {
        didSet { homeView?.now.hasPlace = hasWeatherPlace }
    }

    public func showForecast(_ new: Forecast?) {
        forecast = new
        homeView?.show(new)
    }

    public func showAppointment(_ new: Appointment?) {
        appointment = new
        homeView?.now.show(new)
    }

    public func showBattery(_ new: LowBattery?) {
        battery = new
        homeView?.now.show(new)
    }

    /// Clock, wave and progress run only while they can be seen.
    private func updateLive() {
        let live = presented == .home && !displayAsleep
        homeView?.isLive = live
        homeView?.now.isLive = live && !isClaudeInFront
    }

    // MARK: Claude app

    /// The limits, shown while no project is at work.
    public func showUsage(_ new: ClaudeUsage?) {
        guard new != usage else { return }
        usage = new
        if presented == .home { refresh() }
    }

    // MARK: Sessions

    /// The running chats.
    public func showSessionChips(_ chips: [ClaudeSessionChip]) {
        guard chips != self.chips else { return }
        self.chips = chips
        refresh()
    }

    func figureTapped() {
        guard choice == .home, let bar = bars[.home] else {
            onToggleHome?()
            return
        }
        if presented == .home, !((isCovered ? cover : bar)?.isVisible ?? false) {
            // Something else took our place: the tap brings the bar back.
            uncover()
            _ = TBBridge.dismiss(bar)
            presented = nil
            refresh()
        } else if homeView?.goBack() != true {
            onToggleHome?()
        }
    }

    @objc private func displaySleeps() { displayAsleep = true; refresh() }
    @objc private func displayWakes() {
        displayAsleep = false
        reclaimSlot()
        refresh()
    }

    // MARK: The whole Touch Bar

    @objc private func windowResized(_ note: Notification) {
        guard let window = note.object as? NSWindow, window === stage?.window else { return }
        checkCover()
    }

    @objc func screenLocked() { isLocked = true; checkCover() }
    @objc func screenUnlocked() { isLocked = false; checkCover() }

    /// Our bar covers everything, except where the Touch Bar belongs to macOS. A password prompt takes the
    /// room in the app region, below the cover, which is how we hear of it.
    private func checkCover() {
        let asks = presented == .home && asksForPassword()
        let wantsCover = presented == .home && !isLocked && !asks
        if wantsCover, !isCovered { coverUp() } else if !wantsCover, isCovered { uncover() }
        guard asks, !waitsForPassword else { return }
        waitsForPassword = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 1) { [weak self] in
            self?.waitsForPassword = false
            self?.checkCover()
        }
    }

    private func coverUp() {
        guard let homeView, let companion = strip?.claude.content else { return }
        let bar = cover ?? makeBar(coverStage, "whole")
        cover = bar
        coverStage.take(homeView)
        strip?.claude.content = NSView()
        coverStage.claude.content = companion
        isCovered = true
        if !TBBridge.presentWholeBar(bar, identifier: Self.coverID) { uncover() }
    }

    private func uncover() {
        guard isCovered else { return }
        isCovered = false
        coverStage.freeze()
        let companion = coverStage.claude.content
        coverStage.claude.content = NSView()
        strip?.claude.content = companion
        stage?.take()
        // Below it our usual bar gets one pass to be drawn.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) { [weak self] in
            guard let self, !self.isCovered, let cover = self.cover else { return }
            _ = TBBridge.dismiss(cover)
        }
    }

    /// There the Touch Bar belongs to macOS, which may show Touch ID or its own keys.
    private static func isAskingForPassword() -> Bool {
        let windows = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] ?? []
        let askers: Set<String> = ["SecurityAgent", "coreautha", "coreauthd", "LocalAuthenticationRemoteService"]
        return windows.contains { askers.contains($0[kCGWindowOwnerName as String] as? String ?? "") }
    }

    private func reclaimSlot() {
        if let trayItem { _ = TBBridge.reclaimSlot(forTrayItem: trayItem) }
    }

    // MARK: Choosing the bar

    private var wanted: Bar? { trayItem == nil ? nil : choice }

    /// Suggestions first, then our usual bar.
    /// nil: the front app has the space.
    var choice: Bar? {
        if !words.isEmpty || hold != nil { return .suggestions }
        return homeHidden && homeView?.isOverviewOpen != true ? nil : .home
    }

    /// Presents only when the kind of bar changes; new content goes into the views already on screen.
    private func refresh() {
        let wanted = self.wanted
        let bar = wanted.map(bar(for:))
        switch wanted {
        case .suggestions:
            for (i, button) in suggestionButtons.enumerated() {
                button.setWord(i < words.count ? words[i] : nil)
            }
        case .home:
            homeView?.show(chips: chips)
            homeView?.show(usage)
            homeView?.show(track: track, artwork: artwork)
        case nil:
            break
        }

        if wanted != presented {
            if wanted == nil, presented == .home, trayItem != nil, !displayAsleep, let homeView {
                // macOS only knows a hard cut, so our bar leaves first and is taken down once it is empty.
                homeView.closeSlider(animated: false)
                homeView.isLive = false
                homeView.now.isLive = false
                homeView.setAway(true, animated: true) { [weak self] in self?.takeDownHome() }
                return
            }
            if wanted == .home {
                homeView?.refreshLevels()
                homeView?.setAway(true, animated: false)
            } else {
                homeView?.closeSlider(animated: false)
            }
            uncover()
            if let presented, let old = bars[presented] { _ = TBBridge.dismiss(old) }
            presented = nil
            if let bar, TBBridge.present(bar, identifier: Self.modalID) { presented = wanted }
        }
        if presented == .home {
            if !isCovered { checkCover() }
            enterHome()
        }
        updateLive()
    }

    private func takeDownHome() {
        guard wanted == nil, presented == .home, let bar = bars[.home] else { return }
        uncover()
        _ = TBBridge.dismiss(bar)
        presented = nil
    }

    /// Also turns a bar round that is just leaving.
    private func enterHome() {
        guard let homeView, homeView.isAway else { return }
        // A bar that was just put up is on the display with the next pass.
        DispatchQueue.main.async { [weak self] in
            guard let self, self.presented == .home, self.wanted == .home else { return }
            homeView.setAway(false, animated: !self.displayAsleep)
        }
    }

    // MARK: Building

    private func bar(for kind: Bar) -> NSTouchBar {
        if let bar = bars[kind] { return bar }
        let content: NSView
        switch kind {
        case .suggestions: content = makeSuggestions()
        case .home: content = makeHome()
        }
        if let row = content as? NSStackView {
            let buttons = row.arrangedSubviews.flatMap { ($0 as? ButtonGroup)?.buttons ?? [$0 as? PillButton].compactMap { $0 } }
            for button in buttons { button.onTouch = { [weak self] in self?.onTouch?(.press) } }
        }
        let bar = makeBar(content, "\(kind)")
        bars[kind] = bar
        return bar
    }

    private func makeBar(_ content: NSView, _ name: String) -> NSTouchBar {
        let id = NSTouchBarItem.Identifier("io.github.johannesjk.neobar.\(name)")
        let item = NSCustomTouchBarItem(identifier: id)
        item.view = content
        let bar = NSTouchBar()
        // macOS puts a close box at the left end, which would take the whole bar away. It only leaves
        // that place to an item for the Escape key, so it gets one without a width.
        let nothing = NSCustomTouchBarItem(identifier: .init("\(id.rawValue).left"))
        nothing.view = NSView()
        nothing.view.widthAnchor.constraint(equalToConstant: 0).isActive = true
        bar.templateItems = [item, nothing]
        bar.defaultItemIdentifiers = [id]
        bar.escapeKeyReplacementItemIdentifier = nothing.identifier
        return bar
    }

    private func makeSuggestions() -> NSView {
        suggestionButtons = (0..<Self.slots).map { i in
            let button = PillButton(color: i == 0 ? .pillStrong : .pill)
            button.onPress = { [weak self] in
                guard let self, i < self.words.count else { return }
                self.onPick?(self.words[i])
            }
            return button
        }
        return makeRow(suggestionButtons, spacing: 8)
    }

    private func makeHome() -> NSView {
        let view = HomeBarView()
        view.onTouch = { [weak self] in self?.onTouch?(.press) }
        view.onTick = { [weak self] in self?.onTouch?(.tick) }
        view.onScreenshot = { SystemControls.screenshot() }
        view.card.onPlayPause = { [weak self] in self?.onPlayPause?() }
        view.card.previous.onPress = { [weak self] in self?.onPrevious?() }
        view.card.onSeek = { [weak self] in self?.onSeek?($0) }
        view.card.next.onPress = { [weak self] in self?.onNext?() }
        view.video.onPlayPause = { [weak self] in self?.onPlayPause?() }
        view.video.onSeek = { [weak self] in self?.onSeek?($0) }
        view.video.onCaptions = { [weak self] in self?.onCaptions?() }
        view.video.onRate = { [weak self] in self?.onRate?($0) }
        view.video.onPreview = { [weak self] in self?.onPreview?($0) }
        view.video.show(videoDetails)
        view.budsView.onMode = { [weak self] in self?.onBudsMode?($0) }
        view.budsView.onPanel = { [weak self] in self?.onBudsPanel?() }
        view.onBudsOpened = { [weak self] in self?.onBudsOpened?() }
        view.show(buds)
        if let artwork { view.video.show(artwork: picture, ground: artwork.ground, color: artwork.color) }
        view.onSession = { [weak self] id in self?.onSession?(id) }
        view.onApp = { [weak self] in self?.onClaude?() }
        view.onOverviewClosed = { [weak self] in self?.refresh() }
        view.now.onMinute = { [weak self] in self?.onWeatherSeen?() }
        view.setClaudeInFront(isClaudeInFront)
        view.show(forecast)
        view.now.show(battery)
        view.now.show(appointment)
        view.now.hasPlace = hasWeatherPlace
        view.onAppointment = { [weak self] in self?.onAppointment?($0) }
        homeView = view
        let stage = BarStage(view)
        self.stage = stage
        return stage
    }
}
