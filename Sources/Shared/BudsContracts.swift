import Foundation

/// What the menu bar app NeoBuds tells about a pair of Pixel Buds. NeoBar never talks to the buds itself.
public struct BudsState: Equatable, Sendable {
    public enum Mode: String, CaseIterable, Sendable { case off, transparency, adaptive, cancelling }
    public struct Battery: Equatable, Sendable {
        /// Percent.
        public var level: Int
        public var isCharging: Bool
        public init(level: Int, isCharging: Bool = false) {
            self.level = min(100, max(0, level))
            self.isCharging = isCharging
        }
    }
    /// nil while no bud is in an ear; the mode cannot be changed then.
    public var mode: Mode?
    /// nil means unknown.
    public var left: Battery?, right: Battery?, box: Battery?
    public var isLeftInCase: Bool, isRightInCase: Bool

    public init(mode: Mode?, left: Battery?, right: Battery?, box: Battery? = nil, isLeftInCase: Bool = false, isRightInCase: Bool = false) {
        self.mode = mode
        self.left = left; self.right = right; self.box = box
        self.isLeftInCase = isLeftInCase; self.isRightInCase = isRightInCase
    }

    /// The emptier bud says how long the music lasts.
    public var least: Battery? { [left, right].compactMap { $0 }.min { $0.level < $1.level } }
}
