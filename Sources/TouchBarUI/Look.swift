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
    static let signal = NSColor(srgbRed: 1, green: 0.29, blue: 0.20, alpha: 1)

    /// The ground of a button. Without tiles only a finger, or something that is switched on, shows.
    static func fill(_ color: NSColor) -> NSColor {
        guard !Theme.hasTiles else { return color }
        return color == .pillPressed ? NSColor(white: 1, alpha: 0.16) : [.pill, .infoOnly, .pillStrong].contains(color) ? .clear : color
    }

    /// What is cut off at the ends of a tile; without one nothing may be.
    static func radius(_ tile: CGFloat) -> CGFloat { Theme.hasTiles ? tile : 0 }

    static func font(_ size: CGFloat, _ weight: NSFont.Weight, digits: Bool = false) -> NSFont {
        if Theme.isDots { return .monospacedSystemFont(ofSize: size * 0.95, weight: weight) }
        return digits ? .monospacedDigitSystemFont(ofSize: size, weight: weight) : .systemFont(ofSize: size, weight: weight)
    }

    /// The colour of a state where there is no tile to carry it.
    static func color(_ activity: ClaudeActivity) -> NSColor {
        switch activity {
        case .waitingForUser: Theme.isDots ? signal : .systemOrange
        case .failed: Theme.isDots ? signal : .systemRed
        case .finished: Theme.isDots ? NSColor(white: 0.8, alpha: 1) : .systemGreen
        case .thinking, .usingTool: .white
        case .sleeping: NSColor(white: 0.5, alpha: 1)
        }
    }

    // MARK: Inside of a key

    /// Beside the picture there is a gauge, if the key has a level and room for it.
    static func face(in key: CGRect, gauge: Bool) -> CGPoint {
        CGPoint(x: key.midX - (gauge && hasGauge(key) ? 13 : 0), y: key.midY)
    }
    static func gauge(in key: CGRect) -> CGRect { CGRect(x: key.midX + 9, y: key.minY, width: 21, height: key.height) }
    static func hasGauge(_ key: CGRect) -> Bool { Theme.isDots && key.width >= 66 }
}

/// A level without a tile: what is reached is lit, the rest is dim.
final class Rail: CALayer {
    enum Shape { case flat, ramp }
    private(set) var part: CGFloat = 0
    private let shape: Shape
    private let lit = CALayer()
    private var drawn = CGSize.zero
    var color = CGColor.white { didSet { withoutAnimation { lit.backgroundColor = color } } }

    init(_ shape: Shape) {
        self.shape = shape
        super.init()
        lit.anchorPoint = .zero
        lit.backgroundColor = color
        addSublayer(lit)
    }
    override init(layer: Any) {
        shape = (layer as? Rail)?.shape ?? .flat
        super.init(layer: layer)
    }
    @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }

    private var width: CGFloat { (bounds.width * part / Dots.pitch).rounded() * Dots.pitch }

    func show(_ new: Double) {
        part = CGFloat(min(1, max(0, new)))
        withoutAnimation { lit.bounds = CGRect(x: 0, y: 0, width: width, height: bounds.height) }
    }

    /// It already shows its level; the picture comes from an old one.
    @MainActor func come(from old: CGFloat, _ pace: Motion.Pace) {
        Motion.follow(lit, "bounds.size.width", by: bounds.width * old - lit.bounds.width, pace)
    }

    func place(_ new: CGRect) {
        withoutAnimation {
            frame = new
            backgroundColor = CGColor(gray: 1, alpha: 0.2)
            if drawn != new.size {
                drawn = new.size
                let count = Int(new.width / Dots.pitch), mask = CALayer()
                mask.anchorPoint = .zero
                mask.contentsScale = 2
                mask.contents = Dots.columns(count) { i in self.shape == .flat ? 1 : count < 12 ? i + 3 : 1 + i * 10 / count }
                mask.bounds = CGRect(x: 0, y: 0, width: CGFloat(count) * Dots.pitch, height: 30)
                self.mask = mask
            }
        }
        show(Double(part))
    }
}

/// A line of text in the current theme's font.
final class Label: NSTextField, Themed {
    private var size: CGFloat = 13, weight = NSFont.Weight.medium, digits = false

    convenience init(_ size: CGFloat, _ weight: NSFont.Weight, _ color: NSColor = .white, digits: Bool = false) {
        self.init(labelWithString: "")
        (self.size, self.weight, self.digits) = (size, weight, digits)
        textColor = color
        lineBreakMode = .byTruncatingTail
        themeChanged()
    }

    func themeChanged() { font = Look.font(size, weight, digits: digits) }
}
