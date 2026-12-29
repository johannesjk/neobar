import AppKit
import Shared

/// Opens chats in the Claude desktop app, through links that Claude's own menus use but that are not
/// documented. Nothing here reads Claude's interface or sends anything to it by itself.
@MainActor public final class ClaudeActions {
    private static let bundleID = "com.anthropic.claudefordesktop"

    public init() {}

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
}
