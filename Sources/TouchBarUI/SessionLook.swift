import AppKit
import Shared

/// Shape, colour and order of a session state, the same everywhere.
struct SessionLook {
    let symbol: String
    let color: NSColor
    let rank: Int
    let name: String
    /// The same for several chats.
    let plural: String

    init(_ activity: ClaudeActivity) {
        switch activity {
        case .waitingForUser: self.init("exclamationmark.triangle.fill", .systemOrange, 0, "wartet auf dich", "warten auf dich")
        case .failed: self.init("xmark.octagon.fill", .systemRed, 1, "Fehler", "Fehler")
        case .thinking, .usingTool: self.init("ellipsis.circle.fill", .white, 2, "arbeitet", "arbeiten")
        case .finished: self.init("checkmark.circle.fill", .systemGreen, 3, "fertig", "fertig")
        case .sleeping: self.init("moon.circle.fill", .systemGray, 4, "ruht", "ruhen")
        }
    }

    private init(_ symbol: String, _ color: NSColor, _ rank: Int, _ name: String, _ plural: String) {
        self.symbol = symbol; self.color = color; self.rank = rank; self.name = name; self.plural = plural
    }

    @MainActor func bitmap(size: CGFloat, color: NSColor? = nil) -> CGImage? {
        symbolBitmap(symbol, size: size, weight: .bold, colors: [.black, color ?? self.color])
    }

    static func key(_ chip: ClaudeSessionChip) -> String { chip.session.projectID ?? chip.session.project }

    /// One chip per project, in the state of its most urgent chat, with the project's key as its id.
    static func projects(_ chips: [ClaudeSessionChip]) -> [ClaudeSessionChip] {
        Dictionary(grouping: chips, by: key).map { key, chats in
            let chats = sorted(chats), first = chats[0].session, look = SessionLook(first.activity)
            guard chats.count > 1 else {
                var only = chats[0]
                only.session.id = key
                only.number = nil
                return only
            }
            let same = chats.filter { SessionLook($0.session.activity).rank == look.rank }.count
            var session = first
            session.id = key
            session.title = same == chats.count ? "\(chats.count) Chats \(look.plural)"
                : "\(chats.count) Chats, \(same) \(same == 1 ? look.name : look.plural)"
            return ClaudeSessionChip(session: session, colorIndex: chats[0].colorIndex)
        }.sorted { SessionLook($0.session.activity).rank != SessionLook($1.session.activity).rank
            ? SessionLook($0.session.activity).rank < SessionLook($1.session.activity).rank
            : $0.session.lastChange > $1.session.lastChange }
    }

    /// Those that need the user first; within a state the newest first.
    static func sorted(_ chips: [ClaudeSessionChip]) -> [ClaudeSessionChip] {
        chips.sorted {
            let a = SessionLook($0.session.activity).rank, b = SessionLook($1.session.activity).rank
            return a != b ? a < b : $0.session.lastChange > $1.session.lastChange
        }
    }
}

extension ClaudeSessionChip {
    /// True when the bar would show the same: a time stamp or another tool changes nothing on it.
    func looksLike(_ other: ClaudeSessionChip) -> Bool {
        var a = self, b = other
        guard SessionLook(a.session.activity).rank == SessionLook(b.session.activity).rank else { return false }
        a.session.activity = b.session.activity
        a.session.lastChange = b.session.lastChange
        return a == b
    }
}
