import AppKit
import ObjectiveC
import Testing
import Shared
import TouchBarBridge
@testable import Agenda
@testable import NowPlaying
@testable import TouchBarUI
@testable import Weather

/// Plays macOS for the presenter. Bars go into windows nobody sees; the real Touch Bar is never asked.
@MainActor enum PretendTouchBar {
    static var windows: [ObjectIdentifier: NSWindow] = [:]
    static var trayItems = 0

    static func put(_ bar: NSTouchBar, _ width: CGFloat) {
        guard let view = bar.defaultItemIdentifiers.first.flatMap({ id in bar.templateItems.first { $0.identifier == id } })?.view else { return }
        let window = NSWindow(contentRect: NSRect(x: -5000, y: -5000, width: width, height: 30), styleMask: .borderless, backing: .buffered, defer: true)
        window.isReleasedWhenClosed = false
        view.translatesAutoresizingMaskIntoConstraints = true
        view.autoresizingMask = [.width]
        view.frame = NSRect(x: 0, y: 0, width: width, height: 30)
        window.contentView!.addSubview(view)
        windows[ObjectIdentifier(bar)] = window
    }

    static let isReady: Bool = {
        func replace(_ name: String, _ block: Any) {
            let meta: AnyClass = object_getClass(TBBridge.self)!, selector = NSSelectorFromString(name)
            let method = class_getInstanceMethod(meta, selector)!
            method_setImplementation(method, imp_implementationWithBlock(block))
        }
        replace("isSupported", { _ in true } as @convention(block) (AnyObject) -> Bool)
        replace("addTrayItem:", { _, _ in MainActor.assumeIsolated { trayItems += 1 }; return true } as @convention(block) (AnyObject, NSTouchBarItem) -> Bool)
        replace("removeTrayItem:", { _, _ in MainActor.assumeIsolated { trayItems -= 1 }; return true } as @convention(block) (AnyObject, NSTouchBarItem) -> Bool)
        replace("reclaimSlotForTrayItem:", { _, _ in true } as @convention(block) (AnyObject, NSTouchBarItem) -> Bool)
        replace("presentBar:identifier:", { _, bar, _ in MainActor.assumeIsolated { put(bar, 900) }; return true } as @convention(block) (AnyObject, NSTouchBar, NSString) -> Bool)
        replace("presentWholeBar:identifier:", { _, bar, _ in MainActor.assumeIsolated { put(bar, 1004) }; return true } as @convention(block) (AnyObject, NSTouchBar, NSString) -> Bool)
        replace("dismissBar:", { _, bar in MainActor.assumeIsolated { windows[ObjectIdentifier(bar)] = nil }; return true } as @convention(block) (AnyObject, NSTouchBar) -> Bool)
        return true
    }()
}

@MainActor @Suite(.serialized) struct SystemEventTests {
    let presenter = TouchBarPresenter()
    let figure = NSView(frame: NSRect(x: 0, y: 0, width: 60, height: 30))

    init() {
        _ = NSApplication.shared
        #expect(PretendTouchBar.isReady)
        PretendTouchBar.windows = [:]
        PretendTouchBar.trayItems = 0
        SystemLevel.pretend = .init(levels: [.brightness: 0.5, .volume: 0.4])
        presenter.asksForPassword = { false }
        presenter.setCompanionView(figure)
        presenter.install()
        presenter.screenUnlocked()
    }

    private func wait(_ time: TimeInterval = 0.1) async { try? await Task.sleep(for: .seconds(time)) }
    private func workspace(_ name: Notification.Name) { NSWorkspace.shared.notificationCenter.post(name: name, object: NSWorkspace.shared) }
    /// What Control Center does to our usual bar.
    private func room(_ width: CGFloat) { presenter.stage?.window?.setContentSize(NSSize(width: width, height: 30)) }

    /// The bar is complete in its usual place and the figure in the strip.
    private func isHome() -> Bool {
        guard let bar = presenter.homeView, let stage = presenter.stage else { return false }
        return !presenter.isCovered && bar.superview === stage && bar.frame.width == 900 && bar.alphaValue == 1
            && !bar.isAway && figure.isDescendant(of: presenter.strip!) && PretendTouchBar.windows.count == 1
    }

    @Test func controlCenterAndBack() async {
        await wait()
        #expect(isHome())
        for _ in 0..<5 {
            room(0)
            #expect(presenter.isCovered)
            #expect(presenter.homeView?.superview === presenter.coverStage)
            #expect(figure.isDescendant(of: presenter.coverStage.claude))
            room(900)
            await wait()
            #expect(isHome())
        }
        // Closed and opened again before the cover had gone.
        room(0); room(900); room(0)
        await wait()
        #expect(presenter.isCovered && PretendTouchBar.windows.count == 2)
        room(900)
        await wait()
        #expect(isHome())
        presenter.uninstall()
    }

    @Test func sleepAndWake() async {
        await wait()
        for _ in 0..<3 {
            workspace(NSWorkspace.screensDidSleepNotification)
            #expect(presenter.homeView?.now.isLive == false && presenter.homeView?.card.isLive == false)
            workspace(NSWorkspace.screensDidWakeNotification)
            await wait()
            #expect(isHome())
            #expect(presenter.homeView?.card.isLive == true)
        }
        // With Control Center open.
        room(0)
        workspace(NSWorkspace.screensDidSleepNotification)
        workspace(NSWorkspace.screensDidWakeNotification)
        #expect(presenter.isCovered)
        room(900)
        await wait()
        #expect(isHome())
        presenter.uninstall()
    }

    @Test func lockedScreenShowsNoCover() async {
        await wait()
        presenter.screenLocked()
        room(0)
        #expect(!presenter.isCovered)
        presenter.screenUnlocked()
        #expect(presenter.isCovered)
        presenter.screenLocked()
        #expect(!presenter.isCovered)
        room(900)
        presenter.screenUnlocked()
        await wait()
        #expect(isHome())
        presenter.uninstall()
    }

    @Test func passwordPromptKeepsTheTouchBar() async {
        await wait()
        presenter.asksForPassword = { true }
        room(0)
        #expect(!presenter.isCovered)
        room(900)
        await wait()
        #expect(isHome())
        presenter.uninstall()
    }

    @Test func switchingOffWhileCovered() async {
        await wait()
        room(0)
        presenter.uninstall()
        await wait()
        #expect(PretendTouchBar.windows.isEmpty && PretendTouchBar.trayItems == 0)
        presenter.install()
        presenter.screenUnlocked()
        await wait()
        #expect(isHome())
        presenter.uninstall()
    }

    @Test func appSwitchWhileCovered() async {
        await wait()
        room(0)
        presenter.homeHidden = true
        await wait(0.6)
        #expect(PretendTouchBar.windows.isEmpty && !presenter.isCovered)
        presenter.homeHidden = false
        await wait()
        #expect(isHome())
        presenter.uninstall()
    }

    // MARK: Headphones and displays

    @Test func levelsComeAndGo() async {
        await wait()
        let bar = presenter.homeView!
        let volume = bar.subviews.compactMap { $0 as? FaceKey }.first { $0.accessibilityLabel()?.contains("Lautst") == true }!
        volume.onTap?()
        #expect(bar.openLevel == .volume)
        SystemLevel.pretend?.levels[.volume] = nil // an HDMI display without volume
        NotificationCenter.default.post(name: NSApplication.didChangeScreenParametersNotification, object: nil)
        await wait(1.8)
        #expect(bar.openLevel == nil)
        #expect(abs(volume.alphaValue - 0.35) < 0.01)
        SystemLevel.pretend?.levels[.volume] = 0.9
        NotificationCenter.default.post(name: NSApplication.didChangeScreenParametersNotification, object: nil)
        await wait(0.7)
        #expect(volume.alphaValue == 1)
        presenter.uninstall()
    }

    // MARK: Network

    @Test func weatherWithoutNetwork() async {
        presenter.uninstall()
        let net = Net()
        let monitor = WeatherMonitor { place in try await net.load(place) }
        var got: [Forecast?] = []
        monitor.onForecast = { got.append($0) }
        var now = Date()
        monitor.place = WeatherPlace(name: "Ort", latitude: 1, longitude: 2)
        await wait()
        #expect(await net.asked == 1)
        #expect(got.compactMap { $0 }.isEmpty)
        // Asked every minute, as the clock does.
        for _ in 0..<3 { now += 60; monitor.refreshIfOld(now: now); await wait(0.05) }
        #expect(await net.asked == 4)
        for _ in 0..<4 { now += 60; monitor.refreshIfOld(now: now); await wait(0.05) }
        #expect(await net.asked == 4) // less often after a while
        now += 60
        await net.connect()
        monitor.refreshIfOld(now: now)
        await wait()
        #expect(got.last??.place == "Ort")
        // Fresh: silent. Clock set back a day: asks again, and drops the old one.
        monitor.refreshIfOld(now: now + 600)
        await wait(0.05)
        #expect(await net.asked == 5)
        monitor.refreshIfOld(now: now - 86400)
        await wait()
        #expect(await net.asked == 6)
        #expect(got.last??.place == "Ort")
    }

    // MARK: Calendar

    @Test func calendarChanges() async {
        presenter.uninstall()
        var events: [Appointment] = []
        var shown: [Appointment?] = []
        let agenda = AgendaMonitor { _ in events }
        agenda.onNext = { shown.append($0) }
        agenda.start()
        #expect(shown.isEmpty)
        let soon = Appointment(title: "Zahnarzt", start: Date() + 600, link: nil)
        events = [soon]
        for _ in 0..<4 { workspace(NSWorkspace.didWakeNotification) }
        await wait(3.3)
        #expect(shown == [soon]) // one look for many reports
        var moved = soon
        moved.start += 300
        events = [moved]
        NotificationCenter.default.post(name: .NSSystemClockDidChange, object: nil)
        await wait(3.3)
        #expect(shown == [soon, moved])
        events = []
        workspace(NSWorkspace.didWakeNotification)
        await wait(3.3)
        #expect(shown == [soon, moved, nil])
        agenda.stop()
    }

    // MARK: Players

    @Test func secondProfileKeepsPlaying() {
        presenter.uninstall()
        let link = YouTubeMusicLink(socketPath: nil)
        var shown: [String?] = []
        link.onUpdate = { shown.append($0?.title) }
        func song(_ title: String, _ state: PlayState) -> SocketServer.Event {
            .state(PlayerUpdate(state: state, title: title, artist: "", duration: 100, elapsed: 0, timestamp: Date()))
        }
        link.received(song("A", .playing), from: 1)
        link.received(song("B", .playing), from: 2)
        link.received(.closed, from: 2)
        #expect(shown == ["A", "B", "A"])
        link.received(song("A", .paused), from: 1)
        link.received(.closed, from: 1)
        #expect(shown.last! == nil)
        link.received(.closed, from: 1)
        #expect(shown.count == 5)
    }
}

private actor Net {
    var asked = 0
    var isThere = false
    func connect() { isThere = true }
    func load(_ place: WeatherPlace) throws -> Forecast {
        asked += 1
        guard isThere else { throw URLError(.notConnectedToInternet) }
        return Forecast(place: place.name, degrees: 1, sky: .clear, isDay: true, low: 0, high: 2, hours: [])
    }
}
