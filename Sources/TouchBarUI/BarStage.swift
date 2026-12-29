import AppKit
import QuartzCore

/// Holds our bar inside a Touch Bar item. While Control Center, Spotlight or another system surface has the
/// keyboard, macOS narrows the app region to nothing. The bar keeps its last size then instead of folding up.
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

/// Stands in for the whole Touch Bar during that time: our bar and the figure, in the places they always have.
final class CoverStage: NSView {
    let claude = TouchTile(content: NSView(), label: "Claude")
    private weak var bar: HomeBarView?
    private let still = CALayer()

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
        claude.frame = NSRect(x: bounds.width - 71, y: 0, width: 71, height: 30)
        if let bar, bar.superview === self { bar.setFrameOrigin(.zero) }
    }
}
