import AppKit

/// Small thumbnail plus one colour, worked out once per track. The original image is not kept.
struct ArtworkStyle {
    /// 30 points at the Touch Bar's 2x scale.
    private static let pixels = 60

    let thumbnail: CGImage?
    /// Dark enough for white text.
    let color: NSColor
    /// The cover as the card's ground; nil for an app icon.
    let ground: CGImage?
    /// An app icon has margins and must not be cropped.
    let isIcon: Bool

    private init(thumbnail: CGImage?, color: NSColor, isIcon: Bool) {
        self.thumbnail = thumbnail
        ground = isIcon ? nil : thumbnail.flatMap { CoverGround.draw($0, color: color.cgColor) }
        self.color = color
        self.isIcon = isIcon
    }

    init(image: NSImage, isIcon: Bool = false) {
        let small = Self.downscale(image)
        self.init(thumbnail: small, color: small.flatMap(Self.mainColor) ?? NSColor(white: 0.25, alpha: 1), isIcon: isIcon)
    }

    /// No artwork, which is normal for Spotify: the player's icon on a tile in its own colour.
    /// Without an icon the views show a note symbol on grey.
    init(playerBundleID: String) {
        if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: playerBundleID) {
            self.init(image: NSWorkspace.shared.icon(forFile: url.path), isIcon: true)
        } else {
            self.init(thumbnail: nil, color: NSColor(white: 0.25, alpha: 1), isIcon: true)
        }
    }

    private static func context(_ side: Int) -> CGContext? {
        CGContext(data: nil, width: side, height: side, bitsPerComponent: 8, bytesPerRow: side * 4,
                  space: CGColorSpace(name: CGColorSpace.sRGB)!,
                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
    }

    private static func downscale(_ image: NSImage) -> CGImage? {
        guard image.size.width > 0, image.size.height > 0, let ctx = context(pixels) else { return nil }
        ctx.interpolationQuality = .high
        let scale = CGFloat(pixels) / min(image.size.width, image.size.height)
        let size = NSSize(width: image.size.width * scale, height: image.size.height * scale)
        let rect = NSRect(x: (CGFloat(pixels) - size.width) / 2, y: (CGFloat(pixels) - size.height) / 2,
                          width: size.width, height: size.height)
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(cgContext: ctx, flipped: false)
        image.draw(in: rect)
        NSGraphicsContext.restoreGraphicsState()
        return ctx.makeImage()
    }

    /// Average weighted towards vivid pixels, so a small accent beats a grey background.
    private static func mainColor(_ image: CGImage) -> NSColor? {
        let side = 12
        guard let ctx = context(side) else { return nil }
        ctx.draw(image, in: CGRect(x: 0, y: 0, width: side, height: side))
        guard let data = ctx.data?.assumingMemoryBound(to: UInt8.self) else { return nil }
        var r = 0.0, g = 0.0, b = 0.0, total = 0.0
        for i in 0..<(side * side) {
            let c = (0..<3).map { Double(data[i * 4 + $0]) / 255 }
            // Transparent pixels (icon margins) do not count.
            let weight = (0.02 + (c.max()! - c.min()!)) * Double(data[i * 4 + 3]) / 255
            r += c[0] * weight; g += c[1] * weight; b += c[2] * weight
            total += weight
        }
        guard total > 0 else { return nil }
        let mean = NSColor(srgbRed: r / total, green: g / total, blue: b / total, alpha: 1)
        return NSColor(hue: mean.hueComponent, saturation: min(mean.saturationComponent, 0.75),
                       brightness: min(max(mean.brightnessComponent, 0.28), 0.45), alpha: 1)
    }
}
