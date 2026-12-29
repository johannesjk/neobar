import Foundation
import IOKit.ps
import Shared

/// Tells when the battery runs low. macOS reports changes itself, so nothing is polled.
@MainActor final class BatteryMonitor {
    var onLow: ((LowBattery?) -> Void)?
    private var source: CFRunLoopSource?
    private var sent: LowBattery?
    private static let low = 20

    func start() {
        guard source == nil else { return }
        let me = Unmanaged.passUnretained(self).toOpaque()
        source = IOPSNotificationCreateRunLoopSource({ me in
            guard let me else { return }
            let monitor = Unmanaged<BatteryMonitor>.fromOpaque(me).takeUnretainedValue()
            MainActor.assumeIsolated { monitor.read() }
        }, me)?.takeRetainedValue()
        if let source { CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes) }
        read()
    }

    func stop() {
        if let source { CFRunLoopRemoveSource(CFRunLoopGetMain(), source, .commonModes) }
        source = nil
    }

    private func read() {
        guard let info = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
              let list = IOPSCopyPowerSourcesList(info)?.takeRetainedValue() as? [CFTypeRef] else { return }
        var new: LowBattery?
        for item in list {
            guard let facts = IOPSGetPowerSourceDescription(info, item)?.takeUnretainedValue() as? [String: Any],
                  facts[kIOPSTypeKey] as? String == kIOPSInternalBatteryType,
                  facts[kIOPSPowerSourceStateKey] as? String == kIOPSBatteryPowerValue,
                  let now = facts[kIOPSCurrentCapacityKey] as? Int, let full = facts[kIOPSMaxCapacityKey] as? Int, full > 0 else { continue }
            let percent = now * 100 / full, minutes = facts[kIOPSTimeToEmptyKey] as? Int ?? -1
            if percent <= Self.low { new = LowBattery(percent: percent, minutesLeft: minutes > 0 ? minutes / 5 * 5 : nil) }
        }
        guard new != sent else { return }
        sent = new
        onLow?(new)
    }
}
