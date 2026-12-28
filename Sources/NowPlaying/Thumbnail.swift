import CoreGraphics
import Foundation
import ImageIO

enum Thumbnail {
    /// Covers can be several megabytes; the Touch Bar is 60 pixels high.
    static func make(from data: Data) -> CGImage? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
        return CGImageSourceCreateThumbnailAtIndex(source, 0, [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceThumbnailMaxPixelSize: 120,
        ] as CFDictionary)
    }
}
