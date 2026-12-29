import AppKit
import QuartzCore
import Shared

/// What matters while Claude is not in front: the time and the weather, an appointment that is about to start,
/// or the battery once it runs low.
/// Wakes once a minute for the clock, and only while it can be seen.
final class NowView: NSView, FingerFollower, Themed, Footed {
    /// The next hours in colours, an appointment or the battery.
    let foot: Foot? = Foot(.element)
    static var wide: CGFloat { Theme.isDots ? 272 : Theme.hasFoot ? 266 : Theme.isGlass ? 256 : 246 }
    static let narrow: CGFloat = 94

    var onTouch: (() -> Void)?
    var onTap: (() -> Void)?
    /// Every minute while the view shows.
    var onMinute: (() -> Void)?
    var isLive = false {
        didSet {
            guard isLive != oldValue else { return }
            timer?.invalidate()
            timer = nil
            if isLive { minute() }
        }
    }
    private(set) var forecast: Forecast?
    private var battery: LowBattery?
    private(set) var appointment: Appointment?

    private let ground = CAGradientLayer()
    private let icon = WeatherIcon()
    private let time = NowView.label(18, .semibold, 1, open: 23)
    private let date = NowView.label(10.5, .medium, 0.78)
    private let main = NowView.label(13, .semibold, 1, open: 14)
    private let more = NowView.label(11, .medium, 0.82, open: 10.5)
    private let pile = CALayer()
    /// The time in lamps.
    private let lamps = SymbolLayer(nil)
    private var timer: Timer?
    private var touchID: (any NSObjectProtocol)?
    /// Without a forecast: is it only missing, or was no place chosen?
    var hasPlace = false { didSet { if hasPlace != oldValue { showContent() } } }

    init() {
        super.init(frame: NSRect(x: 0, y: 0, width: Self.wide, height: 30))
        allowedTouchTypes = .direct
        wantsLayer = true
        layer?.roundCorners(10)
        layer?.masksToBounds = true
        ground.startPoint = CGPoint(x: 0, y: 0.5)
        ground.endPoint = CGPoint(x: 1, y: 0.5)
        layer?.addSublayer(ground)
        foot.map { layer?.addSublayer($0) }
        layer?.addSublayer(icon)
        pile.contentsScale = 2
        pile.contentsGravity = .center
        layer?.addSublayer(pile)
        layer?.addSublayer(lamps)
        time.alignment = .center
        date.alignment = .center
        [time, date, main, more].forEach(addSubview)
        setAccessibilityElement(true)
        setAccessibilityRole(.button)
        showContent()
    }

    @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }

    private static func label(_ size: CGFloat, _ weight: NSFont.Weight, _ alpha: CGFloat, open: CGFloat? = nil) -> NSTextField {
        Label(size, weight, NSColor(white: 1, alpha: alpha), digits: true, open: open)
    }

    // MARK: Content

    func show(_ new: Forecast?) {
        guard new != forecast else { return }
        let turned = new?.sky != forecast?.sky || new?.isDay != forecast?.isDay
        forecast = new
        showContent()
        if turned { play() }
    }

    func show(_ new: LowBattery?) {
        guard new != battery else { return }
        battery = new
        soften()
        showContent()
    }

    func show(_ new: Appointment?) {
        guard new != appointment else { return }
        let arrives = appointment == nil && new != nil
        appointment = new
        soften()
        showContent()
        // A little hop, so that it is noticed.
        if arrives, window != nil, !isHidden, !Motion.isReduced { Motion.follow(pile, "position.y", by: 12, .spring(stiffness: 160, damping: 8)) }
    }

    func themeChanged() {
        soften()
        showContent()
    }

    /// The next content fades in over the old one.
    private func soften() {
        guard window != nil, !isHidden else { return }
        let fade = CATransition()
        fade.duration = 0.3
        layer?.add(fade, forKey: "content")
    }

    /// A few seconds of life in the little picture.
    func play() {
        guard window != nil, !isHidden, battery == nil, appointment == nil, forecast != nil, !ProcessInfo.processInfo.isLowPowerModeEnabled else { return }
        icon.play()
    }

    private func showContent() {
        let now = Date()
        time.stringValue = Self.clock(now)
        date.stringValue = now.formatted(.dateTime.weekday(.abbreviated).day().month(.defaultDigits).locale(Self.german))
        var colors = [CGColor(gray: 0.24, alpha: 1), CGColor(gray: 0.30, alpha: 1)]
        withoutAnimation { icon.isHidden = battery != nil || appointment != nil || forecast == nil; pile.isHidden = !icon.isHidden }
        if let appointment {
            colors = Theme.isPlain ? PlainFaces.pair((0.22, 0.20, 0.38), (0.31, 0.28, 0.52)) : PlainFaces.pair((0.42, 0.16, 0.62), (0.80, 0.26, 0.52))
            pile.contents = WeatherFace.picture(WeatherFace.calendar)
            let title = appointment.title.allSatisfy(\.isWhitespace) ? "Termin" : appointment.title
            main.stringValue = isNarrow ? Self.countdown(appointment.start, now: now, short: true) : title
            more.stringValue = Self.countdown(appointment.start, now: now, short: false)
        } else if let battery {
            colors = Theme.isPlain ? PlainFaces.pair((0.42, 0.12, 0.13), (0.56, 0.18, 0.17)) : PlainFaces.pair((0.62, 0.13, 0.16), (0.86, 0.30, 0.22))
            pile.contents = whiteSymbol("battery.25percent", size: 17)
            main.stringValue = isNarrow ? "\(battery.percent) %" : "\(battery.percent) % Akku"
            more.stringValue = battery.minutesLeft.map { "noch \($0 / 60):\(String(format: "%02d", $0 % 60)) Std." } ?? "bitte laden"
        } else if let forecast {
            colors = WeatherFace.colors(forecast.sky, day: forecast.isDay)
            icon.show(forecast.sky, day: forecast.isDay)
            main.stringValue = isNarrow ? Self.degrees(forecast.degrees) : "\(Self.degrees(forecast.degrees)) \(WeatherFace.name(forecast.sky))"
            more.stringValue = Self.outlook(forecast, now: now)
        } else {
            pile.contents = whiteSymbol("cloud.sun.fill", size: 16)
            main.stringValue = isNarrow ? hasPlace ? "…" : "Ort?" : "Wetter"
            more.stringValue = hasPlace ? "noch nicht geladen" : "im Menü Ort wählen"
        }
        showFoot(now)
        withoutAnimation {
            layer?.masksToBounds = !Theme.isLight
            layer?.cornerRadius = Look.radius(10)
            ground.colors = Theme.hasTiles ? colors : PlainFaces.key
            lamps.contents = Theme.isDots ? Dots.image(Dots.digits(time.stringValue), color: PlainFaces.white) : nil
        }
        setAccessibilityLabel([time, date, main, more].map(\.stringValue).joined(separator: ", "))
        needsLayout = true
    }

    private func showFoot(_ now: Date) {
        guard let foot else { return }
        let hours = (forecast?.hours ?? []).filter { $0.start > now }.prefix(isNarrow ? 6 : 16)
        foot.segments = appointment == nil && battery == nil && !hours.isEmpty ? hours.map { Look.color($0.sky, day: $0.isDay).cgColor } : nil
        foot.color = (appointment != nil ? Look.violet : battery != nil ? Look.red : NSColor(white: 0.5, alpha: 1)).cgColor
        foot.show(appointment == nil ? battery.map { Double($0.percent) / 100 } ?? 1 : 1)
        foot.arrange()
    }

    /// Rain that is on its way or about to end, otherwise the day's range.
    static func outlook(_ forecast: Forecast, now: Date) -> String {
        func wet(_ hour: WeatherHour) -> Bool { hour.sky.isWet && hour.rainChance >= 45 }
        let next = forecast.hours.filter { $0.start > now }.prefix(9)
        func clock(_ hour: WeatherHour) -> String { "\(Calendar.current.component(.hour, from: hour.start)) Uhr" }
        if forecast.sky.isWet {
            if let end = next.first(where: { !wet($0) }) { return "trocken ab \(clock(end))" }
        } else if let start = next.first(where: wet) {
            return "\(start.sky == .snow ? "Schnee" : "Regen") ab \(clock(start))"
        }
        return "\(degrees(forecast.low)) bis \(degrees(forecast.high))"
    }

    /// Whole minutes, as a clock without seconds shows them.
    static func countdown(_ start: Date, now: Date, short: Bool) -> String {
        let minutes = Int((start.timeIntervalSince(now) / 60).rounded(.up))
        if minutes == 0 || short && minutes < 0 { return "jetzt" }
        if minutes < 0 { return "läuft seit \(-minutes) Min." }
        if short { return "\(minutes) Min" }
        return "in \(minutes) Min., \(clock(start))"
    }

    /// Always two digits each: with a plain `.minute()` five past four came out as 04:5.
    static func clock(_ date: Date) -> String {
        let parts = Calendar.current.dateComponents([.hour, .minute], from: date)
        return String(format: "%02d:%02d", parts.hour ?? 0, parts.minute ?? 0)
    }

    static func degrees(_ value: Double) -> String { "\(Int(value.rounded()))°" }
    private static let german = Locale(identifier: "de_DE")

    private func minute() {
        showContent()
        onMinute?()
        let next = Calendar.current.nextDate(after: Date(), matching: DateComponents(second: 0), matchingPolicy: .nextTime) ?? Date() + 60
        let timer = Timer(fire: next, interval: 0, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated { self?.minute() }
        }
        timer.tolerance = 1
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    // MARK: Places

    private var isNarrow: Bool { bounds.width < 200 }

    override func setFrameSize(_ size: NSSize) {
        let old = isNarrow
        super.setFrameSize(size)
        if isNarrow != old { showContent() }
    }

    override func layout() {
        super.layout()
        withoutAnimation {
            ground.frame = CGRect(x: 0, y: 0, width: max(Self.wide, bounds.width), height: bounds.height)
            foot?.place(bounds.insetBy(dx: Theme.isVivid ? 0 : 6, dy: 0))
            let x: CGFloat = isNarrow ? 8 : Theme.isDots ? 88 : 80 + Look.indent
            lamps.frame = CGRect(x: 0, y: 0, width: 80, height: bounds.height)
            lamps.isHidden = isNarrow
            icon.frame = CGRect(origin: CGPoint(x: x, y: Look.raise), size: WeatherFace.size)
            pile.frame = icon.frame
        }
        time.isHidden = isNarrow || Theme.isDots
        date.isHidden = time.isHidden || Theme.hasFoot || Theme.isGlass
        more.isHidden = isNarrow
        time.frame = Theme.hasFoot ? NSRect(x: 2, y: 3, width: 76, height: 28) : Theme.isGlass ? NSRect(x: 11, y: 4, width: 68, height: 22) : NSRect(x: 6, y: 10, width: 68, height: 21)
        date.frame = NSRect(x: 6, y: 0, width: 68, height: 14)
        let x: CGFloat = isNarrow ? 46 : Theme.isDots ? 129 : 119 + Look.indent, width = max(0, bounds.width - x - 6 - Look.indent)
        main.frame = NSRect(x: x, y: (isNarrow ? 7 : 13 + Look.spread) + Look.raise, width: width, height: 17)
        more.frame = NSRect(x: x, y: 1 - Look.spread + Look.raiseLower, width: width, height: 14)
    }

    // MARK: Touches

    override func hitTest(_ point: NSPoint) -> NSView? { super.hitTest(point) == nil ? nil : self }

    override func touchesBegan(with event: NSEvent) {
        if event.hasLost(touchID, in: self) { touchID = nil }
        guard touchID == nil, let touch = event.touches(matching: .began, in: self).first else { return }
        touchID = touch.identity
        onTouch?()
        layer.map { Motion.squeeze($0, to: 0.97) }
    }

    override func touchesEnded(with event: NSEvent) {
        guard let touch = event.touches(matching: .ended, in: self).first(where: { $0.identity.isEqual(touchID) }) else { return }
        touchID = nil
        if bounds.insetBy(dx: -8, dy: -20).contains(touch.location(in: self)) { onTap?() }
    }

    override func touchesCancelled(with event: NSEvent) { touchID = nil }
    func dropTouch() { touchID = nil }
}

/// The next hours over the whole bar. A still picture.
final class HoursView: NSView, Themed {
    private var hours: [WeatherHour] = []
    private static var least: CGFloat { Theme.isDots ? 80 : Theme.isGlass ? 74 : 68 }

    init() {
        super.init(frame: .zero)
        wantsLayer = true
        setAccessibilityElement(true)
        setAccessibilityRole(.staticText)
    }

    @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }

    /// Lies over the keys and keeps touches from them.
    override func hitTest(_ point: NSPoint) -> NSView? { super.hitTest(point) == nil ? nil : self }

    func show(_ forecast: Forecast?, now: Date = Date()) {
        hours = Array((forecast?.hours ?? []).filter { $0.start > now }.prefix(24))
        setAccessibilityLabel("Wetter der nächsten Stunden")
        needsDisplay = true
    }

    func themeChanged() { needsDisplay = true }

    override func draw(_ dirtyRect: NSRect) {
        guard let c = NSGraphicsContext.current?.cgContext, !hours.isEmpty else { return }
        let count = min(hours.count, max(1, Int(bounds.width / Self.least))), cell = bounds.width / CGFloat(count)
        for (i, hour) in hours.prefix(count).enumerated() {
            let place = NSRect(x: CGFloat(i) * cell + 1.5, y: 0, width: cell - 3, height: bounds.height)
            c.saveGState()
            if Theme.isLight { Foot.glow(c, CGRect(x: place.minX - 8, y: 0, width: place.width + 16, height: 30), Look.color(hour.sky, day: hour.isDay).cgColor) }
            if Theme.isLine { Foot.stroke(c, CGRect(x: place.minX + 1, y: 0.5, width: place.width - 3, height: 2), Look.color(hour.sky, day: hour.isDay).cgColor) }
            if Theme.isGlass { Glass.draw(c, place, Look.color(hour.sky, day: hour.isDay).cgColor) }
            NSBezierPath(roundedRect: place, xRadius: 8, yRadius: 8).addClip()
            NSGradient(colors: WeatherFace.colors(hour.sky, day: hour.isDay).compactMap(NSColor.init(cgColor:)))?.draw(in: place, angle: 0)
            c.translateBy(x: place.minX + (Theme.isGlass ? 4 : 1), y: Theme.isDots ? 0 : 2.5 + Look.raise)
            let scale = Theme.isDots ? 1 : 0.82
            c.scaleBy(x: scale, y: scale)
            c.setLineCap(.round)
            WeatherFace.draw(c, hour.sky, day: hour.isDay)
            c.restoreGState()
            let x = place.minX + (Theme.isDots ? 38 : Theme.isGlass ? 33 : 30)
            func text(_ s: String, _ size: CGFloat, _ weight: NSFont.Weight, _ ink: NSColor, _ at: NSPoint) -> CGFloat {
                let text = NSAttributedString(string: s, attributes: [.font: Look.font(size, weight, digits: true), .foregroundColor: ink])
                text.draw(at: at)
                return text.size().width
            }
            _ = text("\(Calendar.current.component(.hour, from: hour.start)) Uhr", 10, .medium, NSColor(white: 1, alpha: 0.8), NSPoint(x: x, y: 2 - Look.spread + Look.raise))
            let wide = text(NowView.degrees(hour.degrees), 13, .semibold, .white, NSPoint(x: x, y: 13 + Look.spread + Look.raise))
            if hour.sky.isWet, hour.rainChance >= 20, x + wide + 24 < place.maxX {
                _ = text("\(hour.rainChance)%", 9, .semibold, NSColor(srgbRed: 0.62, green: 0.87, blue: 1, alpha: 1), NSPoint(x: x + wide + 2, y: 14.5 + Look.spread + Look.raise))
            }
        }
    }
}
