import AppKit

/// One running Claude session. Metadata only, never conversation text. Kept in memory only.
public struct ClaudeSessionInfo: Equatable, Sendable, Identifiable {
    public var id: String
    public var activity: ClaudeActivity
    public var lastChange: Date
    /// Name of the Claude project; for a chat without one the name of its folder.
    public var project: String
    /// Title of the chat, nil until it has one.
    public var title: String?
    /// The desktop app's own id ("local_…"). Without it a tap cannot open the chat.
    public var hostSessionID: String?
    /// Ids on claude.ai of the project ("chan_…") and of the chat in it ("session_…").
    public var projectID: String?
    public var remoteSessionID: String?
    public var canOpen: Bool { hostSessionID != nil || (projectID != nil && remoteSessionID != nil) }
    public init(id: String, activity: ClaudeActivity, lastChange: Date,
                project: String = "", title: String? = nil, hostSessionID: String? = nil,
                projectID: String? = nil, remoteSessionID: String? = nil) {
        self.id = id; self.activity = activity; self.lastChange = lastChange
        self.project = project; self.title = title; self.hostSessionID = hostSessionID
        self.projectID = projectID; self.remoteSessionID = remoteSessionID
    }
}

/// Every project keeps one colour, in the figure and on the chips.
public enum ProjectColor {
    /// Well apart on black; no red, amber or grey, which stand for states.
    public static let palette: [NSColor] = [
        NSColor(srgbRed: 0.36, green: 0.68, blue: 1.00, alpha: 1),
        NSColor(srgbRed: 0.42, green: 0.85, blue: 0.47, alpha: 1),
        NSColor(srgbRed: 0.76, green: 0.55, blue: 1.00, alpha: 1),
        NSColor(srgbRed: 0.24, green: 0.84, blue: 0.80, alpha: 1),
        NSColor(srgbRed: 1.00, green: 0.56, blue: 0.78, alpha: 1),
        NSColor(srgbRed: 0.80, green: 0.88, blue: 0.36, alpha: 1),
    ]
    /// Index into `palette`; the caller hands out free colours first and remembers them.
    public static func color(_ index: Int) -> NSColor { palette[abs(index) % palette.count] }
}

/// What the figure announces when a session changes.
public struct ClaudeNotice: Equatable, Sendable {
    public var project: String
    public var colorIndex: Int
    public var activity: ClaudeActivity
    /// Stays until replaced or cleared; otherwise the figure drops it after a few seconds.
    public var staysVisible: Bool
    public init(project: String, colorIndex: Int, activity: ClaudeActivity, staysVisible: Bool) {
        self.project = project; self.colorIndex = colorIndex
        self.activity = activity; self.staysVisible = staysVisible
    }
}

/// A session as the bar shows it.
public struct ClaudeSessionChip: Equatable, Sendable, Identifiable {
    public var session: ClaudeSessionInfo
    public var colorIndex: Int
    /// Tells chats of one project apart while they have no title; nil when there is only one.
    public var number: Int?
    public var id: String { session.id }
    public init(session: ClaudeSessionInfo, colorIndex: Int, number: Int? = nil) {
        self.session = session; self.colorIndex = colorIndex; self.number = number
    }
}

/// Optional second feed of the status monitor, for one dot per session.
@MainActor public protocol ClaudeSessionsProviding: AnyObject {
    var onSessions: (([ClaudeSessionInfo]) -> Void)? { get set }
}

public struct ClaudeAction: Equatable, Sendable, Identifiable {
    public var id: String
    public var title: String
    public var symbolName: String?
    public init(id: String, title: String, symbolName: String?) {
        self.id = id; self.title = title; self.symbolName = symbolName
    }
}

/// Actions for the bar shown while the Claude app is in front.
/// `perform` runs only as the direct result of the user's own tap, never automatically.
@MainActor public protocol ClaudeActionsProviding: AnyObject {
    /// Fires when the set of usable actions changes; empty when the Claude app is not in front.
    var onActions: (([ClaudeAction]) -> Void)? { get set }
    func start()
    func stop()
    func perform(_ actionID: String)
}
