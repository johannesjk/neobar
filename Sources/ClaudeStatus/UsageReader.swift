import Foundation
import Shared

/// Reads the limits Claude Code reported, from the two places that may hold them.
/// Never computes a percentage.
final class UsageReader {
    private struct Reading {
        var limits: [ClaudeLimit]
        var measuredAt: Date
    }

    private let modFile: URL
    private let statusLineFile: URL
    private var modReading: Reading?
    private var statusLineReading: Reading?
    private var statusLineMark: StatusLine.Mark?
    private var statusLineRead: Date?

    init(root: URL) {
        modFile = root.appendingPathComponent("touchbar-status/usage.json")
        statusLineFile = root.appendingPathComponent("statusline-cache/last-input.json")
    }

    var directories: [URL] {
        [modFile.deletingLastPathComponent(), statusLineFile.deletingLastPathComponent()]
    }

    func isSource(_ name: String) -> Bool {
        name == modFile.lastPathComponent || name == statusLineFile.lastPathComponent
    }

    func reload() {
        loadModFile()
        loadStatusLineFile()
    }

    /// The newer reading, without windows that were reset since: their number is no longer true.
    func usage(at now: Date) -> ClaudeUsage? {
        [modReading, statusLineReading].compactMap { $0 }
            .sorted { $0.measuredAt > $1.measuredAt }
            .lazy
            .compactMap { reading -> ClaudeUsage? in
                let valid = reading.limits.filter { $0.resetsAt.map { $0 > now } ?? true }
                return valid.isEmpty ? nil : ClaudeUsage(limits: valid, measuredAt: min(reading.measuredAt, now))
            }
            .first
    }

    // MARK: Written by the mod in Tools/claude-hooks

    private struct ModFile: Decodable {
        struct Limit: Decodable {
            var kind: String
            var percentUsed: Double
            var resetsAt: String?
        }
        var measuredAt: Double
        var limits: [Limit]
    }

    private func loadModFile() {
        guard let data = try? Data(contentsOf: modFile) else { modReading = nil; return }
        // Unreadable means a write in progress; the next event brings the whole file.
        guard let file = try? JSONDecoder().decode(ModFile.self, from: data) else { return }
        modReading = Reading(
            limits: file.limits.compactMap {
                Self.limit($0.kind, percent: $0.percentUsed, resetsAt: $0.resetsAt.flatMap(Self.date))
            },
            measuredAt: Date(timeIntervalSince1970: file.measuredAt / 1000))
    }

    // MARK: Written by the user's status line script

    private struct StatusLine: Decodable {
        struct Window: Decodable, Equatable {
            var used_percentage: Double?
            var resets_at: Double?
        }
        struct Limits: Decodable, Equatable {
            var five_hour: Window?
            var seven_day: Window?
        }
        struct Cost: Decodable { var total_api_duration_ms: Double? }
        struct Mark: Equatable {
            var session: String?
            var apiTime: Double?
            var limits: Limits
        }
        var session_id: String?
        var rate_limits: Limits?
        var cost: Cost?
    }

    private func loadStatusLineFile() {
        let written = (try? FileManager.default.attributesOfItem(atPath: statusLineFile.path))?[.modificationDate] as? Date
        // The other source alone may have changed.
        if let written, written == statusLineRead { return }
        guard let data = try? Data(contentsOf: statusLineFile) else { statusLineReading = nil; return }
        guard let file = try? JSONDecoder().decode(StatusLine.self, from: data) else { return }
        guard let limits = file.rate_limits else { return }
        // The script also runs without a new answer from the API, e.g. after a mode change.
        // Then the numbers are as old as before.
        let mark = StatusLine.Mark(session: file.session_id, apiTime: file.cost?.total_api_duration_ms, limits: limits)
        guard let written else { return }
        statusLineRead = written
        guard mark != statusLineMark else { return }
        statusLineMark = mark
        statusLineReading = Reading(
            limits: [("five_hour", limits.five_hour), ("seven_day", limits.seven_day)].compactMap { kind, window in
                guard let window, let percent = window.used_percentage else { return nil }
                return Self.limit(kind, percent: percent,
                                  resetsAt: window.resets_at.map { Date(timeIntervalSince1970: $0) })
            },
            measuredAt: written)
    }

    // MARK: Shared

    /// Other kinds are left out: a gateway's `spend_limit` is an estimate.
    private static func limit(_ kind: String, percent: Double, resetsAt: Date?) -> ClaudeLimit? {
        guard percent.isFinite, let name = ["five_hour": "5 Std.", "seven_day": "Woche"][kind] else { return nil }
        return ClaudeLimit(name: name, usedPercent: min(max(percent, 0), 100), resetsAt: resetsAt)
    }

    private static func date(_ text: String) -> Date? {
        (try? Date(text, strategy: Date.ISO8601FormatStyle(includingFractionalSeconds: true)))
            ?? (try? Date(text, strategy: .iso8601))
    }
}
