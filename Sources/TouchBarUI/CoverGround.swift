import CoreImage

/// The album cover as the ground of the music card: mirrored side by side, softly blurred, and dark enough
/// for white words. Drawn once per song, afterwards it is an ordinary picture.
enum CoverGround {
    /// As wide as the open card can get, in points.
    static let size = CGSize(width: 620, height: 30)
    /// One copy of the cover. The strip shows a band out of its middle, so narrower copies show more of it.
    private static let tile: CGFloat = 150
    private static let blur = 1.6
    /// Luminance. White words then keep a contrast of about 5 to 1.
    private static let lightest: CGFloat = 0.15

    /// `color` tints it a little, so that a black cover still looks like a card.
    static func draw(_ cover: CGImage, color: CGColor) -> CGImage? {
        let scale: CGFloat = 2, width = Int(size.width * scale), height = Int(size.height * scale)
        guard let c = context(width, height) else { return nil }
        c.interpolationQuality = .high
        let side = tile * scale, y = (CGFloat(height) - side) / 2
        for i in 0...Int(CGFloat(width) / side) {
            c.saveGState()
            c.translateBy(x: CGFloat(i) * side, y: y)
            // Every other copy is mirrored, so there is no seam.
            if i % 2 == 1 { c.translateBy(x: side, y: 0); c.scaleBy(x: -1, y: 1) }
            c.draw(cover, in: CGRect(x: 0, y: 0, width: side, height: side))
            c.restoreGState()
        }
        guard let sharp = c.makeImage() else { return nil }
        let image = CIImage(cgImage: sharp), light = lightness(sharp)
        let factor = min(0.8, lightest / max(light, 0.01))
        let soft = image.clampedToExtent()
            .applyingGaussianBlur(sigma: blur * Double(scale))
            .applyingFilter("CIColorControls", parameters: [kCIInputSaturationKey: 1.25])
            .applyingFilter("CIColorMatrix", parameters: [
                "inputRVector": CIVector(x: factor, y: 0, z: 0, w: 0),
                "inputGVector": CIVector(x: 0, y: factor, z: 0, w: 0),
                "inputBVector": CIVector(x: 0, y: 0, z: factor, w: 0)])
        let context = CIContext(options: [.cacheIntermediates: false, .useSoftwareRenderer: true])
        guard let done = context.createCGImage(soft, from: image.extent) else { return nil }
        let all = CGRect(x: 0, y: 0, width: width, height: height)
        c.draw(done, in: all)
        c.setFillColor(color.copy(alpha: 0.22) ?? color)
        c.fill(all)
        return c.makeImage()
    }

    /// The light parts count, not the average: a word may lie on them.
    private static func lightness(_ image: CGImage) -> CGFloat {
        let width = 48, height = 4
        guard let c = context(width, height) else { return 1 }
        c.interpolationQuality = .medium
        c.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        guard let data = c.data?.assumingMemoryBound(to: UInt8.self) else { return 1 }
        let all = (0..<(width * height)).map { i -> CGFloat in
            func linear(_ k: Int) -> CGFloat { pow(CGFloat(data[i * 4 + k]) / 255, 2.2) }
            return 0.21 * linear(0) + 0.72 * linear(1) + 0.07 * linear(2)
        }.sorted()
        return all[all.count * 9 / 10]
    }

    private static func context(_ width: Int, _ height: Int) -> CGContext? {
        CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
                  space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
    }
}
