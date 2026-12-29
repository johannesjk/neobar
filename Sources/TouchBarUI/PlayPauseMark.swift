import AppKit
import QuartzCore
import Shared

/// Play and pause as one shape: the triangle parts in the middle and becomes the two bars, and back.
/// May be turned round at any time.
final class PlayPauseMark: NSView, Themed {
    private(set) var showsPause = false
    private let shape = CAShapeLayer(), lamps = SymbolLayer(nil)
    private static let size: CGFloat = 16

    init() {
        super.init(frame: NSRect(x: 0, y: 0, width: Self.size, height: Self.size))
        wantsLayer = true
        shape.fillColor = .white
        shape.strokeColor = .white
        // The stroke rounds the corners.
        shape.lineWidth = 2
        shape.lineJoin = .round
        shape.contentsScale = 2
        shape.path = Self.path(pause: false)
        layer?.addSublayer(shape)
        layer?.addSublayer(lamps)
        themeChanged()
    }

    @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }

    override func layout() {
        super.layout()
        withoutAnimation {
            shape.frame = bounds
            lamps.frame = bounds.insetBy(dx: -4, dy: -4)
        }
    }

    func themeChanged() {
        withoutAnimation {
            shape.isHidden = Theme.isDots
            lamps.contents = Theme.isDots ? Dots.image(Dots.map(showsPause ? "pause" : "play")!, color: .white) : nil
        }
    }

    func show(pause: Bool, animated: Bool) {
        guard pause != showsPause else { return }
        showsPause = pause
        themeChanged()
        if animated, Theme.isDots { Motion.squeeze(lamps, to: 0.7) }
        let old = shape.presentation()?.path ?? shape.path
        withoutAnimation { shape.path = Self.path(pause: pause) }
        guard animated, let old else {
            shape.removeAllAnimations()
            return
        }
        let bend = CABasicAnimation(keyPath: "path")
        bend.fromValue = old
        bend.duration = 0.32
        bend.timingFunction = CAMediaTimingFunction(controlPoints: 0.3, 0, 0.15, 1)
        shape.add(bend, forKey: "bend")
        Motion.squeeze(shape, to: 0.86)
    }

    /// Two pieces of four points each, whatever it shows.
    private static func path(pause: Bool) -> CGPath {
        let pieces: [[CGPoint]] = pause
            ? [[.init(x: 3.4, y: 2), .init(x: 3.4, y: 14), .init(x: 5.4, y: 14), .init(x: 5.4, y: 2)],
               [.init(x: 10.6, y: 2), .init(x: 10.6, y: 14), .init(x: 12.6, y: 14), .init(x: 12.6, y: 2)]]
            : [[.init(x: 3.6, y: 2), .init(x: 3.6, y: 14), .init(x: 8.8, y: 11), .init(x: 8.8, y: 5)],
               [.init(x: 8.8, y: 5), .init(x: 8.8, y: 11), .init(x: 14, y: 8), .init(x: 14, y: 8)]]
        let path = CGMutablePath()
        for piece in pieces {
            path.addLines(between: piece)
            path.closeSubpath()
        }
        return path
    }
}
