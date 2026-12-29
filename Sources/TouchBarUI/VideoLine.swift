import AppKit
import QuartzCore
import Shared

/// How far the video is: a line with a gap at every chapter and, above it, a hill for the parts that are
/// watched most. What has been played is red. Drawn once per video; afterwards only a clip and the handle move.
final class VideoLine: NSView, FingerFollower, Themed {
    /// The finger is at this part of the video, 0...1; nil once it has left or was lost.
    var onHold: ((Double) -> Void)?
    /// `true` when the finger was lifted, `false` when the touch came to nothing.
    var onLeave: ((Bool) -> Void)?

    private(set) var fraction: Double = 0
    private var details = VideoDetails()
    private var duration: Double = 0
    private var drawnSize = NSSize.zero
    private var touchID: (any NSObjectProtocol)?

    private let rest = CALayer(), played = CALayer()
    private let lines = [CAShapeLayer(), CAShapeLayer()]
    private let hills = [CAShapeLayer(), CAShapeLayer()]
    private let grip = CALayer()

    private static let red = CGColor(srgbRed: 1, green: 0.16, blue: 0.22, alpha: 1)
    private static let handle = CGSize(width: 5, height: 24)
    private static var gap: CGFloat { Theme.isDots ? 2 * Dots.pitch : 2 }
    private static var base: CGFloat { Theme.isDots ? Dots.foot : Theme.isLine ? 0.5 : 5 }
    private static var thickness: CGFloat { Theme.isDots ? Dots.pitch : Theme.isLine ? 3 : 5 }

    init() {
        super.init(frame: NSRect(x: 0, y: 0, width: 300, height: 30))
        allowedTouchTypes = .direct
        wantsLayer = true
        rest.anchorPoint = .zero
        played.anchorPoint = .zero
        played.masksToBounds = true
        for (i, holder) in [rest, played].enumerated() {
            lines[i].fillColor = i == 0 ? CGColor(gray: 1, alpha: 0.34) : Self.red
            hills[i].fillColor = i == 0 ? CGColor(gray: 1, alpha: 0.20) : Self.red.copy(alpha: 0.55)
            for shape in [hills[i], lines[i]] {
                shape.anchorPoint = .zero
                shape.contentsScale = 2
                holder.addSublayer(shape)
            }
            layer?.addSublayer(holder)
        }
        grip.backgroundColor = .white
        grip.cornerRadius = Self.handle.width / 2
        grip.bounds = CGRect(origin: .zero, size: Self.handle)
        layer?.addSublayer(grip)
        setAccessibilityElement(true)
        setAccessibilityRole(.slider)
        setAccessibilityLabel("Stelle im Video")
        themeChanged()
    }

    @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }

    func show(_ new: VideoDetails, duration length: Double) {
        guard new != details || length != duration else { return }
        let grows = details.heat.isEmpty && !new.heat.isEmpty
        details = new
        duration = length
        draw()
        if grows { rise() }
    }

    /// Half points are the finest the bar can show.
    func show(_ new: Double) {
        fraction = min(1, max(0, new))
        place()
    }

    /// The hill grows out of the line.
    func rise() {
        guard window != nil, !Motion.isReduced, !details.heat.isEmpty else { return }
        for hill in hills { Motion.follow(hill, "transform.scale.y", by: -1, .spring(stiffness: 130, damping: 13), delay: 0.12) }
    }

    func themeChanged() {
        withoutAnimation {
            rest.mask = Theme.isDots ? Dots.mask() : nil
            played.mask = Theme.isDots ? Dots.mask() : nil
        }
        drawnSize = .zero
        needsLayout = true
    }

    override func layout() {
        super.layout()
        if bounds.size != drawnSize { draw() }
        place()
    }

    private var half: CGFloat { Self.handle.width / 2 }
    private func x(_ fraction: Double) -> CGFloat { half + CGFloat(fraction) * max(0, bounds.width - 2 * half) }

    private func place() {
        let fine = Theme.isDots ? Dots.pitch : 0.5, x = (self.x(fraction) / fine).rounded() * fine
        withoutAnimation {
            rest.frame = bounds
            played.bounds = CGRect(x: 0, y: 0, width: x, height: bounds.height)
            grip.position = CGPoint(x: x, y: bounds.midY)
        }
    }

    private func draw() {
        drawnSize = bounds.size
        guard bounds.width > 2 * half else { return }
        let line = CGMutablePath(), hill = CGMutablePath()
        let hasHeat = !details.heat.isEmpty
        let y = hasHeat ? Self.base : Theme.isDots ? Dots.foot + 4 * Dots.pitch : Theme.isLine ? Self.base : ((bounds.height - Self.thickness) / 2).rounded()
        var starts = duration > 0 ? details.chapters.map { min(1, $0.start / duration) } : []
        if starts.first != 0 { starts.insert(0, at: 0) }
        for (i, start) in starts.enumerated() {
            func x(_ part: Double) -> CGFloat { Theme.isDots ? (self.x(part) / Dots.pitch).rounded() * Dots.pitch : self.x(part) }
            let left = x(start) + (i == 0 ? 0 : Self.gap / 2)
            let right = i + 1 < starts.count ? x(starts[i + 1]) - Self.gap / 2 : x(1)
            // Chapters of a few seconds are too small to show.
            guard right - left >= 1 else { continue }
            let radius = Theme.isDots ? 0 : min(Self.thickness, right - left) / 2
            line.addRoundedRect(in: CGRect(x: left, y: y, width: right - left, height: Self.thickness), cornerWidth: radius, cornerHeight: radius)
        }
        if hasHeat, Theme.isDots {
            // Whole lamps, column by column.
            let columns = Int(bounds.width / Dots.pitch)
            for i in 0..<columns {
                let value = details.heat[min(details.heat.count - 1, details.heat.count * i / max(1, columns))]
                hill.addRect(CGRect(x: CGFloat(i) * Dots.pitch, y: 0, width: Dots.pitch, height: (value * Double(Dots.rows - 1)).rounded() * Dots.pitch))
            }
            withoutAnimation { hills.forEach { $0.position = CGPoint(x: 0, y: Dots.foot + Dots.pitch) } }
        } else if hasHeat {
            let bottom = y + Self.thickness + (Theme.isDots ? 0 : 1.5), height = bounds.height - bottom - 1
            let points = details.heat.enumerated().map { i, value in
                CGPoint(x: x(Double(i) / Double(details.heat.count - 1)), y: 1 + CGFloat(value) * (height - 1))
            }
            // The path starts at 0, so that it can grow from there.
            hill.move(to: CGPoint(x: points[0].x, y: 0))
            hill.addLine(to: points[0])
            for (a, b) in zip(points, points.dropFirst()) {
                let middle = (a.x + b.x) / 2
                hill.addCurve(to: b, control1: CGPoint(x: middle, y: a.y), control2: CGPoint(x: middle, y: b.y))
            }
            hill.addLine(to: CGPoint(x: points.last!.x, y: 0))
            hill.closeSubpath()
            withoutAnimation { hills.forEach { $0.position = CGPoint(x: 0, y: bottom) } }
        }
        withoutAnimation {
            lines.forEach { $0.path = line }
            hills.forEach { $0.path = hill }
        }
    }

    // MARK: The finger

    override func hitTest(_ point: NSPoint) -> NSView? { super.hitTest(point) == nil ? nil : self }

    override func viewWillMove(toWindow newWindow: NSWindow?) {
        super.viewWillMove(toWindow: newWindow)
        letGo(lifted: false)
    }

    override func touchesBegan(with event: NSEvent) {
        if event.hasLost(touchID, in: self) { letGo(lifted: false) }
        guard touchID == nil, let touch = event.touches(matching: .began, in: self).first else { return }
        touchID = touch.identity
        for (path, size) in [("transform.scale.y", 1.2), ("transform.scale.x", 1.6)] {
            Motion.glide(grip, path, to: size, .spring(stiffness: 420, damping: 22))
        }
        hold(touch)
    }

    override func touchesMoved(with event: NSEvent) {
        guard let touch = event.touches(matching: .moved, in: self).first(where: { $0.identity.isEqual(touchID) }) else { return }
        hold(touch)
    }

    override func touchesEnded(with event: NSEvent) {
        guard event.touches(matching: .ended, in: self).contains(where: { $0.identity.isEqual(touchID) }) else { return }
        letGo(lifted: true)
    }

    override func touchesCancelled(with event: NSEvent) { letGo(lifted: false) }
    func dropTouch() { letGo(lifted: false) }

    private func hold(_ touch: NSTouch) {
        let way = max(1, bounds.width - 2 * half)
        show(Double((touch.location(in: self).x - half) / way))
        onHold?(fraction)
    }

    private func letGo(lifted: Bool) {
        guard touchID != nil else { return }
        touchID = nil
        for path in ["transform.scale.y", "transform.scale.x"] {
            Motion.glide(grip, path, to: 1, .spring(stiffness: 420, damping: 22))
        }
        onLeave?(lifted)
    }
}
