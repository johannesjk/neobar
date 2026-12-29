import AppKit
import Shared

/// The Claude limits in words, for the place of the projects while nothing runs. The figure beside it has only
/// room for one number. Still pictures: drawn when a value changes, never by a timer.
final class UsageMetersView: NSView, Themed {
    /// The least; where there is more room they grow.
    static let meterWidth: CGFloat = 112
    private var wide: CGFloat { max(Self.meterWidth, (bounds.width - CGFloat(visible - 1) * Self.gap) / CGFloat(max(1, visible))) }
    static let gap: CGFloat = 12

    private struct Meter: Equatable {
        let name: String
        let percent: Int
        let reset: String
    }

    private var meters: [Meter] = []
    private var stale = false
    /// How many fit; set by the bar.
    var visible = 0 { didSet { if visible != oldValue { needsDisplay = true } } }

    var count: Int { meters.count }

    init() {
        super.init(frame: .zero)
        wantsLayer = true
        setAccessibilityElement(true)
        setAccessibilityRole(.staticText)
    }

    @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }

    static func width(_ count: Int) -> CGFloat {
        count == 0 ? 0 : CGFloat(count) * meterWidth + CGFloat(count - 1) * gap
    }

    /// Returns true when the number of meters changed.
    func show(_ usage: ClaudeUsage?, now: Date = Date()) -> Bool {
        let next = (usage?.limits ?? []).prefix(2).map { limit -> Meter in
            Meter(name: limit.name, percent: Int(limit.usedPercent.rounded()),
                  reset: limit.resetsAt.map { Self.end($0, now: now) } ?? "")
        }
        let old = usage.map { now.timeIntervalSince($0.measuredAt) > 15 * 60 } ?? false
        guard next != meters || old != stale else { return false }
        let changed = next.count != meters.count
        meters = next
        stale = old
        setAccessibilityValue(meters.map { "\($0.name) \($0.percent) Prozent, \($0.reset)" }.joined(separator: "; "))
        needsDisplay = true
        return changed
    }

    /// A clock time stays true without a redraw; "2 h left" would not.
    static func end(_ date: Date, now: Date) -> String {
        if date.timeIntervalSince(now) < 20 * 3600 {
            return "bis " + NowView.clock(date)
        }
        return "bis " + date.formatted(.dateTime.weekday(.abbreviated).locale(german))
    }

    private static let german = Locale(identifier: "de_DE")

    func themeChanged() { needsDisplay = true }

    override func draw(_ dirtyRect: NSRect) {
        for (i, meter) in meters.prefix(visible).enumerated() {
            draw(meter, x: CGFloat(i) * (wide + Self.gap))
        }
    }

    private func draw(_ meter: Meter, x: CGFloat) {
        let alpha: CGFloat = stale ? 0.45 : 1
        let color: NSColor = meter.percent >= 90 ? .systemRed : meter.percent >= 70 ? .systemOrange : .claudeWarm
        func text(_ s: String, _ size: CGFloat, _ weight: NSFont.Weight, _ ink: NSColor) -> NSAttributedString {
            NSAttributedString(string: s, attributes: [
                .font: Look.font(size, weight, digits: true),
                .foregroundColor: ink.withAlphaComponent(alpha)])
        }
        let grey = NSColor(white: Theme.isGlass ? 0.84 : 0.68, alpha: 1)
        if Theme.hasFoot, let c = NSGraphicsContext.current?.cgContext {
            let line = CGRect(x: x - 2, y: 0.5, width: wide + 2, height: 2)
            if Theme.isLine { Foot.stroke(c, line, CGColor(gray: 1, alpha: 0.17 * alpha), glows: false) }
            let ink = meter.percent >= 90 ? Look.red : meter.percent >= 70 ? Look.amber : Look.clay
            if Theme.isLight { Foot.glow(c, CGRect(x: x - 14, y: 0, width: wide + 28, height: 30), ink.withAlphaComponent(alpha * 0.45).cgColor) }
            if meter.percent > 0 { Foot.stroke(c, CGRect(x: line.minX, y: line.minY, width: max(3, line.width * min(1, CGFloat(meter.percent) / 100)), height: 2), ink.withAlphaComponent(alpha).cgColor) }
            text(meter.name, 14, .semibold, .white).draw(at: NSPoint(x: x - 2, y: 13))
            text(meter.reset, 10.5, .regular, NSColor(white: Theme.isLight ? 0.8 : 0.6, alpha: 1)).draw(at: NSPoint(x: x - 2, y: 3.5))
            let value = text("\(meter.percent) %", 17, .medium, .white)
            value.draw(at: NSPoint(x: x + wide - value.size().width, y: 7))
            return
        }
        text(meter.name, 11, .medium, grey).draw(at: NSPoint(x: x, y: 13))
        let value = text("\(meter.percent) %", 13, .semibold, .white)
        value.draw(at: NSPoint(x: x + wide - value.size().width, y: 12))

        let reset = text(meter.reset, 10, .regular, grey)
        let room = meter.reset.isEmpty ? 0 : reset.size().width + 6
        reset.draw(at: NSPoint(x: x + wide - reset.size().width, y: 0))
        if Theme.isDots, let c = NSGraphicsContext.current?.cgContext {
            let count = Int((wide - room) / Dots.pitch), lit = Int((Double(count * min(100, meter.percent)) / 100).rounded(.up))
            let ink = meter.percent >= 90 ? Look.signal : NSColor.white
            for (range, ink) in [(0..<lit, ink), (lit..<count, NSColor(white: 1, alpha: 0.25))] {
                c.setFillColor(ink.withAlphaComponent(ink.alphaComponent * alpha).cgColor)
                for i in range { Dots.lamp(c, x + (CGFloat(i) + 0.5) * Dots.pitch, Dots.foot + 1.5) }
                c.fillPath()
            }
            return
        }
        let track = NSRect(x: x, y: 4, width: wide - room, height: 4)
        NSColor(white: 0.26, alpha: alpha).setFill()
        NSBezierPath(roundedRect: track, xRadius: 2, yRadius: 2).fill()
        var fill = track
        fill.size.width = max(4, track.width * min(1, CGFloat(meter.percent) / 100))
        color.withAlphaComponent(alpha).setFill()
        if meter.percent > 0 { NSBezierPath(roundedRect: fill, xRadius: 2, yRadius: 2).fill() }
    }
}
