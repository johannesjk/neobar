import AppKit

/// How the pictures on the bar look. Places, touches and movements are the same in every theme.
public enum Theme: String, CaseIterable, Sendable {
    case playful   // little characters on bright keys
    case plain     // white symbols on graphite, colour only where it says something
    case dots      // lamps on black, see `Dots`
    case line      // words on black, and one glowing line below that carries every value, see `Foot`
    case light     // white on black, and coloured light that rises from the foot of the bar, see `Foot`
    case glass     // drops of coloured glass over a dark run of the same colours, see `Glass`
    case clear     // drops of clear glass on black, coloured only along their edges

    /// Read while drawing, on the main thread. After a change the views have to be told, see `themeChanged`.
    nonisolated(unsafe) public static var current = Theme.playful
    /// No characters: symbols and Claude's mark.
    public static var isPlain: Bool { current != .playful }
    /// Every element stands on a ground of its own. Without them everything is on black.
    public static var hasTiles: Bool { current == .playful || current == .plain }
    public static var isDots: Bool { current == .dots }
    public static var isLine: Bool { current == .line }
    public static var isLight: Bool { current == .light }
    public static var isGlass: Bool { current == .glass || current == .clear }
    public static var isClear: Bool { current == .clear }
    /// Strong colours that light or glass can carry.
    public static var isVivid: Bool { isLight || isGlass }
    /// Elements are as wide as what they say; the song's line or the limits take the rest.
    public static var isCompact: Bool { isDots || isGlass }
    /// Something at the foot of each element, with the rest a little higher.
    public static var hasFoot: Bool { isLine || isLight }

    public var title: String {
        switch self {
        case .playful: "Verspielt"
        case .plain: "Schlicht"
        case .dots: "Punkte"
        case .line: "Linie"
        case .light: "Licht"
        case .glass: "Farbiges Glas"
        case .clear: "Klares Glas"
        }
    }
}

/// The mark on the Claude key of the plain theme. Claude's logo belongs to Anthropic and is not part of NeoBar:
/// it is read from the Claude app on this Mac. Without that app a neutral symbol takes its place.
@MainActor public enum ClaudeMark {
    public static let clay = CGColor(srgbRed: 0.85, green: 0.47, blue: 0.34, alpha: 1)

    /// Pictures of NeoBar for others are drawn without Claude's logo.
    public static var isNeutral = false

    /// Only the shape counts, it is coloured when drawn. Loaded once, when first needed.
    private static let shape = load(fromApp: true)
    private static let neutral = load(fromApp: false)

    /// Fills a square of `size` around the origin of `c`.
    public static func draw(_ c: CGContext, size: CGFloat, color: CGColor) {
        guard let shape = isNeutral ? neutral : shape else { return }
        let scale = size / max(shape.box.width, shape.box.height)
        c.saveGState()
        c.beginTransparencyLayer(auxiliaryInfo: nil)
        c.interpolationQuality = .high
        // The middle of what is drawn, not of the file, is what it turns around.
        c.draw(shape.image, in: CGRect(x: -shape.box.midX * scale, y: -shape.box.midY * scale,
                                       width: CGFloat(shape.image.width) * scale, height: CGFloat(shape.image.height) * scale))
        c.setBlendMode(.sourceIn)
        c.setFillColor(color)
        c.fill(CGRect(x: -size, y: -size, width: 2 * size, height: 2 * size))
        c.endTransparencyLayer()
        c.restoreGState()
    }

    private static func load(fromApp: Bool) -> (image: CGImage, box: CGRect)? {
        var found: [NSImage?] = []
        if fromApp, let app = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.anthropic.claudefordesktop"), let bundle = Bundle(url: app) {
            // The one for the menu bar has stronger rays, made for small sizes.
            found = [NSImage(contentsOf: app.appending(path: "Contents/Resources/TrayIconTemplate@3x.png")),
                     bundle.image(forResource: "ClaudeSpark")]
        }
        found.append(NSImage(systemSymbolName: "sparkle", accessibilityDescription: nil))
        for image in found { if let image, let shape = trace(image) { return shape } }
        return nil
    }

    /// Draws the image large and finds the part that is not empty.
    private static func trace(_ image: NSImage) -> (image: CGImage, box: CGRect)? {
        let side = 160
        guard image.size.width > 0, image.size.height > 0,
              let c = CGContext(data: nil, width: side, height: side, bitsPerComponent: 8, bytesPerRow: side * 4,
                                space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        let scale = CGFloat(side) / max(image.size.width, image.size.height)
        let size = CGSize(width: image.size.width * scale, height: image.size.height * scale)
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(cgContext: c, flipped: false)
        image.draw(in: CGRect(x: (CGFloat(side) - size.width) / 2, y: (CGFloat(side) - size.height) / 2, width: size.width, height: size.height))
        NSGraphicsContext.restoreGraphicsState()
        guard let data = c.data?.assumingMemoryBound(to: UInt8.self), let result = c.makeImage() else { return nil }
        var left = side, right = -1, top = side, bottom = -1, full = 0
        for y in 0..<side { for x in 0..<side where data[(y * side + x) * 4 + 3] > 40 {
            left = min(left, x); right = max(right, x); top = min(top, y); bottom = max(bottom, y); full += 1
        } }
        // Nothing, or a filled square instead of a shape, is of no use.
        guard right > left, bottom > top, full < (right - left + 1) * (bottom - top + 1) * 9 / 10 else { return nil }
        return (result, CGRect(x: left, y: side - 1 - bottom, width: right - left + 1, height: bottom - top + 1))
    }
}
