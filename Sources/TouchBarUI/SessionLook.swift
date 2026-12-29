import AppKit
import Shared

/// Shape, colour and order of a session state, the same everywhere.
struct SessionLook {
    let symbol: String
    let color: NSColor
    let rank: Int
    let name: String

    init(_ activity: ClaudeActivity) {
        switch activity {
        case .waitingForUser: self.init("exclamationmark.triangle.fill", .systemOrange, 0, "wartet auf dich")
        case .failed: self.init("xmark.octagon.fill", .systemRed, 1, "Fehler")
        case .thinking, .usingTool: self.init("ellipsis.circle.fill", .white, 2, "arbeitet")
        case .finished: self.init("checkmark.circle.fill", .systemGreen, 3, "fertig")
        case .sleeping: self.init("moon.circle.fill", .systemGray, 4, "ruht")
        }
    }

    private init(_ symbol: String, _ color: NSColor, _ rank: Int, _ name: String) {
        self.symbol = symbol; self.color = color; self.rank = rank; self.name = name
    }

    func bitmap(size: CGFloat, color: NSColor? = nil) -> CGImage? {
        symbolBitmap(symbol, size: size, weight: .bold, colors: [.black, color ?? self.color])
    }

    /// Those that need the user first; within a state the newest first.
    static func sorted(_ chips: [ClaudeSessionChip]) -> [ClaudeSessionChip] {
        chips.sorted {
            let a = SessionLook($0.session.activity).rank, b = SessionLook($1.session.activity).rank
            return a != b ? a < b : $0.session.lastChange > $1.session.lastChange
        }
    }
}
