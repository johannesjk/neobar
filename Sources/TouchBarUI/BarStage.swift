import AppKit
import QuartzCore

/// Holds our bar in the app region while it may not cover everything, see CoverStage. macOS narrows that region
/// to nothing at times. The bar keeps its last size then instead of folding up.
final class BarStage: NSView {
    let bar: HomeBarView
    private var width: CGFloat = 900

    init(_ bar: HomeBarView) {
        self.bar = bar
        super.init(frame: NSRect(x: 0, y: 0, width: 900, height: 30))
        fillWidth(self)
        take()
    }

    @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }

    override var intrinsicContentSize: NSSize { NSSize(width: NSView.noIntrinsicMetric, height: 30) }

    func take() {
        bar.translatesAutoresizingMaskIntoConstraints = true
        bar.autoresizingMask = []
        addSubview(bar)
        place()
    }

    override func layout() {
        super.layout()
        place()
    }

    private func place() {
        if bounds.width >= HomeBarView.leastWidth { width = bounds.width }
        guard bar.superview === self else { return }
        let frame = NSRect(x: 0, y: 0, width: width, height: 30)
        if bar.frame != frame { bar.frame = frame }
    }
}

/// The whole Touch Bar: our bar and the figure. In the app region alone, every click on Control Center, Spotlight or
/// a menu bar item would take the bar away for a moment, because macOS gives that region to whoever has the keyboard.
/// A bar over the whole width simply stays.
final class CoverStage: NSView {
    let claude = TouchTile(content: NSView(), label: "Claude")
    private weak var bar: HomeBarView?
    private let still = CALayer()
    private static let figureWidth: CGFloat = 71

    init() {
        super.init(frame: NSRect(x: 0, y: 0, width: 1004, height: 30))
        wantsLayer = true
        fillWidth(self)
        addSubview(claude)
        still.contentsScale = 2
        still.contentsGravity = .left
        still.isHidden = true
        layer?.addSublayer(still)
    }

    @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }

    override var intrinsicContentSize: NSSize { NSSize(width: NSView.noIntrinsicMetric, height: 30) }

    func take(_ bar: HomeBarView) {
        still.isHidden = true
        still.contents = nil
        self.bar = bar
        addSubview(bar)
        needsLayout = true
    }

    /// The bar and the figure are about to go back to their own places: until this stage is off the
    /// display, a picture stands in for them.
    func freeze() {
        guard let layer, bounds.width >= 1,
              let c = CGContext(data: nil, width: Int(bounds.width * 2), height: Int(bounds.height * 2), bitsPerComponent: 8,
                                bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return }
        c.scaleBy(x: 2, y: 2)
        (layer.presentation() ?? layer).render(in: c)
        withoutAnimation {
            still.frame = bounds
            still.contents = c.makeImage()
            still.isHidden = false
        }
    }

    override func layout() {
        super.layout()
        // The slot of the figure in the Control Strip.
        claude.frame = NSRect(x: bounds.width - Self.figureWidth, y: 0, width: Self.figureWidth, height: 30)
        guard let bar, bar.superview === self else { return }
        // macOS may lay it out once before it has its size.
        let width = bounds.width - Self.figureWidth - 8
        let frame = NSRect(x: 0, y: 0, width: width >= HomeBarView.leastWidth ? width : bar.frame.width, height: 30)
        if bar.frame != frame { bar.frame = frame }
    }
}
