import Foundation
import Shared

/// Gives every project a lasting colour and decides which session the figure talks about.
@MainActor final class ProjectNotices {
    private static let key = "projectColors"
    private static let remembered = 40
    private let defaults = UserDefaults.standard
    private var colors: [String: Int]
    private var before: [String: ClaudeActivity]?
    private var waitingID: String?

    init() { colors = defaults.dictionary(forKey: Self.key) as? [String: Int] ?? [:] }

    func chips(for sessions: [ClaudeSessionInfo]) -> [ClaudeSessionChip] {
        let running = Set(sessions.map(\.project))
        for project in sessions.map(\.project) where colors[project] == nil {
            let used = Set(running.compactMap { colors[$0] })
            let counts = Dictionary(grouping: colors.values, by: { $0 }).mapValues(\.count)
            let all = ProjectColor.palette.indices
            let free = all.filter { !used.contains($0) }
            let pick = (free.isEmpty ? Array(all) : free).min { counts[$0, default: 0] < counts[$1, default: 0] }
            if colors.count >= Self.remembered { colors = colors.filter { running.contains($0.key) } }
            colors[project] = pick ?? 0
            defaults.set(colors, forKey: Self.key)
        }
        let sizes = Dictionary(grouping: sessions, by: \.project).mapValues(\.count)
        var counted: [String: Int] = [:]
        return sessions.map { session in
            counted[session.project, default: 0] += 1
            return ClaudeSessionChip(session: session, colorIndex: colors[session.project] ?? 0,
                                     number: sizes[session.project, default: 0] > 1 ? counted[session.project] : nil)
        }
    }

    enum Change: Equatable { case keep, set(ClaudeNotice?) }

    /// A question stays up until it is answered; everything else is announced once.
    func change(for chips: [ClaudeSessionChip]) -> Change {
        let old = before
        before = Dictionary(chips.map { ($0.id, $0.session.activity) }, uniquingKeysWith: { a, _ in a })

        let newestFirst = chips.sorted { $0.session.lastChange > $1.session.lastChange }
        if let waiting = newestFirst.first(where: { $0.session.activity == .waitingForUser }) {
            guard waitingID != waiting.id else { return .keep }
            waitingID = waiting.id
            return .set(notice(waiting, stays: true))
        }
        let answered = waitingID != nil
        waitingID = nil

        // On the first report nothing has changed yet, so only running work is worth a word.
        let changed = newestFirst.filter { chip in
            let now = chip.session.activity
            guard now != .sleeping else { return false }
            guard let old else { return Self.works(now) }
            let was = old[chip.id] ?? .sleeping
            return now != was && !(Self.works(now) && Self.works(was))
        }
        if let chip = changed.first(where: { !Self.works($0.session.activity) }) ?? changed.first {
            return .set(notice(chip, stays: false))
        }
        return answered ? .set(nil) : .keep
    }

    private func notice(_ chip: ClaudeSessionChip, stays: Bool) -> ClaudeNotice {
        ClaudeNotice(project: chip.session.project, colorIndex: chip.colorIndex,
                     activity: chip.session.activity, staysVisible: stays)
    }

    private static func works(_ activity: ClaudeActivity) -> Bool {
        activity == .thinking || activity == .usingTool
    }
}
