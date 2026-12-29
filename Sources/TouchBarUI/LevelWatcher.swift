import AppKit
import CoreAudio

/// Tells when headphones or displays come and go, since the keys then stand for other levels.
/// macOS reports both; nothing is polled.
@MainActor final class LevelWatcher: NSObject {
    private let changed: () -> Void
    private var listener: AudioObjectPropertyListenerBlock?
    private var settling: Timer?
    private static let settleTime: TimeInterval = 0.4

    init(changed: @escaping () -> Void) { self.changed = changed }

    func start() {
        guard listener == nil else { return }
        let block: AudioObjectPropertyListenerBlock = { [weak self] _, _ in
            MainActor.assumeIsolated { self?.soon() }
        }
        var address = Self.address
        AudioObjectAddPropertyListenerBlock(AudioObjectID(kAudioObjectSystemObject), &address, .main, block)
        listener = block
        NotificationCenter.default.addObserver(self, selector: #selector(soon),
                                               name: NSApplication.didChangeScreenParametersNotification, object: nil)
    }

    func stop() {
        guard let listener else { return }
        var address = Self.address
        AudioObjectRemovePropertyListenerBlock(AudioObjectID(kAudioObjectSystemObject), &address, .main, listener)
        self.listener = nil
        NotificationCenter.default.removeObserver(self)
        settling?.invalidate()
        settling = nil
    }

    /// One plug makes several reports, and the new device answers only a moment later.
    @objc private func soon() {
        settling?.invalidate()
        let timer = Timer(timeInterval: Self.settleTime, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated { self?.changed() }
        }
        timer.tolerance = 0.1
        RunLoop.main.add(timer, forMode: .common)
        settling = timer
    }

    private static var address: AudioObjectPropertyAddress {
        AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyDefaultOutputDevice,
                                   mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
    }
}
