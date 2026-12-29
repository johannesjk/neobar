import Darwin
import Foundation

/// The status fields of one `~/.claude/sessions/<pid>.json`. Keys and sockets are not decoded.
struct RegistryEntry {
    struct Identity: Equatable {
        var pid: Int32
        var sessionID: String
        var startedAt: Double
        var processStart: String?
    }

    var identity: Identity
    /// `busy`, `waiting` or `idle`, the words of `claude agents --json`.
    var status: String
    var statusChangedAt: Date?
    /// Name of the project folder.
    var project: String
    /// Only a name somebody chose; a derived one says less than the folder.
    var chosenName: String?
    /// The desktop app's own id of the chat; nil for terminal sessions.
    var hostSessionID: String?
    /// The chat's id on claude.ai, for chats of a Claude project.
    var remoteSessionID: String?

    private struct File: Decodable {
        var pid: Int32
        var sessionId: String
        var startedAt: Double?
        var procStart: String?
        var status: String?
        var statusUpdatedAt: Double?
        var cwd: String?
        var name: String?
        var nameSource: String?
        var hostSessionId: String?
        var bridgeSessionId: String?
    }

    static func isRegistryFile(_ name: String) -> Bool {
        name.hasSuffix(".json") && name.count > 5 && name.dropLast(5).allSatisfy { $0.isASCII && $0.isNumber }
    }

    init?(contentsOf url: URL) {
        guard let data = try? Data(contentsOf: url),
              let file = try? JSONDecoder().decode(File.self, from: data) else { return nil }
        identity = Identity(pid: file.pid, sessionID: file.sessionId,
                            startedAt: file.startedAt ?? 0, processStart: file.procStart)
        status = file.status ?? "idle"
        statusChangedAt = file.statusUpdatedAt.map { Date(timeIntervalSince1970: $0 / 1000) }
        hostSessionID = file.hostSessionId.flatMap { $0.isEmpty ? nil : $0 }
        remoteSessionID = file.bridgeSessionId.flatMap { $0.isEmpty ? nil : $0 }
        project = Self.project(of: file.cwd ?? "")
        // Without a source nobody can tell; treat it as derived.
        chosenName = (file.nameSource ?? "derived") == "derived" ? nil : ChatTitle.clean(file.name)
    }

    /// A worktree under `<project>/.claude/worktrees/` counts as its project.
    static func project(of folder: String) -> String {
        let main = folder.range(of: "/.claude/worktrees/").map { String(folder[..<$0.lowerBound]) } ?? folder
        return (main as NSString).lastPathComponent
    }
}

enum ProcessCheck {
    /// Written in UTC, e.g. "Mon Dec 28 23:15:47 2026".
    private static let format: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(identifier: "UTC")
        formatter.dateFormat = "EEE MMM d HH:mm:ss yyyy"
        return formatter
    }()

    /// False for a leftover file, also when another program got the same process number.
    static func isRunning(_ identity: RegistryEntry.Identity) -> Bool {
        var info = kinfo_proc()
        var size = MemoryLayout<kinfo_proc>.stride
        var query: [Int32] = [CTL_KERN, KERN_PROC, KERN_PROC_PID, identity.pid]
        guard sysctl(&query, 4, &info, &size, nil, 0) == 0, size > 0,
              info.kp_proc.p_stat != SZOMB else { return false }
        guard let text = identity.processStart, let recorded = format.date(from: text) else { return true }
        let actual = Double(info.kp_proc.p_un.__p_starttime.tv_sec)
        return abs(actual - recorded.timeIntervalSince1970) < 3
    }
}
