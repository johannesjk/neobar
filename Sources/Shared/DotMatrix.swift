import Foundation
import QuartzCore

/// A field of small round lamps, nine rows in the middle of the bar. Whatever is shown stands on the lowest and
/// ends at the highest, so the middle row is the middle of every sign. Everything in the dots theme is made of them:
/// signs and digits from the maps below, and whatever moves lies behind a mask that lets only the lamps through.
public enum Dots {
    public static let pitch: CGFloat = 3
    public static let rows = 9
    /// Where the rows begin and what they take of the bar.
    public static let foot: CGFloat = 1.5, height = CGFloat(rows) * pitch
    private static let radius: CGFloat = 0.42   // of the pitch

    // MARK: Signs

    public static func map(_ name: String) -> [String]? { signs[name] }

    /// Draws lamps with the middle of the map at `middle`.
    public static func draw(_ c: CGContext, _ map: [String], middle: CGPoint, color: CGColor, pitch: CGFloat = pitch) {
        let rows = CGFloat(map.count), columns = CGFloat(map.first?.count ?? 0)
        c.setFillColor(color)
        for (r, row) in map.enumerated() {
            for (i, lamp) in row.utf8.enumerated() where lamp == 0x23 {
                self.lamp(c, middle.x + (CGFloat(i) - (columns - 1) / 2) * pitch, middle.y + ((rows - 1) / 2 - CGFloat(r)) * pitch, pitch)
            }
        }
        c.fillPath()
    }

    public static func lamp(_ c: CGContext, _ x: CGFloat, _ y: CGFloat, _ pitch: CGFloat = pitch) {
        let r = pitch * radius
        c.addEllipse(in: CGRect(x: x - r, y: y - r, width: 2 * r, height: 2 * r))
    }

    /// A sign as a picture, 2x.
    public static func image(_ map: [String], color: CGColor, pitch: CGFloat = pitch) -> CGImage? {
        let size = CGSize(width: CGFloat(map.first?.count ?? 0) * pitch, height: CGFloat(map.count) * pitch)
        return picture(size) { draw($0, map, middle: CGPoint(x: size.width / 2, y: size.height / 2), color: color, pitch: pitch) }
    }

    public static func picture(_ size: CGSize, _ draw: (CGContext) -> Void) -> CGImage? {
        guard size.width >= 0.5, size.height >= 0.5,
              let c = CGContext(data: nil, width: Int(size.width * 2), height: Int(size.height * 2), bitsPerComponent: 8, bytesPerRow: 0,
                                space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        c.scaleBy(x: 2, y: 2)
        draw(c)
        return c.makeImage()
    }

    /// The up and down of a song. Repeats after 40 columns; always odd.
    public static func song(_ column: Int) -> Int {
        1 + 2 * Int(4.4 * abs(sin(Double(column) * .pi / 4) * cos(Double(column) * .pi / 20)))
    }

    // MARK: Digits

    /// All characters side by side as one map. Unknown ones are left out.
    public static func digits(_ text: String, small: Bool = false) -> [String] {
        let glyphs = small ? smallGlyphs : self.glyphs, height = small ? 7 : self.rows
        var rows = Array(repeating: "", count: height)
        for sign in text {
            guard let glyph = glyphs[sign] else { continue }
            for r in 0..<height { rows[r] += (rows[r].isEmpty ? "" : ".") + glyph[r] }
        }
        return rows
    }

    // MARK: Masks

    /// Lets only the lamps of the field through. Wide enough for the whole bar, one picture for all.
    /// `foot` is where the rows begin in the layer it is for.
    public static func mask(foot: CGFloat = foot) -> CALayer {
        let layer = CALayer()
        layer.anchorPoint = .zero
        layer.contentsScale = 2
        layer.bounds = CGRect(x: 0, y: 0, width: 1020, height: 30)
        layer.contents = field
        layer.position.y = foot - self.foot
        return layer
    }

    private static let field = columns(340) { _ in rows }

    /// Columns of lamps upwards from the row that everything stands on.
    public static func columns(_ count: Int, _ height: (Int) -> Int) -> CGImage? {
        picture(CGSize(width: CGFloat(max(1, count)) * pitch, height: 30)) { c in
            c.setFillColor(.white)
            for i in 0..<count { for r in 0..<min(rows, max(0, height(i))) { lamp(c, (CGFloat(i) + 0.5) * pitch, foot + (CGFloat(r) + 0.5) * pitch) } }
            c.fillPath()
        }
    }

    /// Columns of lamps around the middle row, each an odd number high.
    public static func waves(_ count: Int, _ height: (Int) -> Int) -> CGImage? {
        picture(CGSize(width: CGFloat(max(1, count)) * pitch, height: 30)) { c in
            c.setFillColor(.white)
            for i in 0..<count { let half = height(i) / 2; if height(i) > 0 { for r in -half...half { lamp(c, (CGFloat(i) + 0.5) * pitch, 15 + CGFloat(r) * pitch) } } }
            c.fillPath()
        }
    }

    /// One pixel per lamp; shown without smoothing behind the mask it is a halftone.
    public static func coarse(_ image: CGImage, _ size: CGSize) -> CGImage? {
        let width = Int((size.width / pitch).rounded(.up)), height = Int(size.height / pitch)
        guard width > 0, height > 0,
              let c = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        c.interpolationQuality = .high
        let scale = max(CGFloat(width) / CGFloat(image.width), CGFloat(height) / CGFloat(image.height))
        let drawn = CGSize(width: CGFloat(image.width) * scale, height: CGFloat(image.height) * scale)
        c.draw(image, in: CGRect(x: (CGFloat(width) - drawn.width) / 2, y: (CGFloat(height) - drawn.height) / 2, width: drawn.width, height: drawn.height))
        return c.makeImage()
    }

    // MARK: Maps
    // All signs and digits are nine rows high with thin strokes, so that they share the edges and the middle.

    private static let glyphs: [Character: [String]] = [
        "0": [".###.", "#...#", "#...#", "#...#", "#...#", "#...#", "#...#", "#...#", ".###."],
        "1": [".#.", "##.", ".#.", ".#.", ".#.", ".#.", ".#.", ".#.", "###"],
        "2": [".###.", "#...#", "....#", "....#", "...#.", "..#..", ".#...", "#....", "#####"],
        "3": [".###.", "#...#", "....#", "....#", "..##.", "....#", "....#", "#...#", ".###."],
        "4": ["...#.", "..##.", "..##.", ".#.#.", ".#.#.", "#..#.", "#####", "...#.", "...#."],
        "5": ["#####", "#....", "#....", "####.", "....#", "....#", "....#", "#...#", ".###."],
        "6": [".###.", "#...#", "#....", "#....", "####.", "#...#", "#...#", "#...#", ".###."],
        "7": ["#####", "....#", "....#", "...#.", "...#.", "..#..", "..#..", ".#...", ".#..."],
        "8": [".###.", "#...#", "#...#", "#...#", ".###.", "#...#", "#...#", "#...#", ".###."],
        "9": [".###.", "#...#", "#...#", "#...#", ".####", "....#", "....#", "#...#", ".###."],
        ":": [".", ".", "#", ".", ".", ".", "#", ".", "."],
        "–": ["...", "...", "...", "...", "###", "...", "...", "...", "..."],
    ]

    /// For the finer lamps of the usage beside the figure, seven rows.
    private static let smallGlyphs: [Character: [String]] = [
        "0": [".###.", "#...#", "#...#", "#...#", "#...#", "#...#", ".###."],
        "1": [".#.", "##.", ".#.", ".#.", ".#.", ".#.", "###"],
        "2": [".###.", "#...#", "....#", "..##.", ".#...", "#....", "#####"],
        "3": [".###.", "#...#", "....#", "..##.", "....#", "#...#", ".###."],
        "4": ["...#.", "..##.", ".#.#.", "#..#.", "#####", "...#.", "...#."],
        "5": ["#####", "#....", "####.", "....#", "....#", "#...#", ".###."],
        "6": [".###.", "#....", "####.", "#...#", "#...#", "#...#", ".###."],
        "7": ["#####", "....#", "...#.", "..#..", "..#..", ".#...", ".#..."],
        "8": [".###.", "#...#", "#...#", ".###.", "#...#", "#...#", ".###."],
        "9": [".###.", "#...#", "#...#", ".####", "....#", "....#", ".###."],
        "–": ["...", "...", "...", "###", "...", "...", "..."],
    ]

    private static let signs: [String: [String]] = [
        "exclamationmark.triangle.fill": ["##", "##", "##", "##", "##", "##", "..", "##", "##"],
        "checkmark.circle.fill": ["........#", ".......#.", ".......#.", "......#..", "......#..", "#....#...", ".#...#...", "..#.#....", "...#....."],
        "xmark.octagon.fill": ["#.......#", ".#.....#.", "..#...#..", "...#.#...", "....#....", "...#.#...", "..#...#..", ".#.....#.", "#.......#"],
        "ellipsis.circle.fill": ["##.##.##", "##.##.##"],
        "cloud": ["...###....", ".#######..", "#########.", "##########", ".########."],
        "cloud.big": ["...###....", "..#####...", ".########.", "##########", "##########", "##########", ".########."],
        "sun": ["....#....", ".#.....#.", "...###...", "..#####..", "#.#####.#", "..#####..", "...###...", ".#.....#.", "....#...."],
        "sun.low": ["....#....", ".........", "...###...", "..#####..", "#.#####.#", "..#####..", "...###...", ".........", "....#...."],
        "lamp": ["#"],
        "line": ["#########"],
        "moon.small": [".##..", "##...", "##...", "##..#", ".###."],
        "sun.small": ["..#..", "#...#", ".###.", ".###.", ".###."],
        "drop": ["..#", ".#.", "#.."],
        "bolt.small": ["..#.", ".##.", "####", ".##.", ".#.."],
        "bolt.fill": ["...#.", "..##.", ".##..", "#####", "..##.", ".##..", ".#..."],
        "earbuds.case.fill": [".######.", "########", "........", "###..###", "########", ".######."],
        "speaker.off": ["....#....", "...##....", "..###....", "#####.#.#", "#####..#.", "#####.#.#", "..###....", "...##....", "....#...."],
        "speaker.low": ["....#....", "...##....", "..###....", "#####.#..", "#####.#..", "#####.#..", "..###....", "...##....", "....#...."],
        "speaker.high": ["....#....", "...##....", "..###...#", "#####.#.#", "#####.#.#", "#####.#.#", "..###...#", "...##....", "....#...."],
        "camera": ["...#####...", "###########", "####...####", "###.....###", "###..#..###", "###.....###", "####...####", "###########", "###########"],
        "camera.shut": ["...#####...", "###########", "###########", "###########", "###.....###", "###########", "###########", "###########", "###########"],
        "chevron.left": ["....#", "...#.", "..#..", ".#...", "#....", ".#...", "..#..", "...#.", "....#"],
        "play": ["#....", "##...", "###..", "####.", "#####", "####.", "###..", "##...", "#...."],
        "pause": ["##...##", "##...##", "##...##", "##...##", "##...##", "##...##", "##...##", "##...##", "##...##"],
        "forward.fill": ["#....#....", "##...##...", "###..###..", "####.####.", "##########", "####.####.", "###..###..", "##...##...", "#....#...."],
        "backward.fill": ["....#....#", "...##...##", "..###..###", ".####.####", "##########", ".####.####", "..###..###", "...##...##", "....#....#"],
        "gobackward.10": ["....#..#..##.", "...#..##.#..#", "..#....#.#..#", ".#.....#.#..#", "#......#.#..#", ".#.....#.#..#", "..#....#.#..#", "...#...#.#..#", "....#..#..##."],
        "goforward.10": [".#..##..#....", "##.#..#..#...", ".#.#..#...#..", ".#.#..#....#.", ".#.#..#.....#", ".#.#..#....#.", ".#.#..#...#..", ".#.#..#..#...", ".#..##..#...."],
        "captions.bubble": [".#########.", "#.........#", "#.###.###.#", "#.........#", "#.#####.#.#", "#.........#", ".#########.", "..##.......", "..#........"],
        "slider.vertical.3": [".#...#...#.", ".#...#...#.", ".#..###..#.", "###..#...#.", ".#...#...#.", ".#...#...#.", ".#...#..###", ".#...#...#.", ".#...#...#."],
        "battery.25percent": ["#########..", "#.......#..", "#.##....#..", "#.##....###", "#.##....###", "#.##....###", "#.##....#..", "#.......#..", "#########.."],
        "cloud.sun.fill": ["....#.....", ".#.....#..", "...###....", "..#####...", "...###....", ".#######..", "#########.", "##########", ".########."],
        "music.note": ["..#######", "..#.....#", "..#.....#", "..#.....#", "..#.....#", "..#.....#", "###...###", "###...###", ".#.....#."],
        "sparkle": ["....#....", ".#..#..#.", "..#.#.#..", "...###...", "#########", "...###...", "..#.#.#..", ".#..#..#.", "....#...."],
        "claude": ["....#....", ".#..#..#.", "..#.#.#..", "...###...", "#########", "...###...", "..#.#.#..", ".#..#..#.", "....#...."],
        "slash.circle": ["..#####..", ".#.....#.", "#.....#.#", "#....#..#", "#...#...#", "#..#....#", "#.#.....#", ".#.....#.", "..#####.."],
        "circle.lefthalf.filled": ["..#####..", ".####..#.", "#####...#", "#####...#", "#####...#", "#####...#", "#####...#", ".####..#.", "..#####.."],
        "person.wave.2.fill": [".###......", ".###......", ".###.....#", ".......#.#", ".###...#.#", "#####..#.#", "#####....#", "#####.....", "#####....."],
        "waveform.slash": ["#..........", ".#...#.....", "..#..#.#...", "#..#.#.#.#.", "#.#.#..#.#.", "#.#..#.#.#.", "..#.#.#....", "....#..#...", "........#.."],
        "bud": ["..#####..", ".#######.", "#########", "#########", "#########", "#########", ".########", "..#######", ".....###."],
        "calendar": [".#.....#.", "#########", "#########", "#.......#", "#.#.#.#.#", "#.......#", "#.#.#...#", "#.......#", "#########"],
        "moon": ["...####..", "..##.....", ".##......", "##.......", "##.......", "##......#", ".##....##", "..######.", "...####.."],
        "moon.circle.fill": ["...####..", "..##.....", ".##......", "##.......", "##.......", "##......#", ".##....##", "..######.", "...####.."],
    ]
}
