import AppKit
import QuartzCore
import Shared

/// Movements that may be interrupted at any time: each one is added on top of those still running,
/// so a change of direction keeps its momentum. All of them end by themselves.
@MainActor enum Motion {
    enum Pace {
        case spring(stiffness: CGFloat, damping: CGFloat)
        case ease(TimeInterval)
    }

    static var isReduced: Bool { NSWorkspace.shared.accessibilityDisplayShouldReduceMotion }

    /// Gives `path` its new value at once and lets the picture follow.
    static func glide(_ layer: CALayer, _ path: String, to new: CGFloat, _ pace: Pace, delay: TimeInterval = 0) {
        let old = (layer.value(forKeyPath: path) as? NSNumber).map { CGFloat($0.doubleValue) } ?? new
        withoutAnimation { layer.setValue(new, forKeyPath: path) }
        follow(layer, path, by: old - new, pace, delay: delay)
    }

    /// AppKit writes a view's alpha into its layer whenever it likes, so the view must know it.
    static func fade(_ view: NSView, to new: CGFloat, _ duration: TimeInterval, delay: TimeInterval = 0) {
        let old = view.alphaValue
        withoutAnimation { view.alphaValue = new }
        view.layer.map { follow($0, "opacity", by: old - new, .ease(duration), delay: delay) }
    }

    /// The view already has its new frame; its picture comes from `old`.
    static func slide(_ view: NSView, from old: NSRect, _ pace: Pace) {
        guard let layer = view.layer else { return }
        let new = view.frame, anchor = layer.anchorPoint.x
        follow(layer, "position.x", by: old.minX - new.minX + anchor * (old.width - new.width), pace)
        follow(layer, "bounds.size.width", by: old.width - new.width, pace)
        if !Theme.isDots { (view as? Footed)?.foot?.come(by: old.width - new.width, pace) }
    }

    /// Starts `offset` away from where the layer already is.
    static func follow(_ layer: CALayer, _ path: String, by offset: CGFloat, _ pace: Pace, delay: TimeInterval = 0) {
        guard offset != 0 else { return }
        let move = animation(path, pace)
        move.fromValue = offset
        move.toValue = 0
        add(move, to: layer, delay)
    }

    /// Grows a view's layer from `scale` to its size, around its middle.
    static func grow(_ layer: CALayer, from scale: CGFloat, _ pace: Pace, delay: TimeInterval = 0) {
        let middle = CGPoint(x: layer.bounds.width * (0.5 - layer.anchorPoint.x), y: layer.bounds.height * (0.5 - layer.anchorPoint.y))
        let move = animation("transform", pace)
        move.fromValue = CATransform3DConcat(CATransform3DMakeScale(scale, scale, 1),
                                             CATransform3DMakeTranslation(middle.x * (1 - scale), middle.y * (1 - scale), 0))
        move.toValue = CATransform3DIdentity
        add(move, to: layer, delay)
    }

    /// Away from the resting value and back without a jump.
    static func pulse(_ layer: CALayer, _ path: String, _ values: [CGFloat], times: [NSNumber], duration: TimeInterval) {
        let film = CAKeyframeAnimation(keyPath: path)
        film.values = values
        film.keyTimes = times
        film.calculationMode = .cubic
        film.duration = duration
        layer.add(film, forKey: "pulse." + path)
    }

    /// A small squeeze that springs back.
    static func squeeze(_ layer: CALayer, to scale: CGFloat) {
        pulse(layer, "transform.scale", [1, scale, 1 + (1 - scale) * 0.35, 1], times: [0, 0.25, 0.62, 1], duration: 0.4)
    }

    private static func animation(_ path: String, _ pace: Pace) -> CABasicAnimation {
        switch pace {
        case .ease(let duration):
            let move = CABasicAnimation(keyPath: path)
            move.duration = duration
            move.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
            return move
        case .spring(let stiffness, let damping):
            let move = CASpringAnimation(keyPath: path)
            move.stiffness = stiffness
            move.damping = damping
            move.duration = move.settlingDuration
            return move
        }
    }

    private static func add(_ move: CABasicAnimation, to layer: CALayer, _ delay: TimeInterval) {
        move.isAdditive = true
        if delay > 0 {
            move.beginTime = layer.convertTime(CACurrentMediaTime(), from: nil) + delay
            move.fillMode = .backwards
        }
        layer.add(move, forKey: nil)
        if Theme.isGlass { LiquidStage.stir() }
    }
}
