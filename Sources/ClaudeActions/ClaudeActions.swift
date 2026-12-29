import AppKit
import Shared

/// Buttons for the bar while the Claude desktop app is in front.
///
/// The buttons use documented routes: `claude://` links, which open a new chat or session and at most
/// prefill its prompt, and Esc, which stops the answer in the Code tab. `open(_:)` uses a link that
/// Claude's own menus use but that is not documented. Nothing here reads Claude's interface.
@MainActor public final class ClaudeActions: ClaudeActionsProviding {
    public var onActions: (([ClaudeAction]) -> Void)?

    private enum Route {
        case link(URL)
        case escape
    }

    private nonisolated static let bundleID = "com.anthropic.claudefordesktop"

    private static let entries: [(action: ClaudeAction, route: Route)] = [
        (ClaudeAction(id: "stop", title: "Stopp", symbolName: "stop.fill"), .escape),
        (ClaudeAction(id: "newChat", title: "Chat", symbolName: "square.and.pencil"),
         .link(link("claude.ai"))),
        (ClaudeAction(id: "newCode", title: "Code", symbolName: "chevron.left.forwardslash.chevron.right"),
         .link(link("code"))),
        (ClaudeAction(id: "newSummary", title: "Zusammenfassen", symbolName: "text.append"),
         .link(link("claude.ai", prompt: "Fass das Folgende kurz zusammen: "))),
        (ClaudeAction(id: "newExplain", title: "Erklären", symbolName: "lightbulb"),
         .link(link("claude.ai", prompt: "Erklär das Folgende in einfachen Worten: "))),
    ]

    private var observer: NSObjectProtocol?
    private var offered: [ClaudeAction] = []

    public init() {}

    public func start() {
        guard observer == nil else { return }
        observer = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main
        ) { [weak self] note in
            let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
            let isClaude = app?.bundleIdentifier == Self.bundleID
            MainActor.assumeIsolated { self?.offer(isClaude) }
        }
        offer(Self.frontClaude() != nil)
    }

    public func stop() {
        if let observer { NSWorkspace.shared.notificationCenter.removeObserver(observer) }
        observer = nil
        offer(false)
    }

    /// Checks everything again at the moment of the tap; if anything does not match, nothing happens.
    public func perform(_ actionID: String) {
        guard observer != nil, offered.contains(where: { $0.id == actionID }),
              let entry = Self.entries.first(where: { $0.action.id == actionID }),
              let claude = Self.frontClaude() else { return }
        switch entry.route {
        case .link(let url):
            Self.open(url, in: claude)
        case .escape:
            guard CGPreflightPostEventAccess(), let events = Self.escapeEvents() else { return }
            for event in events { event.postToPid(claude.processIdentifier) }
        }
    }

    /// Shows an existing Code session in the Claude app. Call only as the direct result of the user's tap.
    ///
    /// Takes the app's own id (`hostSessionId`, "local_" plus a UUID), not the CLI's `sessionId`.
    /// Any other id, or Claude not running, does nothing. An id the app does not know, or an archived
    /// session, leads to the start page of the Code tab, never to another session.
    /// Not `claude://resume`, which imports a CLI session, and not `code/needs-input`, which falls back
    /// to a different waiting session.
    ///
    /// A chat of a Claude project opens in its project, through the same link that the project's own page has.
    public func open(_ session: ClaudeSessionInfo) {
        guard let url = Self.projectLink(session) ?? session.hostSessionID.flatMap(Self.sessionLink),
              let claude = NSRunningApplication.runningApplications(withBundleIdentifier: Self.bundleID)
                  .first(where: { !$0.isTerminated }) else { return }
        Self.open(url, in: claude)
    }

    private static func projectLink(_ session: ClaudeSessionInfo) -> URL? {
        func isID(_ text: String, _ prefix: String) -> Bool {
            text.hasPrefix(prefix) && (12...120).contains(text.utf8.count)
                && text.utf8.allSatisfy { UInt8(ascii: "0")...UInt8(ascii: "9") ~= $0 || UInt8(ascii: "a")...UInt8(ascii: "z") ~= $0
                    || UInt8(ascii: "A")...UInt8(ascii: "Z") ~= $0 || $0 == UInt8(ascii: "_") }
        }
        guard let project = session.projectID, isID(project, "chan_"),
              let chat = session.remoteSessionID, isID(chat, "session_") else { return nil }
        return URL(string: "claude://code/project/\(project)?thread=\(chat)")
    }

    private static func sessionLink(_ id: String) -> URL? {
        let prefix = "local_"
        guard id.utf8.count == prefix.utf8.count + 36, id.hasPrefix(prefix),
              UUID(uuidString: String(id.dropFirst(prefix.count))) != nil else { return nil }
        return URL(string: "claude://code/continue?session=\(id)")
    }

    /// Naming the app keeps the link away from any other program that registered the scheme.
    private static func open(_ url: URL, in claude: NSRunningApplication) {
        guard let appURL = claude.bundleURL else { return }
        NSWorkspace.shared.open([url], withApplicationAt: appURL, configuration: NSWorkspace.OpenConfiguration())
    }

    private func offer(_ claudeInFront: Bool) {
        let actions = claudeInFront ? Self.usableActions() : []
        guard actions != offered else { return }
        offered = actions
        onActions?(actions)
    }

    /// Without permission to send keys, the stop button would do nothing, so it is left out.
    private static func usableActions() -> [ClaudeAction] {
        let canSendKeys = CGPreflightPostEventAccess()
        return entries.compactMap { entry in
            if case .escape = entry.route, !canSendKeys { return nil }
            return entry.action
        }
    }

    private static func frontClaude() -> NSRunningApplication? {
        guard let app = NSWorkspace.shared.frontmostApplication,
              app.bundleIdentifier == bundleID, !app.isTerminated else { return nil }
        return app
    }

    private static func escapeEvents() -> [CGEvent]? {
        guard let source = CGEventSource(stateID: .privateState) else { return nil }
        var events: [CGEvent] = []
        for down in [true, false] {
            guard let event = CGEvent(keyboardEventSource: source, virtualKey: 53, keyDown: down) else { return nil }
            event.flags = []
            // Same value as KeystrokeWriter.tag in TextMonitor, whose key monitor skips our own events.
            event.setIntegerValueField(.eventSourceUserData, value: 0x5442_4152)
            events.append(event)
        }
        return events
    }

    private static func link(_ host: String, prompt: String? = nil) -> URL {
        var parts = URLComponents()
        parts.scheme = "claude"
        parts.host = host
        parts.path = "/new"
        if let prompt { parts.queryItems = [URLQueryItem(name: "q", value: prompt)] }
        return parts.url!
    }
}
