import AppKit

/// Notices when ControlStrip has been restarted, because our item is then gone.
/// The kernel reports the end of the process, so waiting costs nothing.
@MainActor final class StripWatcher {
    private let findProcess: @MainActor () -> pid_t?
    private let restarted: () -> Void
    private var source: DispatchSourceProcess?
    private var retry: DispatchWorkItem?

    /// Seconds between looks for the new process after the old one ended, then it gives up.
    private static let delays = [0.5, 1, 2, 4, 8]

    init(findProcess: @escaping @MainActor () -> pid_t? = StripWatcher.controlStrip, restarted: @escaping () -> Void) {
        self.findProcess = findProcess
        self.restarted = restarted
    }

    static func controlStrip() -> pid_t? {
        NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.controlstrip")
            .first { !$0.isTerminated }?.processIdentifier
    }

    func start() {
        guard source == nil, let pid = findProcess() else { return }
        watch(pid)
    }

    func stop() {
        source?.cancel()
        source = nil
        retry?.cancel()
        retry = nil
    }

    private func watch(_ pid: pid_t) {
        let source = DispatchSource.makeProcessSource(identifier: pid, eventMask: .exit, queue: .main)
        source.setEventHandler { [weak self] in
            MainActor.assumeIsolated {
                self?.stop()
                self?.lookAgain(attempt: 0, old: pid)
            }
        }
        source.resume()
        self.source = source
    }

    private func lookAgain(attempt: Int, old: pid_t) {
        guard attempt < Self.delays.count else { return }
        let work = DispatchWorkItem { [weak self] in
            MainActor.assumeIsolated {
                guard let self else { return }
                if let pid = self.findProcess(), pid != old {
                    self.watch(pid)
                    self.restarted()
                } else {
                    self.lookAgain(attempt: attempt + 1, old: old)
                }
            }
        }
        retry = work
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.delays[attempt], execute: work)
    }
}
