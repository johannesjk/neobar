import AppKit
import Testing
import Shared
@testable import Agenda
@testable import Buds
@testable import NowPlaying
@testable import TouchBarUI

/// Never touches the real display, speakers or trackpad: levels are pretend ones.
@MainActor @Suite(.serialized) struct TouchBarUITests {
    init() {
        _ = NSApplication.shared
        SystemLevel.pretend = .init(levels: [.brightness: 0.5, .volume: 0.4])
    }

    private func bar() -> (stage: BarStage, bar: HomeBarView) {
        let bar = HomeBarView()
        return (BarStage(bar), bar)
    }

    private func resize(_ view: NSView, _ width: CGFloat) {
        view.translatesAutoresizingMaskIntoConstraints = true
        view.frame = NSRect(x: 0, y: 0, width: width, height: 30)
        view.needsLayout = true
        view.layoutSubtreeIfNeeded()
    }

    private func chip(_ id: String, _ activity: ClaudeActivity, _ change: Date) -> ClaudeSessionChip {
        .init(session: .init(id: id, activity: activity, lastChange: change, project: id, title: nil, hostSessionID: nil), colorIndex: 0)
    }

    // MARK: Control Center and the like take all the room

    @Test func barKeepsItsSizeWithoutRoom() {
        let (stage, bar) = bar()
        resize(stage, 900)
        let places = bar.subviews.map(\.frame)
        resize(stage, 0)
        #expect(bar.frame.width == 900)
        #expect(bar.subviews.map(\.frame) == places)
        resize(stage, 900)
        #expect(bar.subviews.map(\.frame) == places)
    }

    @Test func barMovesToTheCoverAndBack() {
        let (stage, bar) = bar()
        resize(stage, 900)
        let cover = CoverStage()
        resize(cover, 1004)
        cover.take(bar)
        cover.layoutSubtreeIfNeeded()
        #expect(bar.superview === cover)
        #expect(bar.frame == NSRect(x: 0, y: 0, width: 925, height: 30))
        #expect(cover.claude.frame == NSRect(x: 933, y: 0, width: 71, height: 30))
        cover.freeze()
        stage.take()
        #expect(bar.superview === stage)
        #expect(bar.frame.width == 900)
    }

    // MARK: No hole between the contents

    /// Limits, projects or weather, with and without music: everything touches its neighbour.
    @Test(arguments: [true, false], [true, false]) func barHasNoHole(music: Bool, front: Bool) {
        let bar = HomeBarView(), now = Date()
        resize(bar, 900)
        bar.setClaudeInFront(front)
        bar.show(ClaudeUsage(limits: [.init(name: "5 Std.", usedPercent: 40, resetsAt: now + 600),
                                      .init(name: "Woche", usedPercent: 20, resetsAt: now + 9000)], measuredAt: now))
        bar.show(track: music ? NowPlayingInfo(title: "A", artist: "B", isPlaying: true, bundleID: "x", duration: 200, elapsed: 1, timestamp: now) : nil,
                 artwork: nil)
        for count in 0...4 {
            for activity in [ClaudeActivity.thinking, .waitingForUser] {
                bar.show(chips: (0..<count).map { chip("\($0)", activity, now) })
                bar.needsLayout = true
                bar.layoutSubtreeIfNeeded()
                bar.sessions.layoutSubtreeIfNeeded()
                var frames = bar.subviews.filter { !$0.isHidden && $0.alphaValue > 0 && $0 !== bar.sessions }.map(\.frame)
                if !bar.sessions.isHidden {
                    let known = bar.sessions.places.values.map { $0.offsetBy(dx: bar.sessions.frame.minX, dy: 0) }
                    // The rest is behind "+n", which has the end of the space.
                    guard known.count == bar.sessions.known.count else { continue }
                    frames += known
                }
                frames.sort { $0.minX < $1.minX }
                #expect(frames.first?.minX == 0)
                #expect(frames.last?.maxX == 900)
                for (left, right) in zip(frames, frames.dropFirst()) {
                    #expect((5...9).contains(right.minX - left.maxX), "\(count) \(activity)")
                }
            }
        }
    }

    // MARK: Videos

    private func video(_ title: String = "V", fullscreen: Bool = false, rate: Double = 1) -> NowPlayingInfo {
        NowPlayingInfo(title: title, artist: "K", isPlaying: true, bundleID: "x", duration: 1000, elapsed: 100, timestamp: Date(),
                       rate: rate, video: VideoState(isFullscreen: fullscreen, captions: false))
    }

    /// In full screen the view comes by itself, but not again once the user has left it.
    @Test func cinemaComesAndGoes() {
        let bar = HomeBarView()
        resize(bar, 900)
        bar.show(track: video(), artwork: nil)
        #expect(!bar.isVideoOpen)
        bar.show(track: video(fullscreen: true), artwork: nil)
        #expect(bar.isVideoOpen)
        #expect(bar.goBack())
        #expect(!bar.isVideoOpen)
        bar.show(track: video("W", fullscreen: true), artwork: nil)
        #expect(!bar.isVideoOpen)
        bar.show(track: video("W"), artwork: nil)
        bar.show(track: video("W", fullscreen: true), artwork: nil)
        #expect(bar.isVideoOpen)
        bar.show(track: video("W"), artwork: nil)
        #expect(!bar.isVideoOpen)
        bar.showVideo(true)
        // Music takes over, or the page is gone.
        bar.show(track: NowPlayingInfo(title: "S", artist: "", isPlaying: true, bundleID: "y", duration: 9, elapsed: 0, timestamp: Date()), artwork: nil)
        #expect(!bar.isVideoOpen)
        bar.card.onOpen?()
        #expect(bar.isMusicOpen)
        bar.show(track: video(), artwork: nil)
        #expect(!bar.isMusicOpen)
        bar.show(track: nil, artwork: nil)
        #expect(!bar.goBack())
    }

    /// Brightness and volume work beside the cinema; the camera is back afterwards.
    @Test func cinemaKeepsBrightnessAndVolume() {
        let bar = HomeBarView()
        resize(bar, 900)
        let keys = bar.subviews.compactMap { $0 as? FaceKey }.filter { $0.accessibilityLabel() != "Pixel Buds" }
        let usual = keys[2].frame
        bar.show(track: video(fullscreen: true), artwork: nil)
        bar.layoutSubtreeIfNeeded()
        #expect(keys[0].alphaValue > 0 && keys[1].alphaValue > 0 && keys[2].alphaValue == 0)
        #expect(keys[1].frame.maxX == 900 && bar.video.frame.maxX < keys[0].frame.minX)
        #expect(!keys[2].takesTouches)
        for level in [SystemLevel.volume, .brightness] {
            keys[level == .brightness ? 0 : 1].onTap?()
            bar.layoutSubtreeIfNeeded()
            #expect(bar.openLevel == level && bar.isVideoOpen)
            #expect(bar.video.frame.width > 300)
            // The first step back only closes the slider.
            #expect(bar.goBack())
            #expect(bar.openLevel == nil && bar.isVideoOpen)
        }
        #expect(bar.goBack())
        bar.layoutSubtreeIfNeeded()
        #expect(!bar.isVideoOpen && keys[2].frame == usual && keys[2].alphaValue == 1 && keys[2].takesTouches)
    }

    @Test func videoTimesFollowTheSpeed() {
        let now = Date()
        let fast = NowPlayingInfo(title: "V", artist: "", isPlaying: true, bundleID: "x", duration: 1000, elapsed: 100, timestamp: now, rate: 2)
        #expect(fast.position(at: now + 50) == 200)
        #expect(fast.position(at: now + 9000) == 1000)
        #expect(VideoBarView.left(20) == "noch 1 Min.")
        #expect(VideoBarView.left(3541) == "noch 1:00 Std.")
        #expect(VideoBarView.clock(3725) == "1:02:05")
    }

    @Test func messagesOfAVideo() {
        func decode(_ json: String) -> SocketServer.Event? { SocketServer.decode(Data(json.utf8)) }
        guard case .state(let update)? = decode(#"{"type":"state","site":"youtube","id":"a","state":"playing","title":"V","artist":"K","duration":60,"position":3,"rate":1.5,"captions":null,"isLive":false,"isFullscreen":true}"#)
        else { Issue.record("no state"); return }
        #expect(update.rate == 1.5 && update.video == VideoState(isFullscreen: true))
        guard case .state(let song)? = decode(#"{"type":"state","state":"paused","title":"S","artist":"","duration":null,"position":null}"#)
        else { Issue.record("no song"); return }
        #expect(song.video == nil && song.rate == 1)
        guard case .details(let details, let key)? = decode(#"{"type":"details","title":"V","artist":"K","chapters":[[60,"B"],[0,"A"]],"heat":[0,2,-1,0.5,0,0,0,0,0,0]}"#)
        else { Issue.record("no details"); return }
        #expect(key == "V|K" && details.chapters.map(\.title) == ["A", "B"] && details.heat.prefix(4) == [0, 1, 0, 0.5])
        #expect(decode(#"{"type":"details","title":"V","chapters":[["x"]]}"#) == nil)
        #expect(decode(#"{"type":"preview","position":3,"jpeg":"AAAA"}"#) == nil)
    }

    // MARK: Brightness down to nothing

    @Test func darknessTakesAPull() {
        #expect(LevelSlider.light(0.3, beyond: -50, wasDark: false) == 0.3)
        #expect(LevelSlider.light(0, beyond: 5, wasDark: false) == SystemLevel.leastLight)
        #expect(LevelSlider.light(0, beyond: LevelSlider.pull, wasDark: false) == 0)
        #expect(LevelSlider.light(0, beyond: 0, wasDark: true) == 0)
        #expect(LevelSlider.light(0.01, beyond: -3, wasDark: true) == SystemLevel.leastLight)
    }

    @Test func slidingFarLeftAndBack() {
        let slider = LevelSlider(.brightness)
        slider.begin()
        slider.drag(-135, span: 260)
        #expect(SystemLevel.brightness.value.map { abs($0 - SystemLevel.leastLight) < 0.001 } == true)
        slider.drag(-1000, span: 260)
        #expect(SystemLevel.brightness.value == 0)
        slider.drag(1000, span: 260)
        #expect(SystemLevel.brightness.value == 1)
    }

    @Test func volumeStillGoesStraightToZero() {
        let slider = LevelSlider(.volume)
        slider.begin()
        slider.drag(-110, span: 260)
        #expect(SystemLevel.volume.value == 0)
    }

    // MARK: Earbuds

    @Test func messagesOfTheBuds() {
        let full = BudsLink.decode(#"{"phase":"connected","mode":"cancelling","left":{"level":97,"charging":false},"right":{"level":140,"charging":true},"rightInCase":true,"live":true}"#)
        #expect(full?.state == BudsState(mode: .cancelling, left: .init(level: 97), right: .init(level: 100, isCharging: true), isRightInCase: true))
        #expect(full?.state?.least?.level == 97)
        // Unknown stays unknown.
        let bare = BudsLink.decode(#"{"phase":"connected","mode":"party"}"#)
        #expect(bare != nil && bare?.state == BudsState(mode: nil, left: nil, right: nil))
        #expect(BudsLink.decode(#"{"phase":"away","left":{"level":50}}"#).map { $0.state == nil } == true)
        for text in [#"{"phase":"connecting"}"#, "", "[]", #"{"phase":7}"#, #"{"phase":"connected","mode":""# + String(repeating: "x", count: 3000) + #""}"#] {
            #expect(BudsLink.decode(text) == nil)
        }
    }

    @Test func budsComeOpenAndGo() {
        let bar = HomeBarView()
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 925, height: 30), styleMask: .borderless, backing: .buffered, defer: true)
        window.contentView = bar
        resize(bar, 925)
        let key = bar.subviews.compactMap { $0 as? FaceKey }.first { $0.accessibilityLabel() == "Pixel Buds" }!
        #expect(key.isHidden)
        bar.showBuds(true)
        #expect(!bar.isBudsOpen) // there is nothing to show
        var asked = 0, chosen: [BudsState.Mode] = []
        bar.onBudsOpened = { asked += 1 }
        bar.budsView.onMode = { chosen.append($0) }
        var state = BudsState(mode: .cancelling, left: .init(level: 80), right: .init(level: 70))
        bar.show(state)
        #expect(!key.isHidden && asked == 0)
        key.onTap?()
        #expect(bar.isBudsOpen && asked == 1)
        let modes = bar.budsView.subviews.compactMap { $0 as? ModeSwitch }[0]
        modes.aim(at: 5)
        #expect(chosen.isEmpty)
        modes.letGo(choose: true)
        #expect(chosen == [.off] && modes.mode == .off)
        // Refused: what Muschel said counts again.
        RunLoop.main.run(until: Date() + 3.2)
        #expect(modes.mode == .cancelling)
        // Nobody wears them.
        state.mode = nil
        bar.show(state)
        modes.aim(at: 5)
        modes.letGo(choose: true)
        #expect(chosen == [.off])
        bar.show(nil as BudsState?)
        #expect(!bar.isBudsOpen && key.isHidden && !bar.goBack())
    }

    // MARK: Levels moved by others

    /// Headphones or Apple's keys change a level while the slider is open.
    @Test func sliderFollowsOthersButNotAgainstTheFinger() {
        let bar = HomeBarView()
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 900, height: 30), styleMask: .borderless, backing: .buffered, defer: true)
        window.contentView = bar
        resize(bar, 900)
        let sliders = bar.subviews.compactMap { $0 as? LevelSlider }
        let keys = bar.subviews.compactMap { $0 as? FaceKey }.filter { $0.accessibilityLabel() != "Pixel Buds" }
        for (i, level) in [SystemLevel.brightness, .volume].enumerated() {
            level.set(0.4)
            keys[i].onTap?()
            let slider = sliders.first { $0.level == level }!
            level.set(0.7)
            bar.levelMoved(level)
            #expect(abs(slider.value - 0.7) < 0.001)
            slider.onUse?(true)
            slider.begin()
            level.set(0.2)
            bar.levelMoved(level)
            #expect(abs(slider.value - 0.7) < 0.001)
            slider.drag(26, span: 260)
            #expect(abs((level.value ?? 0) - 0.8) < 0.001)
            slider.onUse?(false)
            // What came right after the finger counts a moment later.
            level.set(0.5)
            bar.levelMoved(level)
            RunLoop.main.run(until: Date() + 0.8)
            #expect(abs(slider.value - 0.5) < 0.001)
            bar.closeSlider(animated: false)
        }
        SystemLevel.pretend?.isMuted = true
        bar.levelMoved(.volume)
        SystemLevel.pretend?.isMuted = false
    }

    // MARK: Odd values

    @Test(arguments: [Double.infinity, .nan, 0, -5, 1e12]) func endlessSongsHaveNoLength(_ length: Double) {
        let info = NowPlayingInfo(title: "", artist: "", isPlaying: true, bundleID: "x", duration: length, elapsed: length, timestamp: Date())
        #expect(info.duration == nil)
        #expect(info.elapsed.map { $0.isFinite && $0 >= 0 } ?? true)
        #expect(info == info)
        let (stage, bar) = bar()
        resize(stage, 900)
        bar.show(track: info, artwork: nil)
        stage.layoutSubtreeIfNeeded()
    }

    @Test func clockHasTwoDigits() {
        let date = Calendar.current.date(from: DateComponents(year: 2026, month: 12, day: 29, hour: 4, minute: 5))!
        #expect(NowView.clock(date) == "04:05")
        #expect(NowView.countdown(date, now: date - 600, short: false) == "in 10 Min., 04:05")
        #expect(NowView.countdown(date, now: date, short: false) == "jetzt")
        #expect(NowView.countdown(date, now: date + 60, short: true) == "jetzt")
    }

    @Test func sameMomentKeepsOneOrder() {
        let now = Date()
        let chips = ["d", "a", "c", "b"].map { chip($0, .thinking, now) } + [chip("z", .waitingForUser, now - 60)]
        for _ in 0..<20 { #expect(SessionLook.projects(chips.shuffled()).map(\.id) == ["z", "a", "b", "c", "d"]) }
    }

    // MARK: Appointments come, change and go

    @Test func appointments() {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        func at(_ minutes: Double) -> Appointment { .init(title: "\(minutes)", start: now + minutes * 60, link: nil) }
        #expect(AgendaMonitor.plan([], now: now).show == nil)
        #expect(AgendaMonitor.plan([], now: now).lookAgain > now)
        #expect(AgendaMonitor.plan([at(45)], now: now).show == nil)
        #expect(AgendaMonitor.plan([at(45)], now: now).lookAgain == now + 15 * 60)
        #expect(AgendaMonitor.plan([at(20), at(10)], now: now).show == at(10))
        #expect(AgendaMonitor.plan([at(-2)], now: now).show == at(-2))
        #expect(AgendaMonitor.plan([at(-6)], now: now).show == nil)
    }

    @Test func overMidnight() {
        let night = Calendar.current.date(from: DateComponents(year: 2026, month: 12, day: 31, hour: 23, minute: 50))!
        let start = night + 20 * 60
        #expect(NowView.clock(start) == "00:10")
        #expect(NowView.countdown(start, now: night, short: false) == "in 20 Min., 00:10")
        #expect(AgendaMonitor.plan([Appointment(title: "Feuerwerk", start: start, link: nil)], now: night).show?.start == start)
func hour(_ n: Double, _ sky: Sky, _ chance: Int) -> WeatherHour {
            WeatherHour(start: night + 600 + n * 3600, degrees: 1, sky: sky, isDay: false, rainChance: chance)
        }
        let hours = [hour(0, .clear, 0), hour(1, .rain, 80), hour(2, .clear, 0)]
        let forecast = Forecast(place: "Ort", degrees: 1, sky: .clear, isDay: false, low: 0, high: 2, hours: hours)
        #expect(NowView.outlook(forecast, now: night) == "Regen ab 1 Uhr")
    }
}
