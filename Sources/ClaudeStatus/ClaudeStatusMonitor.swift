import AppKit
import Shared

/// Feeds the Touch Bar with Claude's activity and the real usage limits.
///
/// Activity: Claude Code's session registry (`~/.claude/sessions/<pid>.json`), refined
/// for busy sessions by the record types at the end of their transcript.
/// Usage: numbers Claude Code itself reported, stored by the optional mod in
/// `Tools/claude-hooks` or by the user's status line script.
/// Everything is event-driven; an idle monitor holds one FSEvents stream and
/// one process-exit source per session.
@MainActor public final class ClaudeStatusMonitor: ClaudeStatusProviding, ClaudeSessionsProviding {
    public var onActivity: ((ClaudeActivity) -> Void)?
    public var onUsage: ((ClaudeUsage?) -> Void)?
    public var onSessions: (([ClaudeSessionInfo]) -> Void)?

    private let configDirectory: URL
    private var engine: StatusEngine?
    private var displayObservers: [NSObjectProtocol] = []

    public convenience init() {
        self.init(configDirectory: FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent(".claude", isDirectory: true))
    }

    /// Lets a test run against a folder of its own.
    public init(configDirectory: URL) {
        self.configDirectory = configDirectory
    }

    /// Reports the current state once, then every change.
    public func start() {
        guard engine == nil else { return }
        let engine = StatusEngine(root: configDirectory)
        self.engine = engine
        observeDisplay(for: engine)
        engine.start { [weak self, weak engine] change in
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    // Drops what was still in flight when stop() ran.
                    guard let self, let engine, self.engine === engine else { return }
                    switch change {
                    case .activity(let value): self.onActivity?(value)
                    case .sessions(let value): self.onSessions?(value)
                    case .usage(let value): self.onUsage?(value)
                    }
                }
            }
        }
    }

    /// Nobody sees the Touch Bar while the display sleeps: no events then, one catch-up on wake.
    private func observeDisplay(for engine: StatusEngine) {
        let center = NSWorkspace.shared.notificationCenter
        displayObservers = [
            center.addObserver(forName: NSWorkspace.screensDidSleepNotification, object: nil, queue: nil) {
                [weak engine] _ in engine?.pause()
            },
            center.addObserver(forName: NSWorkspace.screensDidWakeNotification, object: nil, queue: nil) {
                [weak engine] _ in engine?.resume()
            },
        ]
    }

    public func stop() {
        displayObservers.forEach(NSWorkspace.shared.notificationCenter.removeObserver)
        displayObservers = []
        engine?.stop()
        engine = nil
    }
}
