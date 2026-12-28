import AppKit

/// What the user is typing right now. Never logged, never stored.
public struct TypingContext: Equatable, Sendable {
    /// Letters directly before the caret; empty after a space or punctuation.
    public var partialWord: String
    /// Up to 200 characters before `partialWord`.
    public var textBefore: String
    public var bundleID: String?
    public init(partialWord: String, textBefore: String, bundleID: String?) {
        self.partialWord = partialWord
        self.textBefore = textBefore
        self.bundleID = bundleID
    }
}

/// Synchronous and local; called on a private serial queue. Target: under 20 ms once warm.
public protocol SuggestionProviding: AnyObject {
    /// At most `limit` full words, best first, matching the case the user typed.
    func suggestions(for context: TypingContext, limit: Int) -> [String]
    func warmUp()
}

@MainActor public protocol TextMonitoring: AnyObject {
    /// nil means: hide suggestions (focus lost, password field, unsupported field, typing paused).
    var onContext: ((TypingContext?) -> Void)? { get set }
    var isTrusted: Bool { get }
    /// Shows the system Accessibility prompt. Only called after a user click.
    func requestTrust()
    func start()
    func stop()
    /// Replaces the partial word before the caret with `word` plus a space.
    func accept(_ word: String, replacing context: TypingContext)
}

@MainActor public protocol TouchBarPresenting: AnyObject {
    var onClaude: (() -> Void)? { get set }
    var onPick: ((String) -> Void)? { get set }
    func install()
    /// Removes every item and bar this app added.
    func uninstall()
    /// Empty array hides the suggestion bar and gives the space back to the front app.
    func showSuggestions(_ words: [String])
    func showLayout()
    func hideLayout()
}
