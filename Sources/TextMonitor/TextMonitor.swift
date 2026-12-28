import AppKit
import Shared

/// Reports the partial word before the caret after each keystroke, in whichever app has the keyboard.
///
/// A key press is only a trigger: its characters are never looked at. The text comes from the
/// accessibility API, usually right after the app reports its own change. While nobody types,
/// no timer runs and nothing is read.
@MainActor public final class TextMonitor: TextMonitoring {
    public var onContext: ((TypingContext?) -> Void)?

    /// Apps in which nothing is read and no key events are received. Takes effect at once.
    public var blockedBundleIDs: Set<String> = [] {
        didSet {
            guard running, blockedBundleIDs != oldValue else { return }
            // A panel of a blocked app may hold the keyboard while another app is in front.
            hide()
            resetField()
            listenForKeys(!isExcluded(pid: frontPID, bundleID: frontBundleID))
        }
    }

    private let reader = AXReader()
    private var box: CallbackBox?
    private var running = false
    private var keyMonitor: Any?
    private var activationObserver: NSObjectProtocol?

    private var frontPID: pid_t = 0
    private var frontBundleID: String?
    /// Goes up on every app switch and stop; older read results are dropped.
    private var generation = 0

    // One entry per keystroke.
    private var keySerial = 0
    private var settledSerial = 0
    private var lastKey: TimeInterval = -.infinity
    private var lastChange: TimeInterval = -.infinity
    private var ignoreUntil: TimeInterval = -.infinity
    private var lastAccept: TimeInterval = -.infinity
    /// Keystroke whose trailing read is under way.
    private var trailingSerial = -1

    private var reading = false
    /// Keystroke of a running read that a notification started, else -1.
    private var notifiedSerial = -1
    private var readAgain = false
    private var queuedElement: ElementRef?
    private var pausedUntil: TimeInterval = -.infinity
    private var failures = 0

    private var fieldNotifies = false
    private var fieldUnsupported = false
    private var notifyingField: ElementRef?
    /// The reader has registered for this field's value and selection notifications.
    private var fieldObserved = false
    /// A notification without a key so far. Apps can report a change before its key event reaches us.
    private var earlyNotice: (ref: ElementRef, time: TimeInterval)?
    private var fingerprint: Int?
    private var showing = false

    /// Early read for fields that send no notifications.
    private var earlyTimer: DispatchSourceTimer?
    /// Runs once after the last key: catches missed changes, then becomes the 4 s timeout.
    private var trailingTimer: DispatchSourceTimer?

    private static let idleLimit: TimeInterval = 4
    private static let earlyDelay: TimeInterval = 0.025
    private static let trailingDelay: TimeInterval = 0.2
    private static let noticeWindow: TimeInterval = 0.03

    /// Shells take keystrokes, not text, and editing there could run commands.
    private static let excludedApps: Set<String> = [
        "com.apple.Terminal", "com.googlecode.iterm2", "com.mitchellh.ghostty", "dev.warp.Warp-Stable",
        "net.kovidgoyal.kitty", "org.alacritty", "io.alacritty", "com.github.wez.wezterm", "co.zeit.hyper",
        "org.tabby",
    ]

    private static let escapeKey: UInt16 = 53

    public init() {}

    // MARK: TextMonitoring

    public var isTrusted: Bool { AXIsProcessTrusted() }

    public func requestTrust() {
        // Literal value of kAXTrustedCheckOptionPrompt.
        _ = AXIsProcessTrustedWithOptions(["AXTrustedCheckOptionPrompt": true] as CFDictionary)
    }

    public func start() {
        guard !running, isTrusted else { return }
        running = true
        box = CallbackBox(self)
        activationObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main
        ) { [weak self] note in
            let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
            let pid = app?.processIdentifier ?? 0, bundleID = app?.bundleIdentifier
            MainActor.assumeIsolated { self?.appActivated(pid: pid, bundleID: bundleID) }
        }
        let front = NSWorkspace.shared.frontmostApplication
        appActivated(pid: front?.processIdentifier ?? 0, bundleID: front?.bundleIdentifier)
    }

    public func stop() {
        guard running else { return }
        running = false
        listenForKeys(false)
        if let activationObserver { NSWorkspace.shared.notificationCenter.removeObserver(activationObserver) }
        activationObserver = nil
        earlyTimer?.cancel(); earlyTimer = nil
        trailingTimer?.cancel(); trailingTimer = nil
        resetField()
        frontPID = 0
        frontBundleID = nil
        box = nil
        hide()
    }

    public func accept(_ word: String, replacing context: TypingContext) {
        let now = Self.now
        // A second tap before the app has processed the first would insert twice.
        guard running, now - lastAccept > 0.15 else { return }
        lastAccept = now
        let reader = reader, pid = frontPID, generation = generation, excluded = excludedBundleIDs
        reader.queue.async { [weak self] in
            let done = reader.accept(word, replacing: context, frontPID: pid, excluded: excluded)
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    guard let self, done, self.generation == generation else { return }
                    // Treat the finished edit as one keystroke and skip its intermediate states.
                    self.hide()
                    let now = Self.now
                    self.lastKey = now
                    self.keySerial += 1
                    self.ignoreUntil = now + 0.05
                    self.arm(&self.earlyTimer, after: 0.06) { $0.requestRead(nil) }
                    self.armTrailing()
                }
            }
        }
    }

    // MARK: Triggers

    private func appActivated(pid: pid_t, bundleID: String?) {
        guard running, pid != frontPID || keyMonitor == nil else { return }
        hide()
        resetField()
        frontPID = pid
        frontBundleID = bundleID
        listenForKeys(!isExcluded(pid: pid, bundleID: bundleID))
    }

    private var excludedBundleIDs: Set<String> { Self.excludedApps.union(blockedBundleIDs) }

    private func isExcluded(pid: pid_t, bundleID: String?) -> Bool {
        pid == getpid() || bundleID.map(excludedBundleIDs.contains) ?? false
    }

    private func listenForKeys(_ on: Bool) {
        if on, keyMonitor == nil {
            keyMonitor = NSEvent.addGlobalMonitorForEvents(matching: .keyDown) { [weak self] event in
                MainActor.assumeIsolated { self?.keyDown(event) }
            }
        } else if !on, let keyMonitor {
            NSEvent.removeMonitor(keyMonitor)
            self.keyMonitor = nil
        }
    }

    private func keyDown(_ event: NSEvent) {
        guard running else { return }
        if event.cgEvent?.getIntegerValueField(.eventSourceUserData) == KeystrokeWriter.tag { return }
        if event.modifierFlags.contains(.command) || event.keyCode == Self.escapeKey {
            endTyping()
            return
        }
        lastKey = Self.now
        keySerial += 1
        let notice = earlyNotice
        earlyNotice = nil
        if fieldNotifies, let notice, lastKey - notice.time < Self.noticeWindow {
            // The app already reported this key; read now and expect no further notification.
            earlyTimer?.schedule(deadline: .distantFuture)
            requestRead(notice.ref)
        } else if !fieldUnsupported && !fieldNotifies && !event.isARepeat {
            // An unsupported field is probed once per typing pause, a notifying one speaks for itself.
            arm(&earlyTimer, after: Self.earlyDelay) { $0.requestRead(nil) }
        }
        armTrailing()
    }

    func accessibilityChanged(_ ref: ElementRef, isFocus: Bool) {
        guard running else { return }
        if isFocus {
            // Some apps report the same field again while the user types in it.
            if let notifyingField, CFEqual(notifyingField.element, ref.element) { return }
            resetField(keepObserver: true)
            endTyping()
            return
        }
        fieldNotifies = true
        notifyingField = ref
        let now = Self.now
        guard now >= ignoreUntil else { return }
        // Without recent typing this is the app changing its own text, unless a key event follows.
        guard now - lastKey < Self.idleLimit else {
            earlyNotice = (ref, now)
            return
        }
        // Value and selection usually report the same keystroke; the trailing read covers the rest.
        if reading, notifiedSerial == keySerial { return }
        if settledSerial == keySerial {
            if now - lastChange < Self.noticeWindow { return }
            // The last key is done, so this belongs to a key still on its way, or to a click.
            earlyNotice = (ref, now)
            arm(&earlyTimer, after: Self.noticeWindow) {
                $0.earlyNotice = nil
                $0.requestRead(ref)
            }
            return
        }
        earlyTimer?.schedule(deadline: .distantFuture)
        requestRead(ref)
    }

    private func endTyping() {
        lastKey = -.infinity
        earlyTimer?.schedule(deadline: .distantFuture)
        trailingTimer?.schedule(deadline: .distantFuture)
        hide()
        if fieldObserved { armRelease() }
    }

    /// Typing usually resumes soon after Escape or a shortcut, so the field stays registered for a moment.
    private func armRelease() {
        arm(&trailingTimer, after: Self.idleLimit) { $0.releaseField() }
    }

    /// At rest the app must not wake us for its own text changes. Focus changes stay observed.
    private func releaseField() {
        endTyping()
        trailingTimer?.schedule(deadline: .distantFuture)
        fieldNotifies = false
        notifyingField = nil
        fieldObserved = false
        earlyNotice = nil
        let reader = reader
        reader.queue.async { reader.forgetField() }
    }

    // MARK: Reading

    /// At most one read runs; triggers that arrive meanwhile collapse into one more.
    private func requestRead(_ element: ElementRef?) {
        guard let box, Self.now >= pausedUntil else { return }
        if reading {
            readAgain = true
            queuedElement = element
            return
        }
        reading = true
        notifiedSerial = element == nil ? -1 : keySerial
        let reader = reader, pid = frontPID, generation = generation, serial = keySerial
        let excluded = excludedBundleIDs
        reader.queue.async { [weak self] in
            let outcome = reader.read(known: element?.element, frontPID: pid, box: box, excluded: excluded)
            DispatchQueue.main.async {
                MainActor.assumeIsolated { self?.finish(outcome, generation: generation, serial: serial) }
            }
        }
    }

    private func finish(_ outcome: AXReader.Outcome, generation: Int, serial: Int) {
        reading = false
        guard running else { return }
        if generation == self.generation { apply(outcome, serial: serial) }
        if readAgain, running {
            readAgain = false
            let element = queuedElement
            queuedElement = nil
            if Self.now - lastKey < Self.idleLimit { requestRead(element) }
        }
    }

    private func apply(_ outcome: AXReader.Outcome, serial: Int) {
        let now = Self.now
        switch outcome {
        case .text(let context, let newFingerprint, _):
            failures = 0
            fieldUnsupported = false
            if !fieldObserved {
                fieldObserved = true
                // Typing ended while this read was running, so no other timer will release the field.
                if lastKey == -.infinity { armRelease() }
            }
            // A newer key made this result old. Its own notification or timer brings the next read;
            // the short timer covers a notification that arrived before its key event.
            guard serial == keySerial else {
                if fieldNotifies { arm(&earlyTimer, after: Self.earlyDelay) { $0.requestRead(nil) } }
                return
            }
            let isTrailing = trailingSerial == serial
            guard newFingerprint != fingerprint else {
                // The keys changed nothing in this field, so they went somewhere else.
                if isTrailing, lastChange < lastKey - 0.05 { hide() }
                return
            }
            // The field changed without saying so; go back to timed reads.
            if isTrailing, settledSerial != serial { fieldNotifies = false }
            fingerprint = newFingerprint
            lastChange = now
            let typed = settledSerial != serial || now - lastKey < 0.5
            settledSerial = serial
            guard now - lastKey < Self.idleLimit else { return }
            // The caret moved without a key: a click or the app itself.
            guard typed, let context else { return hide() }
            showing = true
            onContext?(context)
        case .secure, .unsupported:
            failures = 0
            fieldUnsupported = true
            fieldObserved = false
            fingerprint = nil
            hide()
        case .failed:
            failures += 1
            hide()
            if failures >= 3 {
                failures = 0
                pausedUntil = now + 5
            }
        case .denied:
            stop()
        }
    }

    private func hide() {
        guard showing else { return }
        showing = false
        onContext?(nil)
    }

    private func resetField(keepObserver: Bool = false) {
        generation += 1
        fieldNotifies = false
        fieldUnsupported = false
        notifyingField = nil
        fieldObserved = false
        earlyNotice = nil
        fingerprint = nil
        failures = 0
        pausedUntil = -.infinity
        readAgain = false
        queuedElement = nil
        lastKey = -.infinity
        earlyTimer?.schedule(deadline: .distantFuture)
        trailingTimer?.schedule(deadline: .distantFuture)
        let reader = reader
        reader.queue.async { keepObserver ? reader.forgetField() : reader.detach() }
    }

    // MARK: Timers

    private static var now: TimeInterval { ProcessInfo.processInfo.systemUptime }

    /// Re-arms a one-shot timer. Typing pushes it back instead of creating new timers.
    private func arm(_ timer: inout DispatchSourceTimer?, after delay: TimeInterval,
                     _ action: @escaping @MainActor (TextMonitor) -> Void) {
        let source = timer ?? DispatchSource.makeTimerSource(queue: .main)
        source.setEventHandler { [weak self] in
            MainActor.assumeIsolated { if let self { action(self) } }
        }
        let leeway = DispatchTimeInterval.milliseconds(max(4, Int(delay * 150)))
        source.schedule(deadline: .now() + delay, leeway: leeway)
        if timer == nil {
            timer = source
            source.activate()
        }
    }

    private func armTrailing() {
        arm(&trailingTimer, after: Self.trailingDelay) { $0.typingPaused() }
    }

    private func typingPaused() {
        trailingSerial = keySerial
        requestRead(nil)
        arm(&trailingTimer, after: Self.idleLimit - Self.trailingDelay) { $0.releaseField() }
    }
}
