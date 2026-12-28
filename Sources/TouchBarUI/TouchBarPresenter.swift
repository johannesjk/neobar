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
    /// For haptic feedback. Only real touches cause it, never updates.
    public var onTouch: ((TouchFeedback) -> Void)?

    /// False when this macOS version lacks a private call the add-on needs. Nothing is shown then.
    public static var isSupported: Bool { TBBridge.isSupported }
    public var isSupported: Bool { Self.isSupported }

    enum Bar { case suggestions, layout, music, claude }

    private static let trayID = NSTouchBarItem.Identifier("io.github.johannesjk.neobar.claude")
    /// Must not equal trayID, see TBBridge.present.
    private static let modalID = NSTouchBarItem.Identifier("io.github.johannesjk.neobar.bar")
    private static let slots = 3

    // State
    private var words: [String] = []
    private var layoutOpen = false
    private var musicOpen = false
    private var claudeActions: [ClaudeAction] = []
    private var claudeSessions: [ClaudeSessionInfo] = []
    /// Closed by the user; holds until the actions go away, that is until Claude leaves the front.
    private var claudeClosed = false
    private var track: NowPlayingInfo?
    private var artwork: ArtworkStyle?
    /// Player whose icon stands in for missing artwork; nil while real artwork shows.
    private var iconBundleID: String?
    private var companion: NSView?
    private var displayAsleep = false

    // What is on the bar. At most one of our bars at a time.
    private var trayItem: NSCustomTouchBarItem?
    private var slotKeeper: SlotKeeper?
    private var strip: StripView?
    private var presented: Bar?

    // Built when first needed, then reused.
    private var bars: [Bar: NSTouchBar] = [:]
    private var suggestionButtons: [PillButton] = []
    private var keyButtons: [PillButton] = []
    private var transportButtons: [PillButton] = []
    private var musicView: MusicView?
    private var claudeView: ClaudeBarView?

    public init() {}

    // MARK: Install

    public func install() {
        guard isSupported, trayItem == nil else { return }
        let view = StripView()
        view.claude.onTap = { [weak self] in self?.onClaude?() }
        view.claude.onLongPress = { [weak self] in self?.longPressed() }
        view.music.onTap = { [weak self] in self?.toggleMusic() }
        view.music.onLongPress = { [weak self] in self?.longPressed() }
        for tile in [view.claude, view.music] { tile.onTouch = { [weak self] in self?.onTouch?(.press) } }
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
        words = []
        layoutOpen = false
        musicOpen = false
        slotKeeper?.stop()
        slotKeeper = nil
        let item = trayItem
        trayItem = nil
        refresh() // without a tray item no bar is wanted
        if let item { _ = TBBridge.removeTrayItem(item) }
        strip = nil
        bars = [:]
        suggestionButtons = []
        keyButtons = []
        transportButtons = []
        musicView = nil
        claudeView = nil
    }

    // MARK: Suggestions and layout

    public func showSuggestions(_ words: [String]) {
        let next = Array(words.filter { !$0.isEmpty }.prefix(Self.slots))
        guard next != self.words else { return }
        self.words = next
        refresh()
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

    /// Opens the large display, also when the layout bar is in front of it.
    private func toggleMusic() {
        guard track != nil else { return }
        musicOpen = layoutOpen || !musicOpen
        layoutOpen = false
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

    /// One mark per session, shown at the end of the Claude bar.
    public func showSessions(_ sessions: [ClaudeSessionInfo]) {
        guard sessions != claudeSessions else { return }
        claudeSessions = sessions
        if presented == .claude { claudeView?.show(sessions) }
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
        if !words.isEmpty { return .suggestions }
        if layoutOpen { return .layout }
        if musicOpen, track != nil { return .music }
        if !claudeActions.isEmpty, !claudeClosed { return .claude }
        return nil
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
        case .layout:
            let canPost = SystemControls.canPostKeys
            keyButtons.forEach { $0.setAvailable(canPost) }
            transportButtons.forEach { $0.setAvailable(canPost || track != nil) }
        case .music:
            if let track { musicView?.show(track) }
        case .claude:
            claudeView?.show(claudeActions)
            claudeView?.show(claudeSessions)
        case nil:
            break
        }

        if wanted != presented {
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
        case .suggestions: content = makeSuggestions()
        case .layout: content = makeLayout()
        case .music: content = makeMusic()
        case .claude: content = makeClaude()
        }
        let id = NSTouchBarItem.Identifier("io.github.johannesjk.neobar.\(kind)")
        if let row = content as? NSStackView {
            for case let button as PillButton in row.arrangedSubviews {
                button.onTouch = { [weak self] in self?.onTouch?(.press) }
            }
        }
        let item = NSCustomTouchBarItem(identifier: id)
        item.view = content
        let bar = NSTouchBar()
        bar.templateItems = [item]
        bar.defaultItemIdentifiers = [id]
        bars[kind] = bar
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

    private func makeLayout() -> NSView {
        func key(_ symbol: String, _ label: String, _ key: SystemControls.MediaKey) -> PillButton {
            let button = PillButton(symbol: symbol, label: label)
            button.onPress = { SystemControls.press(key) }
            return button
        }
        /// Talks to the known player if there is one, otherwise sends the media key.
        func transport(_ symbol: String, _ label: String, _ key: SystemControls.MediaKey,
                       _ callback: @escaping (TouchBarPresenter) -> (() -> Void)?) -> PillButton {
            let button = PillButton(symbol: symbol, label: label)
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
        keyButtons = [key("sun.min.fill", "Dunkler", .brightnessDown),
                      key("sun.max.fill", "Heller", .brightnessUp)]
        transportButtons = [transport("backward.fill", "Zurück", .previous) { $0.onPrevious },
                            transport("playpause.fill", "Wiedergabe/Pause", .playPause) { $0.onPlayPause },
                            transport("forward.fill", "Weiter", .next) { $0.onNext }]
        let volume = [key("speaker.slash.fill", "Ton aus", .mute),
                      key("speaker.wave.1.fill", "Leiser", .volumeDown),
                      key("speaker.wave.3.fill", "Lauter", .volumeUp)]
        return makeRow([close] + keyButtons + volume + transportButtons + [shot], spacing: 6)
    }
}
