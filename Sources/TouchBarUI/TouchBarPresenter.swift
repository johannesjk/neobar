import AppKit
import Shared
import TouchBarBridge

public enum TouchFeedback: Sendable {
    /// A finger landed on one of our enabled buttons.
    case press
    /// The long press that opens the layout bar was recognised. Follows the `.press` of the same touch.
    case longPress
}

@MainActor public final class TouchBarPresenter: TouchBarPresenting, NowPlayingPresenting {
    public var onClaude: (() -> Void)?
    public var onPick: ((String) -> Void)?
    public var onPlayPause: (() -> Void)?
    public var onNext: (() -> Void)?
    public var onPrevious: (() -> Void)?
    /// Gets the id of the tapped action. Only ever called by a tap.
    public var onClaudeAction: ((String) -> Void)?
    /// Gets the id of the tapped session. Only sessions with a host session can be tapped.
    public var onSession: ((String) -> Void)?
    /// For haptic feedback. Only real touches cause it, never updates.
    public var onTouch: ((TouchFeedback) -> Void)?

    /// Our own screenshot key beside the figure. For when Apple's keys are hidden.
    public var showsCamera = false { didSet { strip?.showsCamera = showsCamera } }

    /// False when this macOS version lacks a private call the add-on needs. Nothing is shown then.
    public static var isSupported: Bool { TBBridge.isSupported }
    public var isSupported: Bool { Self.isSupported }

    enum Bar { case level, suggestions, layout, sessions, music, claude }

    private static let trayID = NSTouchBarItem.Identifier("io.github.johannesjk.neobar.claude")
    /// Must not equal trayID, see TBBridge.present.
    private static let modalID = NSTouchBarItem.Identifier("io.github.johannesjk.neobar.bar")
    private static let slots = 3

    // State
    private var words: [String] = []
    /// Runs while the suggestions bar stays up without words.
    private var hold: Timer?
    private var layoutOpen = false
    private var musicOpen = false
    private var claudeActions: [ClaudeAction] = []
    private var chips: [ClaudeSessionChip] = []
    private var usage: ClaudeUsage?
    private var sessionsOpen = false
    /// The order is chosen once per opening.
    private var sessionsNeedOrder = false
    /// Closed by the user; holds until the actions go away, that is until Claude leaves the front.
    private var claudeClosed = false
    private var track: NowPlayingInfo?
    private var artwork: ArtworkStyle?
    /// Player whose icon stands in for missing artwork; nil while real artwork shows.
    private var iconBundleID: String?
    private var companion: NSView?
    private var displayAsleep = false
    /// The large slider, opened by dragging on the figure. Closes shortly after the last touch.
    private var levelOpen: SystemLevel?
    private var levelEnd: Timer?
    /// Points of finger travel for the whole range; the figure sits near the end of the bar.
    private static let dragSpan: CGFloat = 220

    // What is on the bar. At most one of our bars at a time.
    private var trayItem: NSCustomTouchBarItem?
    private var slotKeeper: SlotKeeper?
    private var stripWatcher: StripWatcher?
    private var strip: StripView?
    private var presented: Bar?

    // Built when first needed, then reused.
    private var bars: [Bar: NSTouchBar] = [:]
    private var suggestionButtons: [PillButton] = []
    private var layoutSliders: [LevelSlider] = []
    private var levelSlider: LevelSlider?
    private var transportGroup: ButtonGroup?
    private var musicView: MusicView?
    private var claudeView: ClaudeBarView?
    private var sessionsView: SessionsBarView?

    public init() {}

    // MARK: Install

    public func install() {
        guard isSupported, trayItem == nil else { return }
        let view = StripView()
        view.claude.onTap = { [weak self] in self?.figureTapped() }
        view.claude.onLongPress = { [weak self] in self?.longPressed() }
        view.music.onTap = { [weak self] in self?.toggleMusic() }
        view.music.onLongPress = { [weak self] in self?.longPressed() }
        view.onDrag = { [weak self] in self?.figureDragged(leftHalf: $0, distance: $1, room: $2, phase: $3) }
        view.camera.onTap = { [weak self] in
            self?.strip?.snap()
            SystemControls.screenshot()
        }
        view.camera.onLongPress = { [weak self] in self?.longPressed() }
        view.showsCamera = showsCamera
        for tile in [view.claude, view.music, view.camera] { tile.onTouch = { [weak self] in self?.onTouch?(.press) } }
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
        let center = NSWorkspace.shared.notificationCenter
        center.addObserver(self, selector: #selector(displaySleeps),
                           name: NSWorkspace.screensDidSleepNotification, object: nil)
        center.addObserver(self, selector: #selector(displayWakes),
                           name: NSWorkspace.screensDidWakeNotification, object: nil)
        if let companion { view.claude.content = companion }
        view.showMusic(artwork)
        refresh()
    }

    /// Puts `view` into the Claude button in place of the plain icon. Works before and after install().
    /// The view is resized to the button: about 56 x 30 points, or 32 x 30 while music shares the slot.
    public func setCompanionView(_ view: NSView) {
        companion = view
        strip?.claude.content = view
    }

    public func uninstall() {
        NSWorkspace.shared.notificationCenter.removeObserver(self)
        displayAsleep = false
        endHold()
        words = []
        layoutOpen = false
        musicOpen = false
        sessionsOpen = false
        levelEnd?.invalidate()
        levelOpen = nil
        slotKeeper?.stop()
        slotKeeper = nil
        stripWatcher?.stop()
        stripWatcher = nil
        let item = trayItem
        trayItem = nil
        refresh() // without a tray item no bar is wanted
        if let item { _ = TBBridge.removeTrayItem(item) }
        strip = nil
        bars = [:]
        suggestionButtons = []
        layoutSliders = []
        levelSlider = nil
        transportGroup = nil
        musicView = nil
        claudeView = nil
        sessionsView = nil
    }

    // MARK: Suggestions and layout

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

    public func showLayout() {
        guard !layoutOpen else { return }
        layoutOpen = true
        refresh()
    }

    public func hideLayout() {
        guard layoutOpen else { return }
        layoutOpen = false
        refresh()
    }

    private func longPressed() {
        onTouch?(.longPress)
        layoutOpen ? hideLayout() : showLayout()
    }

    // MARK: Brightness and volume

    /// Left half of the slot: brightness, right half: volume. The finger may leave the figure.
    func figureDragged(leftHalf: Bool, distance: CGFloat, room: CGFloat, phase: NSGestureRecognizer.State) {
        switch phase {
        case .began:
            let level: SystemLevel = leftHalf ? .brightness : .volume
            guard level.value != nil else { return }
            levelEnd?.invalidate()
            levelOpen = level
            refresh()
            levelSlider?.begin()
        case .changed:
            if levelOpen != nil { levelSlider?.drag(distance, span: Self.dragSpan, room: room) }
        case .ended:
            closeLevel(after: 2)
        default:
            // If macOS takes the touch away, the slider stays long enough to be used directly.
            closeLevel(after: 4)
        }
    }

    private func closeLevel(after delay: TimeInterval) {
        guard levelOpen != nil else { return }
        levelEnd?.invalidate()
        let timer = Timer(timeInterval: delay, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.levelOpen = nil
                self?.refresh()
            }
        }
        timer.tolerance = delay / 5
        RunLoop.main.add(timer, forMode: .common)
        levelEnd = timer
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
            iconBundleID = nil
            musicOpen = false
            strip?.showMusic(nil)
        }
        refresh()
    }

    public func setArtwork(_ image: NSImage?) {
        guard let track else { return }
        if let image {
            artwork = ArtworkStyle(image: image)
            iconBundleID = nil
            applyArtwork()
        } else if iconBundleID != track.bundleID {
            usePlayerIcon(track.bundleID)
        }
    }

    private func usePlayerIcon(_ bundleID: String) {
        artwork = ArtworkStyle(playerBundleID: bundleID)
        iconBundleID = bundleID
        applyArtwork()
    }

    private func applyArtwork() {
        guard let artwork else { return }
        strip?.showMusic(artwork)
        musicView?.show(artwork)
    }

    /// Opens the large display, also when another bar the user opened is in front of it.
    private func toggleMusic() {
        guard track != nil else { return }
        musicOpen = layoutOpen || sessionsOpen || !musicOpen
        layoutOpen = false
        sessionsOpen = false
        refresh()
    }

    private func closeMusic() {
        musicOpen = false
        refresh()
    }

    // MARK: Claude app

    /// Actions to offer while the Claude app is in front. An empty array hides the bar.
    public func showClaudeActions(_ actions: [ClaudeAction]) {
        if actions.isEmpty { claudeClosed = false }
        guard actions != claudeActions else { return }
        claudeActions = actions
        refresh()
    }

    /// The limits, for the free space of the Claude bar.
    public func showUsage(_ new: ClaudeUsage?) {
        guard new != usage else { return }
        usage = new
        if presented == .claude { refresh() }
    }

    // MARK: Sessions

    /// Sessions for the sessions bar and for the marks in the Claude bar. Does not open a bar.
    public func showSessionChips(_ chips: [ClaudeSessionChip]) {
        guard chips != self.chips else { return }
        self.chips = chips
        if chips.isEmpty { sessionsOpen = false }
        refresh()
    }

    /// Does nothing while there are no sessions.
    public func openSessions() {
        guard !chips.isEmpty, !sessionsOpen || layoutOpen else { return }
        layoutOpen = false
        sessionsOpen = true
        sessionsNeedOrder = true
        refresh()
    }

    public func closeSessions() {
        guard sessionsOpen else { return }
        sessionsOpen = false
        refresh()
    }

    /// Sessions if something is going on, otherwise the Claude app. A second tap closes the sessions.
    func figureTapped() {
        if sessionsOpen, !layoutOpen {
            closeSessions()
        } else if chips.contains(where: { $0.session.activity != .sleeping }) {
            openSessions()
        } else {
            onClaude?()
        }
    }

    func closeClaude() {
        claudeClosed = true
        refresh()
    }

    @objc private func displaySleeps() { displayAsleep = true; refresh() }
    @objc private func displayWakes() {
        displayAsleep = false
        reclaimSlot()
        refresh()
    }

    private func reclaimSlot() {
        if let trayItem { _ = TBBridge.reclaimSlot(forTrayItem: trayItem) }
    }

    // MARK: Choosing the bar

    private var wanted: Bar? { trayItem == nil ? nil : choice }

    /// Suggestions first, then a bar the user opened, then the Claude bar, which opens by itself.
    /// nil: the front app has the space.
    var choice: Bar? {
        if levelOpen != nil { return .level }
        if !words.isEmpty || hold != nil { return .suggestions }
        if layoutOpen { return .layout }
        if sessionsOpen, !chips.isEmpty { return .sessions }
        if musicOpen, track != nil { return .music }
        if !claudeActions.isEmpty, !claudeClosed { return .claude }
        return nil
    }

    /// Presents only when the kind of bar changes; new content goes into the views already on screen.
    private func refresh() {
        let wanted = self.wanted
        let bar = wanted.map(bar(for:))
        switch wanted {
        case .level:
            if let levelOpen { levelSlider?.level = levelOpen }
        case .suggestions:
            for (i, button) in suggestionButtons.enumerated() {
                button.setWord(i < words.count ? words[i] : nil)
            }
        case .layout:
            let canPost = SystemControls.canPostKeys
            // What cannot work yet is left out; the rest gets its room.
            transportGroup?.isHidden = !canPost && track == nil
        case .music:
            if let track { musicView?.show(track) }
        case .claude:
            claudeView?.show(claudeActions)
            claudeView?.show(chips)
            claudeView?.show(usage)
        case .sessions:
            if sessionsNeedOrder { sessionsView?.arrange(chips) } else { sessionsView?.update(chips) }
            sessionsNeedOrder = false
        case nil:
            break
        }

        if wanted != presented {
            if wanted == .layout { layoutSliders.forEach { $0.refresh() } }
            if let presented, let old = bars[presented] { _ = TBBridge.dismiss(old) }
            presented = nil
            if let bar, TBBridge.present(bar, identifier: Self.modalID) { presented = wanted }
        }
        musicView?.isLive = presented == .music && !displayAsleep
    }

    // MARK: Building

    private func bar(for kind: Bar) -> NSTouchBar {
        if let bar = bars[kind] { return bar }
        let content: NSView
        switch kind {
        case .level: content = makeLevel()
        case .suggestions: content = makeSuggestions()
        case .layout: content = makeLayout()
        case .music: content = makeMusic()
        case .claude: content = makeClaude()
        case .sessions: content = makeSessions()
        }
        let id = NSTouchBarItem.Identifier("io.github.johannesjk.neobar.\(kind)")
        if let row = content as? NSStackView {
            let buttons = row.arrangedSubviews.flatMap { ($0 as? ButtonGroup)?.buttons ?? [$0 as? PillButton].compactMap { $0 } }
            for button in buttons { button.onTouch = { [weak self] in self?.onTouch?(.press) } }
        }
        let item = NSCustomTouchBarItem(identifier: id)
        item.view = content
        let bar = NSTouchBar()
        bar.templateItems = [item]
        bar.defaultItemIdentifiers = [id]
        bars[kind] = bar
        return bar
    }

    private func makeSlider(_ level: SystemLevel) -> LevelSlider {
        let slider = LevelSlider(level)
        slider.onTouch = { [weak self] in self?.onTouch?(.press) }
        return slider
    }

    private func makeLevel() -> NSView {
        let slider = makeSlider(.volume)
        slider.onUse = { [weak self] down in
            if down { self?.levelEnd?.invalidate() } else { self?.closeLevel(after: 1.5) }
        }
        fillWidth(slider)
        levelSlider = slider
        return slider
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

    private func makeMusic() -> NSView {
        let view = MusicView()
        view.close.onPress = { [weak self] in self?.closeMusic() }
        view.previous.onPress = { [weak self] in self?.onPrevious?() }
        view.playPause.onPress = { [weak self] in self?.onPlayPause?() }
        view.next.onPress = { [weak self] in self?.onNext?() }
        if let artwork { view.show(artwork) }
        musicView = view
        return view
    }

    private func makeClaude() -> NSView {
        let view = ClaudeBarView()
        view.close.onPress = { [weak self] in self?.closeClaude() }
        view.onAction = { [weak self] id in self?.onClaudeAction?(id) }
        view.onTouch = { [weak self] in self?.onTouch?(.press) }
        claudeView = view
        return view
    }

    private func makeSessions() -> NSView {
        let view = SessionsBarView()
        view.close.onPress = { [weak self] in self?.closeSessions() }
        // Both bring Claude to the front, so the bar has done its job.
        view.app.onPress = { [weak self] in
            self?.closeSessions()
            self?.onClaude?()
        }
        view.onSession = { [weak self] id in
            self?.closeSessions()
            self?.onSession?(id)
        }
        view.onTouch = { [weak self] in self?.onTouch?(.press) }
        sessionsView = view
        return view
    }

    func makeLayout() -> NSStackView {
        /// Talks to the known player if there is one, otherwise sends the media key.
        func player(_ symbol: String, _ label: String, _ key: SystemControls.MediaKey,
                       _ callback: @escaping (TouchBarPresenter) -> (() -> Void)?) -> PillButton {
            let button = PillButton(color: .pill)
            button.setSymbol(symbol, label: label, tint: .musicTint)
            button.onPress = { [weak self] in
                if let self, self.track != nil, let action = callback(self) { action() } else { SystemControls.press(key) }
            }
            return button
        }
        let close = PillButton(symbol: "xmark", label: "Schließen", color: .pillStrong)
        close.onPress = { [weak self] in self?.hideLayout() }
        let shot = PillButton(symbol: "camera.viewfinder", label: "Bildschirmfoto")
        shot.onPress = { [weak self] in
            self?.hideLayout()
            SystemControls.screenshot()
        }
        let transport = ButtonGroup([player("backward.fill", "Zurück", .previous) { $0.onPrevious },
                                     player("playpause.fill", "Wiedergabe/Pause", .playPause) { $0.onPlayPause },
                                     player("forward.fill", "Weiter", .next) { $0.onNext }])
        let sliders = [makeSlider(.brightness), makeSlider(.volume)]
        layoutSliders = sliders
        transportGroup = transport

        let row = NSStackView(views: [close] + sliders + [transport, shot])
        row.orientation = .horizontal
        row.distribution = .fill
        row.spacing = 8
        close.widthAnchor.constraint(equalToConstant: 40).isActive = true
        for button in transport.buttons + [shot] { button.widthAnchor.constraint(equalToConstant: 48).isActive = true }
        sliders[0].widthAnchor.constraint(equalTo: sliders[1].widthAnchor).isActive = true
        fillWidth(row)
        return row
    }
}
