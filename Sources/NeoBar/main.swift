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
import Agenda
import Buds
import ServiceManagement
import Weather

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
    private let weather = WeatherMonitor()
    private let battery = BatteryMonitor()
    private let agenda = AgendaMonitor()
    private let buds = BudsLink()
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
    private var theme: Theme {
        get { defaults.string(forKey: "theme").flatMap(Theme.init) ?? .playful }
        set {
            defaults.set(newValue.rawValue, forKey: "theme")
            Theme.current = newValue
            companion.themeChanged()
            presenter.themeChanged()
        }
    }
    private var blockedApps: Set<String> {
        get { Set(defaults.stringArray(forKey: "blockedApps") ?? []) }
        set {
            defaults.set(newValue.sorted(), forKey: "blockedApps")
            monitor.blockedBundleIDs = newValue
        }
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        Theme.current = theme
        companion.themeChanged()
        presenter.themeChanged()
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
        presenter.onSession = { [weak self] id in
            guard let self, let session = self.sessions.first(where: { $0.id == id }) else { return }
            self.actions.open(session)
        }
        presenter.onPlayPause = { [weak self] in self?.music.togglePlayPause() }
        presenter.onNext = { [weak self] in self?.music.next() }
        presenter.onSeek = { [weak self] in self?.music.seek(to: $0) }
        presenter.onPrevious = { [weak self] in self?.music.previous() }
        presenter.onCaptions = { [weak self] in self?.music.toggleCaptions() }
        presenter.onRate = { [weak self] in self?.music.setRate($0) }
        presenter.onPreview = { [weak self] in self?.music.preview(at: $0) }
        presenter.setCompanionView(companion.view)
        if ControlStripLayout.isWanted { applyStrip(true) }
        presenter.onToggleHome = { [weak self] in self?.toggleHome() }
        updateHome(NSWorkspace.shared.frontmostApplication?.bundleIdentifier)
        presenter.install()

        weather.onForecast = { [weak self] in self?.presenter.showForecast($0) }
        presenter.onWeatherSeen = { [weak self] in self?.weather.refreshIfOld() }
        weather.place = weatherPlace
        presenter.hasWeatherPlace = weather.place != nil
        battery.onLow = { [weak self] in self?.presenter.showBattery($0) }
        battery.start()
        agenda.onNext = { [weak self] in self?.presenter.showAppointment($0) }
        presenter.onAppointment = { if let link = $0.link { NSWorkspace.shared.open(link) } }
        if showsAppointments { startAgenda() }
        if CommandLine.arguments.contains("--start-at-login") { setLoginStart(true) }

        buds.onState = { [weak self] in self?.presenter.showBuds($0) }
        presenter.onBudsMode = { [weak self] in self?.buds.set($0) }
        presenter.onBudsOpened = { [weak self] in self?.buds.refresh() }
        presenter.onBudsPanel = { [weak self] in self?.buds.togglePanel() }
        buds.start()

        music.onChange = { [weak self] info in self?.presenter.showNowPlaying(info) }
        music.onArtwork = { [weak self] image in self?.presenter.setArtwork(image) }
        music.onVideoDetails = { [weak self] in self?.presenter.showVideoDetails($0) }
        music.onPreview = { [weak self] image, _ in self?.presenter.showPreview(image) }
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
        }
        claudeStatus.start()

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
        battery.stop()
        agenda.stop()
        buds.stop()
        claudeStatus.stop()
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

    private static let claudeID = "com.anthropic.claudefordesktop"

    // MARK: Appointments

    private var showsAppointments: Bool {
        get { defaults.bool(forKey: "showsAppointments") }
        set { defaults.set(newValue, forKey: "showsAppointments") }
    }

    @objc private func toggleAppointments() {
        if showsAppointments, AgendaMonitor.isAllowed {
            showsAppointments = false
            agenda.stop()
            return
        }
        showsAppointments = true
        if !AgendaMonitor.isAllowed, !AgendaMonitor.isUndecided {
            // Once refused, only the system settings can change it.
            NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Calendars")!)
        }
        startAgenda()
    }

    /// The first time, macOS asks for permission.
    private func startAgenda() {
        guard AgendaMonitor.isUndecided else { return agenda.start() }
        Task { [weak self] in
            guard let self, await self.agenda.requestAccess() else { return }
            self.agenda.start()
        }
    }

    // MARK: Start at login

    private func setLoginStart(_ on: Bool) {
        do {
            if on { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
        } catch { NSLog("NeoBar: start at login could not be changed: %@", error.localizedDescription) }
        // Switched off in the system settings, it can only be allowed there.
        if on, SMAppService.mainApp.status == .requiresApproval { SMAppService.openSystemSettingsLoginItems() }
    }

    @objc private func toggleLoginStart() { setLoginStart(SMAppService.mainApp.status != .enabled) }

    // MARK: Weather

    private var weatherPlace: WeatherPlace? {
        get {
            guard let name = defaults.string(forKey: "weatherName") else { return nil }
            return WeatherPlace(name: name, latitude: defaults.double(forKey: "weatherLatitude"), longitude: defaults.double(forKey: "weatherLongitude"))
        }
        set {
            defaults.set(newValue?.name, forKey: "weatherName")
            defaults.set(newValue?.latitude, forKey: "weatherLatitude")
            defaults.set(newValue?.longitude, forKey: "weatherLongitude")
        }
    }

    @objc private func choosePlace() {
        let question = NSAlert(), field = NSTextField(frame: NSRect(x: 0, y: 0, width: 240, height: 24))
        question.messageText = "Ort für das Wetter"
        question.informativeText = "Leer lassen schaltet das Wetter aus. Der Ortsname und grobe Koordinaten gehen an den kostenlosen Dienst Open-Meteo.com, sonst nichts."
        field.stringValue = weatherPlace?.name ?? ""
        question.accessoryView = field
        question.addButton(withTitle: "Speichern")
        question.addButton(withTitle: "Abbrechen")
        question.window.initialFirstResponder = field
        NSApp.activate()
        guard question.runModal() == .alertFirstButtonReturn else { return }
        let name = field.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else {
            weatherPlace = nil
            weather.place = nil
            presenter.hasWeatherPlace = false
            return
        }
        Task { [weak self] in
            let found = try? await WeatherMonitor.find(name)
            guard let self else { return }
            guard let found else {
                let sorry = NSAlert()
                sorry.messageText = "„\(name)“ wurde nicht gefunden"
                sorry.informativeText = "Prüfe die Schreibweise und die Internetverbindung."
                sorry.runModal()
                return
            }
            self.weatherPlace = found
            self.weather.place = found
            self.presenter.hasWeatherPlace = true
        }
    }

    // MARK: Our bar or the front app's keys

    /// Apps in which the user chose the app's own keys.
    private var ownKeysApps: Set<String> {
        get { Set(defaults.stringArray(forKey: "ownKeysApps") ?? []) }
        set { defaults.set(newValue.sorted(), forKey: "ownKeysApps") }
    }

    private func updateHome(_ bundleID: String?) {
        presenter.homeHidden = bundleID.map(ownKeysApps.contains) ?? false
        presenter.isClaudeInFront = bundleID == Self.claudeID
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

    private func openClaude() {
        guard let url = NSWorkspace.shared.urlForApplication(
            withBundleIdentifier: Self.claudeID) else { return }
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
        addThemes(menu)
        if TrackpadHaptics.shared.isSupported {
            add(menu, "Vibration beim Antippen", #selector(toggleHaptics)).state = hapticsOn ? .on : .off
        }
        if ControlStripLayout.isAvailable {
            add(menu, "Apples Tasten ausblenden", #selector(toggleStrip))
                .state = ControlStripLayout.isCompact ? .on : .off
        }
        add(menu, "Wetter-Ort: \(weatherPlace?.name ?? "keiner") …", #selector(choosePlace))
        add(menu, "Countdown für Termine", #selector(toggleAppointments)).state = showsAppointments && AgendaMonitor.isAllowed ? .on : .off
        add(menu, "Beim Anmelden starten", #selector(toggleLoginStart)).state = SMAppService.mainApp.status == .enabled ? .on : .off
        add(menu, "Musiksteuerung erlauben …", #selector(allowMusic))
        menu.addItem(.separator())
        add(menu, "Beenden und Touch Bar zurückgeben", #selector(quit))
    }

    private func addThemes(_ menu: NSMenu) {
        let choices = NSMenu()
        for theme in Theme.allCases {
            let item = add(choices, theme.title, #selector(chooseTheme(_:)))
            item.representedObject = theme.rawValue
            item.state = theme == self.theme ? .on : .off
        }
        let item = NSMenuItem(title: "Design", action: nil, keyEquivalent: "")
        item.submenu = choices
        menu.addItem(item)
    }

    @objc private func chooseTheme(_ sender: NSMenuItem) {
        guard let new = (sender.representedObject as? String).flatMap(Theme.init), new != theme else { return }
        theme = new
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
