import AppKit

/// One running Claude session. Metadata only, never conversation text.
public struct ClaudeSessionInfo: Equatable, Sendable, Identifiable {
    public var id: String
    public var activity: ClaudeActivity
    public var lastChange: Date
    public init(id: String, activity: ClaudeActivity, lastChange: Date) {
        self.id = id; self.activity = activity; self.lastChange = lastChange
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
