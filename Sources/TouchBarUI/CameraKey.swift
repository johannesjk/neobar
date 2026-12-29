import AppKit
import QuartzCore

/// Our screenshot key: a little camera with a face, at the right end of the slot.
/// A still picture; only a tap makes it blink once.
final class CameraFace: NSView {
    static let width: CGFloat = 15

    private let flash = CALayer()
    private let picture = CALayer()

    init() {
        super.init(frame: NSRect(x: 0, y: 0, width: Self.width, height: 30))
        wantsLayer = true
        picture.contentsScale = 2
        picture.contents = Self.draw(open: true)
        flash.backgroundColor = .white
        flash.opacity = 0
        flash.roundCorners(6)
        layer?.addSublayer(picture)
        layer?.addSublayer(flash)
    }

    @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }

    override func layout() {
        super.layout()
        withoutAnimation {
            // At the right edge, also when the touch area is wider.
            picture.frame = CGRect(x: bounds.width - Self.width, y: 0, width: Self.width, height: bounds.height)
            flash.frame = picture.frame
        }
    }

    func snap() {
        guard window != nil, !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else { return }
        let light = CABasicAnimation(keyPath: "opacity")
        light.fromValue = 0.95
        light.toValue = 0
        light.duration = 0.35
        light.timingFunction = CAMediaTimingFunction(name: .easeOut)
        flash.add(light, forKey: "flash")
        let wink = CAKeyframeAnimation(keyPath: "contents")
        wink.values = [Self.draw(open: false), Self.draw(open: true)].compactMap { $0 }
        wink.keyTimes = [0, 0.7, 1]
        wink.calculationMode = .discrete
        wink.duration = 0.45
        picture.add(wink, forKey: "wink")
    }

    static func draw(open: Bool) -> CGImage? {
        let space = CGColorSpace(name: CGColorSpace.sRGB)!
        guard let c = CGContext(data: nil, width: Int(width * 2), height: 60, bitsPerComponent: 8, bytesPerRow: 0,
                                space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        c.scaleBy(x: 2, y: 2)
        c.setLineCap(.round)
        func rgb(_ r: CGFloat, _ g: CGFloat, _ b: CGFloat) -> CGColor { CGColor(srgbRed: r, green: g, blue: b, alpha: 1) }

        // Shutter button on top, then the body.
        c.setFillColor(rgb(1, 0.82, 0.35))
        c.addPath(CGPath(roundedRect: CGRect(x: 5, y: 24, width: 6, height: 5), cornerWidth: 2, cornerHeight: 2, transform: nil))
        c.fillPath()
        c.saveGState()
        c.addPath(CGPath(roundedRect: CGRect(x: 1, y: 2, width: 14, height: 24), cornerWidth: 5, cornerHeight: 5, transform: nil))
        c.clip()
        let colors = [rgb(0.16, 0.72, 0.74), rgb(0.42, 0.90, 0.68)] as CFArray
        c.drawLinearGradient(CGGradient(colorsSpace: space, colors: colors, locations: [0, 1])!,
                             start: CGPoint(x: 8, y: 2), end: CGPoint(x: 8, y: 26), options: [])
        c.restoreGState()

        // The lens is its one big eye.
        let ink = rgb(0.07, 0.17, 0.22), eye = CGPoint(x: 8, y: 16)
        func disc(_ r: CGFloat, _ at: CGPoint, _ color: CGColor) {
            c.setFillColor(color)
            c.fillEllipse(in: CGRect(x: at.x - r, y: at.y - r, width: 2 * r, height: 2 * r))
        }
        c.setStrokeColor(ink)
        if open {
            disc(5.3, eye, rgb(1, 1, 1))
            disc(3.8, eye, ink)
            disc(1.3, CGPoint(x: eye.x + 1.4, y: eye.y + 1.4), rgb(1, 1, 1))
        } else {
            c.setLineWidth(1.8)
            c.move(to: CGPoint(x: eye.x - 4, y: eye.y + 0.5))
            c.addQuadCurve(to: CGPoint(x: eye.x + 4, y: eye.y + 0.5), control: CGPoint(x: eye.x, y: eye.y - 3))
            c.strokePath()
        }
        c.setLineWidth(1.5)
        c.move(to: CGPoint(x: 5.7, y: 7.2))
        c.addQuadCurve(to: CGPoint(x: 10.3, y: 7.2), control: CGPoint(x: 8, y: 4.4))
        c.strokePath()
        return c.makeImage()
    }
}
