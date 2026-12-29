import AppKit
import Shared

/// Exactly what the usage display shows. Equal values mean that no redraw is needed.
struct UsageFace: Equatable {
    enum Level { case calm, warm, critical }

    var percent: Int?            // the tighter limit; nil when unknown
    var other: Int?              // the next tightest limit
    var otherFirst = false       // keeps the bars in the order of the limits, whichever is tighter
    var otherLabel = ""
    var reset = ""               // only shown in the wide form
    var stale = false

    var level: Level {
        guard let percent else { return .calm }
        return percent >= 90 ? .critical : percent >= 70 ? .warm : .calm
    }

    init(_ usage: ClaudeUsage?, form: CompanionForm, now: Date, staleAfter: TimeInterval) {
        // A limit whose window has reset since the measurement is unknown, not zero.
        let valid = (usage?.limits ?? []).enumerated()
            .filter { $0.element.usedPercent.isFinite && ($0.element.resetsAt.map { $0 > now } ?? true) }
            .sorted { $0.element.usedPercent > $1.element.usedPercent }
        guard let usage, let tight = valid.first else { return }
        // Round down so that 100 appears only when the limit is really reached.
        func whole(_ value: Double) -> Int { Int(min(100, max(0, value))) }
        percent = whole(tight.element.usedPercent)
        stale = now.timeIntervalSince(usage.measuredAt) >= staleAfter
        if form != .small, let next = valid.dropFirst().first {
            other = whole(next.element.usedPercent)
            otherFirst = next.offset < tight.offset
        }
        if form == .wide {
            otherLabel = valid.dropFirst().first.map { Self.shortName($0.element.name) } ?? ""
            // A clock time stays right without any further wake-up, a countdown does not.
            if let date = tight.element.resetsAt {
                reset = stale ? Self.clock(date, now: now) : "noch " + Self.countdown(date.timeIntervalSince(now))
            }
        }
    }

    static func shortName(_ name: String) -> String {
        let n = name.lowercased()
        if n.contains("woche") || n.contains("week") || n.contains("7") || n.contains("seven") { return "Woche" }
        if n.contains("5") || n.contains("five") || n.contains("session") || n.contains("sitzung") { return "5 Std" }
        return String(name.prefix(6))
    }

    static func countdown(_ seconds: TimeInterval) -> String {
        let minutes = max(1, Int(seconds / 60))
        if minutes < 60 { return "\(minutes) min" }
        if minutes < 24 * 60 { return String(format: "%d h %02d", minutes / 60, minutes % 60) }
        return "\(minutes / 1440) T \(minutes % 1440 / 60) h"
    }

    static func clock(_ date: Date, now: Date) -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "de_DE")
        f.dateFormat = date.timeIntervalSince(now) < 24 * 3600 ? "'bis' HH:mm" : "'bis' EE HH:mm"
        return f.string(from: date)
    }
}

/// The layout, chosen by the width the host gives the view.
enum CompanionForm {
    case small   // about 32 points: figure above one bar
    case main    // 56 points: figure, number, two bars
    case wide    // from 120 points: also the second number and the time to reset

    init(width: CGFloat) { self = width >= 120 ? .wide : width >= 50 || width <= 0 ? .main : .small }

    var gap: CGFloat { self == .wide ? 4 : 2 }
    var usageSize: CGSize {
        switch self {
        case .small: CGSize(width: 32, height: 3.5)
        case .main: CGSize(width: 22, height: 30)
        case .wide: CGSize(width: 84, height: 30)
        }
    }
    /// During a notice the main form shrinks the figure to give the name more room.
    func textSize(noticed: Bool) -> CGSize {
        noticed && self == .main ? CGSize(width: 33, height: 30) : usageSize
    }
    func textX(noticed: Bool) -> CGFloat {
        self == .small ? 0 : width - textSize(noticed: noticed).width
    }
    var width: CGFloat { self == .small ? 32 : PotFigure.size.width + gap + usageSize.width }
}

enum UsageGauge {
    static func color(_ level: UsageFace.Level) -> CGColor {
        switch level {
        case .calm: Ink.cream
        case .warm: Ink.amber
        case .critical: Ink.red
        }
    }

    /// The level also changes the shape: calm is a plain number, warm an outlined, critical a filled one.
    /// The main bar has gaps at 70 and 90 %, so the bar alone tells the level without colour too.
    static func draw(_ face: UsageFace, form: CompanionForm, in c: CGContext) {
        c.setAlpha(face.stale ? 0.5 : 1)
        if Theme.hasFoot || Theme.isGlass, form == .main {
            // The line below belongs to the whole figure.
            let line = condensed(face.percent.map(String.init) ?? "–", Theme.isGlass ? 16 : 18, .semibold, face.level == .calm ? Ink.white : color(face.level))
            c.scaleBy(x: min(1, 22 / line.width), y: 1)
            return line.draw(c, x: max(0, (Theme.isGlass ? 20 : 22) - line.width), middle: Theme.isGlass ? 15 : 17)
        }
        if Theme.isDots, form == .main { return DotFigure.draw(face, in: c) }
        let tint = color(face.level), width = form.usageSize.width
        if form == .small {
            mainBar(c, CGRect(x: 0, y: 0, width: width, height: 3.5), face.percent, tint)
            return
        }
        mainBar(c, CGRect(x: 0, y: face.otherFirst ? 0.5 : 4, width: width, height: 4), face.percent, tint)
        bar(c, CGRect(x: 0, y: face.otherFirst ? 6 : 0.5, width: width, height: 2), face.other, Ink.quiet)

        let plate = CGRect(x: 0.75, y: 11.25, width: form == .wide ? 26 : 20.5, height: 17.5)
        guard let percent = face.percent else {
            // Two short strokes: visibly "no number", never 0 %.
            c.setFillColor(Ink.quiet)
            for x in [plate.midX - 7, plate.midX + 1.5] { c.fill(CGRect(x: x, y: 19, width: 5.5, height: 2)) }
            return
        }
        let shape = CGPath(roundedRect: plate, cornerWidth: 4, cornerHeight: 4, transform: nil)
        if face.level == .critical { c.setFillColor(tint); c.addPath(shape); c.fillPath() }
        if face.level == .warm { c.setStrokeColor(tint); c.setLineWidth(1.5); c.addPath(shape); c.strokePath() }
        text("\(percent)", face.level == .calm ? 17 : 16, .bold, face.level == .critical ? Ink.black : tint,
             c, center: plate.midX + (face.level == .calm ? 0.75 : 0), middle: plate.midY, maxWidth: face.level == .calm ? 22 : plate.width - 2.5)
        guard form == .wide else { return }
        text(face.reset, 10.5, .semibold, tint, c, x: 31, middle: 24.8, maxWidth: 51.5)
        if let other = face.other {
            text("\(face.otherLabel) \(other) %", 9.5, .medium, Ink.quiet, c, x: 31, middle: 14.4, maxWidth: 51.5)
        }
    }

    static func mainBar(_ c: CGContext, _ area: CGRect, _ percent: Int?, _ tint: CGColor) {
        bar(c, area, percent, tint)
        for mark in [0.7, 0.9] {
            c.clear(CGRect(x: (area.width * mark * 2).rounded() / 2 - 0.5, y: area.minY, width: 1, height: area.height))
        }
    }

    private static func bar(_ c: CGContext, _ area: CGRect, _ percent: Int?, _ tint: CGColor) {
        let radius = area.height / 2
        c.saveGState()
        c.addPath(CGPath(roundedRect: area, cornerWidth: radius, cornerHeight: radius, transform: nil)); c.clip()
        c.setFillColor(Ink.track); c.fill(area)
        if let percent {
            c.setFillColor(tint)
            c.fill(CGRect(x: 0, y: area.minY, width: area.width * CGFloat(percent) / 100, height: area.height))
        }
        c.restoreGState()
    }

    private static func text(_ string: String, _ size: CGFloat, _ weight: NSFont.Weight, _ color: CGColor, _ c: CGContext,
                             center: CGFloat? = nil, x: CGFloat = 0, middle: CGFloat, maxWidth: CGFloat) {
        guard !string.isEmpty else { return }
        func make(_ size: CGFloat) -> (CTLine, NSFont, CGFloat) {
            let base = NSFont.monospacedDigitSystemFont(ofSize: size, weight: weight)
            let font = base.fontDescriptor.withDesign(.rounded).flatMap { NSFont(descriptor: $0, size: size) } ?? base
            let line = CTLineCreateWithAttributedString(NSAttributedString(string: string, attributes: [
                .font: font, NSAttributedString.Key(kCTForegroundColorAttributeName as String): color]))
            return (line, font, CTLineGetTypographicBounds(line, nil, nil, nil))
        }
        var made = make(size)
        if made.2 > maxWidth { made = make(size * maxWidth / made.2) }
        c.textPosition = CGPoint(x: center.map { $0 - made.2 / 2 } ?? x, y: middle - made.1.capHeight / 2)
        CTLineDraw(made.0, c)
    }
}
