import AppKit
import CoreServices

public enum AutomationStatus: Sendable {
    case granted
    /// The user has not been asked yet.
    case notDetermined
    /// Refused; can only be changed in System Settings > Privacy & Security > Automation.
    case denied
    case playerNotRunning
}

/// Everything that needs the Automation permission.
///
/// Events are addressed to a process ID, so they can never launch a player, and carry
/// the flag that makes macOS fail instead of asking the user. Only `permission` with
/// `prompt: true` can show the system prompt.
enum PlayerScripting {
    struct Snapshot: @unchecked Sendable {
        var update: PlayerUpdate
        var artwork: CGImage?
    }

    /// Replies can take a moment, so nothing here runs on the main thread.
    private static let queue = DispatchQueue(label: "NowPlaying.scripting", qos: .userInitiated)

    static func permission(pid: pid_t, prompt: Bool,
                           completion: @escaping @MainActor (AutomationStatus) -> Void) {
        // Asking blocks until the user answers, which must not hold up `queue`.
        let target = prompt ? DispatchQueue.global(qos: .userInitiated) : queue
        target.async {
            let status = status(pid: pid, prompt: prompt)
            DispatchQueue.main.async { completion(status) }
        }
    }

    static func send(_ command: AECommand, pid: pid_t,
                     completion: @escaping @MainActor (AutomationStatus) -> Void) {
        queue.async {
            let status = status(pid: pid, prompt: false)
            if status == .granted {
                _ = reply(to: event(command.eventClass, command.eventID, pid: pid))
            }
            DispatchQueue.main.async { completion(status) }
        }
    }

    static func seek(to position: Double, pid: pid_t, completion: @escaping @MainActor (AutomationStatus) -> Void) {
        queue.async {
            let status = status(pid: pid, prompt: false)
            if status == .granted {
                let event = event("core", "setd", pid: pid)
                event.setParam(property("pPos"), forKeyword: keyDirectObject)
                event.setParam(NSAppleEventDescriptor(double: position), forKeyword: code("data"))
                _ = reply(to: event)
            }
            DispatchQueue.main.async { completion(status) }
        }
    }

    /// nil without permission, without a current track, or if the player does not answer.
    static func snapshot(_ player: Player, pid: pid_t,
                         completion: @escaping @MainActor (Snapshot?) -> Void) {
        queue.async {
            let snapshot = status(pid: pid, prompt: false) == .granted
                ? readSnapshot(player, pid: pid) : nil
            DispatchQueue.main.async { completion(snapshot) }
        }
    }

    // MARK: - Runs on `queue`

    private static func status(pid: pid_t, prompt: Bool) -> AutomationStatus {
        let target = NSAppleEventDescriptor(processIdentifier: pid)
        guard let address = target.aeDesc else { return .playerNotRunning }
        let result = AEDeterminePermissionToAutomateTarget(address, typeWildCard, typeWildCard, prompt)
        switch Int(result) {
        case Int(noErr): return .granted
        case Int(errAEEventWouldRequireUserConsent): return .notDetermined
        case Int(procNotFound): return .playerNotRunning
        default: return .denied
        }
    }

    private static func readSnapshot(_ player: Player, pid: pid_t) -> Snapshot? {
        let track = property("pTrk")
        let state: PlayState
        switch get(property("pPlS"), pid: pid)?.enumCodeValue {
        case code("kPSP"): state = .playing
        case code("kPSp"): state = .paused
        default: return nil
        }
        guard let title = get(property("pnam", of: track), pid: pid)?.stringValue,
              !title.isEmpty else { return nil }
        let artist = get(property("pArt", of: track), pid: pid)?.stringValue ?? ""
        let duration = get(property("pDur", of: track), pid: pid)?.doubleValue ?? 0
        let elapsed = get(property("pPos"), pid: pid)?.doubleValue
        let now = Date()
        var artwork: CGImage?
        if player.hasLocalArtwork,
           let data = get(property("pRaw", of: firstElement("cArt", of: track)), pid: pid)?.data {
            artwork = Thumbnail.make(from: data)
        }
        return Snapshot(
            update: PlayerUpdate(state: state, title: title, artist: artist,
                                 duration: duration > 0 ? duration * player.scriptedDurationUnit : nil,
                                 elapsed: elapsed, timestamp: now),
            artwork: artwork)
    }

    // MARK: - Apple events

    private static func code(_ text: String) -> FourCharCode {
        text.utf8.reduce(0) { $0 << 8 | FourCharCode($1) }
    }

    private static func event(_ eventClass: String, _ id: String, pid: pid_t) -> NSAppleEventDescriptor {
        NSAppleEventDescriptor(eventClass: code(eventClass), eventID: code(id),
                               targetDescriptor: NSAppleEventDescriptor(processIdentifier: pid),
                               returnID: AEReturnID(kAutoGenerateReturnID),
                               transactionID: AETransactionID(kAnyTransactionID))
    }

    private static func reply(to event: NSAppleEventDescriptor) -> NSAppleEventDescriptor? {
        let options = NSAppleEventDescriptor.SendOptions(
            rawValue: UInt(kAEWaitReply | kAENeverInteract | kAEDoNotPromptForUserConsent))
        guard let reply = try? event.sendEvent(options: options, timeout: 2),
              (reply.paramDescriptor(forKeyword: keyErrorNumber)?.int32Value ?? 0) == 0
        else { return nil }
        return reply
    }

    static func get(_ object: NSAppleEventDescriptor, pid: pid_t) -> NSAppleEventDescriptor? {
        let event = event("core", "getd", pid: pid)
        event.setParam(object, forKeyword: keyDirectObject)
        return reply(to: event)?.paramDescriptor(forKeyword: keyDirectObject)
    }

    static func property(_ name: String,
                         of container: NSAppleEventDescriptor = .null()) -> NSAppleEventDescriptor {
        specifier(want: code("prop"), form: code("prop"),
                  data: NSAppleEventDescriptor(typeCode: code(name)), container: container)
    }

    private static func firstElement(_ type: String,
                                     of container: NSAppleEventDescriptor) -> NSAppleEventDescriptor {
        specifier(want: code(type), form: code("indx"),
                  data: NSAppleEventDescriptor(int32: 1), container: container)
    }

    private static func specifier(want: FourCharCode, form: FourCharCode, data: NSAppleEventDescriptor,
                                  container: NSAppleEventDescriptor) -> NSAppleEventDescriptor {
        let record = NSAppleEventDescriptor.record()
        record.setDescriptor(NSAppleEventDescriptor(typeCode: want), forKeyword: code("want"))
        record.setDescriptor(NSAppleEventDescriptor(enumCode: form), forKeyword: code("form"))
        record.setDescriptor(data, forKeyword: code("seld"))
        record.setDescriptor(container, forKeyword: code("from"))
        return record.coerce(toDescriptorType: code("obj ")) ?? record
    }
}
