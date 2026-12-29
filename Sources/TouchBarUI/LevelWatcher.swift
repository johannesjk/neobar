import AppKit
import AudioToolbox
import CoreAudio

/// Tells when headphones or displays come and go, since the keys then stand for other levels, and when
/// a level moves, be it by headphones, Apple's keys or the light sensor. macOS reports all of it; nothing is polled.
@MainActor final class LevelWatcher: NSObject {
    private let changed: () -> Void
    private let moved: (SystemLevel) -> Void
    private var listener: AudioObjectPropertyListenerBlock?
    private var settling: Timer?
    private static let settleTime: TimeInterval = 0.4

    /// The output and the display whose levels are being listened to.
    private var device: AudioObjectID?, display: CGDirectDisplayID?
    private var volumeListener: AudioObjectPropertyListenerBlock?
    /// Reports from any thread, several in one go.
    private nonisolated static let reports = DispatchSource.makeUserDataOrSource(queue: .main)
    private nonisolated static let brightnessMoved: CFNotificationCallback = { _, _, _, _, _ in reports.or(data: 1) }
    private static var isReporting = false

    init(changed: @escaping () -> Void, moved: @escaping (SystemLevel) -> Void) {
        self.changed = changed
        self.moved = moved
    }

    func start() {
        guard listener == nil else { return }
        let block: AudioObjectPropertyListenerBlock = { [weak self] _, _ in
            MainActor.assumeIsolated { self?.soon() }
        }
        var address = Self.address
        AudioObjectAddPropertyListenerBlock(AudioObjectID(kAudioObjectSystemObject), &address, .main, block)
        listener = block
        Self.reports.setEventHandler { [weak self] in
            MainActor.assumeIsolated {
                let which = Self.reports.data
                if which & 1 != 0 { self?.moved(.brightness) }
                if which & 2 != 0 { self?.moved(.volume) }
            }
        }
        if !Self.isReporting {
            Self.isReporting = true
            Self.reports.activate()
        }
        listenToLevels()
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
        hear(device: nil)
        hear(display: nil)
    }

    private func listenToLevels() {
        hear(device: SystemLevel.device)
        hear(display: SystemLevel.display)
    }

    private func hear(device new: AudioObjectID?) {
        guard new != device else { return }
        let kinds = [kAudioHardwareServiceDeviceProperty_VirtualMainVolume, kAudioDevicePropertyMute]
        if let device, let volumeListener {
            for kind in kinds {
                var address = SystemLevel.address(kind)
                AudioObjectRemovePropertyListenerBlock(device, &address, .main, volumeListener)
            }
        }
        device = new
        volumeListener = nil
        guard let new else { return }
        let block: AudioObjectPropertyListenerBlock = { _, _ in Self.reports.or(data: 2) }
        for kind in kinds {
            var address = SystemLevel.address(kind)
            AudioObjectAddPropertyListenerBlock(new, &address, .main, block)
        }
        volumeListener = block
    }

    private func hear(display new: CGDirectDisplayID?) {
        guard new != display else { return }
        let me = UnsafeRawPointer(Unmanaged.passUnretained(self).toOpaque())
        if let display { SystemLevel.unlisten(to: display, observer: me) }
        display = new
        guard let new else { return }
        SystemLevel.listen(to: new, observer: me, report: Self.brightnessMoved)
    }

    /// One plug makes several reports, and the new device answers only a moment later.
    @objc private func soon() {
        settling?.invalidate()
        let timer = Timer(timeInterval: Self.settleTime, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.listenToLevels()
                self?.changed()
            }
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
