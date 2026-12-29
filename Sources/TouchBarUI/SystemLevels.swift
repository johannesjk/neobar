import AudioToolbox
import CoreAudio
import CoreGraphics
import Foundation

/// The two levels the sliders move. Neither needs a permission.
@MainActor enum SystemLevel: CaseIterable {
    case brightness, volume

    /// For tests: levels that exist only in memory. The real display and speakers are left alone.
    struct Pretend { var levels: [SystemLevel: Double]; var isMuted = false }
    static var pretend: Pretend?

    /// The darkest that still can be read, and what a tap on the key gives a dark display.
    static let leastLight = 0.02, wakeLight = 0.3

    /// nil when there is nothing to control, e.g. the volume of an HDMI display.
    var value: Double? {
        if let pretend = Self.pretend { return pretend.levels[self] }
        return self == .brightness ? Self.brightnessValue : Self.volumeValue
    }

    func set(_ value: Double) {
        let value = Float(min(1, max(0, value)))
        if Self.pretend != nil {
            Self.pretend?.levels[self] = Double(value)
            if self == .volume, value > 0 { Self.pretend?.isMuted = false }
            return
        }
        switch self {
        case .brightness:
            // At 0 the display goes dark, as with Apple's own keys.
            if let display = Self.display, let set = Self.setBrightness { _ = set(display, value) }
        case .volume:
            guard let device = Self.device else { return }
            if value > 0, Self.isMuted { Self.write(UInt32(0), kAudioDevicePropertyMute, device) }
            Self.write(value, kAudioHardwareServiceDeviceProperty_VirtualMainVolume, device)
        }
    }

    static var isMuted: Bool {
        if let pretend { return pretend.isMuted }
        guard let device else { return false }
        return read(UInt32(0), kAudioDevicePropertyMute, device) == 1
    }

    static func toggleMute() {
        if pretend != nil { pretend?.isMuted.toggle(); return }
        guard let device else { return }
        write(UInt32(isMuted ? 0 : 1), kAudioDevicePropertyMute, device)
    }

    // MARK: Brightness, through the private DisplayServices, looked up at runtime

    private typealias Get = @convention(c) (CGDirectDisplayID, UnsafeMutablePointer<Float>) -> Int32
    private typealias Set = @convention(c) (CGDirectDisplayID, Float) -> Int32

    private static let library = dlopen("/System/Library/PrivateFrameworks/DisplayServices.framework/DisplayServices", RTLD_LAZY)
    private static let getBrightness = symbol("DisplayServicesGetBrightness").map { unsafeBitCast($0, to: Get.self) }
    private static let setBrightness = symbol("DisplayServicesSetBrightness").map { unsafeBitCast($0, to: Set.self) }

    private static func symbol(_ name: String) -> UnsafeMutableRawPointer? { library.flatMap { dlsym($0, name) } }

    static var display: CGDirectDisplayID? {
        var ids = [CGDirectDisplayID](repeating: 0, count: 8), count: UInt32 = 0
        guard CGGetOnlineDisplayList(8, &ids, &count) == .success else { return nil }
        return ids.prefix(Int(count)).first { CGDisplayIsBuiltin($0) != 0 }
    }

    private typealias Listen = @convention(c) (CGDirectDisplayID, UnsafeRawPointer?, CFNotificationCallback) -> Int32
    private typealias Unlisten = @convention(c) (CGDirectDisplayID, UnsafeRawPointer?) -> Int32

    /// `report` comes on any thread whenever the brightness changes, whoever changes it.
    static func listen(to display: CGDirectDisplayID, observer: UnsafeRawPointer, report: CFNotificationCallback) {
        guard let start = symbol("DisplayServicesRegisterForBrightnessChangeNotifications") else { return }
        _ = unsafeBitCast(start, to: Listen.self)(display, observer, report)
    }

    static func unlisten(to display: CGDirectDisplayID, observer: UnsafeRawPointer) {
        guard let stop = symbol("DisplayServicesUnregisterForBrightnessChangeNotifications") else { return }
        _ = unsafeBitCast(stop, to: Unlisten.self)(display, observer)
    }

    private static var brightnessValue: Double? {
        var value: Float = 0
        guard let display, setBrightness != nil, let get = getBrightness, get(display, &value) == 0 else { return nil }
        return Double(value)
    }

    // MARK: Volume, public CoreAudio

    private static var volumeValue: Double? {
        guard let device else { return nil }
        return read(Float32(0), kAudioHardwareServiceDeviceProperty_VirtualMainVolume, device).map(Double.init)
    }

    static var device: AudioObjectID? {
        var address = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyDefaultOutputDevice,
                                                 mScope: kAudioObjectPropertyScopeGlobal,
                                                 mElement: kAudioObjectPropertyElementMain)
        var device = AudioObjectID(kAudioObjectUnknown)
        var size = UInt32(MemoryLayout<AudioObjectID>.size)
        let status = AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &address, 0, nil, &size, &device)
        return status == noErr && device != kAudioObjectUnknown ? device : nil
    }

    static func address(_ selector: AudioObjectPropertySelector) -> AudioObjectPropertyAddress {
        AudioObjectPropertyAddress(mSelector: selector, mScope: kAudioDevicePropertyScopeOutput,
                                   mElement: kAudioObjectPropertyElementMain)
    }

    private static func read<T: Numeric & BitwiseCopyable>(_ start: T, _ selector: AudioObjectPropertySelector, _ device: AudioObjectID) -> T? {
        var address = address(selector), value = start, size = UInt32(MemoryLayout<T>.size)
        return AudioObjectGetPropertyData(device, &address, 0, nil, &size, &value) == noErr ? value : nil
    }

    private static func write<T: Numeric & BitwiseCopyable>(_ new: T, _ selector: AudioObjectPropertySelector, _ device: AudioObjectID) {
        var address = address(selector), value = new
        AudioObjectSetPropertyData(device, &address, 0, nil, UInt32(MemoryLayout<T>.size), &value)
    }
}
