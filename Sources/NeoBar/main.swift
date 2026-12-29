import AppKit
import ClaudeActions
import ClaudeCompanion
import ClaudeStatus
import Haptics
import NowPlaying
import Shared
@preconcurrency import SuggestionEngine
import TextMonitor
import TouchBarUI

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private let engine = SuggestionEngine()
    private let monitor = TextMonitor()
    private let presenter = TouchBarPresenter()
    private let music = NowPlayingMonitor()
    private let claudeStatus = ClaudeStatusMonitor()
    private let companion = ClaudeCompanion()
    private let actions = ClaudeActions()
    private let notices = ProjectNotices()
    private var availableActions: [ClaudeAction] = []
    private var sessions: [ClaudeSessionInfo] = []
    private let queue = DispatchQueue(label: "touchbar.suggestions", qos: .userInteractive)
    private let defaults = UserDefaults.standard
    private var statusItem: NSStatusItem!
    private var current: TypingContext?
    /// Newest context asked for; `current` is the one on display.
    private var latest: TypingContext?
    private var generation = 0
    private var warm = false
    private var lastTick: TimeInterval = 0
    private var lastExternalApp: NSRunningApplication?

    private var enabled: Bool {
        get { defaults.object(forKey: "suggestionsEnabled") as? Bool ?? false }
        set { defaults.set(newValue, forKey: "suggestionsEnabled") }
    }
    private var hapticsOn: Bool {
        get { defaults.object(forKey: "haptics") as? Bool ?? true }
        set { defaults.set(newValue, forKey: "haptics") }
    }
    private var blockedApps: Set<String> {
        get { Set(defaults.stringArray(forKey: "blockedApps") ?? []) }
        set {
            defaults.set(newValue.sorted(), forKey: "blockedApps")
            monitor.blockedBundleIDs = newValue
        }
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        statusItem.button?.image = NSImage(systemSymbolName: "rectangle.bottomthird.inset.filled",
                                           accessibilityDescription: "NeoBar")
        let menu = NSMenu()
        menu.delegate = self
        statusItem.menu = menu

        presenter.onClaude = { [weak self] in self?.openClaude() }
        presenter.onPick = { [weak self] word in
            guard let self, let context = self.current else { return }
            self.monitor.accept(word, replacing: context)
        }
        presenter.onTouch = { [weak self] feedback in
            guard let self, self.hapticsOn else { return }
            guard feedback != .tick else {
                // A fast slide would otherwise turn into one long buzz.
                let now = ProcessInfo.processInfo.systemUptime
                if now - self.lastTick > 0.03 { TrackpadHaptics.shared.tap(.medium) }
                self.lastTick = now
                return
            }
            TrackpadHaptics.shared.tap(.strong)
            // A second pulse sets the long press apart; there is no stronger single one.
            if feedback == .longPress {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.07) { TrackpadHaptics.shared.tap(.strong) }
            }
        }
        presenter.onClaudeAction = { [weak self] id in self?.actions.perform(id) }
        presenter.onSession = { [weak self] id in
            guard let self, let host = self.sessions.first(where: { $0.id == id })?.hostSessionID else { return }
            self.actions.open(sessionID: host)
        }
        presenter.onPlayPause = { [weak self] in self?.music.togglePlayPause() }
        presenter.onNext = { [weak self] in self?.music.next() }
        presenter.onPrevious = { [weak self] in self?.music.previous() }
        presenter.setCompanionView(companion.view)
        if ControlStripLayout.isWanted { applyStrip(true) }
        presenter.onToggleHome = { [weak self] in self?.toggleHome() }
        updateHome(NSWorkspace.shared.frontmostApplication?.bundleIdentifier)
        presenter.install()

        music.onChange = { [weak self] info in self?.presenter.showNowPlaying(info) }
        music.onArtwork = { [weak self] image in self?.presenter.setArtwork(image) }
        // Reached only through a tap on a music control.
        music.onAutomationNeeded = { [weak self] status in
            if status == .notDetermined { self?.music.requestAutomationAccess() }
        }
        music.start()

        claudeStatus.onActivity = { [weak self] activity in self?.companion.setActivity(activity) }
        claudeStatus.onUsage = { [weak self] usage in
            self?.companion.setUsage(usage)
            self?.presenter.showUsage(usage)
        }
        claudeStatus.onSessions = { [weak self] sessions in
            guard let self else { return }
            self.sessions = sessions
            let chips = self.notices.chips(for: sessions)
            self.presenter.showSessionChips(chips)
            if case .set(let notice) = self.notices.change(for: chips) { self.companion.setNotice(notice) }
            self.showActions()
        }
        claudeStatus.start()
        actions.onActions = { [weak self] actions in
            self?.availableActions = actions
            self?.showActions()
        }
        actions.start()

        engine.onLateResult = { [weak self] context in
            DispatchQueue.main.async { self?.lateResult(for: context) }
        }
        monitor.blockedBundleIDs = blockedApps
        monitor.onContext = { [weak self] context in self?.update(context) }
        lastExternalApp = NSWorkspace.shared.frontmostApplication
        NSWorkspace.shared.notificationCenter.addObserver(
            self, selector: #selector(appActivated(_:)),
            name: NSWorkspace.didActivateApplicationNotification, object: nil)
        // Posted by macOS when an Accessibility permission changes; saves polling for it.
        DistributedNotificationCenter.default().addObserver(
            self, selector: #selector(trustChanged),
            name: Notification.Name("com.apple.accessibility.api"), object: nil)
        if enabled { startSuggestions() }
    }

    @objc private func trustChanged() {
        // The new state is readable only a moment after the notification.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { [weak self] in self?.startIfAllowed() }
    }

    /// Off by default: until then nothing is read and no dictionary is loaded.
    private func startSuggestions() {
        if !warm {
            warm = true
            queue.async { [engine] in engine.warmUp() }
        }
        monitor.start()
    }

    private func startIfAllowed() {
        if enabled, monitor.isTrusted { startSuggestions() }
    }

    func applicationWillTerminate(_ notification: Notification) {
        monitor.stop()
        music.stop()
        claudeStatus.stop()
        actions.stop()
        TrackpadHaptics.shared.release()
        presenter.uninstall()
        _ = ControlStripLayout.setCompact(false)
    }

    @objc private func appActivated(_ note: Notification) {
        guard let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication,
              app.processIdentifier != ProcessInfo.processInfo.processIdentifier else { return }
        lastExternalApp = app
        updateHome(app.bundleIdentifier)
    }

    // MARK: Our bar or the front app's keys

    /// Apps in which the user chose the app's own keys.
    private var ownKeysApps: Set<String> {
        get { Set(defaults.stringArray(forKey: "ownKeysApps") ?? []) }
        set { defaults.set(newValue.sorted(), forKey: "ownKeysApps") }
    }

    private func updateHome(_ bundleID: String?) {
        presenter.homeHidden = bundleID.map(ownKeysApps.contains) ?? false
    }

    private func toggleHome() {
        guard let id = lastExternalApp?.bundleIdentifier else { return }
        var apps = ownKeysApps
        if apps.remove(id) == nil { apps.insert(id) }
        ownKeysApps = apps
        updateHome(id)
    }

    @objc private func toggleHomeItem() { toggleHome() }

    private func update(_ context: TypingContext?) {
        generation += 1
        let mine = generation
        guard let context else {
            current = nil
            latest = nil
            presenter.showSuggestions([])
            return
        }
        latest = context
        compute(context, generation: mine)
    }

    private func compute(_ context: TypingContext, generation mine: Int) {
        queue.async { [weak self, engine] in
            // While typing fast, requests queue up; only the newest is worth computing.
            guard DispatchQueue.main.sync(execute: { self?.generation == mine }) else { return }
            let answer = engine.answer(for: context, limit: 3)
            DispatchQueue.main.async {
                // A newer keystroke has already replaced this result.
                guard let self, self.generation == mine else { return }
                self.current = context
                if answer.words.isEmpty {
                    // Often the next letter brings words again, so the bar stays, blank, for a moment.
                    self.presenter.holdSuggestions()
                } else {
                    self.presenter.showSuggestions(answer.words)
                }
            }
        }
    }

    /// The system dictionary answered after the engine's time budget: ask again, now from the cache.
    private func lateResult(for context: TypingContext) {
        guard latest == context else { return }
        compute(context, generation: generation)
    }

    /// "stop" sends Escape, which could also dismiss a permission prompt. So it is offered only
    /// while Claude works and no session waits for an answer.
    private func showActions() {
        let working = sessions.contains { $0.activity == .thinking || $0.activity == .usingTool }
        let waiting = sessions.contains { $0.activity == .waitingForUser }
        presenter.showClaudeActions(availableActions.filter {
            switch $0.id {
            case "stop": return working && !waiting
            // Both open a new chat instead of working on the current one, which the titles do not say.
            case "newSummary", "newExplain": return false
            default: return true
            }
        })
    }

    private func openClaude() {
        guard let url = NSWorkspace.shared.urlForApplication(
            withBundleIdentifier: "com.anthropic.claudefordesktop") else { return }
        NSWorkspace.shared.openApplication(at: url, configuration: .init())
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        startIfAllowed()
        if !monitor.isTrusted {
            add(menu, "Bedienungshilfen freigeben …", #selector(requestTrust))
            menu.addItem(.separator())
        }
        add(menu, "Wortvorschläge (Test)", #selector(toggleSuggestions)).state = enabled ? .on : .off
        if enabled, let app = lastExternalApp, let id = app.bundleIdentifier {
            let item = add(menu, "Vorschläge in \(app.localizedName ?? id)", #selector(toggleApp(_:)))
            item.representedObject = id
            item.state = blockedApps.contains(id) ? .off : .on
        }
        if let app = lastExternalApp, let id = app.bundleIdentifier {
            add(menu, "NeoBar-Leiste in \(app.localizedName ?? id)", #selector(toggleHomeItem))
                .state = ownKeysApps.contains(id) ? .off : .on
        }
        if TrackpadHaptics.shared.isSupported {
            add(menu, "Vibration beim Antippen", #selector(toggleHaptics)).state = hapticsOn ? .on : .off
        }
        if ControlStripLayout.isAvailable {
            add(menu, "Apples Tasten ausblenden", #selector(toggleStrip))
                .state = ControlStripLayout.isCompact ? .on : .off
        }
        add(menu, "Musiksteuerung erlauben …", #selector(allowMusic))
        menu.addItem(.separator())
        add(menu, "Beenden und Touch Bar zurückgeben", #selector(quit))
    }

    @discardableResult
    private func add(_ menu: NSMenu, _ title: String, _ action: Selector) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: action, keyEquivalent: "")
        item.target = self
        menu.addItem(item)
        return item
    }

    @objc private func requestTrust() { monitor.requestTrust() }
    @objc private func toggleHaptics() { hapticsOn.toggle() }
    @objc private func toggleStrip() {
        ControlStripLayout.isWanted = !ControlStripLayout.isCompact
        applyStrip(ControlStripLayout.isWanted)
    }

    private func applyStrip(_ compact: Bool) {
        guard ControlStripLayout.setCompact(compact) else { return }
        // The new Control Strip does not know our button yet.
        DispatchQueue.main.asyncAfter(deadline: .now() + 2) { [weak self] in
            self?.presenter.uninstall()
            self?.presenter.install()
        }
    }
    @objc private func allowMusic() { music.requestAutomationAccess() }
    @objc private func quit() { NSApp.terminate(nil) }

    @objc private func toggleSuggestions() {
        enabled.toggle()
        if enabled {
            if monitor.isTrusted { startSuggestions() } else { monitor.requestTrust() }
        } else { monitor.stop(); update(nil) }
    }

    @objc private func toggleApp(_ sender: NSMenuItem) {
        guard let id = sender.representedObject as? String else { return }
        var apps = blockedApps
        if apps.remove(id) == nil { apps.insert(id) }
        blockedApps = apps
        update(nil)
    }
}

MainActor.assumeIsolated {
    let app = NSApplication.shared
    let delegate = AppDelegate()
    app.delegate = delegate
    app.setActivationPolicy(.accessory)
    // run() returns only at termination, so the weakly held delegate stays alive.
    withExtendedLifetime(delegate) { app.run() }
}
