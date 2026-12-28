import AppKit
import AudioToolbox
import CoreAudio
import IOKit.hidsystem

/// Actions behind the layout bar. Nothing here can raise a permission prompt.
@MainActor enum SystemControls {
    /// NX_KEYTYPE_* values from IOKit/hidsystem/ev_keymap.h.
    enum MediaKey: Int {
        case volumeUp = 0, volumeDown = 1, brightnessUp = 2, brightnessDown = 3
        case mute = 7, playPause = 16, next = 17, previous = 18
    }

    /// Posting key events needs Accessibility. This only looks; it never asks.
    static var canPostKeys: Bool { CGPreflightPostEventAccess() }

    static func press(_ key: MediaKey) {
        guard canPostKeys else {
            pressWithoutPermission(key)
            return
        }
        for state in [0xA, 0xB] { // key down, key up
            NSEvent.otherEvent(
                with: .systemDefined, location: .zero,
                modifierFlags: NSEvent.ModifierFlags(rawValue: UInt(state << 8)),
                timestamp: 0, windowNumber: 0, context: nil,
                subtype: Int16(NX_SUBTYPE_AUX_CONTROL_BUTTONS),
                data1: (key.rawValue << 16) | (state << 8), data2: -1
            )?.cgEvent?.post(tap: .cghidEventTap)
        }
    }

    /// Opens Apple's screenshot toolbar.
    static func screenshot() {
        let url = URL(fileURLWithPath: "/System/Applications/Utilities/Screenshot.app")
        NSWorkspace.shared.openApplication(at: url, configuration: .init())
    }

    // MARK: Volume without Accessibility (public CoreAudio, no on-screen display)

    private static func pressWithoutPermission(_ key: MediaKey) {
        switch key {
        case .volumeUp: changeVolume(by: 1.0 / 16)
        case .volumeDown: changeVolume(by: -1.0 / 16)
        case .mute: toggleMute()
        default: break
        }
    }

    private static func outputAddress(_ selector: AudioObjectPropertySelector) -> AudioObjectPropertyAddress {
        AudioObjectPropertyAddress(mSelector: selector, mScope: kAudioDevicePropertyScopeOutput,
                                   mElement: kAudioObjectPropertyElementMain)
    }

    private static func outputDevice() -> AudioObjectID? {
        var addr = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyDefaultOutputDevice,
                                              mScope: kAudioObjectPropertyScopeGlobal,
                                              mElement: kAudioObjectPropertyElementMain)
        var device = AudioObjectID(kAudioObjectUnknown)
        var size = UInt32(MemoryLayout<AudioObjectID>.size)
        let status = AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &addr, 0, nil, &size, &device)
        return status == noErr && device != kAudioObjectUnknown ? device : nil
    }

    private static func changeVolume(by delta: Float32) {
        guard let device = outputDevice() else { return }
        var addr = outputAddress(kAudioHardwareServiceDeviceProperty_VirtualMainVolume)
        var volume: Float32 = 0
        var size = UInt32(MemoryLayout<Float32>.size)
        guard AudioObjectGetPropertyData(device, &addr, 0, nil, &size, &volume) == noErr else { return }
        volume = min(1, max(0, volume + delta))
        AudioObjectSetPropertyData(device, &addr, 0, nil, size, &volume)
    }

    private static func toggleMute() {
        guard let device = outputDevice() else { return }
        var addr = outputAddress(kAudioDevicePropertyMute)
        var muted: UInt32 = 0
        var size = UInt32(MemoryLayout<UInt32>.size)
        guard AudioObjectGetPropertyData(device, &addr, 0, nil, &size, &muted) == noErr else { return }
        muted = muted == 0 ? 1 : 0
        AudioObjectSetPropertyData(device, &addr, 0, nil, size, &muted)
    }
}
