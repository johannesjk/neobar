import CoreGraphics

/// Edits text through tagged key events, so the target app records normal typing in its undo history.
enum KeystrokeWriter {
    /// Marks our own events so the key monitor can skip them.
    static let tag: Int64 = 0x5442_4152
    private static let backspace: CGKeyCode = 51

    static func events(for edit: WordExtraction.Replacement) -> [CGEvent]? {
        guard let source = CGEventSource(stateID: .privateState) else { return nil }
        source.userData = tag
        var events: [CGEvent] = []
        func add(_ key: CGKeyCode, _ text: String?) -> Bool {
            for down in [true, false] {
                guard let event = CGEvent(keyboardEventSource: source, virtualKey: key, keyDown: down)
                else { return false }
                event.flags = []
                event.setIntegerValueField(.eventSourceUserData, value: tag)
                if let text {
                    let units = Array(text.utf16)
                    event.keyboardSetUnicodeString(stringLength: units.count, unicodeString: units)
                }
                events.append(event)
            }
            return true
        }
        for _ in 0..<edit.backspaces where !add(backspace, nil) { return nil }
        for chunk in WordExtraction.chunks(edit.insert) where !add(0, chunk) { return nil }
        return events
    }

    /// Goes to one process only, so the text cannot land in an app the user just switched to.
    static func post(_ events: [CGEvent], to pid: pid_t) {
        for event in events { event.postToPid(pid) }
    }
}
