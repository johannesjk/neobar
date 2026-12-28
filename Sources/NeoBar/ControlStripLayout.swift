import Foundation

/// Optional layout: hides brightness and volume in the small Control Strip, so that our button,
/// which always sits left of Apple's buttons, moves right next to the remaining ones.
/// Runs only from the menu. The previous layout is stored and comes back when switched off.
enum ControlStripLayout {
    private static let domain = "com.apple.controlstrip" as CFString
    private static let key = "MiniCustomized" as CFString
    private static let savedKey = "savedControlStrip"
    private static let hidden: Set<String> = ["com.apple.system.brightness", "com.apple.system.volume"]

    static var isCompact: Bool { UserDefaults.standard.stringArray(forKey: savedKey) != nil }

    /// False if the strip has no custom layout to change, or if nothing would be left of it.
    static var isAvailable: Bool { isCompact || compacted() != nil }

    /// Returns true when the Control Strip was restarted, which drops our button.
    static func setCompact(_ compact: Bool) -> Bool {
        let defaults = UserDefaults.standard
        if compact {
            guard !isCompact, let current = current(), let new = compacted() else { return false }
            defaults.set(current, forKey: savedKey)
            write(new)
        } else {
            guard let saved = defaults.stringArray(forKey: savedKey) else { return false }
            write(saved)
            defaults.removeObject(forKey: savedKey)
        }
        restartControlStrip()
        return true
    }

    private static func current() -> [String]? {
        CFPreferencesCopyAppValue(key, domain) as? [String]
    }

    private static func compacted() -> [String]? {
        guard let current = current() else { return nil }
        let rest = current.filter { !hidden.contains($0) }
        return rest.isEmpty || rest.count == current.count ? nil : rest
    }

    private static func write(_ items: [String]) {
        CFPreferencesSetAppValue(key, items as CFArray, domain)
        CFPreferencesAppSynchronize(domain)
    }

    /// The strip reads its layout only at launch; macOS starts it again by itself.
    private static func restartControlStrip() {
        let task = Process()
        task.executableURL = URL(fileURLWithPath: "/usr/bin/killall")
        task.arguments = ["ControlStrip"]
        try? task.run()
    }
}
