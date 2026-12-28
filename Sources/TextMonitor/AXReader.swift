import AppKit
import Carbon.HIToolbox
import Shared

/// Lets an AXObserver callback reach the monitor without keeping it alive.
/// `monitor` is only touched on the main thread.
final class CallbackBox: @unchecked Sendable {
    weak var monitor: TextMonitor?
    init(_ monitor: TextMonitor) { self.monitor = monitor }
}

/// AXUIElement is an immutable CF handle that may be used from any thread.
struct ElementRef: @unchecked Sendable {
    let element: AXUIElement
}

/// Owns every accessibility call. All methods run on `queue`, never on the main thread.
final class AXReader: @unchecked Sendable {
    enum Outcome: Sendable {
        /// Readable text field. The context is nil for a selection, a caret inside a word or an open composition.
        /// The fingerprint is a hash of field, caret and nearby text; the text itself is not kept.
        case text(TypingContext?, fingerprint: Int, spaceFollows: Bool = false)
        case secure
        /// No text field here, or one that does not expose its text.
        case unsupported
        /// The app did not answer in time.
        case failed
        /// Accessibility permission is gone.
        case denied
    }

    let queue = DispatchQueue(label: "touchbar.textmonitor.ax", qos: .userInteractive)

    private static let timeout: Float = 0.2
    private let systemWide = AXUIElementCreateSystemWide()
    private var observer: AXObserver?
    private var observerBox: Unmanaged<CallbackBox>?
    private var observedPID: pid_t = 0
    private var observedElement: AXUIElement?
    private var bundleCache: (pid: pid_t, id: String?)?
    /// Field of the last emitted context; `accept` only writes there.
    private var contextElement: AXUIElement?

    private static let focusNotifications = [kAXFocusedUIElementChangedNotification]
    private static let elementNotifications = [kAXValueChangedNotification, kAXSelectedTextChangedNotification]

    init() {
        // On the system-wide element this sets the limit for all AX calls of this process.
        AXUIElementSetMessagingTimeout(systemWide, Self.timeout)
    }

    // MARK: Reading

    /// `known` is the element that sent a notification; it saves the focus lookup.
    func read(known: AXUIElement?, frontPID: pid_t, box: CallbackBox, excluded: Set<String>) -> Outcome {
        guard !IsSecureEventInputEnabled() else { return .secure }
        let element: AXUIElement
        if let known, let observedElement, CFEqual(known, observedElement) {
            element = observedElement
        } else {
            switch focusedElement(frontPID: frontPID) {
            case .success(let found?): element = found
            case .success(nil):
                observe(element: nil, pid: frontPID, box: box)
                return .unsupported
            case .failure(let error): return Self.outcome(for: error)
            }
        }
        if let id = bundleID(of: pid(of: element)), excluded.contains(id) {
            detach()
            return .unsupported
        }
        let outcome = readText(in: element)
        switch outcome {
        case .text(let context, _, _):
            if context != nil { contextElement = element }
            observe(element: element, pid: pid(of: element), box: box)
        case .secure, .unsupported:
            // Only watch for the focus to move on; the field itself stays unobserved.
            observe(element: nil, pid: pid(of: element), box: box)
        case .failed, .denied: break
        }
        return outcome
    }

    struct AXFailure: Error { let code: AXError }

    private static func outcome(for failure: AXFailure) -> Outcome {
        switch failure.code {
        case .apiDisabled: return .denied
        case .cannotComplete: return .failed
        default: return .unsupported
        }
    }

    private func focusedElement(frontPID: pid_t) -> Result<AXUIElement?, AXFailure> {
        // The system-wide lookup also finds panels such as Spotlight that take the keyboard
        // without becoming the front app. Some apps only answer when asked directly.
        let (element, error) = copyElement(systemWide, kAXFocusedUIElementAttribute)
        if let element { return .success(element) }
        if error == .apiDisabled || frontPID == 0 { return .failure(AXFailure(code: error)) }
        let (fallback, second) = copyElement(AXUIElementCreateApplication(frontPID), kAXFocusedUIElementAttribute)
        if let fallback { return .success(fallback) }
        return second == .noValue ? .success(nil) : .failure(AXFailure(code: second))
    }

    private func copyElement(_ parent: AXUIElement, _ name: String) -> (AXUIElement?, AXError) {
        var value: CFTypeRef?
        let error = AXUIElementCopyAttributeValue(parent, name as CFString, &value)
        guard error == .success, let value, CFGetTypeID(value) == AXUIElementGetTypeID() else {
            return (nil, error == .success ? .noValue : error)
        }
        return ((value as! AXUIElement), .success)
    }

    private static let attributes = [
        kAXRoleAttribute, kAXSubroleAttribute, kAXSelectedTextRangeAttribute, kAXNumberOfCharactersAttribute,
        "AXTextInputMarkedRange", "AXSelectedTextMarkerRange", "AXEditableAncestor",
    ] as CFArray

    func readText(in element: AXUIElement) -> Outcome {
        var raw: CFArray?
        let error = AXUIElementCopyMultipleAttributeValues(element, Self.attributes, [], &raw)
        guard error == .success, let values = raw as [AnyObject]?, values.count == 7 else {
            return Self.outcome(for: AXFailure(code: error))
        }
        if values[1] as? String == kAXSecureTextFieldSubrole { return .secure }
        guard let role = values[0] as? String else { return .unsupported }
        if let marked = Self.range(values[4]), marked.length > 0 {
            return .text(nil, fingerprint: marked.location &* 31 &+ marked.length)
        }

        let isTextRole = [kAXTextFieldRole, kAXTextAreaRole, kAXComboBoxRole].contains(role)
        let found: (before: String, truncated: Bool, after: Character?, caret: Int)
        if isTextRole, let selection = Self.range(values[2]), selection.location >= 0, selection.location < Int.max / 2 {
            guard selection.length == 0 else {
                return .text(nil, fingerprint: Self.hash(element, selection.location, selection.length, ""))
            }
            let count = (values[3] as? NSNumber)?.intValue
            switch textAround(selection.location, count: count, role: role, in: element) {
            case .success(let t?): found = (t.before, t.truncated, t.after, selection.location)
            case .success(nil): return .unsupported
            case .failure(let failure): return Self.outcome(for: failure)
            }
        } else if CFGetTypeID(values[5]) == AXTextMarkerRangeGetTypeID(),
                  isTextRole || CFGetTypeID(values[6]) == AXUIElementGetTypeID() {
            // Web editors (Mail's compose view, rich text on web pages) describe the caret with markers.
            let selection = values[5] as! AXTextMarkerRange
            let caret = AXTextMarkerRangeCopyEndMarker(selection)
            guard CFEqual(AXTextMarkerRangeCopyStartMarker(selection), caret) else {
                return .text(nil, fingerprint: Self.hash(element, Int(bitPattern: CFHash(selection)), 1, ""))
            }
            guard let t = textAround(marker: caret, in: element) else { return .unsupported }
            found = (t.before, false, t.after, Int(bitPattern: CFHash(caret)))
        } else {
            return .unsupported
        }

        let fingerprint = Self.hash(element, found.caret, 0, found.before)
        // Completing in the middle of a word would leave its old ending behind.
        if let after = found.after, WordExtraction.isWordLetter(after) { return .text(nil, fingerprint: fingerprint) }
        guard let split = WordExtraction.split(found.before, truncated: found.truncated) else {
            return .text(nil, fingerprint: fingerprint)
        }
        // Secure input may have started while we were reading.
        guard !IsSecureEventInputEnabled() else { return .secure }
        return .text(TypingContext(partialWord: split.partialWord, textBefore: split.textBefore,
                                   bundleID: bundleID(of: pid(of: element))),
                     fingerprint: fingerprint, spaceFollows: found.after == " " || found.after == "\u{A0}")
    }

    private typealias Around = (before: String, truncated: Bool, after: Character?)

    private func textAround(_ caret: Int, count: Int?, role: String,
                            in element: AXUIElement) -> Result<Around?, AXFailure> {
        let start = max(0, caret - WordExtraction.window)
        let end = count.map { max(caret, min(caret + 1, $0)) } ?? caret
        if end == start { return .success(("", false, nil)) }
        var error = AXError.success
        // The window may start inside an emoji, which makes the read fail; one unit later it cannot.
        for from in start > 0 ? [start, start + 1] : [start] {
            let text: String?
            (text, error) = string(element, from, end - from)
            if let text, let cut = WordExtraction.cut(text, caret: caret - from), text.utf16.count >= end - from {
                return .success((cut.before, from > 0, cut.after))
            }
            if error == .cannotComplete || error == .apiDisabled { break }
        }
        if error == .cannotComplete || error == .apiDisabled { return .failure(AXFailure(code: error)) }
        // No range reads here. The full value is only acceptable for short text.
        guard (count ?? (role == kAXTextAreaRole ? Int.max : 0)) <= 5_000 else { return .success(nil) }
        var value: CFTypeRef?
        let second = AXUIElementCopyAttributeValue(element, kAXValueAttribute as CFString, &value)
        if second == .cannotComplete || second == .apiDisabled { return .failure(AXFailure(code: second)) }
        guard let full = value as? String, let cut = WordExtraction.cut(full, caret: caret) else { return .success(nil) }
        return .success((cut.before, false, cut.after))
    }

    private func string(_ element: AXUIElement, _ location: Int, _ length: Int) -> (String?, AXError) {
        var range = CFRange(location: location, length: length)
        guard let parameter = AXValueCreate(.cfRange, &range) else { return (nil, .failure) }
        var value: CFTypeRef?
        let error = AXUIElementCopyParameterizedAttributeValue(
            element, kAXStringForRangeParameterizedAttribute as CFString, parameter, &value)
        return (value as? String, error)
    }

    private func textAround(marker caret: AXTextMarker, in element: AXUIElement) -> (before: String, after: Character?)? {
        func parameterized(_ name: String, _ parameter: CFTypeRef) -> CFTypeRef? {
            var value: CFTypeRef?
            let error = AXUIElementCopyParameterizedAttributeValue(element, name as CFString, parameter, &value)
            return error == .success ? value : nil
        }
        func text(_ from: AXTextMarker, _ to: AXTextMarker) -> String? {
            parameterized("AXStringForTextMarkerRange", AXTextMarkerRangeCreate(nil, from, to)) as? String
        }
        guard let line = parameterized("AXLeftLineTextMarkerRangeForTextMarker", caret),
              CFGetTypeID(line) == AXTextMarkerRangeGetTypeID(),
              let before = text(AXTextMarkerRangeCopyStartMarker(line as! AXTextMarkerRange), caret)
        else { return nil }
        var after: Character?
        if let next = parameterized("AXNextTextMarkerForTextMarker", caret),
           CFGetTypeID(next) == AXTextMarkerGetTypeID() {
            after = text(caret, next as! AXTextMarker)?.first
        }
        return (before, after)
    }

    private static func range(_ value: AnyObject) -> CFRange? {
        guard CFGetTypeID(value) == AXValueGetTypeID() else { return nil }
        var range = CFRange()
        return AXValueGetValue(value as! AXValue, .cfRange, &range) ? range : nil
    }

    private static func hash(_ element: AXUIElement, _ location: Int, _ length: Int, _ text: String) -> Int {
        var hasher = Hasher()
        hasher.combine(CFHash(element))
        hasher.combine(location)
        hasher.combine(length)
        hasher.combine(text)
        return hasher.finalize()
    }

    private func pid(of element: AXUIElement) -> pid_t {
        var pid: pid_t = 0
        AXUIElementGetPid(element, &pid)
        return pid
    }

    private func bundleID(of pid: pid_t) -> String? {
        if let bundleCache, bundleCache.pid == pid { return bundleCache.id }
        let id = NSRunningApplication(processIdentifier: pid)?.bundleIdentifier
        bundleCache = (pid, id)
        return id
    }

    // MARK: Observing

    private func observe(element: AXUIElement?, pid: pid_t, box: CallbackBox) {
        guard pid != 0, pid != getpid() else { return detach() }
        if observer == nil || observedPID != pid {
            detach()
            var created: AXObserver?
            guard AXObserverCreate(pid, { _, element, name, refcon in
                guard let refcon else { return }
                let box = Unmanaged<CallbackBox>.fromOpaque(refcon).takeUnretainedValue()
                let isFocus = CFEqual(name, kAXFocusedUIElementChangedNotification as CFString)
                let ref = ElementRef(element: element)
                // The source sits on the main run loop, so this already is the main thread.
                MainActor.assumeIsolated { box.monitor?.accessibilityChanged(ref, isFocus: isFocus) }
            }, &created) == .success, let created else { return }
            let refcon = Unmanaged.passRetained(box)
            observer = created
            observerBox = refcon
            observedPID = pid
            CFRunLoopAddSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(created), .commonModes)
            let app = AXUIElementCreateApplication(pid)
            for name in Self.focusNotifications {
                AXObserverAddNotification(created, app, name as CFString, refcon.toOpaque())
            }
        }
        guard let observer, let observerBox else { return }
        if let old = observedElement {
            if let element, CFEqual(old, element) { return }
            for name in Self.elementNotifications { AXObserverRemoveNotification(observer, old, name as CFString) }
            observedElement = nil
        }
        if let element {
            for name in Self.elementNotifications {
                AXObserverAddNotification(observer, element, name as CFString, observerBox.toOpaque())
            }
            observedElement = element
        }
    }

    /// The focus moved: stop listening to the old field, keep listening for focus changes.
    func forgetField() {
        contextElement = nil
        guard let observer, let old = observedElement else { return }
        for name in Self.elementNotifications { AXObserverRemoveNotification(observer, old, name as CFString) }
        observedElement = nil
    }

    /// Removes every notification and forgets the last field.
    func detach() {
        contextElement = nil
        guard let observer else { return }
        CFRunLoopRemoveSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(observer), .commonModes)
        if let old = observedElement {
            for name in Self.elementNotifications { AXObserverRemoveNotification(observer, old, name as CFString) }
        }
        let app = AXUIElementCreateApplication(observedPID)
        for name in Self.focusNotifications { AXObserverRemoveNotification(observer, app, name as CFString) }
        self.observer = nil
        observedElement = nil
        observedPID = 0
        if let box = observerBox {
            observerBox = nil
            // A callback may be running on the main thread right now; release the box after it.
            DispatchQueue.main.async { box.release() }
        }
    }

    // MARK: Accepting

    /// Writes only if the same field still shows the same text before the caret.
    func accept(_ word: String, replacing context: TypingContext, frontPID: pid_t, excluded: Set<String>) -> Bool {
        guard !(context.bundleID.map(excluded.contains) ?? false), let expected = contextElement, !IsSecureEventInputEnabled(),
              case .success(let focused?) = focusedElement(frontPID: frontPID), CFEqual(focused, expected),
              case .text(let current?, _, let spaceFollows) = readText(in: focused),
              current.partialWord == context.partialWord,
              current.bundleID == context.bundleID,
              current.textBefore.suffix(40) == context.textBefore.suffix(40),
              let edit = WordExtraction.replacement(partial: context.partialWord, word: word,
                                                    addSpace: !spaceFollows),
              let events = KeystrokeWriter.events(for: edit),
              !IsSecureEventInputEnabled()
        else { return false }
        KeystrokeWriter.post(events, to: pid(of: focused))
        return true
    }
}
