import AppKit
import IOKit.hidsystem

/// Actions behind the layout bar. Nothing here can raise a permission prompt.
@MainActor enum SystemControls {
    /// NX_KEYTYPE_* values from IOKit/hidsystem/ev_keymap.h.
    enum MediaKey: Int {
        case playPause = 16, next = 17, previous = 18
    }

    /// Posting key events needs Accessibility. This only looks; it never asks.
    static var canPostKeys: Bool { CGPreflightPostEventAccess() }

    static func press(_ key: MediaKey) {
        guard canPostKeys else { return }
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
}
