import AppKit
import IOSurface
import Testing
import Shared
@testable import ClaudeCompanion
@testable import TouchBarUI

@MainActor @Suite(.serialized) struct ThemeTests {
    init() {
        _ = NSApplication.shared
        SystemLevel.pretend = .init(levels: [.brightness: 0.6, .volume: 0.45])
        Theme.current = .playful
    }

    private static func pixels(_ image: CGImage?) -> Data? { image?.dataProvider?.data as Data? }

    /// Every picture differs between the themes, and coming back gives exactly the old one.
    @Test func everyPictureFollowsTheTheme() {
        func all() -> [Data?] {
            var images = [CameraFace.draw(open: true), CameraFace.draw(open: false), WeatherFace.picture(WeatherFace.calendar)]
            for level in SystemLevel.allCases { images += [0, 0.5, 1].map { LevelFace.draw(level, $0) } }
            for sky in [Sky.clear, .fair, .cloudy, .rain] { images += [true, false].map { day in WeatherFace.picture { WeatherFace.draw($0, sky, day: day) } } }
            images += ClaudeActivity.allCases.map { ClaudeCompanion.image(.rest($0), form: .main) }
            images += [nil, .off, .transparency, .adaptive, .cancelling].map { BudFace.draw($0, level: 60) }
            return images.map(Self.pixels)
        }
        defer { Theme.current = .playful }
        let playful = all()
        Theme.current = .plain
        let plain = all()
        Theme.current = .playful
        #expect(!playful.contains(nil) && !plain.contains(nil))
        #expect(zip(playful, plain).allSatisfy { $0 != $1 })
        #expect(all() == playful)
    }

    @Test func statesDifferInEveryNewTheme() {
        defer { Theme.current = .playful }
        for theme in Theme.allCases where theme != .playful {
            Theme.current = theme
            let kinds = Set(ClaudeActivity.allCases.map { Self.pixels(ClaudeCompanion.image(.rest($0), form: .main)) }).count
            // Beyond the plain theme thinking and working may look the same.
            #expect(kinds >= ClaudeActivity.allCases.count - (theme == .plain ? 0 : 1), "\(theme)")
            // Each movement ends in the still it is followed by.
            for activity in ClaudeActivity.allCases where activity != .sleeping {
                let last = ClaudeCompanion.frames(Pose.keys(from: .rest(.sleeping), into: activity), form: .main).last
                #expect(Self.pixels(last) == Self.pixels(ClaudeCompanion.image(.rest(activity), form: .main)), "\(theme)")
            }
        }
    }

    @Test func nothingMovesWhenTheThemeChanges() {
        defer { Theme.current = .playful }
        let bar = HomeBarView()
        bar.frame = NSRect(x: 0, y: 0, width: 900, height: 30)
        bar.layoutSubtreeIfNeeded()
        let places = bar.subviews.map(\.frame)
        Theme.current = .plain
        bar.themeChanged()
        bar.needsLayout = true
        bar.layoutSubtreeIfNeeded()
        #expect(bar.subviews.map(\.frame) == places)
    }

    /// A bar that was switched looks exactly like one that began in the theme, whatever is open.
    @Test func switchingLeavesNothingBehind() {
        defer { Theme.current = .playful }
        let states: [(HomeBarView) -> Void] = [{ _ in }, { $0.showMusic(true, animated: false) }, { Self.play($0, cinema: true, isPlaying: false) },
                                               { $0.show(Self.buds); $0.showBuds(true, animated: false) }, { $0.showOverview(true, animated: false) }]
        for theme in Theme.allCases { for (i, change) in states.enumerated() {
            func picture(from start: Theme) -> Data? {
                Theme.current = start
                let bar = HomeBarView()
                bar.frame = NSRect(x: 0, y: 0, width: 916, height: 30)
                // Only in a window do the layers of the views hang together.
                let window = NSWindow(contentRect: bar.frame, styleMask: .borderless, backing: .buffered, defer: false)
                window.isReleasedWhenClosed = false
                window.appearance = NSAppearance(named: .darkAqua)
                let stage = NSView(frame: bar.frame)
                stage.wantsLayer = true
                window.contentView = stage
                stage.addSubview(bar)
                Self.fill(bar, isPlaying: false)
                bar.layoutSubtreeIfNeeded()
                change(bar)
                bar.layoutSubtreeIfNeeded()
                Theme.current = theme
                if start != theme { bar.themeChanged() }
                bar.needsLayout = true
                bar.layoutSubtreeIfNeeded()
                window.displayIfNeeded()
                // The views put their layers in place in the next turn of the run loop.
                RunLoop.main.run(until: Date() + 0.02)
                #expect(bar.layer?.sublayers?.contains { $0 === bar.budsView.layer } == true)
                return Self.pixels(Self.shot(stage))
            }
            // A video shows when it ends, so no minute may pass between two pictures.
            let left = 60 - Date().timeIntervalSince1970.truncatingRemainder(dividingBy: 60)
            if left < 3 { RunLoop.main.run(until: Date() + left + 0.1) }
            let fresh = picture(from: theme)
            for start in Theme.allCases where start != theme { #expect(picture(from: start) == fresh, "\(start) to \(theme), state \(i)") }
        } }
    }

    /// The lens stays inside its drop, and at rest key and slider are the same drop.
    @Test func theLensStaysInTheGlass() {
        defer { Theme.current = .playful }
        for theme in [Theme.glass, .clear] {
            Theme.current = theme
            let slider = Foot(.slider), key = Foot(.key), half = Glass.lensWidth / 2
            slider.place(CGRect(x: 0, y: 0, width: 280, height: 30))
            slider.show(0)
            #expect(slider.stand.reach - half >= Foot.start)
            slider.show(1)
            #expect(slider.stand.reach + half <= 280)
            slider.isFolded = true
            for foot in [slider, key] { foot.place(CGRect(x: 0, y: 0, width: 74, height: 30)); foot.show(0.45) }
            #expect(slider.stand == key.stand)
        }
    }

    /// The liquid begins and ends exactly as the still glass, so nobody sees them change places.
    @Test func theLiquidEndsAsTheStillGlass() async throws {
        defer { Theme.current = .playful }
        // Without a GPU the still glass is all there is.
        guard let renderer = LiquidRenderer() else { return }
        for theme in [Theme.glass, .clear] {
            Theme.current = theme
            let ground = CALayer(), feet = [Foot(.element), Foot(.key), Foot(.pane), Foot(.slider)]
            ground.frame = CGRect(x: 0, y: 0, width: 700, height: 30)
            for (i, foot) in feet.enumerated() {
                ground.addSublayer(foot)
                foot.color = Look.color(i % 2 == 0 ? .brightness : .volume).cgColor
                foot.show(0.45)
                foot.place([CGRect(x: 0, y: 0, width: 160, height: 30), CGRect(x: 168, y: 0, width: 74, height: 30), CGRect(x: 250, y: 0, width: 48, height: 30), CGRect(x: 306, y: 0, width: 280, height: 30)][i])
            }
            feet[0].segments = [Look.sun.cgColor, Look.violet.cgColor, Look.blue.cgColor]
            func context() -> CGContext {
                let c = CGContext(data: nil, width: 1400, height: 60, bitsPerComponent: 8, bytesPerRow: 5600, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)!
                c.scaleBy(x: 2, y: 2)
                return c
            }
            let still = context()
            ground.render(in: still)
            let drops = feet.compactMap { $0.liquid(in: ground) }.map { LiquidStage.still($0, width: 700) }
            #expect(drops.count == feet.count)
            let picture = await withCheckedContinuation { done in renderer.draw(drops, points: CGSize(width: 700, height: 30), clear: theme == .clear) { done.resume(returning: UncheckedPicture(surface: $0)) } }.surface
            IOSurfaceLock(picture, .readOnly, nil)
            defer { IOSurfaceUnlock(picture, .readOnly, nil) }
            let row = IOSurfaceGetBytesPerRow(picture), new = IOSurfaceGetBaseAddress(picture).assumingMemoryBound(to: UInt8.self), old = still.data!.assumingMemoryBound(to: UInt8.self)
            var far = 0, sum = 0
            for y in 0..<60 { for x in 0..<5600 { let d = abs(Int(new[y * row + x]) - Int(old[y * 5600 + x])); sum += d; if d > 24 { far += 1 } } }
            // The end of the liquid is a picture laid on top in the one and worked out in the other.
            #expect(Double(sum) / 336_000 < 0.6, "\(theme)")
            #expect(far < 900, "\(theme) \(far)")
        }
    }
    private struct UncheckedPicture: @unchecked Sendable { let surface: IOSurfaceRef }

    /// Nothing may run on once the glass has settled, and the still drops are back.
    @Test func theLiquidComesToRest() async throws {
        defer { Theme.current = .playful }
        // Never in the way of whoever works on this Mac.
        NSApplication.shared.setActivationPolicy(.prohibited)
        SystemLevel.pretend = .init(levels: [.brightness: 0.6, .volume: 0.45])
        Theme.current = .glass
        let bar = HomeBarView()
        bar.frame = NSRect(x: 0, y: 0, width: 916, height: 30)
        let window = NSWindow(contentRect: bar.frame, styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.alphaValue = 0
        window.ignoresMouseEvents = true
        window.contentView = bar
        Self.fill(bar, isPlaying: false)
        window.orderFrontRegardless()
        defer { window.orderOut(nil) }
        for _ in 0..<100 where !LiquidStage.isReady { try await Task.sleep(for: .milliseconds(50)) }
        // Without a GPU, or where movement is reduced, there is nothing to test.
        guard LiquidStage.isReady else { return }
        try await Task.sleep(for: .seconds(1))
        let before = LiquidStage.drawn
        bar.liquid.touch(700)
        try await Task.sleep(for: .milliseconds(150))
        #expect(bar.liquid.isFlowing)
        bar.liquid.touch(nil)
        Self.key(bar, "Lautstärke")?.onTap?()
        try await Task.sleep(for: .milliseconds(300))
        bar.closeSlider()
        for _ in 0..<80 where bar.liquid.isRunning { try await Task.sleep(for: .milliseconds(50)) }
        #expect(!bar.liquid.isRunning && !bar.liquid.isFlowing)
        let after = LiquidStage.drawn
        #expect(after > before)
        try await Task.sleep(for: .seconds(1))
        #expect(LiquidStage.drawn == after)
    }

    // MARK: Pictures with sample content, for looking at: NEOBAR_PICTURES=folder Scripts/test.sh --filter pictures

    @Test(.enabled(if: ProcessInfo.processInfo.environment["NEOBAR_PICTURES"] != nil)) func pictures() async throws {
        let folder = URL(fileURLWithPath: ProcessInfo.processInfo.environment["NEOBAR_PICTURES"]!)
        ClaudeMark.isNeutral = true
        defer { ClaudeMark.isNeutral = false }
        var overview: [CGImage] = []
        defer { Theme.current = .playful }
        for theme in Theme.allCases {
            Theme.current = theme
            // The views are kept, and all of them settle at the same time.
            var stages: [(stage: NSView, keep: [AnyObject])] = []
            let states: [(ClaudeActivity, (HomeBarView) -> Void)] = [
                (.waitingForUser, { _ in }),
                (.usingTool, { Self.key($0, "Lautstärke")?.onTap?() }),
                (.thinking, { Self.key($0, "Helligkeit")?.onTap?() }),
                (.finished, { $0.setClaudeInFront(false) }),
                (.sleeping, { $0.setClaudeInFront(false); $0.showHours(true, animated: false) }),
                (.failed, { $0.showMusic(true, animated: false) }),
                (.sleeping, { $0.show(chips: []); $0.setClaudeInFront(false) }),
                (.sleeping, { $0.show(chips: []) }),
                (.sleeping, { $0.showOverview(true, animated: false) }),
                (.thinking, { $0.show(Self.buds) }),
                (.thinking, { $0.show(Self.buds); $0.showBuds(true, animated: false) }),
                (.thinking, { Self.play($0, cinema: false) }),
                (.sleeping, { Self.play($0, cinema: true) }),
                (.usingTool, { $0.show(track: nil, artwork: nil) }),
                (.usingTool, { $0.show(track: nil, artwork: nil); $0.setClaudeInFront(false) }),
                (.sleeping, { $0.show(track: nil, artwork: nil); $0.show(chips: []) }),
            ]
            for (activity, change) in states {
                let bar = HomeBarView(), companion = ClaudeCompanion(), stage = NSView(frame: NSRect(x: 0, y: 0, width: 1004, height: 30))
                let window = NSWindow(contentRect: stage.frame, styleMask: .borderless, backing: .buffered, defer: false)
                window.isReleasedWhenClosed = false
                window.appearance = NSAppearance(named: .darkAqua)
                stage.wantsLayer = true
                window.contentView = stage
                bar.frame = NSRect(x: 0, y: 0, width: 916, height: 30)
                companion.view.frame = NSRect(x: 933, y: 0, width: 71, height: 30)
                [bar, companion.view].forEach(stage.addSubview)
                Self.fill(bar)
                companion.setUsage(Self.usage)
                companion.setActivity(activity)
                bar.layoutSubtreeIfNeeded()
                change(bar)
                bar.needsLayout = true
                stage.layoutSubtreeIfNeeded()
                stage.displayIfNeeded()
                stages.append((stage, [bar, companion, window]))
            }
            try await Task.sleep(for: .milliseconds(1500))
            let rows = stages.compactMap { row -> CGImage? in
                row.stage.displayIfNeeded()
                return Self.shot(row.stage)
            }
            try Self.save(rows, to: folder.appending(path: "leiste-\(theme.rawValue).png"))
            #expect(rows.count == states.count)
            // Projects and music, a slider, the weather and the buds.
            overview += [0, 1, 3, 10].map { rows[$0] }
        }
        // Design/designs.png in the READMEs.
        try Self.save(overview, to: folder.appending(path: "designs.png"))
    }

    private static let buds = BudsState(mode: .cancelling, left: .init(level: 82), right: .init(level: 76), box: .init(level: 55))
    private static let usage = ClaudeUsage(limits: [.init(name: "5 Std.", usedPercent: 42, resetsAt: Date() + 7200),
                                                    .init(name: "Woche", usedPercent: 28, resetsAt: Date() + 300_000)], measuredAt: Date())

    private static func key(_ bar: HomeBarView, _ label: String) -> FaceKey? {
        bar.subviews.compactMap { $0 as? FaceKey }.first { $0.accessibilityLabel() == label }
    }

    private static func fill(_ bar: HomeBarView, isPlaying: Bool = true) {
        let now = Date()
        func chip(_ name: String, _ activity: ClaudeActivity, _ color: Int) -> ClaudeSessionChip {
            .init(session: .init(id: name, activity: activity, lastChange: now, project: name, title: "Beispielchat", hostSessionID: nil), colorIndex: color)
        }
        bar.show(chips: [chip("Projekt Eins", .waitingForUser, 0), chip("Projekt Zwei", .finished, 1)])
        bar.show(usage)
        let start = Calendar.current.dateInterval(of: .hour, for: now)!.end
        let skies: [Sky] = [.cloudy, .clear, .fair, .fog, .drizzle, .rain, .showers, .snow, .storm, .cloudy, .clear, .fair]
        bar.show(Forecast(place: "Beispielstadt", degrees: 6, sky: .fair, isDay: true, low: -5, high: 7, hours: skies.enumerated().map {
            .init(start: start + Double($0.offset) * 3600, degrees: 6 - Double($0.offset), sky: $0.element, isDay: $0.offset < 9, rainChance: 60)
        }))
        bar.show(track: NowPlayingInfo(title: "Nachtfahrt", artist: "Beispielband", isPlaying: isPlaying, bundleID: "example", duration: 240, elapsed: 90, timestamp: now),
                 artwork: ArtworkStyle(image: cover))
    }

    private static func play(_ bar: HomeBarView, cinema: Bool, isPlaying: Bool = true) {
        bar.show(track: NowPlayingInfo(title: "Beispielvideo", artist: "Beispielkanal", isPlaying: isPlaying, bundleID: "example", duration: 1500, elapsed: 640,
                                       timestamp: Date(), video: .init(isFullscreen: cinema, captions: true)), artwork: nil)
        bar.showVideo(true, animated: false)
        let picture = ArtworkStyle(image: cover)
        bar.video.show(artwork: picture.thumbnail, ground: picture.ground, color: picture.color)
        bar.video.show(VideoDetails(chapters: [.init(start: 0, title: "Anfang"), .init(start: 400, title: "Mitte"), .init(start: 1100, title: "Schluss")],
                                    heat: (0..<60).map { 0.25 + 0.7 * abs(sin(Double($0) / 7) * cos(Double($0) / 23)) }))
    }

    private static var cover: NSImage {
        NSImage(size: NSSize(width: 120, height: 120), flipped: false) { place in
            NSGradient(colors: [NSColor(srgbRed: 0.45, green: 0.25, blue: 0.45, alpha: 1), NSColor(srgbRed: 0.12, green: 0.09, blue: 0.32, alpha: 1)])?.draw(in: place, angle: 90)
            NSColor(srgbRed: 1, green: 0.83, blue: 0.58, alpha: 1).setFill()
            NSBezierPath(ovalIn: NSRect(x: 66, y: 60, width: 36, height: 36)).fill()
            return true
        }
    }

    private static func shot(_ view: NSView) -> CGImage? {
        guard let c = context(view.bounds.size), let layer = view.layer else { return nil }
        layer.render(in: c)
        return c.makeImage()
    }

    private static func context(_ size: CGSize) -> CGContext? {
        let c = CGContext(data: nil, width: Int(size.width * 2), height: Int(size.height * 2), bitsPerComponent: 8, bytesPerRow: 0,
                          space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        c?.scaleBy(x: 2, y: 2)
        return c
    }

    private static func save(_ rows: [CGImage], to file: URL) throws {
        let size = CGSize(width: 1034, height: 15 + 45 * rows.count)
        guard let c = context(size) else { return }
        c.setFillColor(.black)
        c.fill(CGRect(origin: .zero, size: size))
        for (i, row) in rows.enumerated() { c.draw(row, in: CGRect(x: 15, y: size.height - 45 * CGFloat(i + 1), width: 1004, height: 30)) }
        try c.makeImage().flatMap { NSBitmapImageRep(cgImage: $0).representation(using: .png, properties: [:]) }?.write(to: file)
    }
}
