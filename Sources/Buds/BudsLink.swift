import AppKit
import Shared

/// Hears from Muschel through local notifications and passes taps on to it. Nothing is polled;
/// without Muschel nobody answers and nothing is shown.
@MainActor public final class BudsLink: NSObject {
    /// nil while the buds are away or Muschel is not running.
    public var onState: ((BudsState?) -> Void)?

    private static let stateName = Notification.Name("local.neobuds.state")
    private static let commandName = Notification.Name("local.neobuds.command")
    private static let bundleID = "local.neobuds"
    /// Tells when Muschel quits, which it cannot do itself.
    private var exit: DispatchSourceProcess?
    private var last: BudsState?

    public func start() {
        DistributedNotificationCenter.default().addObserver(self, selector: #selector(received(_:)), name: Self.stateName, object: nil,
                                                            suspensionBehavior: .deliverImmediately)
        send(#"{"hello":true}"#)
    }

    public func stop() {
        DistributedNotificationCenter.default().removeObserver(self)
        exit?.cancel()
        exit = nil
        report(nil)
    }

    public func set(_ mode: BudsState.Mode) { send(#"{"mode":"\#(mode.rawValue)"}"#) }
    /// Reads the buds once. Only after a tap: it uses their radio.
    public func refresh() { send(#"{"refresh":true}"#) }
    /// Opens or closes the window of Muschel.
    public func togglePanel() { send(#"{"panel":true}"#) }

    private func send(_ text: String) {
        DistributedNotificationCenter.default().postNotificationName(Self.commandName, object: text, userInfo: nil, deliverImmediately: true)
    }

    @objc private func received(_ note: Notification) {
        guard let text = note.object as? String, let news = Self.decode(text) else { return }
        watchForExit()
        report(news.state)
    }

    private func report(_ new: BudsState?) {
        guard new != last else { return }
        last = new
        onState?(new)
    }

    private func watchForExit() {
        guard exit == nil, let app = NSRunningApplication.runningApplications(withBundleIdentifier: Self.bundleID).first else { return }
        let source = DispatchSource.makeProcessSource(identifier: app.processIdentifier, eventMask: .exit, queue: .main)
        source.setEventHandler { [weak self] in
            MainActor.assumeIsolated {
                self?.exit?.cancel()
                self?.exit = nil
                self?.report(nil)
            }
        }
        source.activate()
        exit = source
    }

    struct News { var state: BudsState? }

    private struct Message: Decodable {
        struct Battery: Decodable { var level: Int; var charging: Bool? }
        var phase: String
        var mode: String?
        var left: Battery?, right: Battery?, box: Battery?
        var leftInCase: Bool?, rightInCase: Bool?
    }

    /// Any app may send such a text, so it is checked. `nil`: not understood, or still connecting, which changes nothing yet.
    nonisolated static func decode(_ text: String) -> News? {
        guard text.utf8.count < 2000, let message = try? JSONDecoder().decode(Message.self, from: Data(text.utf8)) else { return nil }
        if message.phase == "connecting" { return nil }
        guard message.phase == "connected" else { return News(state: nil) }
        func battery(_ b: Message.Battery?) -> BudsState.Battery? { b.map { .init(level: $0.level, isCharging: $0.charging ?? false) } }
        return News(state: BudsState(mode: message.mode.flatMap(BudsState.Mode.init), left: battery(message.left), right: battery(message.right),
                          box: battery(message.box), isLeftInCase: message.leftInCase ?? false, isRightInCase: message.rightInCase ?? false))
    }
}
