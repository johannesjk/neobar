import AppKit
import QuartzCore
import Shared

/// A view that draws something else in another theme. New views dress themselves; after a change the bar tells all.
protocol Themed: NSView {
    func themeChanged()
}

extension NSView {
    func dressAll() {
        (self as? Themed)?.themeChanged()
        subviews.forEach { $0.dressAll() }
    }
}

/// What the themes without tiles have in common, and how they differ.
@MainActor enum Look {
    static let signal = rgb(0xFF4B33)
    static let amber = rgb(0xFFB02E), green = rgb(0x3DDC84), red = rgb(0xFF5A4E), sun = rgb(0xFFD27A), blue = rgb(0x6AA8FF)
    static let violet = rgb(0xB08CFF), clay = rgb(0xD97757)

    static func rgb(_ hex: Int) -> NSColor {
        NSColor(srgbRed: CGFloat(hex >> 16 & 255) / 255, green: CGFloat(hex >> 8 & 255) / 255, blue: CGFloat(hex & 255) / 255, alpha: 1)
    }

    /// How much everything moves up to leave the foot free.
    static var raise: CGFloat { Theme.isLine ? 2 : Theme.isLight ? 1 : 0 }
    /// The lower one of two lines of text.
    static var raiseLower: CGFloat { Theme.isLine ? 3 : Theme.isLight ? 2 : 0 }

    /// In the dots theme both lines of text reach the edges of the signs.
    static var spread: CGFloat { Theme.isDots ? 1.5 : 0 }

    /// The ground of a button. Without tiles only a finger, or something that is switched on, shows.
    static func fill(_ color: NSColor) -> NSColor {
        guard !Theme.hasTiles else { return color }
        if color == .pillPressed, LiquidStage.isReady { return .clear }
        return color == .pillPressed ? NSColor(white: 1, alpha: 0.16) : [.pill, .infoOnly, .pillStrong].contains(color) ? .clear : color
    }

    /// What is cut off at the ends of a tile; without one nothing may be.
    static func radius(_ tile: CGFloat) -> CGFloat { Theme.hasTiles ? tile : Theme.isGlass ? 15 : 0 }

    /// The round ends of glass need a little room.
    static var indent: CGFloat { Theme.isGlass ? 5 : 0 }

    static func font(_ size: CGFloat, _ weight: NSFont.Weight, digits: Bool = false) -> NSFont {
        if Theme.isDots { return .monospacedSystemFont(ofSize: size * 0.95, weight: weight) }
        return digits ? .monospacedDigitSystemFont(ofSize: size, weight: weight) : .systemFont(ofSize: size, weight: weight)
    }

    /// The colour of a state where there is no tile to carry it.
    static func color(_ activity: ClaudeActivity) -> NSColor {
        if Theme.isVivid {
            return NSColor(cgColor: Foot.light(activity)) ?? .white
        }
        return switch activity {
        case .waitingForUser: Theme.isDots ? signal : amber
        case .failed: Theme.isDots ? signal : red
        case .finished: Theme.isDots ? NSColor(white: 0.8, alpha: 1) : green
        case .thinking, .usingTool: .white
        case .sleeping: NSColor(white: 0.5, alpha: 1)
        }
    }

    static func color(_ level: SystemLevel) -> NSColor { level == .brightness ? Theme.isVivid ? rgb(0xFFB347) : sun : Theme.isVivid ? rgb(0x4B9BFF) : blue }

    static func color(_ sky: Sky, day: Bool) -> NSColor {
        if Theme.isVivid {
            if sky.isWet { return rgb(0x3F6BFF) }
            return !day ? rgb(0x7A5BFF) : [.clear, .fair].contains(sky) ? rgb(0x39B5FF) : rgb(0x7C93B8)
        }
        if sky.isWet { return blue }
        return [.clear, .fair].contains(sky) ? day ? sun : violet : NSColor(white: 0.6, alpha: 1)
    }

    /// What a colour goes over into in the light theme.
    static func next(_ color: NSColor, by turn: CGFloat = 0.03) -> NSColor {
        guard let c = color.usingColorSpace(.sRGB) else { return color }
        return NSColor(hue: (c.hueComponent + turn + 1).truncatingRemainder(dividingBy: 1), saturation: c.saturationComponent, brightness: c.brightnessComponent, alpha: c.alphaComponent)
    }

    /// The main colour of a cover, bright enough to glow.
    static func glow(_ cover: NSColor) -> NSColor {
        guard let c = cover.usingColorSpace(.sRGB), c.saturationComponent > 0.12 else { return rgb(0xE98BB8) }
        return NSColor(hue: c.hueComponent, saturation: Theme.isVivid ? max(0.6, c.saturationComponent) : min(0.62, max(0.42, c.saturationComponent)), brightness: Theme.isVivid ? 1 : 0.95, alpha: 1)
    }

    /// A percentage as a picture.
    static func number(_ value: Int) -> CGImage? {
        if Theme.isDots { return Dots.image(Dots.digits("\(value)"), color: PlainFaces.white) }
        let text = NSAttributedString(string: "\(value)", attributes: [.font: NSFont.monospacedDigitSystemFont(ofSize: Theme.isGlass ? 15 : 20, weight: Theme.isGlass ? .semibold : .medium), .foregroundColor: NSColor.white])
        let size = text.size()
        return Dots.picture(CGSize(width: size.width.rounded(.up) + 1, height: size.height.rounded(.up))) {
            NSGraphicsContext.saveGraphicsState()
            NSGraphicsContext.current = NSGraphicsContext(cgContext: $0, flipped: false)
            text.draw(at: .zero)
            NSGraphicsContext.restoreGraphicsState()
        }
    }

    // MARK: Inside of a key

    /// Beside the picture there is a gauge, if the key has a level and room for it.
    static func face(in key: CGRect, gauge: Bool) -> CGPoint {
        CGPoint(x: key.midX - (gauge && Theme.isDots && hasGauge(key) ? 13.5 : 0), y: key.midY + raise)
    }
    static func gauge(in key: CGRect) -> CGRect {
        Theme.isDots ? CGRect(x: key.midX + 6, y: key.minY, width: 21, height: key.height) : Theme.isVivid ? key : key.insetBy(dx: 7, dy: 0)
    }
    static func hasGauge(_ key: CGRect) -> Bool { !Theme.hasTiles && (key.width >= 66 || !Theme.isDots) }
}

/// A view with a line at its foot, which grows and shrinks along with it.
protocol Footed: NSView {
    var foot: Foot? { get }
}

@MainActor extension Foot {
    /// Already in its new width, it comes from another one.
    func come(by more: CGFloat, _ pace: Motion.Pace) { come(width: bounds.width + more, part: part, pace) }
    func come(part old: CGFloat, _ pace: Motion.Pace) { come(width: bounds.width, part: old, pace) }

    /// Of glass: from another width and level at once.
    func come(from old: (width: CGFloat, reach: CGFloat), _ pace: Motion.Pace) {
        guard !isHidden else { return }
        for move in offsets(from: old) { Motion.follow(move.layer, move.path, by: move.by, pace) }
    }

    private func come(width: CGFloat, part old: CGFloat, _ pace: Motion.Pace) {
        guard !isHidden else { return }
        for move in offsets(width: width, part: old) { Motion.follow(move.layer, move.path, by: move.by, pace) }
    }
}

/// A line of text in the current theme's font.
final class Label: NSTextField, Themed {
    private var size: CGFloat = 13, open: CGFloat = 13, weight = NSFont.Weight.medium, digits = false

    /// `open` is the size where no tile takes room.
    convenience init(_ size: CGFloat, _ weight: NSFont.Weight, _ color: NSColor = .white, digits: Bool = false, open: CGFloat? = nil) {
        self.init(labelWithString: "")
        (self.size, self.open, self.weight, self.digits) = (size, open ?? size, weight, digits)
        textColor = color
        lineBreakMode = .byTruncatingTail
        themeChanged()
    }

    func themeChanged() { font = Look.font(Theme.hasFoot ? open : size, weight, digits: digits) }
}
