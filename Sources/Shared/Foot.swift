import QuartzCore

/// What stands in for a tile in the themes without them: it belongs to one element, lies at its foot and tells its
/// state or its level. Thin and glowing in the line theme, a field of lamps in the dots theme.
/// It is made of pictures that stretch, so a change of width or level draws nothing anew.
public final class Foot: CALayer {
    public enum Kind { case element, key, slider }

    public private(set) var part: CGFloat = 1
    public var color = CGColor(gray: 1, alpha: 1) { didSet { if color != oldValue { arrange() } } }
    /// Several colours side by side in place of one line, only in the line theme.
    public var segments: [CGColor]? { didSet { if segments != oldValue { arrange() } } }
    private let kind: Kind
    private let track = CALayer(), lit = CALayer(), grip = CALayer()
    /// What the present pictures were made for.
    private var drawn = Drawn()
    private struct Drawn: Equatable { var theme: Theme?, size = CGSize.zero, segments: [CGColor]? }

    public init(_ kind: Kind) {
        self.kind = kind
        super.init()
        anchorPoint = .zero
        for layer in [track, lit, grip] {
            layer.anchorPoint = .zero
            layer.contentsScale = 2
            addSublayer(layer)
        }
        track.backgroundColor = CGColor(gray: 1, alpha: 0.17)
        grip.backgroundColor = .white
        grip.cornerRadius = 1.5
        arrange()
    }
    public override init(layer: Any) {
        kind = (layer as? Foot)?.kind ?? .element
        super.init(layer: layer)
    }
    @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }

    public func show(_ new: Double) {
        let new = CGFloat(min(1, max(0, new)))
        guard new != part else { return }
        part = new
        arrange()
    }

    public func place(_ new: CGRect) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        bounds = CGRect(origin: .zero, size: new.size)
        position = new.origin
        CATransaction.commit()
        arrange()
    }

    /// How far the parts are from where they were with another width and level.
    public func offsets(width: CGFloat, part old: CGFloat) -> [(layer: CALayer, path: String, by: CGFloat)] {
        guard Theme.isLine else { return [(lit, "bounds.size.width", reach(width, old) - reach(bounds.width, part))] }
        let by = reach(width, old) - reach(bounds.width, part)
        return [(track, "bounds.size.width", width - bounds.width), (lit, "bounds.size.width", by), (grip, "position.x", by)]
    }

    private func reach(_ width: CGFloat, _ part: CGFloat) -> CGFloat {
        Theme.isDots ? (width * part / Dots.pitch).rounded() * Dots.pitch : (width * part * 2).rounded() / 2
    }

    // MARK: Looks

    private static let blur: CGFloat = 7

    public func arrange() {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }
        isHidden = Theme.hasTiles || Theme.isDots && kind == .element
        guard !isHidden else { return }
        let new = Drawn(theme: Theme.current, size: bounds.size, segments: segments), isNew = new != drawn
        drawn = new
        let reach = reach(bounds.width, part)
        if Theme.isDots {
            contents = nil
            [track, grip].forEach { $0.isHidden = true }
            lit.isHidden = false
            lit.contents = nil
            lit.backgroundColor = .white
            lit.position = .zero
            lit.bounds = CGRect(x: 0, y: 0, width: reach, height: bounds.height)
            guard isNew else { return }
            backgroundColor = CGColor(gray: 1, alpha: 0.2)
            let count = Int(bounds.width / Dots.pitch), mask = CALayer()
            mask.anchorPoint = .zero
            mask.contentsScale = 2
            mask.contents = Dots.columns(count) { count < 12 ? $0 + 3 : 1 + $0 * 10 / count }
            mask.bounds = CGRect(x: 0, y: 0, width: CGFloat(count) * Dots.pitch, height: 30)
            self.mask = mask
            return
        }
        backgroundColor = nil
        mask = nil
        lit.backgroundColor = nil
        let thickness: CGFloat = kind == .slider ? 3 : 2, blur = Self.blur
        if isNew { contents = segments.flatMap { Self.row($0, bounds.size) }; contentsScale = 2 }
        track.isHidden = segments != nil
        track.position = CGPoint(x: 0, y: 0.5)
        track.bounds = CGRect(x: 0, y: 0, width: bounds.width, height: thickness)
        track.cornerRadius = thickness / 2
        lit.isHidden = segments != nil || reach < thickness
        lit.contents = Self.line(color, thickness)
        // Only the middle stretches.
        lit.contentsCenter = CGRect(x: 0.5 - 0.02, y: 0, width: 0.04, height: 1)
        lit.position = CGPoint(x: -blur, y: 0.5 - blur)
        lit.bounds = CGRect(x: 0, y: 0, width: reach + 2 * blur, height: thickness + 2 * blur)
        grip.isHidden = kind != .slider
        grip.bounds = CGRect(x: 0, y: 0, width: 4, height: 15)
        grip.cornerRadius = 2
        grip.position = CGPoint(x: min(max(0, reach - 2), bounds.width - 4), y: 0)
    }

    nonisolated(unsafe) private static var known: [String: CGImage] = [:]

    /// A short glowing line with room around it.
    private static func line(_ color: CGColor, _ thickness: CGFloat) -> CGImage? {
        let key = "\(color.components ?? []) \(thickness)"
        if let image = known[key] { return image }
        // Colours of covers come and go.
        if known.count > 40 { known = [:] }
        let size = CGSize(width: 12 + 2 * blur, height: thickness + 2 * blur)
        let image = Dots.picture(size) { stroke($0, CGRect(x: blur, y: blur, width: 12, height: thickness), color) }
        known[key] = image
        return image
    }

    private static func row(_ colors: [CGColor], _ size: CGSize) -> CGImage? {
        let cell = size.width / CGFloat(max(1, colors.count))
        return Dots.picture(size) { c in
            for (i, color) in colors.enumerated() { stroke(c, CGRect(x: CGFloat(i) * cell, y: 0.5, width: cell - 2.5, height: 2), color) }
        }
    }

    public static func stroke(_ c: CGContext, _ line: CGRect, _ color: CGColor, glows: Bool = true) {
        c.saveGState()
        // Shadows ignore the scale of the context.
        if glows { c.setShadow(offset: .zero, blur: 9, color: color.copy(alpha: color.alpha * 0.8)) }
        c.setFillColor(color)
        let radius = min(line.width, line.height) / 2
        c.addPath(CGPath(roundedRect: line, cornerWidth: radius, cornerHeight: radius, transform: nil))
        c.fillPath()
        c.restoreGState()
    }
}
