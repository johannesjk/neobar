import CoreServices
import Foundation
import Shared

enum StatusChange {
    case activity(ClaudeActivity)
    case sessions([ClaudeSessionInfo])
    case usage(ClaudeUsage?)
}

/// All state lives on `queue`.
final class StatusEngine: @unchecked Sendable {
    private static let finishedDuration: TimeInterval = 8
    private static let failedDuration: TimeInterval = 30
    /// Bridges the gap between quick tool calls, so the character does not flicker.
    private static let toolLinger: TimeInterval = 1

    private final class Session {
        let entry: RegistryEntry.Identity
        var status = ""
        var project = ""
        /// In memory only, never logged.
        var title = ChatTitle()
        var chosenName: String?
        var hostSessionID: String?
        var remoteSessionID: String?
        var label: ProjectLabel?
        /// Looks left for the project's name; it is written a moment after the chat starts.
        var labelTries = 8
        var isTitleSearched = false
        var activity = ClaudeActivity.sleeping
        var lastChange: Date
        var exitSource: DispatchSourceProcess?
        var tail: TranscriptTail?
        /// Set while `finished` or `failed` is shown; one shot, back to sleeping.
        var fallback: DispatchWorkItem?
        /// One shot after a tool ended, back to thinking.
        var linger: DispatchWorkItem?

        init(entry: RegistryEntry.Identity, lastChange: Date) {
            self.entry = entry
            self.lastChange = lastChange
        }

        func release() {
            exitSource?.cancel(); exitSource = nil
            tail?.stop(); tail = nil
            fallback?.cancel(); fallback = nil
            linger?.cancel(); linger = nil
        }
    }

    private let queue = DispatchQueue(label: "touchbar.claude-status", qos: .utility)
    private let sessionsDirectory: URL
    private let projectsDirectory: URL
    private let usageReader: UsageReader
    private var report: ((StatusChange) -> Void)?
    private var stream: FSEventStreamRef?
    private var sessions: [Int32: Session] = [:]
    private var usageExpiry: DispatchWorkItem?

    private var sentActivity: ClaudeActivity?
    private var sentSessions: [ClaudeSessionInfo]?
    private var sentUsage: ClaudeUsage??

    init(root: URL) {
        sessionsDirectory = root.appendingPathComponent("sessions", isDirectory: true)
        projectsDirectory = root.appendingPathComponent("projects", isDirectory: true)
        usageReader = UsageReader(root: root)
    }

    func start(_ report: @escaping (StatusChange) -> Void) {
        queue.async { [self] in
            self.report = report
            openStream()
            reloadSessions()
            reloadUsage()
        }
    }

    func stop() {
        queue.async { [self] in
            report = nil
            closeStream()
            usageExpiry?.cancel(); usageExpiry = nil
            sessions.values.forEach { $0.release() }
            sessions = [:]
        }
    }

    func pause() {
        queue.async { [self] in
            guard stream != nil else { return }
            closeStream()
            usageExpiry?.cancel(); usageExpiry = nil
            for session in sessions.values {
                session.tail?.stop(); session.tail = nil
                session.fallback?.cancel(); session.fallback = nil
                session.linger?.cancel(); session.linger = nil
                // A title may be written meanwhile.
                session.isTitleSearched = false
            }
        }
    }

    func resume() {
        queue.async { [self] in
            guard report != nil, stream == nil else { return }
            openStream()
            reloadSessions()
            reloadUsage()
        }
    }

    // MARK: File events

    private func closeStream() {
        guard let stream else { return }
        FSEventStreamStop(stream)
        FSEventStreamInvalidate(stream)
        FSEventStreamRelease(stream)
        self.stream = nil
    }

    /// Watches three small folders, never the transcripts folder: a busy session writes there
    /// many times per second. These three change only a few times per turn, so a short latency
    /// costs next to nothing and lets `waitingForUser` through at once.
    private func openStream() {
        let paths = [sessionsDirectory.path] + usageReader.directories.map(\.path)
        // The stream retains the engine until it is invalidated in stop().
        var context = FSEventStreamContext(
            version: 0, info: Unmanaged.passUnretained(self).toOpaque(),
            retain: { info in
                guard let info else { return nil }
                return UnsafeRawPointer(Unmanaged<StatusEngine>.fromOpaque(info).retain().toOpaque())
            },
            release: { info in
                guard let info else { return }
                Unmanaged<StatusEngine>.fromOpaque(info).release()
            },
            copyDescription: nil)
        let callback: FSEventStreamCallback = { _, info, _, rawPaths, _, _ in
            guard let info else { return }
            let paths = unsafeBitCast(rawPaths, to: NSArray.self) as? [String] ?? []
            Unmanaged<StatusEngine>.fromOpaque(info).takeUnretainedValue().filesChanged(paths)
        }
        let flags = kFSEventStreamCreateFlagFileEvents | kFSEventStreamCreateFlagUseCFTypes
            | kFSEventStreamCreateFlagNoDefer
        guard let stream = FSEventStreamCreate(
            nil, callback, &context, paths as CFArray,
            FSEventStreamEventId(kFSEventStreamEventIdSinceNow), 0.15,
            FSEventStreamCreateFlags(flags)) else { return }
        FSEventStreamSetDispatchQueue(stream, queue)
        FSEventStreamStart(stream)
        self.stream = stream
    }

    private func filesChanged(_ paths: [String]) {
        guard report != nil else { return }
        var touchesSessions = false, touchesUsage = false
        for path in paths {
            let url = URL(fileURLWithPath: path)
            let name = url.lastPathComponent
            if RegistryEntry.isRegistryFile(name) || name == sessionsDirectory.lastPathComponent {
                touchesSessions = true
            } else if usageReader.isSource(name) {
                touchesUsage = true
            }
        }
        if touchesSessions { reloadSessions() }
        if touchesUsage { reloadUsage() }
    }

    // MARK: Sessions

    private func reloadSessions() {
        let names = (try? FileManager.default.contentsOfDirectory(atPath: sessionsDirectory.path)) ?? []
        var alive = Set<Int32>()
        // The folder also holds *.key files with session secrets; only <pid>.json is ever opened.
        for name in names where RegistryEntry.isRegistryFile(name) {
            guard let pid = Int32(name.dropLast(5)) else { continue }
            guard let entry = RegistryEntry(contentsOf: sessionsDirectory.appendingPathComponent(name)) else {
                // Caught in the middle of a write: keep what is known, the next event follows.
                if sessions[pid] != nil { alive.insert(pid) }
                continue
            }
            guard entry.identity.pid == pid, ProcessCheck.isRunning(entry.identity) else { continue }
            alive.insert(pid)
            apply(entry)
        }
        for (pid, session) in sessions where !alive.contains(pid) {
            session.release()
            sessions[pid] = nil
        }
        publishSessions()
    }

    private func apply(_ entry: RegistryEntry) {
        let pid = entry.identity.pid
        let session: Session
        if let known = sessions[pid], known.entry == entry.identity {
            session = known
        } else {
            sessions[pid]?.release()
            session = Session(entry: entry.identity, lastChange: entry.statusChangedAt ?? Date())
            sessions[pid] = session
            watchExit(of: session)
        }

        session.project = entry.project
        session.chosenName = entry.chosenName
        session.hostSessionID = entry.hostSessionID
        session.remoteSessionID = entry.remoteSessionID
        findLabel(for: session)
        if !session.isTitleSearched, let url = transcript(of: entry.identity.sessionID) {
            session.isTitleSearched = true
            session.title.merge(ChatTitle.search(url))
        }

        let previous = session.status
        if entry.status != "busy" { session.linger?.cancel(); session.linger = nil }
        session.status = entry.status
        switch entry.status {
        case "busy":
            session.fallback?.cancel(); session.fallback = nil
            if session.tail == nil { attachTail(to: session) }
            if session.linger == nil { set(session, session.tail?.isToolRunning == true ? .usingTool : .thinking) }
        case "waiting":
            session.fallback?.cancel(); session.fallback = nil
            set(session, .waitingForUser)
        default:
            let wasActive = previous == "busy" || previous == "waiting"
            // The turn may have ended while the display slept, with nothing attached.
            if wasActive, session.tail == nil { attachTail(to: session) }
            let hasFailed = session.tail?.finish() ?? false
            if let tail = session.tail { session.title.merge(tail.title) }
            session.tail?.stop(); session.tail = nil
            if wasActive {
                settle(session, as: hasFailed ? .failed : .finished)
            } else if session.fallback == nil {
                set(session, .sleeping)
            }
        }
    }

    private func findLabel(for session: Session) {
        guard session.label == nil, session.labelTries > 0,
              let url = transcript(of: session.entry.sessionID) else { return }
        session.labelTries -= 1
        switch ProjectLabel.search(url) {
        case .found(let label): session.label = label
        case .none: session.labelTries = 0
        case .tooEarly: break
        }
    }

    private func set(_ session: Session, _ activity: ClaudeActivity) {
        guard session.activity != activity else { return }
        session.activity = activity
        session.lastChange = Date()
    }

    private func settle(_ session: Session, as activity: ClaudeActivity) {
        set(session, activity)
        let item = DispatchWorkItem { [weak self, weak session] in
            guard let self, let session else { return }
            session.fallback = nil
            self.set(session, .sleeping)
            self.publishSessions()
        }
        session.fallback?.cancel()
        session.fallback = item
        queue.asyncAfter(
            deadline: .now() + (activity == .failed ? Self.failedDuration : Self.finishedDuration), execute: item)
    }

    /// A crashed session leaves its file behind; the kernel reports the exit.
    private func watchExit(of session: Session) {
        let pid = session.entry.pid
        let source = DispatchSource.makeProcessSource(identifier: pid, eventMask: .exit, queue: queue)
        source.setEventHandler { [weak self, weak session] in
            guard let self, let session, self.sessions[pid] === session else { return }
            session.release()
            self.sessions[pid] = nil
            self.publishSessions()
        }
        session.exitSource = source
        source.resume()
    }

    /// A new session is busy before its transcript exists, so a miss is tried again, five times at most.
    private func attachTail(to session: Session, attempt: Int = 1) {
        guard let url = transcript(of: session.entry.sessionID) else {
            guard attempt <= 5 else { return }
            queue.asyncAfter(deadline: .now() + .seconds(2)) { [weak self, weak session] in
                guard let self, let session, session.status == "busy", session.tail == nil else { return }
                self.attachTail(to: session, attempt: attempt + 1)
                self.set(session, session.tail?.isToolRunning == true ? .usingTool : .thinking)
                self.publishSessions()
            }
            return
        }
        session.tail = TranscriptTail(url: url, queue: queue) { [weak self, weak session] in
            guard let self, let session, let tail = session.tail else { return }
            session.title.merge(tail.title)
            self.findLabel(for: session)
            if session.status == "busy" { self.toolChanged(in: session) }
            self.publishSessions()
        }
        // The first read already ran while the tail was being made.
        if let tail = session.tail { session.title.merge(tail.title) }
    }

    private func toolChanged(in session: Session) {
        session.linger?.cancel(); session.linger = nil
        if session.tail?.isToolRunning == true {
            set(session, .usingTool)
            publishSessions()
            return
        }
        guard session.activity == .usingTool else { return }
        let item = DispatchWorkItem { [weak self, weak session] in
            guard let self, let session, session.status == "busy" else { return }
            session.linger = nil
            self.set(session, .thinking)
            self.publishSessions()
        }
        session.linger = item
        queue.asyncAfter(deadline: .now() + Self.toolLinger, execute: item)
    }

    private func transcript(of sessionID: String) -> URL? {
        guard UUID(uuidString: sessionID) != nil else { return nil }
        let projects = (try? FileManager.default.contentsOfDirectory(
            at: projectsDirectory, includingPropertiesForKeys: nil)) ?? []
        return projects.lazy.map { $0.appendingPathComponent(sessionID + ".jsonl") }
            .first { FileManager.default.fileExists(atPath: $0.path) }
    }

    private func publishSessions() {
        let list = sessions.values
            .sorted { ($0.entry.startedAt, $0.entry.pid) < ($1.entry.startedAt, $1.entry.pid) }
            .map {
                ClaudeSessionInfo(id: $0.entry.sessionID, activity: $0.activity, lastChange: $0.lastChange,
                                  project: $0.label?.name ?? $0.project, title: $0.title.text ?? $0.chosenName,
                                  hostSessionID: $0.hostSessionID,
                                  projectID: $0.label?.id, remoteSessionID: $0.remoteSessionID)
            }
        if list != sentSessions {
            sentSessions = list
            report?(.sessions(list))
        }
        let order: [ClaudeActivity] = [.waitingForUser, .usingTool, .thinking, .failed, .finished]
        let activity = order.first { candidate in list.contains { $0.activity == candidate } } ?? .sleeping
        if activity != sentActivity {
            sentActivity = activity
            report?(.activity(activity))
        }
    }

    // MARK: Usage

    private func reloadUsage() {
        usageReader.reload()
        publishUsage()
    }

    private func publishUsage() {
        let now = Date()
        let usage = usageReader.usage(at: now)
        if sentUsage != .some(usage) {
            sentUsage = .some(usage)
            report?(.usage(usage))
        }
        // A window's number stops being true at its reset: one wake-up then, none in between.
        usageExpiry?.cancel(); usageExpiry = nil
        guard let next = usage?.limits.compactMap(\.resetsAt).min() else { return }
        let item = DispatchWorkItem { [weak self] in self?.publishUsage() }
        usageExpiry = item
        queue.asyncAfter(wallDeadline: .now() + max(1, next.timeIntervalSince(now) + 1), execute: item)
    }
}
