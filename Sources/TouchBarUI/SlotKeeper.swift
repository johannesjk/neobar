import AppKit
import notify

/// Keeps our button in the Control Strip's single slot for app items.
///
/// Apple's now-playing item takes that slot when playback starts, and macOS does not tell the app
/// that lost it. The item can only appear around a playback change or an app switch, so the slot is
/// claimed again shortly after each of those. Claiming a slot we still hold does nothing.
@MainActor final class SlotKeeper {
    private let claim: () -> Void
    private var tokens: [Int32] = []
    private var pending: [DispatchWorkItem] = []

    private static let playbackChanges = [
        "kMRMediaRemoteNowPlayingExternalTouchBarInvocationNotification",
        "com.apple.MediaRemote.nowPlayingApplicationIsPlayingDidChange",
    ]
    /// Seconds after an event. Apple's item appears with a varying delay.
    /// Until the next claim the figure is gone, so they follow each other closely.
    private static let delays = [0.03, 0.15, 0.3, 0.5, 0.75, 1, 1.3, 1.7, 2.5]

    init(claim: @escaping () -> Void) { self.claim = claim }

    func start() {
        guard tokens.isEmpty else { return }
        for name in Self.playbackChanges {
            var token: Int32 = 0
            let status = notify_register_dispatch(name, &token, .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.claimSoon() }
            }
            if status == NOTIFY_STATUS_OK { tokens.append(token) }
        }
        NSWorkspace.shared.notificationCenter.addObserver(
            self, selector: #selector(claimSoon),
            name: NSWorkspace.didActivateApplicationNotification, object: nil)
    }

    func stop() {
        tokens.forEach { notify_cancel($0) }
        tokens = []
        pending.forEach { $0.cancel() }
        pending = []
        NSWorkspace.shared.notificationCenter.removeObserver(self)
    }

    @objc func claimSoon() {
        pending.forEach { $0.cancel() }
        pending = Self.delays.map { delay in
            let work = DispatchWorkItem { [weak self] in
                MainActor.assumeIsolated { self?.claim() }
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work)
            return work
        }
    }
}
