import AppKit

public enum ClaudeActivity: String, Sendable, CaseIterable {
    case sleeping        // no session active
    case thinking        // working, no tool running
    case usingTool       // running a command, editing, searching
    case waitingForUser  // needs an answer or a permission
    case finished        // turn just ended; falls back to sleeping
    case failed
}

/// One usage limit, e.g. the 5-hour window or the week.
public struct ClaudeLimit: Equatable, Sendable {
    public var name: String
    public var usedPercent: Double   // 0...100
    public var resetsAt: Date?
    public init(name: String, usedPercent: Double, resetsAt: Date?) {
        self.name = name; self.usedPercent = usedPercent; self.resetsAt = resetsAt
    }
}

public struct ClaudeUsage: Equatable, Sendable {
    public var limits: [ClaudeLimit]
    /// When the numbers were true; the UI dims stale values instead of guessing.
    public var measuredAt: Date
    public init(limits: [ClaudeLimit], measuredAt: Date) {
        self.limits = limits; self.measuredAt = measuredAt
    }
}

@MainActor public protocol ClaudeStatusProviding: AnyObject {
    var onActivity: ((ClaudeActivity) -> Void)? { get set }
    /// nil when no trustworthy number is available. Never an estimate.
    var onUsage: ((ClaudeUsage?) -> Void)? { get set }
    func start()
    func stop()
}

/// The character plus usage display. Static unless an activity change triggers a short animation.
@MainActor public protocol ClaudeCompanionRendering: AnyObject {
    var view: NSView { get }
    func setActivity(_ activity: ClaudeActivity)
    func setUsage(_ usage: ClaudeUsage?)
}
